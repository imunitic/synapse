with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Core.Text_Lists;
with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Contexts;
with Synapse.Pipeline.Envelopes;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Fake_Registry;
with Synapse.Pipeline.Fake_Working_Trees;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Inspection;
with Synapse.Pipeline.Prompts;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.States;
with Synapse.Pipeline.Session_Support;
with Synapse.Pipeline.Sessions;
with Synapse.Ports.Clock;

package body Synapse.Pipeline.Recording_Runners.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Registry_Store.Create_Result;

   package JSON renames Synapse.Core.JSON;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   type Fixed_Clock is limited new Synapse.Ports.Clock.Clock with null record;

   overriding
   function Timestamp (C : Fixed_Clock) return String is
     ("2026-11-04T12:00:00+00:00");

   --  A runner that answers with the same result every time and keeps the
   --  request it was last given.
   type Stub_Runner is limited new Session_Runner.Runner with record
      Answer : Sessions.Session_Result;
      Seen   : Sessions.Session_Request;
   end record;

   overriding
   function Run_Session
     (R       : in out Stub_Runner;
      Request : Sessions.Session_Request) return Sessions.Session_Result is
   begin
      R.Seen := Request;
      return R.Answer;
   end Run_Session;

   --  A sink that keeps the warnings it is told.
   type Kept_Warnings is limited new Warning_Sink with record
      Messages : Synapse.Core.Text_Lists.Vector;
   end record;

   overriding
   procedure Warn (S : in out Kept_Warnings; Message : String);

   overriding
   procedure Warn (S : in out Kept_Warnings; Message : String) is
   begin
      S.Messages.Append (To_Unbounded_String (Message));
   end Warn;

   function Initial_State return States.State is
      Pipeline : Resolved.Pipeline;
   begin
      Pipeline.Name := To_Unbounded_String ("P");
      Pipeline.Steps.Append
        (Resolved.Step'
           (Name => To_Unbounded_String ("A"), Harness => Harnesses.Claude,
            others => <>));
      return States.Initial (Pipeline, JSON.Null_Value);
   end Initial_State;

   function Request_For_A (Attempt : Positive) return Sessions.Session_Request
   is
      Result : Sessions.Session_Request;
   begin
      Result.Step.Name := To_Unbounded_String ("A");
      Result.Attempt := Attempt;
      return Result;
   end Request_For_A;

   --  The detail of each `session.finished` event.
   function Events_Text (Context : Contexts.Execution_Context) return String is
      Text : Unbounded_String;
   begin
      for Item of Context.Current.Events loop
         if To_String (Item.Kind) = "session.finished" then
            Append (Text, JSON.To_String (Item.Detail) & "|");
         end if;
      end loop;
      return To_String (Text);
   end Events_Text;

   --  A session of the step A, the Visit'th step of the run, in /work.
   function Request_In_Work (Visit : Positive) return Sessions.Session_Request
   is
      Result : Sessions.Session_Request := Request_For_A (1);
   begin
      Result.Visit := Visit;
      Result.Settings.Working_Directory := To_Unbounded_String ("/work");
      return Result;
   end Request_In_Work;

   function Joined (Items : Synapse.Core.Text_Lists.Vector) return String is
      Text : Unbounded_String;
   begin
      for Item of Items loop
         Append (Text, To_String (Item) & "|");
      end loop;
      return To_String (Text);
   end Joined;

   procedure A_Session_That_Changed_Files_Leaves_A_Patch
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      Trees    : aliased Fake_Working_Trees.Fake_Working_Trees;
      R        : Recording_Runner
        (Inner'Access, Recorder'Access, Trees'Access);
      Diff     : constant String := "diff --git a/x b/x" & ASCII.LF;
   begin
      Inner.Answer := Sessions.Success (Envelopes.Envelope'(others => <>));
      Trees.Snapshots.Append (To_Unbounded_String ("tree1"));
      Trees.Snapshots.Append (To_Unbounded_String ("tree2"));
      Trees.Patch := To_Unbounded_String (Diff);
      Trees.Patch_Known := True;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Id := To_Unbounded_String ("exec-1");
      Recorder.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      Assert
        (R.Run_Session (Request_In_Work (2)).Succeeded,
         "the inner runner's answer comes back");
      Assert
        (Joined (Trees.Directories) = "/work|/work|",
         "the folder the session works in is looked at before and after: "
         & Joined (Trees.Directories));
      Assert
        (Joined (Trees.Names) = "exec-1-2-1-before|exec-1-2-1-after|",
         "by snapshots named for the run, the visit and the attempt: "
         & Joined (Trees.Names));
      Assert
        (Joined (Trees.Compared) = "tree1..tree2|",
         "and the two are compared");
      Assert
        (Store.Read_Patch ("exec-1", "2-A-1.patch").Found
         and then To_String (Store.Read_Patch ("exec-1", "2-A-1.patch").Value)
                  = Diff,
         "what changed is the patch of the visit, the step and the attempt");
   end A_Session_That_Changed_Files_Leaves_A_Patch;

   procedure A_Session_That_Changed_Nothing_Leaves_No_Patch
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      Trees    : aliased Fake_Working_Trees.Fake_Working_Trees;
      R        : Recording_Runner
        (Inner'Access, Recorder'Access, Trees'Access);
   begin
      Inner.Answer := Sessions.Success (Envelopes.Envelope'(others => <>));
      Trees.Snapshots.Append (To_Unbounded_String ("same"));
      Trees.Snapshots.Append (To_Unbounded_String ("same"));
      Trees.Patch_Known := True;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Id := To_Unbounded_String ("exec-1");
      Recorder.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      Assert (R.Run_Session (Request_In_Work (1)).Succeeded, "it ran");
      Assert
        (Trees.Compared.Is_Empty
         and then Store.Patch_Names ("exec-1").Is_Empty,
         "two snapshots that are the same are not compared, and leave none");
   end A_Session_That_Changed_Nothing_Leaves_No_Patch;

   procedure A_Folder_That_Is_Not_In_A_Repository_Leaves_No_Patch
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      Trees    : aliased Fake_Working_Trees.Fake_Working_Trees;
      R        : Recording_Runner
        (Inner'Access, Recorder'Access, Trees'Access);
   begin
      Inner.Answer := Sessions.Success (Envelopes.Envelope'(others => <>));
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Id := To_Unbounded_String ("exec-1");
      Recorder.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      Assert (R.Run_Session (Request_In_Work (1)).Succeeded, "it ran");
      Assert
        (Natural (Trees.Directories.Length) = 1
         and then Trees.Compared.Is_Empty
         and then Store.Patch_Names ("exec-1").Is_Empty,
         "a folder with no snapshot is not looked at again, and leaves none");
   end A_Folder_That_Is_Not_In_A_Repository_Leaves_No_Patch;

   procedure A_Run_That_Is_Not_Recorded_Keeps_No_Patch
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      Trees    : aliased Fake_Working_Trees.Fake_Working_Trees;
      R        : Recording_Runner
        (Inner'Access, Recorder'Access, Trees'Access);
   begin
      Inner.Answer := Sessions.Success (Envelopes.Envelope'(others => <>));
      Trees.Snapshots.Append (To_Unbounded_String ("a"));
      Trees.Snapshots.Append (To_Unbounded_String ("b"));
      Trees.Patch := To_Unbounded_String ("diff --git a/x b/x" & ASCII.LF);
      Trees.Patch_Known := True;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Id := To_Unbounded_String ("exec-1");
      Recorder.Start ("exec-1", False, JSON.Null_Value, Initial_State);
      Assert (R.Run_Session (Request_In_Work (1)).Succeeded, "it ran");
      Assert
        (Store.Patch_Names ("exec-1").Is_Empty,
         "a run that is not recorded keeps no patch");
   end A_Run_That_Is_Not_Recorded_Keeps_No_Patch;

   procedure A_Large_New_File_Is_Kept_As_Its_Path_And_Lines
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      Trees    : aliased Fake_Working_Trees.Fake_Working_Trees;
      R        : Recording_Runner
        (Inner'Access, Recorder'Access, Trees'Access);
      Big      : constant String :=
        "diff --git a/big.dat b/big.dat" & ASCII.LF
        & "new file mode 100644" & ASCII.LF
        & "--- /dev/null" & ASCII.LF
        & "+++ b/big.dat" & ASCII.LF
        & "@@ -0,0 +1,2 @@" & ASCII.LF
        & "+" & String'(1 .. 200 => 'x') & ASCII.LF
        & "+" & String'(1 .. 200 => 'y') & ASCII.LF;
   begin
      Inner.Answer := Sessions.Success (Envelopes.Envelope'(others => <>));
      Trees.Snapshots.Append (To_Unbounded_String ("a"));
      Trees.Snapshots.Append (To_Unbounded_String ("b"));
      Trees.Patch := To_Unbounded_String (Big);
      Trees.Patch_Known := True;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Id := To_Unbounded_String ("exec-1");
      R.Largest := 100;
      Recorder.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      Assert (R.Run_Session (Request_In_Work (1)).Succeeded, "it ran");
      declare
         Kept : constant Registry_Store.Maybe_Content :=
           Store.Read_Patch ("exec-1", "1-A-1.patch");
      begin
         Assert (Kept.Found, "there is a patch");
         Assert
           (Ada.Strings.Unbounded.Index (Kept.Value, "yyyy") = 0
            and then Ada.Strings.Unbounded.Index
                       (Kept.Value, "@@ -0,0 +1,2 @@") > 0
            and then Ada.Strings.Unbounded.Index
                       (Kept.Value, "Content not kept") > 0,
            "the lines of a file past the limit are left out, and it says so");
      end;
   end A_Large_New_File_Is_Kept_As_Its_Path_And_Lines;

   procedure A_Session_Is_Stamped_And_Recorded (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      R        : Recording_Runner (Inner'Access, Recorder'Access, null);
   begin
      Inner.Answer :=
        Sessions.Success
          (Envelopes.Envelope'(others => <>),
           Transcript =>
             Synapse.Core.Optional_Text.Of_Value
               (To_Unbounded_String ("/w/exec-1/transcripts/1-A-2.jsonl")));
      R.Id := To_Unbounded_String ("exec-1");
      Recorder.Start ("exec-1", False, JSON.Null_Value, Initial_State);
      declare
         Got : constant Sessions.Session_Result :=
           R.Run_Session (Request_For_A (2));
      begin
         Assert (Got.Succeeded, "the inner runner's answer comes back");
      end;
      Assert
        (To_String (Inner.Seen.Execution_Id) = "exec-1",
         "the request it was given names the execution");
      Assert
        (Events_Text (Context) =
         "{""attempt"":2,""succeeded"":true,"
         & """transcript"":""/w/exec-1/transcripts/1-A-2.jsonl""}|",
         "and the session is an event: " & Events_Text (Context));
      Assert
        (To_String (Context.Current.Events.Last_Element.Step) = "A"
         and then To_String (Context.Current.Events.Last_Element.Kind) =
                  "session.finished",
         "of the kind and for the step");
   end A_Session_Is_Stamped_And_Recorded;

   --  The kinds of the events, in order, each with its detail.
   function Kinds_And_Details
     (Context : Contexts.Execution_Context) return String
   is
      Text : Unbounded_String;
   begin
      for Item of Context.Current.Events loop
         Append
           (Text,
            To_String (Item.Kind) & " " & JSON.To_String (Item.Detail) & "|");
      end loop;
      return To_String (Text);
   end Kinds_And_Details;

   procedure A_Session_Starts_With_An_Event_Before_It_Finishes
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      Trees    : aliased Fake_Working_Trees.Fake_Working_Trees;
      R        : Recording_Runner
        (Inner'Access, Recorder'Access, Trees'Access);
   begin
      Inner.Answer := Sessions.Success (Envelopes.Envelope'(others => <>));
      Trees.Snapshots.Append (To_Unbounded_String ("tree1"));
      Trees.Snapshots.Append (To_Unbounded_String ("tree1"));
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Id := To_Unbounded_String ("exec-1");
      Recorder.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      Assert (R.Run_Session (Request_In_Work (2)).Succeeded, "it ran");
      Assert
        (Kinds_And_Details (Context) =
         "session.started {""attempt"":1,""visit"":2,"
         & """transcript"":""memory:exec-1/transcripts/2-A-1.jsonl"","
         & """before"":""tree1""}|"
         & "session.finished {""attempt"":1,""succeeded"":true,"
         & """transcript"":null}|",
         "the start comes first, with the attempt, the visit, the transcript "
         & "path and the before tree: " & Kinds_And_Details (Context));
   end A_Session_Starts_With_An_Event_Before_It_Finishes;

   procedure A_Session_With_No_Working_Trees_Starts_With_No_Before
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      R        : Recording_Runner (Inner'Access, Recorder'Access, null);
   begin
      Inner.Answer := Sessions.Success (Envelopes.Envelope'(others => <>));
      R.Id := To_Unbounded_String ("exec-1");
      Recorder.Start ("exec-1", False, JSON.Null_Value, Initial_State);
      Assert (R.Run_Session (Request_For_A (1)).Succeeded, "it ran");
      Assert
        (Ada.Strings.Unbounded.Index
           (To_Unbounded_String (Kinds_And_Details (Context)),
            """before"":null}|") > 0,
         "before is null: " & Kinds_And_Details (Context));
   end A_Session_With_No_Working_Trees_Starts_With_No_Before;

   procedure A_Session_That_Fails_Is_Recorded_Too
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      R        : Recording_Runner (Inner'Access, Recorder'Access, null);
   begin
      Inner.Answer :=
        Sessions.Failed (Failures.Failure'(others => <>));
      Recorder.Start ("exec-1", False, JSON.Null_Value, Initial_State);
      declare
         Got : constant Sessions.Session_Result :=
           R.Run_Session (Request_For_A (1));
      begin
         Assert (not Got.Succeeded, "it failed");
      end;
      Assert
        (Events_Text (Context) =
         "{""attempt"":1,""succeeded"":false,""transcript"":null}|",
         "and the event says so: " & Events_Text (Context));
   end A_Session_That_Fails_Is_Recorded_Too;

   procedure The_Last_Attempt_Is_Remembered (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      R        : Recording_Runner (Inner'Access, Recorder'Access, null);
   begin
      Inner.Answer := Sessions.Success (Envelopes.Envelope'(others => <>));
      R.Id := To_Unbounded_String ("exec-1");
      Recorder.Start ("exec-1", False, JSON.Null_Value, Initial_State);
      Assert (R.Last_Attempt = 0, "no attempt before the first session");
      Assert (R.Run_Session (Request_For_A (1)).Succeeded, "the first ran");
      Assert (R.Run_Session (Request_For_A (2)).Succeeded, "the retry ran");
      Assert
        (R.Last_Attempt = 2,
         "the attempt of the last session is kept:"
         & Natural'Image (R.Last_Attempt));
   end The_Last_Attempt_Is_Remembered;

   --  A session of a step at the level Level, in /work, that answers Answer
   --  while the trees give the two snapshots and the two HEADs. An empty one
   --  of a pair is not to be had, and then neither is what follows it. Sink is
   --  told the warnings.
   procedure Run_At
     (Level                   : String;
      Answer                  : Sessions.Session_Result;
      Before, After           : String;
      Head_Before, Head_After : String;
      Record_It               : Boolean;
      Got                     : out Sessions.Session_Result;
      Context                 : aliased in out Contexts.Execution_Context;
      Store                   : aliased in out Fake_Registry.Fake_Registry;
      Trees                   :
        aliased in out Fake_Working_Trees.Fake_Working_Trees;
      Sink                    : access Kept_Warnings := null;
      Files                   : String := "src/x" & ASCII.LF & "src/new y";
      Files_Listed            : Boolean := True)
   is
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      R        : Recording_Runner
        (Inner'Access, Recorder'Access, Trees'Access);
      Request  : Sessions.Session_Request := Request_In_Work (1);
   begin
      if Level /= "" then
         Request.Step.Permissions :=
           Synapse.Core.Optional_Text.Of_Value (To_Unbounded_String (Level));
      end if;
      Inner.Answer := Answer;
      if Before /= "" then
         Trees.Snapshots.Append (To_Unbounded_String (Before));
         if After /= "" then
            Trees.Snapshots.Append (To_Unbounded_String (After));
         end if;
      end if;
      if Head_Before /= "" then
         Trees.Heads.Append (To_Unbounded_String (Head_Before));
         if Head_After /= "" then
            Trees.Heads.Append (To_Unbounded_String (Head_After));
         end if;
      end if;
      if Sink /= null then
         R.Warnings := Sink.all'Unchecked_Access;
      end if;
      Trees.Patch := To_Unbounded_String ("diff --git a/x b/x" & ASCII.LF);
      Trees.Patch_Known := True;
      Trees.Files := To_Unbounded_String (Files);
      Trees.Files_Known := Files_Listed;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Id := To_Unbounded_String ("exec-1");
      Recorder.Start ("exec-1", Record_It, JSON.Null_Value, Initial_State);
      Got := R.Run_Session (Request);
   end Run_At;

   Succeeds : constant Sessions.Session_Result :=
     Sessions.Success
       (Envelopes.Envelope'(others => <>),
        Used       =>
          (Reported => True, Input_Tokens => 7, Output_Tokens => 3,
           Elapsed_Seconds => 2),
        Transcript =>
          Synapse.Core.Optional_Text.Of_Value
            (To_Unbounded_String ("/t.jsonl")));

   Main_At_One : constant String := "branch main at commit one";
   Main_At_Two : constant String := "branch main at commit two";

   function Has (Text : Unbounded_String; Part : String) return Boolean is
     (Index (Text, Part) > 0);

   procedure A_Read_Only_Session_That_Changed_Files_Fails
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use type Failures.Failure_Kind;
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Trees   : aliased Fake_Working_Trees.Fake_Working_Trees;
      Got     : Sessions.Session_Result;
   begin
      Run_At
        ("Read_Only", Succeeds, "t1", "t2", Main_At_One, Main_At_One, True,
         Got, Context, Store, Trees);
      Assert (not Got.Succeeded, "a session that changed the tree fails");
      Assert
        (Got.Failure.Kind = Failures.Repository_Changed
         and then To_String (Got.Failure.Step) = "A",
         "with the kind for it, in its step");
      Assert
        (Has (Got.Failure.Message, "src/x" & ASCII.LF & "src/new y")
         and then not Has (Got.Failure.Message, "HEAD"),
         "naming the files, and nothing of an unchanged HEAD: "
         & To_String (Got.Failure.Message));
      Assert
        (Got.Usage.Input_Tokens = 7 and then Got.Transcript.Found
         and then To_String (Got.Transcript.Value) = "/t.jsonl",
         "keeping the answer's usage and transcript");
      Assert
        (Joined (Trees.Listed) = "t1..t2|"
         and then Joined (Trees.Head_Directories) = "/work|/work|",
         "the files are those between the session's snapshots");
      Assert
        (Store.Read_Patch ("exec-1", "1-A-1.patch").Found,
         "the session's patch is kept");
      Assert
        (Events_Text (Context) =
         "{""attempt"":1,""succeeded"":false,""transcript"":""/t.jsonl""}|",
         "and the event says it did not succeed: " & Events_Text (Context));
   end A_Read_Only_Session_That_Changed_Files_Fails;

   procedure A_Changed_Tree_With_No_List_Of_Files_Still_Fails
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      --  A list that cannot be had, or one that names no file.
      procedure Check (Files_Listed : Boolean; Which : String) is
         Context : aliased Contexts.Execution_Context;
         Store   : aliased Fake_Registry.Fake_Registry;
         Trees   : aliased Fake_Working_Trees.Fake_Working_Trees;
         Got     : Sessions.Session_Result;
      begin
         Run_At
           ("Read_Only", Succeeds, "t1", "t2", Main_At_One, Main_At_One, True,
            Got, Context, Store, Trees, Files => "",
            Files_Listed => Files_Listed);
         Assert (not Got.Succeeded, Which & ": the session fails");
         Assert
           (Has
              (Got.Failure.Message,
               "the working tree differs; its changed files could not be "
               & "listed")
            and then not Has (Got.Failure.Message, "changed files:"),
            Which & ": saying the files could not be listed: "
            & To_String (Got.Failure.Message));
      end Check;
   begin
      Check (False, "no list");
      Check (True, "an empty list");
   end A_Changed_Tree_With_No_List_Of_Files_Still_Fails;

   procedure A_Read_Only_Session_That_Moved_Head_Fails
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use type Failures.Failure_Kind;
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Trees   : aliased Fake_Working_Trees.Fake_Working_Trees;
      Got     : Sessions.Session_Result;
   begin
      Run_At
        ("Read_Only", Succeeds, "same", "same", Main_At_One, Main_At_Two,
         True, Got, Context, Store, Trees);
      Assert
        (not Got.Succeeded
         and then Got.Failure.Kind = Failures.Repository_Changed,
         "a changed HEAD fails a session whose tree is unchanged");
      Assert
        (Has
           (Got.Failure.Message,
            "HEAD was " & Main_At_One & " and is now " & Main_At_Two)
         and then Trees.Listed.Is_Empty,
         "saying what it was and what it is: "
         & To_String (Got.Failure.Message));
   end A_Read_Only_Session_That_Moved_Head_Fails;

   procedure A_Failed_Read_Only_Session_That_Changed_Files_Says_So
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use type Failures.Failure_Kind;
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Trees   : aliased Fake_Working_Trees.Fake_Working_Trees;
      Got     : Sessions.Session_Result;
   begin
      Run_At
        ("Read_Only",
         Sessions.Failed
           (Failures.Failure'(Kind => Failures.Quota_Exhausted, others => <>)),
         "t1", "t2", Main_At_One, Main_At_Two, True, Got, Context, Store,
         Trees);
      Assert
        (not Got.Succeeded
         and then Got.Failure.Kind = Failures.Repository_Changed
         and then Has (Got.Failure.Message, "src/x")
         and then Has (Got.Failure.Message, Main_At_Two),
         "the change replaces the failure the session had");
   end A_Failed_Read_Only_Session_That_Changed_Files_Says_So;

   procedure A_Change_Fails_A_Read_Only_Session_Of_A_Run_Not_Recorded
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Trees   : aliased Fake_Working_Trees.Fake_Working_Trees;
      Got     : Sessions.Session_Result;
   begin
      Run_At
        ("Read_Only", Succeeds, "t1", "t2", Main_At_One, Main_At_One, False,
         Got, Context, Store, Trees);
      Assert (not Got.Succeeded, "with no record it fails the same");
   end A_Change_Fails_A_Read_Only_Session_Of_A_Run_Not_Recorded;

   procedure A_Read_Only_Session_That_Changed_Nothing_Keeps_Its_Answer
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use type Failures.Failure_Kind;
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Trees   : aliased Fake_Working_Trees.Fake_Working_Trees;
      Got     : Sessions.Session_Result;
   begin
      Run_At
        ("Read_Only",
         Sessions.Failed
           (Failures.Failure'(Kind => Failures.Quota_Exhausted, others => <>)),
         "same", "same", Main_At_One, Main_At_One, True, Got, Context, Store,
         Trees);
      Assert
        (not Got.Succeeded
         and then Got.Failure.Kind = Failures.Quota_Exhausted,
         "the inner runner's answer comes back");
   end A_Read_Only_Session_That_Changed_Nothing_Keeps_Its_Answer;

   procedure Other_Levels_May_Change_The_Repository
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      for Level of Synapse.Core.Text_Lists.Vector'
        ([To_Unbounded_String ("Workspace_Write"),
          To_Unbounded_String ("Full_Access"),
          Null_Unbounded_String])
      loop
         declare
            Context : aliased Contexts.Execution_Context;
            Store   : aliased Fake_Registry.Fake_Registry;
            Trees   : aliased Fake_Working_Trees.Fake_Working_Trees;
            Got     : Sessions.Session_Result;
         begin
            Run_At
              (To_String (Level), Succeeds, "t1", "t2", Main_At_One,
               Main_At_Two, True, Got, Context, Store, Trees);
            Assert
              (Got.Succeeded and then Trees.Heads_Taken = 0,
               "a step at '" & To_String (Level) & "' may change it");
         end;
      end loop;
   end Other_Levels_May_Change_The_Repository;

   --  A Read_Only session with these snapshots and HEADs keeps its answer and
   --  is warned about once, by the step's name.
   procedure Check_Warned
     (Before, After, Head_Before, Head_After, Missing : String)
   is
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Trees   : aliased Fake_Working_Trees.Fake_Working_Trees;
      Sink    : aliased Kept_Warnings;
      Got     : Sessions.Session_Result;
   begin
      Run_At
        ("Read_Only", Succeeds, Before, After, Head_Before, Head_After, True,
         Got, Context, Store, Trees, Sink'Access);
      Assert (Got.Succeeded, "with no " & Missing & " the answer stands");
      Assert
        (Natural (Sink.Messages.Length) = 1
         and then Has (Sink.Messages.First_Element, "step A is Read_Only")
         and then Has (Sink.Messages.First_Element, "nothing checks"),
         "with no " & Missing & " one warning names the step: "
         & Joined (Sink.Messages));
   end Check_Warned;

   procedure A_Read_Only_Session_With_Nothing_Before_It_Is_Warned_About
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Check_Warned ("", "", Main_At_One, Main_At_One, "snapshot before");
      Check_Warned ("t1", "t1", "", "", "HEAD before");
   end A_Read_Only_Session_With_Nothing_Before_It_Is_Warned_About;

   procedure A_Read_Only_Session_With_Nothing_After_It_Is_Warned_About
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Check_Warned ("t1", "", Main_At_One, Main_At_One, "snapshot after");
      Check_Warned ("t1", "t1", Main_At_One, "", "HEAD after");
   end A_Read_Only_Session_With_Nothing_After_It_Is_Warned_About;

   procedure A_Change_That_Is_Seen_Is_A_Failure_And_Not_A_Warning
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Trees   : aliased Fake_Working_Trees.Fake_Working_Trees;
      Sink    : aliased Kept_Warnings;
      Got     : Sessions.Session_Result;
   begin
      Run_At
        ("Read_Only", Succeeds, "t1", "t2", "", "", True, Got, Context, Store,
         Trees, Sink'Access);
      Assert
        (not Got.Succeeded and then Sink.Messages.Is_Empty,
         "a changed tree with no HEAD fails and is not called unchecked: "
         & Joined (Sink.Messages));
   end A_Change_That_Is_Seen_Is_A_Failure_And_Not_A_Warning;

   procedure Nothing_Is_Warned_About_Checked_Or_Other_Level_Sessions
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Trees   : aliased Fake_Working_Trees.Fake_Working_Trees;
      Sink    : aliased Kept_Warnings;
      Got     : Sessions.Session_Result;
   begin
      Run_At
        ("Read_Only", Succeeds, "same", "same", Main_At_One, Main_At_One,
         True, Got, Context, Store, Trees, Sink'Access);
      Assert
        (Sink.Messages.Is_Empty,
         "a checked session: " & Joined (Sink.Messages));
      declare
         Other_Context : aliased Contexts.Execution_Context;
         Other_Store   : aliased Fake_Registry.Fake_Registry;
         Other_Trees   : aliased Fake_Working_Trees.Fake_Working_Trees;
      begin
         Run_At
           ("Workspace_Write", Succeeds, "", "", "", "", True, Got,
            Other_Context, Other_Store, Other_Trees, Sink'Access);
         Assert
           (Sink.Messages.Is_Empty,
            "a session of another level: " & Joined (Sink.Messages));
      end;
   end Nothing_Is_Warned_About_Checked_Or_Other_Level_Sessions;

   procedure A_Continued_Run_Goes_On_With_The_Patch_Of_Its_Visit
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      Trees    : aliased Fake_Working_Trees.Fake_Working_Trees;
      R        : Recording_Runner
        (Inner'Access, Recorder'Access, Trees'Access);
   begin
      Inner.Answer := Sessions.Success (Envelopes.Envelope'(others => <>));
      Trees.Snapshots.Append (To_Unbounded_String ("t5"));
      Trees.Patch_Known := True;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Id := To_Unbounded_String ("exec-1");
      Recorder.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      R.Go_On
        (Visit     => 2,
         Attempt   => 1,
         Before    =>
           Synapse.Core.Optional_Text.Of_Value (To_Unbounded_String ("t3")),
         Directory => "/work");
      Assert (R.Last_Attempt = 1, "the attempt is the last one");
      Assert (R.Run_Session (Request_In_Work (2)).Succeeded, "it goes on");
      Assert
        (Joined (Trees.Compared) = "t3..t5|",
         "it is compared with the recorded snapshot: "
         & Joined (Trees.Compared));
      Assert
        (Ada.Strings.Fixed.Index
           (Kinds_And_Details (Context),
            """before"":""t3"",""continued"":true}") > 0,
         "and its start says that it continues: "
         & Kinds_And_Details (Context));
   end A_Continued_Run_Goes_On_With_The_Patch_Of_Its_Visit;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Recording_Runners");
   end Name;

   procedure The_Run_Patch_Is_From_The_First_Before_To_The_End
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      Trees    : aliased Fake_Working_Trees.Fake_Working_Trees;
      R        : Recording_Runner
        (Inner'Access, Recorder'Access, Trees'Access);
      Diff     : constant String := "diff --git a/x b/x" & ASCII.LF;
   begin
      Inner.Answer := Sessions.Success (Envelopes.Envelope'(others => <>));
      for Tree of Synapse.Core.Text_Lists.Vector'
        ([To_Unbounded_String ("t1"), To_Unbounded_String ("t2"),
          To_Unbounded_String ("t3"), To_Unbounded_String ("t4"),
          To_Unbounded_String ("t5")])
      loop
         Trees.Snapshots.Append (Tree);
      end loop;
      Trees.Patch := To_Unbounded_String (Diff);
      Trees.Patch_Known := True;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Id := To_Unbounded_String ("exec-1");
      Recorder.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      Assert (R.Run_Session (Request_In_Work (1)).Succeeded, "one session");
      Assert (R.Run_Session (Request_In_Work (2)).Succeeded, "and another");
      R.Finish ("/work");
      Assert
        (Joined (Trees.Compared) = "t1..t2|t3..t4|t1..t5|",
         "the run is compared from before its first session to its end: "
         & Joined (Trees.Compared));
      Assert
        (Store.Read_Patch ("exec-1", Run_Patch).Found
         and then To_String (Store.Read_Patch ("exec-1", Run_Patch).Value)
                  = Diff,
         "and the difference is the run's patch");
   end The_Run_Patch_Is_From_The_First_Before_To_The_End;

   procedure The_Run_Patch_Of_A_Continued_Run_Covers_All_Of_It
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      Trees    : aliased Fake_Working_Trees.Fake_Working_Trees;
      R        : Recording_Runner
        (Inner'Access, Recorder'Access, Trees'Access);
   begin
      Inner.Answer := Sessions.Success (Envelopes.Envelope'(others => <>));
      Trees.Snapshots.Append (To_Unbounded_String ("t3"));
      Trees.Snapshots.Append (To_Unbounded_String ("t4"));
      Trees.Snapshots.Append (To_Unbounded_String ("t5"));
      Trees.Patch := To_Unbounded_String ("diff --git a/x b/x" & ASCII.LF);
      Trees.Patch_Known := True;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Id := To_Unbounded_String ("exec-1");
      R.Start := To_Unbounded_String ("t1");
      Recorder.Continue
        ("exec-1", JSON.Null_Value, Initial_State,
         Started    => "2026-11-04T11:00:00+00:00",
         Last_Event => 4,
         Failure    => Synapse.Core.Optional_Text.None);
      Assert (R.Run_Session (Request_In_Work (2)).Succeeded, "one session");
      R.Finish ("/work");
      Assert
        (Joined (Trees.Compared) = "t3..t4|t1..t5|",
         "the session has its own snapshots, and the run is compared from "
         & "the first one of its record: " & Joined (Trees.Compared));
   end The_Run_Patch_Of_A_Continued_Run_Covers_All_Of_It;

   procedure A_Run_With_No_Snapshot_Keeps_No_Run_Patch
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      Trees    : aliased Fake_Working_Trees.Fake_Working_Trees;
      R        : Recording_Runner
        (Inner'Access, Recorder'Access, Trees'Access);
   begin
      Inner.Answer := Sessions.Success (Envelopes.Envelope'(others => <>));
      Trees.Patch_Known := True;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Id := To_Unbounded_String ("exec-1");
      Recorder.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      Assert (R.Run_Session (Request_In_Work (1)).Succeeded, "one session");
      R.Finish ("/work");
      Assert
        (not Store.Read_Patch ("exec-1", Run_Patch).Found,
         "a folder that is not in a repository has no run patch");
   end A_Run_With_No_Snapshot_Keeps_No_Run_Patch;

   --  Request_In_Work (Visit) with instructions from a person.
   function Instructed_In_Work (Visit : Positive)
      return Sessions.Session_Request
   is
      Result : Sessions.Session_Request := Request_In_Work (Visit);
   begin
      Result.Instructions :=
        Synapse.Core.Optional_Text.Of_Value
          (To_Unbounded_String ("use the branch"));
      return Result;
   end Instructed_In_Work;

   procedure A_Continued_Session_Keeps_One_Patch_For_The_Visit
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      Trees    : aliased Fake_Working_Trees.Fake_Working_Trees;
      R        : Recording_Runner
        (Inner'Access, Recorder'Access, Trees'Access);
      Both     : constant String :=
        "diff --git a/x b/x" & ASCII.LF & "diff --git a/y b/y" & ASCII.LF;
   begin
      Inner.Answer := Sessions.Success (Envelopes.Envelope'(others => <>));
      Trees.Snapshots.Append (To_Unbounded_String ("t0"));
      Trees.Snapshots.Append (To_Unbounded_String ("t1"));
      Trees.Snapshots.Append (To_Unbounded_String ("t2"));
      Trees.Patch := To_Unbounded_String ("diff --git a/x b/x" & ASCII.LF);
      Trees.Patch_Known := True;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Id := To_Unbounded_String ("exec-1");
      Recorder.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      Assert (R.Run_Session (Request_In_Work (2)).Succeeded, "the first ran");
      Trees.Patch := To_Unbounded_String (Both);
      Assert
        (R.Run_Session (Instructed_In_Work (2)).Succeeded,
         "the continued session ran");
      Assert
        (Joined (Trees.Names) =
         "exec-1-2-1-before|exec-1-2-1-after|exec-1-2-1-after|",
         "no new snapshot is taken before the continued session: "
         & Joined (Trees.Names));
      Assert
        (Joined (Trees.Compared) = "t0..t1|t0..t2|",
         "it is compared with the snapshot before the visit's first session: "
         & Joined (Trees.Compared));
      Assert
        (Store.Read_Patch ("exec-1", "2-A-1.patch").Found
         and then To_String (Store.Read_Patch ("exec-1", "2-A-1.patch").Value)
                  = Both,
         "the visit's one patch holds what both sessions changed");
   end A_Continued_Session_Keeps_One_Patch_For_The_Visit;

   procedure A_Continued_Session_Starts_With_Continued
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      Trees    : aliased Fake_Working_Trees.Fake_Working_Trees;
      R        : Recording_Runner
        (Inner'Access, Recorder'Access, Trees'Access);
   begin
      Inner.Answer := Sessions.Success (Envelopes.Envelope'(others => <>));
      Trees.Snapshots.Append (To_Unbounded_String ("t0"));
      Trees.Snapshots.Append (To_Unbounded_String ("t0"));
      Trees.Snapshots.Append (To_Unbounded_String ("t0"));
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Id := To_Unbounded_String ("exec-1");
      Recorder.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      Assert (R.Run_Session (Request_In_Work (2)).Succeeded, "the first ran");
      Assert
        (R.Run_Session (Instructed_In_Work (2)).Succeeded,
         "the continued session ran");
      Assert
        (Kinds_And_Details (Context) =
         "session.started {""attempt"":1,""visit"":2,"
         & """transcript"":""memory:exec-1/transcripts/2-A-1.jsonl"","
         & """before"":""t0""}|"
         & "session.finished {""attempt"":1,""succeeded"":true,"
         & """transcript"":null}|"
         & "session.started {""attempt"":1,""visit"":2,"
         & """transcript"":""memory:exec-1/transcripts/2-A-1.jsonl"","
         & """before"":""t0"",""continued"":true}|"
         & "session.finished {""attempt"":1,""succeeded"":true,"
         & """transcript"":null}|",
         "only the continued session's start says it continues: "
         & Kinds_And_Details (Context));
   end A_Continued_Session_Starts_With_Continued;

   procedure A_Read_Only_Change_Of_An_Earlier_Session_Still_Fails
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use type Failures.Failure_Kind;
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      Trees    : aliased Fake_Working_Trees.Fake_Working_Trees;
      R        : Recording_Runner
        (Inner'Access, Recorder'Access, Trees'Access);
      First    : Sessions.Session_Request := Request_In_Work (1);
      Second   : Sessions.Session_Request := Instructed_In_Work (1);
   begin
      First.Step.Permissions :=
        Synapse.Core.Optional_Text.Of_Value
          (To_Unbounded_String ("Read_Only"));
      Second.Step.Permissions := First.Step.Permissions;
      Inner.Answer := Succeeds;
      Trees.Snapshots.Append (To_Unbounded_String ("t0"));
      Trees.Snapshots.Append (To_Unbounded_String ("t1"));
      Trees.Snapshots.Append (To_Unbounded_String ("t1"));
      Trees.Heads.Append (To_Unbounded_String (Main_At_One));
      Trees.Heads.Append (To_Unbounded_String (Main_At_One));
      Trees.Heads.Append (To_Unbounded_String (Main_At_One));
      Trees.Patch := To_Unbounded_String ("diff --git a/x b/x" & ASCII.LF);
      Trees.Patch_Known := True;
      Trees.Files := To_Unbounded_String ("src/x");
      Trees.Files_Known := True;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Id := To_Unbounded_String ("exec-1");
      Recorder.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      Assert
        (not R.Run_Session (First).Succeeded,
         "the first session changed a file");
      declare
         Got : constant Sessions.Session_Result := R.Run_Session (Second);
      begin
         Assert
           (not Got.Succeeded
            and then Got.Failure.Kind = Failures.Repository_Changed,
            "the continued session that changed nothing itself still fails");
      end;
      Assert
        (Joined (Trees.Listed) = "t0..t1|t0..t1|"
         and then Natural (Trees.Head_Directories.Length) = 3,
         "both are compared with what was there before the first: "
         & Joined (Trees.Listed));
   end A_Read_Only_Change_Of_An_Earlier_Session_Still_Fails;

   procedure A_Retry_Gets_The_Answer_Of_The_Try_Before
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Fake_Registry.Fake_Registry;
      Clock    : aliased Fixed_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      Inner    : aliased Stub_Runner;
      R        : Recording_Runner (Inner'Access, Recorder'Access, null);

      --  The prompt of the session the inner runner was given last.
      function Prompt return String is
        (Session_Support.Prompt_Of (Inner.Seen, Prompts.Nobody));

      function Tells (Text : String) return Boolean is
        (Ada.Strings.Fixed.Index (Prompt, Text) > 0);
   begin
      Inner.Answer := Succeeds;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Id := To_Unbounded_String ("exec-1");
      Recorder.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      Assert (R.Run_Session (Request_For_A (1)).Succeeded, "the first ran");
      Assert
        (Inner.Seen.Earlier.Questions.Is_Empty
         and then not Inner.Seen.Earlier.Interrupted
         and then not Tells ("arlier tr"),
         "a visit's first session is told of no earlier one");
      Recorder.Attend
        ("A", Inspection.Waiting, "Which branch?",
         Kind => Inspection.Question);
      Recorder.Record_Event
        ("session.answered", "A",
         JSON.Parse ("{""answer"":""main""}").Item);

      Assert (R.Run_Session (Request_For_A (2)).Succeeded, "the retry ran");
      Assert
        (Tells ("Question: Which branch?" & ASCII.LF & "Answer: main"),
         "the retry's prompt has the question and its answer: " & Prompt);
      Assert (not Tells ("was interrupted"), "and nothing was interrupted");

      Recorder.Record_Event ("run.continued", "A", JSON.Null_Value);
      Assert (R.Run_Session (Request_For_A (3)).Succeeded, "the third ran");
      Assert
        (Tells ("synapse-pipeline changes exec-1 --step A")
         and then Tells ("Answer: main"),
         "after the run was continued it is told that too: " & Prompt);

      Assert (R.Run_Session (Request_In_Work (2)).Succeeded, "the next ran");
      Assert
        (Inner.Seen.Earlier.Questions.Is_Empty
         and then not Inner.Seen.Earlier.Interrupted,
         "another visit is not told of it");
   end A_Retry_Gets_The_Answer_Of_The_Try_Before;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Session_Is_Stamped_And_Recorded'Access,
         "A session is stamped and recorded");
      Register_Routine
        (T, A_Session_That_Fails_Is_Recorded_Too'Access,
         "A session that fails is recorded too");
      Register_Routine
        (T, A_Session_Starts_With_An_Event_Before_It_Finishes'Access,
         "A session starts with an event before it finishes");
      Register_Routine
        (T, A_Session_With_No_Working_Trees_Starts_With_No_Before'Access,
         "A session with no working trees starts with no before");
      Register_Routine
        (T, A_Session_That_Changed_Files_Leaves_A_Patch'Access,
         "A session that changed files leaves a patch");
      Register_Routine
        (T, A_Session_That_Changed_Nothing_Leaves_No_Patch'Access,
         "A session that changed nothing leaves no patch");
      Register_Routine
        (T, A_Folder_That_Is_Not_In_A_Repository_Leaves_No_Patch'Access,
         "A folder that is not in a repository leaves no patch");
      Register_Routine
        (T, A_Run_That_Is_Not_Recorded_Keeps_No_Patch'Access,
         "A run that is not recorded keeps no patch");
      Register_Routine
        (T, A_Large_New_File_Is_Kept_As_Its_Path_And_Lines'Access,
         "A large new file is kept as its path and lines");
      Register_Routine
        (T, The_Run_Patch_Is_From_The_First_Before_To_The_End'Access,
         "The run's patch is from the first before to the end");
      Register_Routine
        (T, A_Run_With_No_Snapshot_Keeps_No_Run_Patch'Access,
         "A run with no snapshot keeps no run patch");
      Register_Routine
        (T, A_Retry_Gets_The_Answer_Of_The_Try_Before'Access,
         "A retry gets the answer of the try before");
      Register_Routine
        (T, The_Last_Attempt_Is_Remembered'Access,
         "The last attempt is remembered");
      Register_Routine
        (T, A_Read_Only_Session_That_Changed_Files_Fails'Access,
         "A read only session that changed files fails");
      Register_Routine
        (T, A_Changed_Tree_With_No_List_Of_Files_Still_Fails'Access,
         "A changed tree with no list of files still fails");
      Register_Routine
        (T, A_Read_Only_Session_That_Moved_Head_Fails'Access,
         "A read only session that moved HEAD fails");
      Register_Routine
        (T, A_Failed_Read_Only_Session_That_Changed_Files_Says_So'Access,
         "A failed read only session that changed files says so");
      Register_Routine
        (T,
         A_Change_Fails_A_Read_Only_Session_Of_A_Run_Not_Recorded'Access,
         "A change fails a read only session of a run not recorded");
      Register_Routine
        (T,
         A_Read_Only_Session_That_Changed_Nothing_Keeps_Its_Answer'Access,
         "A read only session that changed nothing keeps its answer");
      Register_Routine
        (T, Other_Levels_May_Change_The_Repository'Access,
         "Other levels may change the repository");
      Register_Routine
        (T,
         A_Read_Only_Session_With_Nothing_Before_It_Is_Warned_About'Access,
         "A read only session with nothing before it is warned about");
      Register_Routine
        (T,
         A_Read_Only_Session_With_Nothing_After_It_Is_Warned_About'Access,
         "A read only session with nothing after it is warned about");
      Register_Routine
        (T, A_Change_That_Is_Seen_Is_A_Failure_And_Not_A_Warning'Access,
         "A change that is seen is a failure and not a warning");
      Register_Routine
        (T, Nothing_Is_Warned_About_Checked_Or_Other_Level_Sessions'Access,
         "Nothing is warned about checked or other level sessions");
      Register_Routine
        (T, The_Run_Patch_Of_A_Continued_Run_Covers_All_Of_It'Access,
         "The run patch of a continued run covers all of it");
      Register_Routine
        (T, A_Continued_Session_Keeps_One_Patch_For_The_Visit'Access,
         "A continued session keeps one patch for the visit");
      Register_Routine
        (T, A_Continued_Session_Starts_With_Continued'Access,
         "A continued session starts with continued");
      Register_Routine
        (T, A_Read_Only_Change_Of_An_Earlier_Session_Still_Fails'Access,
         "A read only change of an earlier session still fails");
      Register_Routine
        (T, A_Continued_Run_Goes_On_With_The_Patch_Of_Its_Visit'Access,
         "A continued run goes on with the patch of its visit");
   end Register_Tests;

end Synapse.Pipeline.Recording_Runners.Tests;
