with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Pipeline.Contexts;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Fake_Registry;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Prompts;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Scripted_Runners;
with Synapse.Pipeline.States;
with Synapse.Pipeline.Timestamps;
with Synapse.Ports.Clock;

package body Synapse.Pipeline.Quota_Runners.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use type Ada.Calendar.Time;
   use type Failures.Failure_Kind;
   use type Registry_Store.Create_Result;

   package JSON renames Synapse.Core.JSON;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function Has (Text, Part : String) return Boolean
   is (Ada.Strings.Fixed.Index (Text, Part) > 0);

   --  Text with each ' as a quotation mark.
   function J (Text : String) return String
   is ([for C of Text => (if C = ''' then '"' else C)]);

   function Read (Text : String) return Ada.Calendar.Time
   is (Timestamps.Time_Of (Text).Value);

   Start : constant Ada.Calendar.Time := Read ("2026-12-17T14:00:00+01:00");

   --  The time, which goes on by Step whenever it is asked for.
   Now  : Ada.Calendar.Time := Start;
   Step : Duration := 60.0;

   function Ticking return Ada.Calendar.Time is
   begin
      return Result : constant Ada.Calendar.Time := Now do
         Now := Now + Step;
      end return;
   end Ticking;

   type Fixed_Clock is limited new Synapse.Ports.Clock.Clock with null record;

   overriding
   function Timestamp (C : Fixed_Clock) return String
   is ("2026-12-17T14:00:00+01:00");

   --  Knows one zone.
   type One_Zone is limited new Quota_Resets.Zones with null record;

   overriding
   function Offset_Of
     (Z : in out One_Zone; Name : String)
      return Quota_Resets.Offset_Options.Option
   is (if Name = "Europe/Zurich"
       then Quota_Resets.Offset_Options.Of_Value (60)
       else Quota_Resets.Offset_Options.None);

   Pause_It  : constant String :=
     J ("{'paused':true,'by':'claude','since':'before'}");
   Let_It_Go : constant String :=
     J ("{'paused':false,'by':'claude','since':'before'}");

   --  How often `pause.json` was read.
   Reads : Natural := 0;

   --  A registry in which On_Wait is written as `pause.json` when a wait for
   --  a quota begins. Once a run that is paused has read it three times more,
   --  long after the quota has reset, it says that the run may go on.
   type Asking_Registry is limited new Fake_Registry.Fake_Registry with record
      On_Wait : Unbounded_String;
      Paused  : Boolean := False;

      --  The summary as each event is recorded.
      Seen    : Fake_Registry.Texts.Vector;
   end record;

   overriding
   function Append_Event
     (F : in out Asking_Registry; Id, Line : String) return Boolean;

   overriding
   function Read_Pause
     (F : Asking_Registry; Id : String) return Registry_Store.Maybe_Content;

   overriding
   function Append_Event
     (F : in out Asking_Registry; Id, Line : String) return Boolean
   is
      Written : Boolean := True;
   begin
      F.Seen.Append (To_String (F.Read_Summary (Id).Value));
      if Has (Line, "quota.waiting") and then Length (F.On_Wait) > 0 then
         Written := F.Replace_Pause (Id, To_String (F.On_Wait));
      elsif Has (Line, "run.paused") then
         F.Paused := True;
         Reads := 0;
         Now := Now + 10 * 3_600.0;
      end if;
      return
        Fake_Registry.Fake_Registry (F).Append_Event (Id, Line)
        and then Written;
   end Append_Event;

   overriding
   function Read_Pause
     (F : Asking_Registry; Id : String) return Registry_Store.Maybe_Content is
   begin
      Reads := Reads + 1;
      return
        (if F.Paused and then Reads > 3
         then (Found => True, Value => To_Unbounded_String (Let_It_Go))
         else Fake_Registry.Fake_Registry (F).Read_Pause (Id));
   end Read_Pause;

   --  Answers from a script and counts the requests, and how many of them
   --  were After_Quota.
   type Counting_Runner is limited new Session_Runner.Runner with record
      Script : access Scripted_Runners.Scripted_Runner;
      Asked  : Natural := 0;
      After  : Natural := 0;
   end record;

   overriding
   function Run_Session
     (R       : in out Counting_Runner;
      Request : Sessions.Session_Request) return Sessions.Session_Result is
   begin
      R.Asked := R.Asked + 1;
      R.After := R.After + (if Request.After_Quota then 1 else 0);
      return R.Script.Run_Session (Request);
   end Run_Session;

   --  What one session of the step Work came to.
   type Seen_Run is record
      Result   : Sessions.Session_Result;
      Asked    : Natural;
      After    : Natural;

      --  The events, one a line, and the summary as each was recorded.
      Events   : Unbounded_String;
      Seen     : Fake_Registry.Texts.Vector;

      --  The summary and `pause.json` at the end.
      Summary  : Unbounded_String;
      Has_Left : Boolean;
   end record;

   --  Runs the step Work, which Answers answer, at Start. Before is
   --  `pause.json` as it begins, and On_Wait what is written there when the
   --  wait begins, each nothing when empty.
   function Ran
     (Answers   : String;
      Waits     : Boolean := True;
      Before    : String := "";
      On_Wait   : String := "";
      Recorded  : Boolean := True;
      Answering : Prompts.Answer_Mode := Prompts.By_Question) return Seen_Run
   is
      Store    : aliased Asking_Registry;
      Context  : aliased Contexts.Execution_Context;
      Clock    : aliased Fixed_Clock;
      Names    : aliased One_Zone;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Script   : aliased Scripted_Runners.Scripted_Runner :=
        Scripted_Runners.Create
          (Scripted_Runners.Script_Results.Value
             (Scripted_Runners.Parse (J ("{'Work':[" & Answers & "]}"))));
      Inner    : aliased Counting_Runner;
      R        : Quota_Runner (Inner'Access, Recorder'Access, Names'Access);
      Work     : constant Resolved.Step :=
        (Name    => To_Unbounded_String ("Work"),
         Harness => Harnesses.Claude,
         others  => <>);
      Pipeline : Resolved.Pipeline;
   begin
      Now := Start;
      Reads := 0;
      Pipeline.Name := To_Unbounded_String ("P");
      Pipeline.Steps.Append (Work);
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      Recorder.Start
        ("exec-1", True, JSON.Null_Value,
         States.Initial (Pipeline, JSON.Null_Value),
         Answering => Answering);
      if Before /= "" then
         Assert (Store.Replace_Pause ("exec-1", Before), "asked before");
      end if;
      Store.On_Wait := To_Unbounded_String (On_Wait);
      Inner.Script := Script'Unchecked_Access;
      R.Id := To_Unbounded_String (if Recorded then "exec-1" else "");
      R.Waits := Waits;
      R.Clock := Ticking'Access;
      R.Poll := 0.0;
      return Got : Seen_Run do
         Got.Result := R.Run_Session ((Step => Work, others => <>));
         Got.Asked := Inner.Asked;
         Got.After := Inner.After;
         for Event of Context.Current.Events loop
            Append
              (Got.Events,
               Event.Kind & " " & JSON.To_String (Event.Detail)
               & Character'Val (10));
         end loop;
         Got.Seen := Store.Seen;
         Got.Summary := Store.Read_Summary ("exec-1").Value;
         Got.Has_Left :=
           Fake_Registry.Fake_Registry (Store).Read_Pause ("exec-1").Found;
      end return;
   end Ran;

   Done  : constant String := "{'outcome':'Done','summary':'s','data':{}}";
   Limit : constant String :=
     "{'fail':'quota_exhausted','message':'limit reached'}";

   --  A used-up quota that resets at Text.
   function Limit_Until (Text : String) return String
   is ("{'fail':'quota_exhausted','message':'limit reached','reset':'" & Text
       & "'}");

   --  The line of `quota.waiting`, with Reset as JSON.
   function Waiting (Reset : String; Until_Time : Ada.Calendar.Time)
      return String
   is (J ("quota.waiting {'reset':" & Reset & ",'until':'")
       & Timestamps.Image (Until_Time) & J ("'}") & Character'Val (10));

   Over         : constant String := "quota.over null" & Character'Val (10);
   Over_By      : constant String :=
     J ("quota.over {'by':'claude'}") & Character'Val (10);

   procedure It_Waits_Until_A_Minute_After_The_Reset
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Ends : constant Ada.Calendar.Time := Read ("2026-12-17T15:01:00+01:00");
      Got  : constant Seen_Run :=
        Ran (Limit_Until ("3pm (Europe/Zurich)") & "," & Done);
   begin
      Assert (Got.Result.Succeeded, "the answer is that after the wait");
      Assert
        (Got.Asked = 2 and then Got.After = 1,
         "only the second request is after the quota");
      Assert
        (Got.Events = Waiting ("'3pm (Europe/Zurich)'", Ends) & Over,
         "the record: " & To_String (Got.Events));
      Assert
        (Now > Ends and then Now <= Ends + 2 * Step,
         "it waited until then: " & Timestamps.Image (Now));
      Assert
        (Has
           (Got.Seen (1),
            J ("'attention':{'state':'quota','reason':'limit reached',"
               & "'since':'2026-12-17T14:00:00+01:00','until':'")
            & Timestamps.Image (Ends) & J ("'}")),
         "the attention while it waits: " & Got.Seen (1));
      Assert
        (Has
           (To_String (Got.Summary), J ("'attention':{'state':'running',")),
         "and then: " & To_String (Got.Summary));
   end It_Waits_Until_A_Minute_After_The_Reset;

   procedure Without_A_Reset_It_Waits_Half_An_Hour
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Ends : constant Ada.Calendar.Time := Start + 1_800.0;
   begin
      Assert
        (Ran (Limit & "," & Done).Events = Waiting ("null", Ends) & Over,
         "none is given");
      Assert
        (Now > Ends and then Now <= Ends + 2 * Step,
         "it waited until then: " & Timestamps.Image (Now));
      Assert
        (Ran (Limit_Until ("soon") & "," & Done).Events
         = Waiting ("'soon'", Ends) & Over,
         "it cannot be read");
   end Without_A_Reset_It_Waits_Half_An_Hour;

   procedure It_Waits_As_Long_As_The_Quota_Is_The_Failure
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Got : constant Seen_Run :=
        Ran
          (Limit & "," & Limit & "," & Limit
           & ",{'fail':'execution_error','message':'broke'}," & Done);
   begin
      Assert
        (not Got.Result.Succeeded
         and then Got.Result.Failure.Kind = Failures.Execution_Error,
         "another failure is the answer");
      Assert
        (Got.Asked = 4 and then Got.After = 3
         and then
           Ada.Strings.Fixed.Count (To_String (Got.Events), "quota.waiting")
           = 3,
         "after three waits: " & To_String (Got.Events));
   end It_Waits_As_Long_As_The_Quota_Is_The_Failure;

   procedure A_Run_That_Does_Not_Wait_Fails (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Got : constant Seen_Run := Ran (Limit & "," & Done, Waits => False);
   begin
      Assert
        (not Got.Result.Succeeded
         and then Got.Result.Failure.Kind = Failures.Quota_Exhausted
         and then Got.Asked = 1
         and then Length (Got.Events) = 0,
         "the quota is the answer, and nothing is recorded");
   end A_Run_That_Does_Not_Wait_Fails;

   procedure Time_Asleep_Counts (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Step := 8 * 3_600.0;
      declare
         Got : constant Seen_Run :=
           Ran (Limit_Until ("3pm (Europe/Zurich)") & "," & Done);
      begin
         Step := 60.0;
         Assert
           (Got.Result.Succeeded and then Now = Start + 2 * 8 * 3_600.0,
            "the first look after the machine woke ends the wait");
      end;
   end Time_Asleep_Counts;

   procedure A_Resume_Ends_The_Wait_At_Once (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Got : constant Seen_Run :=
        Ran (Limit & "," & Done, On_Wait => Let_It_Go);
   begin
      Assert
        (Got.Result.Succeeded and then Now < Start + 10 * Step,
         "nobody had paused it, and it did not wait for the time");
      Assert
        (Got.Events = Waiting ("null", Start + 1_800.0) & Over_By,
         "the record has who did: " & To_String (Got.Events));
      Assert (not Got.Has_Left, "the request is gone");
   end A_Resume_Ends_The_Wait_At_Once;

   procedure A_Resume_From_Before_Ends_No_Wait (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Got : constant Seen_Run :=
        Ran (Limit & "," & Done, Before => Let_It_Go);
   begin
      Assert
        (Got.Events = Waiting ("null", Start + 1_800.0) & Over
         and then Now > Start + 1_800.0
         and then not Got.Has_Left,
         "it waited for the time: " & To_String (Got.Events));
   end A_Resume_From_Before_Ends_No_Wait;

   procedure A_Pause_Holds_Until_The_Resume (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check (Got : Seen_Run; When_Asked : String) is
      begin
         Assert
           (Got.Result.Succeeded and then Got.Asked = 2,
            When_Asked & ": it goes on after the resume");
         --  The quota had reset by the first of those reads.
         Assert (Reads = 4, When_Asked & ": and no sooner");
         Assert
           (Got.Events
            = Waiting ("null", Start + 1_800.0)
              & J ("run.paused {'by':'claude'}") & Character'Val (10)
              & J ("run.resumed {'by':'claude'}") & Character'Val (10)
              & Over,
            When_Asked & ": the record: " & To_String (Got.Events));
         Assert
           (Has (Got.Seen (2), J ("'attention':{'state':'paused',")),
            When_Asked & ": it says it is paused: " & Got.Seen (2));
         Assert (not Got.Has_Left, When_Asked & ": the request is gone");
      end Check;
   begin
      Check (Ran (Limit & "," & Done, On_Wait => Pause_It), "in the wait");
      Check (Ran (Limit & "," & Done, Before => Pause_It), "before it");
   end A_Pause_Holds_Until_The_Resume;

   procedure Without_A_Record_Only_The_Time_Ends_It
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Got : constant Seen_Run :=
        Ran (Limit & "," & Done, Before => Let_It_Go, Recorded => False);
   begin
      Assert
        (Got.Result.Succeeded and then Now > Start + 1_800.0
         and then Reads = 0,
         "nothing is read for it");
   end Without_A_Record_Only_The_Time_Ends_It;

   procedure A_Run_Nobody_Answers_Has_Attention_Only_In_The_Wait
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Got : constant Seen_Run :=
        Ran (Limit & "," & Done, Answering => Prompts.Nobody);
   begin
      Assert
        (Has (Got.Seen (1), J ("'attention':{'state':'quota',"))
         and then not Has (To_String (Got.Summary), J ("'attention'")),
         "in it and after it: " & To_String (Got.Summary));
   end A_Run_Nobody_Answers_Has_Attention_Only_In_The_Wait;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Quota_Runners");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, It_Waits_Until_A_Minute_After_The_Reset'Access,
         "It waits until a minute after the reset");
      Register_Routine
        (T, Without_A_Reset_It_Waits_Half_An_Hour'Access,
         "Without a reset it waits half an hour");
      Register_Routine
        (T, It_Waits_As_Long_As_The_Quota_Is_The_Failure'Access,
         "It waits as long as the quota is the failure");
      Register_Routine
        (T, A_Run_That_Does_Not_Wait_Fails'Access,
         "A run that does not wait fails");
      Register_Routine
        (T, Time_Asleep_Counts'Access, "Time asleep counts");
      Register_Routine
        (T, A_Resume_Ends_The_Wait_At_Once'Access,
         "A resume ends the wait at once");
      Register_Routine
        (T, A_Resume_From_Before_Ends_No_Wait'Access,
         "A resume from before ends no wait");
      Register_Routine
        (T, A_Pause_Holds_Until_The_Resume'Access,
         "A pause holds until the resume");
      Register_Routine
        (T, Without_A_Record_Only_The_Time_Ends_It'Access,
         "Without a record only the time ends it");
      Register_Routine
        (T, A_Run_Nobody_Answers_Has_Attention_Only_In_The_Wait'Access,
         "A run nobody answers has attention only in the wait");
   end Register_Tests;

end Synapse.Pipeline.Quota_Runners.Tests;
