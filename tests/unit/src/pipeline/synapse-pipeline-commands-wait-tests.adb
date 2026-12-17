with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Fake_Registry;
with Synapse.Pipeline.Process_Ids;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Test_Environment;

package body Synapse.Pipeline.Commands.Wait.Tests is

   use AUnit.Assertions;
   use Synapse.Pipeline.Test_Environment;
   use Ada.Strings.Unbounded;
   use type Registry_Store.Create_Result;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  This program's own process, which is there while the test runs, and an
   --  id no process has.
   Own_Process : constant String := Positive'Image (Process_Ids.Current);
   No_Process  : constant String := Positive'Image (Positive'Last);

   --  Text with every ' as a ".
   function J (Text : String) return String is
      Result : String := Text;
   begin
      for C of Result loop
         if C = ''' then
            C := '"';
         end if;
      end loop;
      return Result;
   end J;

   --  The summary of the run Id with the members Rest.
   function Summary
     (Id, Status, Rest : String;
      Parent           : String := "";
      Pid              : String := Own_Process) return String
   is
     (J ("{'id':'" & Id & "','status':'" & Status & "'"
         & (if Pid = "" then "" else ",'pid':" & Pid)
         & (if Parent = "" then ""
            else ",'parent':{'execution':'" & Parent
                 & "','step':'Call','visit':1}")
         & "," & Rest & "}"));

   Working : constant String :=
     "'current_step':'Test','attention':{'state':'running'}";
   Asking  : constant String :=
     "'current_step':'Test','attention':{'state':'waiting',"
     & "'reason':'Which colour?','kind':'question'}";
   Holding : constant String :=
     "'current_step':'Ship','attention':{'state':'paused'}";
   Done    : constant String :=
     "'state':{'status':'completed','previous_output':"
     & "{'outcome':'Passed','summary':'All is well.','data':{}}}";
   Broken  : constant String :=
     "'state':{'status':'failed','failure':"
     & "{'kind':'timeout','step':'Test','message':'too slow'}}";

   --  Adds one event to the history of Id.
   procedure Event
     (R : in out Registry_Store.Store'Class; Id : String;
      Sequence : Positive; Kind, Step : String; Detail : String := "null") is
   begin
      Assert
        (R.Append_Event
           (Id,
            J ("{'sequence':" & Sequence'Image & ",'kind':'" & Kind
               & "','step':'" & Step & "','detail':" & Detail & "}")),
         "event");
   end Event;

   --  Records the run Id, whose first step finished with its second event.
   procedure Add
     (R : in out Registry_Store.Store'Class; Id, Content : String) is
   begin
      Assert (R.Create (Id) = Registry_Store.Created, "made");
      Assert (R.Replace_Summary (Id, Content), "summary");
      Event (R, Id, 1, "run.started", "Build");
      Event (R, Id, 2, "step.finished", "Build", "{'outcome':'Built'}");
   end Add;

   procedure Add_Working
     (R : in out Registry_Store.Store'Class; Id : String;
      Parent : String := "") is
   begin
      Add (R, Id, Summary (Id, "running", Working, Parent));
   end Add_Working;

   --  A run that asks a question with its third event.
   procedure Add_Asking
     (R : in out Registry_Store.Store'Class; Id : String;
      Parent : String := "") is
   begin
      Add (R, Id, Summary (Id, "running", Asking, Parent));
      Event (R, Id, 3, "session.waiting", "Test");
   end Add_Asking;

   procedure Add_Done
     (R : in out Registry_Store.Store'Class; Id : String;
      Parent : String := "") is
   begin
      Add (R, Id, Summary (Id, "completed", Done, Parent));
      Event (R, Id, 3, "run.completed", "Build");
   end Add_Done;

   procedure Set_Up (F : in out Fixture) is
   begin
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
   end Set_Up;

   --  The command with Given ends with Code and prints only Said, on
   --  standard output or, with On_Error, on standard error.
   procedure Gives
     (E        : Environment;
      F        : in out Fixture;
      Given    : Lists.Vector;
      Code     : Exit_Code;
      Said     : String;
      What     : String;
      On_Error : Boolean := False)
   is
      Ended : Exit_Code;
   begin
      F.Base.Console.Clear;
      Ended := Run (E, Given);
      Assert
        (F.Base.Console.Out_Text = (if On_Error then "" else Said)
         and then F.Base.Console.Err_Text = (if On_Error then Said else ""),
         What & ": " & F.Base.Console.Out_Text & F.Base.Console.Err_Text);
      Assert (Ended = Code, What & ": the code is" & Ended'Image);
   end Gives;

   function Question_Of (Id, After : String) return String is
     ("execution  " & Id & LF & "status     question" & LF
      & "step       Test" & LF & "Which colour?" & LF
      & "after: " & After & LF);

   function Timeout (After : String) return String is
     ("status     timeout" & LF & "after: " & After & LF);

   procedure A_Run_That_Needs_A_Person_Ends_It
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Add_Asking (F.Registry, "exec-a");
      Gives
        (Env (F), F, Args ("exec-a"), 0, Question_Of ("exec-a", "exec-a:3"),
         "a question");
      Assert (F.Registry.Replace_Name ("exec-a", "the blue one"), "name");
      Assert
        (F.Registry.Replace_Summary
           ("exec-a",
            Summary
              ("exec-a", "running",
               "'attention':{'state':'waiting','kind':'edge',"
               & "'reason':'Take\u001b[2J it?\nYes?'}")),
         "summary");
      Gives
        (Env (F), F, Args ("exec-a"), 0,
         "execution  exec-a" & LF & "name       the blue one" & LF
         & "status     edge" & LF & "step       Test" & LF
         & "Take[2J it?" & LF & "Yes?" & LF & "after: exec-a:3" & LF,
         "an edge, without its control characters");
   end A_Run_That_Needs_A_Person_Ends_It;

   procedure A_Paused_Run_Ends_It (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Add (F.Registry, "exec-a", Summary ("exec-a", "running", Holding));
      Event (F.Registry, "exec-a", 3, "run.paused", "Ship");
      Gives
        (Env (F), F, Args ("exec-a"), 0,
         "execution  exec-a" & LF & "status     paused" & LF
         & "step       Ship" & LF & "after: exec-a:3" & LF, "a pause");
   end A_Paused_Run_Ends_It;

   --  A run whose step Test waits for a quota with its third event, until
   --  Ends.
   procedure Add_Quota
     (R : in out Registry_Store.Store'Class; Id, Ends : String) is
   begin
      Add
        (R, Id,
         Summary
           (Id, "running",
            "'current_step':'Test','attention':{'state':'quota',"
            & "'reason':'limit','until':'" & Ends & "'}"));
      Event (R, Id, 3, "quota.waiting", "Test");
   end Add_Quota;

   procedure A_Wait_For_A_Quota_Ends_Only_Steps
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F     : aliased Fixture;
      Today : constant String := "2026-12-17";

      --  The report about Id, whose wait ends at Ends.
      function Told (Id, Ends : String) return String is
        ("execution  " & Id & LF
         & "status     waiting for the quota until " & Ends & LF
         & "step       Test" & LF
         & "try at once: synapse-pipeline resume " & Id & LF);
   begin
      Set_Up (F);
      F.Terminal.Output_Terminal := True;
      F.Base.Clock.Now := To_Unbounded_String (Today & "T14:00:00+01:00");
      Add_Quota (F.Registry, "exec-a", Today & "T15:01:00+01:00");
      Add_Quota (F.Registry, "exec-b", "2030-01-02T03:04:00+01:00");
      Gives
        (Env (F), F, Args ("exec-a", "--timeout", "0s"), 3,
         Timeout ("exec-a:3"), "a plain wait goes on, since nobody is needed");
      Gives
        (Env (F), F, Args ("exec-a", "--steps", "--after", "2"), 0,
         Told ("exec-a", "15:01") & "after: exec-a:3" & LF, "with --steps");
      Gives
        (Env (F), F, Args ("exec-b", "--steps", "--after", "2"), 0,
         Told ("exec-b", "2030-01-02 03:04") & "after: exec-b:3" & LF,
         "a wait that ends on another day");
      Gives
        (Env (F), F, Args ("exec-a", "--follow", "--timeout", "0s"), 3,
         Told ("exec-a", "15:01") & LF & Timeout ("exec-a:3"),
         "with --follow, and no bell");
      Gives
        (Env (F), F,
         Args ("exec-b", "--steps", "--after", "2", "--format", "json"), 0,
         J ("{'format':'synapse-pipeline-wait/v1','kind':'quota',"
            & "'execution_id':'exec-b','name':null,'step':'Test',"
            & "'text':'2030-01-02T03:04:00+01:00','sequence':3,"
            & "'after':['exec-b:3']}") & LF,
         "as JSON");
   end A_Wait_For_A_Quota_Ends_Only_Steps;

   procedure A_Run_That_Is_Over_Ends_It (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Add_Done (F.Registry, "exec-a");
      Add (F.Registry, "exec-b", Summary ("exec-b", "failed", Broken));
      Event (F.Registry, "exec-b", 3, "run.failed", "Test");
      Add
        (F.Registry, "exec-c",
         Summary ("exec-c", "running", Working, Pid => No_Process));
      Add
        (F.Registry, "exec-d",
         Summary ("exec-d", "running", Working, Pid => ""));
      Gives
        (Env (F), F, Args ("exec-a", "--after", "3"), 0,
         "execution  exec-a" & LF & "status     completed" & LF
         & "step       Build" & LF & "outcome: Passed" & LF
         & "summary: All is well." & LF & "after: exec-a:3" & LF,
         "a completed run, also when it was seen");
      Gives
        (Env (F), F, Args ("exec-b"), 1,
         "execution  exec-b" & LF & "status     failed" & LF
         & "step       Test" & LF & "timeout: too slow" & LF
         & "after: exec-b:3" & LF, "a failed run");
      Gives
        (Env (F), F, Args ("exec-c"), 1,
         "execution  exec-c" & LF & "status     interrupted" & LF
         & "step       Test" & LF & "after: exec-c:2" & LF,
         "a run whose process is gone");
      Gives
        (Env (F), F, Args ("exec-d"), 1,
         "execution  exec-d" & LF & "status     interrupted" & LF
         & "step       Test" & LF & "after: exec-d:2" & LF,
         "a run without a process id whose socket is silent");
   end A_Run_That_Is_Over_Ends_It;

   procedure An_Unknown_Run_Is_An_Error (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Add_Asking (F.Registry, "exec-a");
      Gives
        (Env (F), F, Args ("exec-a", "exec-z"), 1,
         "error: no execution exec-z" & LF, "an unknown run", True);
      Gives
        (Env (F), F, Args ("exec-a", "--after", "exec-z:3"), 1,
         "error: no execution exec-z" & LF, "one only in --after", True);
   end An_Unknown_Run_Is_An_Error;

   procedure A_Record_That_Cannot_Be_Read_Is_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Assert (F.Registry.Create ("exec-a") = Registry_Store.Created, "made");
      Gives
        (Env (F), F, Args ("exec-a"), 1,
         "error: the record of exec-a cannot be read" & LF,
         "a run without a summary", True);
   end A_Record_That_Cannot_Be_Read_Is_An_Error;

   procedure A_Timeout_Ends_It (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Add_Working (F.Registry, "exec-a");
      Gives
        (Env (F), F, Args ("exec-a", "--timeout", "0s"), 3,
         Timeout ("exec-a:2"), "a run that works");
      Gives
        (Env (F), F,
         Args ("exec-a", "--timeout", "0s", "--format", "json"), 3,
         J ("{'format':'synapse-pipeline-wait/v1','kind':'timeout',"
            & "'after':['exec-a:2']}") & LF, "the same as JSON");
   end A_Timeout_Ends_It;

   procedure After_Leaves_Out_What_Was_Seen (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Add_Asking (F.Registry, "exec-a");
      Gives
        (Env (F), F, Args ("exec-a", "--after", "3", "--timeout", "0s"), 3,
         Timeout ("exec-a:3"), "a question that was seen");
      Gives
        (Env (F), F,
         Args ("exec-a", "--after", "exec-a:2", "--timeout", "0s"), 0,
         Question_Of ("exec-a", "exec-a:3"), "a question after it");
      Assert
        (F.Registry.Replace_Reply ("exec-a", J ("{'answer':'Blue'}")),
         "reply");
      Gives
        (Env (F), F, Args ("exec-a", "--timeout", "0s"), 3,
         Timeout ("exec-a:2"), "an answer the run has not read");
   end After_Leaves_Out_What_Was_Seen;

   procedure The_First_Of_Several_Runs_Ends_It
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Add_Working (F.Registry, "exec-a");
      Add_Asking (F.Registry, "exec-b");
      Add_Asking (F.Registry, "exec-c");
      Gives
        (Env (F), F, Args ("exec-a", "exec-b", "exec-c"), 0,
         Question_Of ("exec-b", "exec-a:2 exec-b:3 exec-c:0"),
         "the first that asks");
      Gives
        (Env (F), F,
         Args
           ("exec-a", "exec-b", "exec-c", "--after", "exec-a:2", "exec-b:3",
            "exec-c:0"),
         0, Question_Of ("exec-c", "exec-a:2 exec-b:3 exec-c:3"),
         "the next, after the last line of the report");
      Gives
        (Env (F), F,
         Args
           ("exec-b", "exec-c", "--after", "exec-b:3", "--after", "exec-c:3",
            "--timeout", "0s"),
         3, Timeout ("exec-b:3 exec-c:3"), "one --after for each");
   end The_First_Of_Several_Runs_Ends_It;

   procedure A_Child_That_Asks_Ends_It (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      --  The grandchild comes before its parent in the registry.
      Add_Asking (F.Registry, "exec-1", Parent => "exec-2");
      Add_Working (F.Registry, "exec-2", Parent => "exec-3");
      Add_Working (F.Registry, "exec-3");
      Add_Asking (F.Registry, "exec-4", Parent => "exec-0");
      Gives
        (Env (F), F, Args ("exec-3"), 0,
         Question_Of ("exec-1", "exec-3:2 exec-2:2 exec-1:3"),
         "a child's child");
      Gives
        (Env (F), F,
         Args
           ("exec-3", "--after", "exec-3:2", "exec-2:2", "exec-1:3",
            "--timeout", "0s"),
         3, Timeout ("exec-3:2 exec-2:2 exec-1:3"), "a child seen before");
   end A_Child_That_Asks_Ends_It;

   procedure A_Child_That_Is_Over_Does_Not (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Add_Working (F.Registry, "exec-a");
      Add_Done (F.Registry, "exec-b", Parent => "exec-a");
      Add
        (F.Registry, "exec-c",
         Summary ("exec-c", "running", Working, "exec-a", No_Process));
      Gives
        (Env (F), F, Args ("exec-a", "--timeout", "0s"), 3,
         Timeout ("exec-a:2 exec-b:3 exec-c:2"), "its parent goes on");
      Gives
        (Env (F), F, Args ("exec-a", "exec-c"), 1,
         "execution  exec-c" & LF & "status     interrupted" & LF
         & "step       Test" & LF & "after: exec-a:2 exec-c:2 exec-b:0" & LF,
         "a child that was named");
   end A_Child_That_Is_Over_Does_Not;

   procedure Steps_Ends_It_After_Each_Step (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Add_Asking (F.Registry, "exec-a");
      Gives
        (Env (F), F, Args ("--steps", "exec-a"), 0,
         "execution  exec-a" & LF & "status     step finished" & LF
         & "step       Build" & LF & "outcome: Built" & LF
         & "after: exec-a:2" & LF, "a finished step");
      Gives
        (Env (F), F, Args ("exec-a", "--steps", "--after", "2"), 0,
         Question_Of ("exec-a", "exec-a:3"), "what came after it");
   end Steps_Ends_It_After_Each_Step;

   procedure JSON_Has_The_Same_Values (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Add_Asking (F.Registry, "exec-a");
      Gives
        (Env (F), F, Args ("exec-a", "--format", "json"), 0,
         J ("{'format':'synapse-pipeline-wait/v1','kind':'question',"
            & "'execution_id':'exec-a','name':null,'step':'Test',"
            & "'text':'Which colour?','sequence':3,'after':['exec-a:3']}")
         & LF, "a question");
      Assert (F.Registry.Replace_Name ("exec-a", "the blue one"), "name");
      Gives
        (Env (F), F, Args ("exec-a", "--steps", "--format", "json"), 0,
         J ("{'format':'synapse-pipeline-wait/v1','kind':'step_finished',"
            & "'execution_id':'exec-a','name':'the blue one',"
            & "'step':'Build','text':'outcome: Built','sequence':2,"
            & "'after':['exec-a:2']}") & LF, "a finished step");
   end JSON_Has_The_Same_Values;

   --  A registry in which the run exec-a asks once the command has looked at
   --  it.
   type Changing_Registry is limited new Fake_Registry.Fake_Registry with
     null record;

   --  How often the summary of exec-a was read.
   Summary_Reads : Natural := 0;

   overriding
   function Read_Summary
     (R : Changing_Registry; Id : String) return Registry_Store.Maybe_Content;

   overriding
   function Read_Summary
     (R : Changing_Registry; Id : String) return Registry_Store.Maybe_Content
   is
   begin
      if Id = "exec-a" then
         Summary_Reads := Summary_Reads + 1;
         --  Three reads belong to the first look.
         if Summary_Reads > 3 then
            return (Found => True,
                    Value => To_Unbounded_String
                      (Summary ("exec-a", "running", Asking)));
         end if;
      end if;
      return Fake_Registry.Fake_Registry (R).Read_Summary (Id);
   end Read_Summary;

   procedure It_Waits_Until_Something_Happens
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Changing_Registry;
      E : constant Environment :=
        (Console => F.Base.Console'Access, Vars => F.Base.Vars'Access,
         Runner  => F.Base.Runner'Access, Clock => F.Base.Clock'Access,
         Files   => F.Files'Access, Inspector => F.Inspector'Access,
         Sessions => F.Sessions'Access, Registry => R'Access,
         Terminal => F.Terminal'Access, Trees => F.Trees'Access,
         Times => F.Times'Access,
         Argv0   => <>);
   begin
      Set_Up (F);
      Summary_Reads := 0;
      Add_Working (R, "exec-a");
      Event (R, "exec-a", 3, "session.waiting", "Test");
      Gives
        (E, F, Args ("exec-a", "--timeout", "1m"), 0,
         Question_Of ("exec-a", "exec-a:3"), "a question that comes later");
      Assert (Summary_Reads > 3, "it looked more than once");
   end It_Waits_Until_Something_Happens;

   --  A registry whose runs go on while they are followed: Script is called
   --  with the number of each look at the recorded runs, before it.
   type Going_Registry is limited new Fake_Registry.Fake_Registry with
     null record;

   type Happening is access procedure
     (R : in out Registry_Store.Store'Class; Look : Positive);

   --  The registry that is followed, what happens in it, and how often its
   --  runs were listed. The first time is the check of the arguments.
   Followed : access Going_Registry;
   Script   : Happening;
   Listed   : Natural := 0;

   overriding
   function Ids (R : Going_Registry) return Lists.Vector;

   overriding
   function Ids (R : Going_Registry) return Lists.Vector is
   begin
      Listed := Listed + 1;
      if Listed > 1 then
         Script (Followed.all, Listed - 1);
      end if;
      return Fake_Registry.Fake_Registry (R).Ids;
   end Ids;

   --  As Gives, with the runs in R going on as Happens says.
   procedure Follow_Gives
     (F       : aliased in out Fixture;
      R       : aliased in out Going_Registry;
      Happens : not null Happening;
      Given   : Lists.Vector;
      Code    : Exit_Code;
      Said    : String;
      What    : String)
   is
      E : constant Environment :=
        (Console => F.Base.Console'Access, Vars => F.Base.Vars'Access,
         Runner  => F.Base.Runner'Access, Clock => F.Base.Clock'Access,
         Files   => F.Files'Access, Inspector => F.Inspector'Access,
         Sessions => F.Sessions'Access, Registry => R'Access,
         Terminal => F.Terminal'Access, Trees => F.Trees'Access,
         Times => F.Times'Access,
         Argv0   => <>);
   begin
      Followed := R'Unchecked_Access;
      Script := Happens;
      Listed := 0;
      Gives (E, F, Given, Code, Said, What);
   end Follow_Gives;

   procedure Set_Summary
     (R : in out Registry_Store.Store'Class; Id, Content : String) is
   begin
      Assert (R.Replace_Summary (Id, Content), "summary");
   end Set_Summary;

   --  The run exec-a asks, is answered, finishes the step, is held, goes on
   --  and completes.
   procedure A_Whole_Run
     (R : in out Registry_Store.Store'Class; Look : Positive) is
   begin
      case Look is
         when 2 =>
            Event (R, "exec-a", 4, "session.answered", "Test");
            Event
              (R, "exec-a", 5, "step.finished", "Test",
               "{'outcome':'Passed'}");
            Event (R, "exec-a", 6, "run.paused", "Ship");
            Set_Summary (R, "exec-a", Summary ("exec-a", "running", Holding));
         when 3 =>
            Event (R, "exec-a", 7, "run.resumed", "Ship");
            Event
              (R, "exec-a", 8, "step.finished", "Ship",
               "{'outcome':'Shipped'}");
            Event (R, "exec-a", 9, "run.completed", "Ship");
            Set_Summary (R, "exec-a", Summary ("exec-a", "completed", Done));
         when others =>
            null;
      end case;
   end A_Whole_Run;

   Bell : constant String := [1 => Character'Val (7)];

   --  A report of `--follow`.
   function Block (Id, Status, Step, Rest : String) return String is
     ("execution  " & Id & LF & "status     " & Status & LF
      & "step       " & Step & LF & Rest & LF);

   --  The commands that answer a question of Id.
   function Answer_With (Id : String) return String is
     ("answer with: synapse-pipeline answer " & Id & " ""<text>""" & LF
      & "or open it: synapse-pipeline attach " & Id & LF);

   procedure Follow_Shows_A_Whole_Run (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Going_Registry;
   begin
      Set_Up (F);
      F.Terminal.Output_Terminal := True;
      Add_Asking (R, "exec-a");
      Follow_Gives
        (F, R, A_Whole_Run'Access, Args ("exec-a", "--follow"), 0,
         Block
           ("exec-a", "question", "Test",
            "Which colour?" & LF & Answer_With ("exec-a")) & Bell
         & Block ("exec-a", "step finished", "Test", "outcome: Passed" & LF)
         & Block
             ("exec-a", "paused", "Ship",
              "go on with: synapse-pipeline resume exec-a" & LF) & Bell
         & Block ("exec-a", "resumed", "Ship", "")
         & Block ("exec-a", "step finished", "Ship", "outcome: Shipped" & LF)
         & Block
             ("exec-a", "completed", "Ship",
              "outcome: Passed" & LF & "summary: All is well." & LF),
         "a whole run on a terminal");
   end Follow_Shows_A_Whole_Run;

   procedure Follow_Prints_A_Line_Of_JSON_For_Each_Report
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Going_Registry;

      function Line (Kind, Step, Text, Sequence : String) return String is
        (J ("{'format':'synapse-pipeline-wait/v1','kind':'" & Kind
            & "','execution_id':'exec-a','name':null,'step':'" & Step
            & "','text':'" & Text & "','sequence':" & Sequence
            & ",'after':['exec-a:" & Sequence & "']}") & LF);
   begin
      Set_Up (F);
      Add_Asking (R, "exec-a");
      Follow_Gives
        (F, R, A_Whole_Run'Access,
         Args ("exec-a", "--follow", "--format", "json"), 0,
         Line ("question", "Test", "Which colour?", "3")
         & Line ("step_finished", "Test", "outcome: Passed", "5")
         & Line ("paused", "Ship", "", "6")
         & Line ("resumed", "Ship", "", "7")
         & Line ("step_finished", "Ship", "outcome: Shipped", "8")
         & Line
             ("completed", "Ship", "outcome: Passed\nsummary: All is well.",
              "9"),
         "a whole run as JSON");
   end Follow_Prints_A_Line_Of_JSON_For_Each_Report;

   procedure Follow_Rings_Only_On_A_Terminal (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;

      --  What is printed, with Ring where the bell would ring.
      function Said (Ring : String) return String is
        (Block
           ("exec-a", "edge", "Test",
            "Take it?" & LF & Answer_With ("exec-a")
            & "take the edge: synapse-pipeline answer exec-a --take" & LF)
         & Ring
         & Block ("exec-b", "failed", "Test", "timeout: too slow" & LF)
         & Ring
         & Block ("exec-c", "interrupted", "Test", "") & Ring
         & Timeout ("exec-a:3 exec-b:3 exec-c:2"));

      Given : constant Lists.Vector :=
        Args ("exec-a", "exec-b", "exec-c", "--follow", "--timeout", "0s");
   begin
      Set_Up (F);
      Add
        (F.Registry, "exec-a",
         Summary
           ("exec-a", "running",
            "'attention':{'state':'waiting','kind':'edge',"
            & "'reason':'Take it?'}"));
      Event (F.Registry, "exec-a", 3, "session.waiting", "Test");
      Add (F.Registry, "exec-b", Summary ("exec-b", "failed", Broken));
      Event (F.Registry, "exec-b", 3, "run.failed", "Test");
      Add
        (F.Registry, "exec-c",
         Summary ("exec-c", "running", Working, Pid => No_Process));
      Gives (Env (F), F, Given, 3, Said (""), "in a pipe");
      F.Terminal.Output_Terminal := True;
      Gives (Env (F), F, Given, 3, Said (Bell), "on a terminal");
      Gives
        (Env (F), F, Args ("exec-a"), 0,
         "execution  exec-a" & LF & "status     edge" & LF
         & "step       Test" & LF & "Take it?" & LF & "after: exec-a:3" & LF,
         "without --follow nothing rings");
   end Follow_Rings_Only_On_A_Terminal;

   procedure A_Long_Command_Ends_It (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      F.Terminal.Output_Terminal := True;
      Add
        (F.Registry, "exec-a",
         Summary
           ("exec-a", "running",
            "'attention':{'state':'waiting','kind':'command',"
            & "'reason':'Wait longer?'}"));
      Event (F.Registry, "exec-a", 3, "session.waiting", "Test");
      Gives
        (Env (F), F, Args ("exec-a"), 0,
         Block
           ("exec-a", "command", "Test", "Wait longer?" & LF
            & "after: exec-a:3"), "as text");
      Gives
        (Env (F), F, Args ("exec-a", "--format", "json"), 0,
         J ("{'format':'synapse-pipeline-wait/v1','kind':'command',"
            & "'execution_id':'exec-a','name':null,'step':'Test',"
            & "'text':'Wait longer?','sequence':3,'after':['exec-a:3']}")
         & LF, "as JSON");
      Gives
        (Env (F), F, Args ("exec-a", "--follow", "--timeout", "0s"), 3,
         Block
           ("exec-a", "command", "Test",
            "Wait longer?" & LF
            & "wait longer: synapse-pipeline answer exec-a --take" & LF
            & "or stop it: synapse-pipeline answer exec-a "
            & """<what to do instead>""" & LF)
         & Bell & Timeout ("exec-a:3"),
         "followed, with both commands and the bell");
   end A_Long_Command_Ends_It;

   procedure A_Run_That_Asks_For_Steps_Ends_It
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      F.Terminal.Output_Terminal := True;
      Add
        (F.Registry, "exec-a",
         Summary
           ("exec-a", "running",
            "'attention':{'state':'waiting','kind':'steps',"
            & "'reason':'May it take 2 more?'}"));
      Event (F.Registry, "exec-a", 3, "session.waiting", "Test");
      Gives
        (Env (F), F, Args ("exec-a"), 0,
         Block
           ("exec-a", "steps", "Test", "May it take 2 more?" & LF
            & "after: exec-a:3"), "as text");
      Gives
        (Env (F), F, Args ("exec-a", "--follow", "--timeout", "0s"), 3,
         Block
           ("exec-a", "steps", "Test",
            "May it take 2 more?" & LF
            & "allow more steps: synapse-pipeline answer exec-a --take" & LF)
         & Bell & Timeout ("exec-a:3"),
         "followed, with its one command and the bell");
   end A_Run_That_Asks_For_Steps_Ends_It;

   --  The run exec-b, which goes on, starts a child and then completes; the
   --  child finishes a step.
   procedure The_Other_Ends_Later
     (R : in out Registry_Store.Store'Class; Look : Positive) is
   begin
      case Look is
         when 2 =>
            Add_Done (R, "exec-c", Parent => "exec-b");
         when 3 =>
            Event (R, "exec-b", 3, "run.completed", "Build");
            Set_Summary (R, "exec-b", Summary ("exec-b", "completed", Done));
         when others =>
            null;
      end case;
   end The_Other_Ends_Later;

   procedure Follow_Ends_With_The_Last_Run (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Going_Registry;
   begin
      Set_Up (F);
      Add (R, "exec-a", Summary ("exec-a", "failed", Broken));
      Event (R, "exec-a", 3, "run.failed", "Test");
      Add_Working (R, "exec-b");
      Follow_Gives
        (F, R, The_Other_Ends_Later'Access,
         Args ("exec-a", "exec-b", "--follow"), 1,
         Block ("exec-a", "failed", "Test", "timeout: too slow" & LF)
         & Block ("exec-c", "step finished", "Build", "outcome: Built" & LF)
         & Block
             ("exec-b", "completed", "Build",
              "outcome: Passed" & LF & "summary: All is well." & LF),
         "two runs, the first of which failed, and a new child");
   end Follow_Ends_With_The_Last_Run;

   procedure Follow_Goes_On_After_An_Event (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Add_Asking (F.Registry, "exec-a");
      Gives
        (Env (F), F,
         Args ("exec-a", "--follow", "--after", "1", "--timeout", "0s"), 3,
         Block ("exec-a", "step finished", "Build", "outcome: Built" & LF)
         & Block
             ("exec-a", "question", "Test",
              "Which colour?" & LF & Answer_With ("exec-a"))
         & Timeout ("exec-a:3"), "a step that finished after it");
      Gives
        (Env (F), F,
         Args ("exec-a", "--follow", "--after", "3", "--timeout", "0s"), 3,
         Timeout ("exec-a:3"), "a question that was seen");
   end Follow_Goes_On_After_An_Event;

   --  A run in its own terminal waits without a 'kind' in its attention; its
   --  state says whether it asks about an edge.
   procedure Follow_Gives_No_Command_For_An_Interactive_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;

      In_Terminal : constant String := "answer it in the run's own terminal";
   begin
      Set_Up (F);
      Add
        (F.Registry, "exec-a",
         Summary
           ("exec-a", "running",
            "'interactive':true,'state':{'status':'running'},"
            & "'attention':{'state':'waiting','reason':'Which colour?'}"));
      Event (F.Registry, "exec-a", 3, "session.waiting", "Test");
      Add
        (F.Registry, "exec-b",
         Summary
           ("exec-b", "running",
            "'interactive':true,'state':{'status':'asking'},"
            & "'attention':{'state':'waiting','reason':'Take it?'}"));
      Event (F.Registry, "exec-b", 3, "edge.asked", "Test");
      Gives
        (Env (F), F,
         Args ("exec-a", "exec-b", "--follow", "--timeout", "0s"), 3,
         Block
           ("exec-a", "question", "Test",
            "Which colour?" & LF & In_Terminal & LF)
         & Block
             ("exec-b", "edge", "Test", "Take it?" & LF & In_Terminal & LF)
         & Timeout ("exec-a:3 exec-b:3"),
         "a question and an edge in the run's own terminal");
      Add
        (F.Registry, "exec-c",
         Summary ("exec-c", "running", "'interactive':false," & Asking));
      Event (F.Registry, "exec-c", 3, "session.waiting", "Test");
      Gives
        (Env (F), F, Args ("exec-c", "--follow", "--timeout", "0s"), 3,
         Block
           ("exec-c", "question", "Test",
            "Which colour?" & LF & Answer_With ("exec-c"))
         & Timeout ("exec-c:3"), "a run that is not interactive");
   end Follow_Gives_No_Command_For_An_Interactive_Run;

   procedure A_Pause_That_Is_Over_Does_Not_End_It
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Add_Working (F.Registry, "exec-a");
      Event (F.Registry, "exec-a", 3, "run.paused", "Test");
      Event (F.Registry, "exec-a", 4, "run.resumed", "Test");
      Gives
        (Env (F), F, Args ("exec-a", "--timeout", "0s"), 3,
         Timeout ("exec-a:4"), "a resumed run");
      Gives
        (Env (F), F,
         Args ("exec-a", "--steps", "--after", "2", "--timeout", "0s"), 3,
         Timeout ("exec-a:4"), "with --steps");
   end A_Pause_That_Is_Over_Does_Not_End_It;

   procedure Usage_Errors (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F        : aliased Fixture;
      Synopsis : constant String :=
        Commands.Usage.Synopsis (Commands.Usage.Wait_Help);
      Not_Time : constant String :=
        "error: --timeout must be a duration such as 90s, 30m or 2h, at "
        & "most 30 days" & LF & Synopsis;

      procedure Refused (Given : Lists.Vector; Said : String := Synopsis) is
      begin
         Gives (Env (F), F, Given, 2, Said, "refused", On_Error => True);
      end Refused;
   begin
      Set_Up (F);
      Add_Asking (F.Registry, "exec-a");
      Add_Asking (F.Registry, "exec-b");
      Refused (Args);
      Refused (Args ("--steps"));
      Refused (Args ("exec-a", "--steps", "--steps"));
      Refused (Args ("exec-a", "--follow", "--follow"));
      Refused (Args ("exec-a", "--follow", "--steps"));
      Refused (Args ("--steps", "--follow", "exec-a"));
      Refused (Args ("exec-a", "--all"));
      Refused (Args ("exec-a", "--after"));
      Refused (Args ("exec-a", "--after", "last"));
      Refused (Args ("exec-a", "--after", "-1"));
      Refused (Args ("exec-a", "--after", "9999999999"));
      Refused (Args ("exec-a", "--after", "exec-a:"));
      Refused (Args ("exec-a", "--after", ":3"));
      Refused (Args ("exec-a", "--after", "1", "--after", "2"));
      Refused (Args ("exec-a", "--after", "1", "exec-a:2"));
      Refused (Args ("exec-a", "--after", "exec-a:1", "exec-a:2"));
      Refused (Args ("exec-a", "exec-b", "--after", "3"));
      Refused (Args ("exec-a", "--format", "xml"));
      Refused (Args ("exec-a", "--format", "json", "--format", "json"));
      Refused (Args ("exec-a", "--timeout"));
      Refused (Args ("exec-a", "--timeout", "soon"), Not_Time);
      Refused (Args ("exec-a", "--timeout", "31h", "--timeout", "1s"));
   end Usage_Errors;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Commands.Wait");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Run_That_Needs_A_Person_Ends_It'Access,
         "A question and an edge end it");
      Register_Routine
        (T, A_Long_Command_Ends_It'Access,
         "A command that runs long ends it, with its own two commands");
      Register_Routine
        (T, A_Run_That_Asks_For_Steps_Ends_It'Access,
         "A run that asks for more steps ends it, with --take only");
      Register_Routine
        (T, A_Paused_Run_Ends_It'Access, "A paused run ends it");
      Register_Routine
        (T, A_Wait_For_A_Quota_Ends_Only_Steps'Access,
         "A wait for a quota ends it only with --steps");
      Register_Routine
        (T, A_Run_That_Is_Over_Ends_It'Access,
         "A completed, failed or interrupted run ends it");
      Register_Routine
        (T, An_Unknown_Run_Is_An_Error'Access,
         "A run that is not recorded is an error");
      Register_Routine
        (T, A_Record_That_Cannot_Be_Read_Is_An_Error'Access,
         "A record that cannot be read is an error");
      Register_Routine
        (T, A_Timeout_Ends_It'Access, "A timeout ends it with code 3");
      Register_Routine
        (T, After_Leaves_Out_What_Was_Seen'Access,
         "--after leaves out what was seen");
      Register_Routine
        (T, The_First_Of_Several_Runs_Ends_It'Access,
         "The first of several runs ends it");
      Register_Routine
        (T, A_Child_That_Asks_Ends_It'Access,
         "A child run that asks ends it with its own id");
      Register_Routine
        (T, A_Child_That_Is_Over_Does_Not'Access,
         "A child run that is over does not end it");
      Register_Routine
        (T, Steps_Ends_It_After_Each_Step'Access,
         "--steps ends it after a finished step");
      Register_Routine
        (T, JSON_Has_The_Same_Values'Access,
         "--format json has the same values");
      Register_Routine
        (T, It_Waits_Until_Something_Happens'Access,
         "It waits until something happens");
      Register_Routine
        (T, A_Pause_That_Is_Over_Does_Not_End_It'Access,
         "A pause that is over does not end it");
      Register_Routine
        (T, Follow_Shows_A_Whole_Run'Access,
         "--follow shows a whole run until it is over");
      Register_Routine
        (T, Follow_Prints_A_Line_Of_JSON_For_Each_Report'Access,
         "--follow prints a line of JSON for each report");
      Register_Routine
        (T, Follow_Rings_Only_On_A_Terminal'Access,
         "--follow rings the bell only on a terminal");
      Register_Routine
        (T, Follow_Ends_With_The_Last_Run'Access,
         "--follow ends when the last of its runs is over");
      Register_Routine
        (T, Follow_Goes_On_After_An_Event'Access,
         "--follow goes on after the event of --after");
      Register_Routine
        (T, Follow_Gives_No_Command_For_An_Interactive_Run'Access,
         "--follow gives no command for an interactive run");
      Register_Routine
        (T, Usage_Errors'Access, "Usage errors");
   end Register_Tests;

end Synapse.Pipeline.Commands.Wait.Tests;
