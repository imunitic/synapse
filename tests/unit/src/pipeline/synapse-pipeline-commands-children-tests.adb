with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Child_Runs;
with Synapse.Pipeline.Choices;
with Synapse.Pipeline.Configs;
with Synapse.Pipeline.Contexts;
with Synapse.Pipeline.Descriptions;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Fake_Process;
with Synapse.Pipeline.Fake_Terminal;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Prompts;
with Synapse.Pipeline.Recorders;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Selections;
with Synapse.Pipeline.Session_Process;
with Synapse.Pipeline.States;
with Synapse.Pipeline.Test_Environment;

package body Synapse.Pipeline.Commands.Children.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Synapse.Pipeline.Test_Environment;
   use type Child_Runs.Child_Ending;
   use type Failures.Failure_Kind;
   use type Fake_Terminal.Input_Use_Vectors.Vector;
   use type Registry_Store.Create_Result;
   use type Synapse.Core.JSON.Value;

   package JSON renames Synapse.Core.JSON;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   function Parsed (Text : String) return JSON.Value is
     (JSON.Parse (Text).Item);

   function Child_Id return String is ("exec-child");

   Program : constant String := "/bin/synapse-pipeline";

   Input_Path : constant String :=
     "memory:exec-parent/outputs/2-Build-1-child-input.json";

   Completed_Summary : constant String :=
     "{""status"": ""completed"", ""state"": {""previous_output"": "
     & "{""outcome"": ""Built"", ""summary"": ""ok"", ""data"": {}}, "
     & """failure"": null}}";

   --  How the parent and the child are set up for one test.
   type Setting is record
      Answering   : Prompts.Answer_Mode := Prompts.By_Question;
      Waits       : Boolean := False;
      Selection   : Selections.Selection := Selections.No_Selection;
      Depth       : Positive := 1;
      --  The child's summary; none is written when empty.
      Summary     : Unbounded_String :=
        To_Unbounded_String (Completed_Summary);
      Data        : Unbounded_String :=
        To_Unbounded_String ("{""task"": ""x"", ""extra"": 1}");
      Exit_Code   : Integer := 0;
      --  What the child prints on standard error.
      Errors      : Unbounded_String;
      --  False when the child's program cannot be started.
      Starts      : Boolean := True;
      --  How the step decided the child's pipeline.
      Picked_By   : Choices.Pick_Source := Choices.No_Choice;
      Position    : Natural := 0;
      --  The child to go on with; it has the record Earlier_Child makes.
      Unfinished  : Unbounded_String;
      --  Its status and the pipeline it was recorded with.
      Earlier     : Unbounded_String := To_Unbounded_String ("running");
      Its_Name    : Unbounded_String := To_Unbounded_String ("Task");
      --  The one step its pipeline had, and the visit that started it.
      Its_Step    : Unbounded_String := To_Unbounded_String ("Build");
      Its_Visit   : Positive := 2;
      --  Whether its program is still there.
      Lives       : Boolean := False;
      --  Whether the visit has one more attempt after this one.
      Again       : Boolean := False;
   end record;

   Earlier_Id : constant String := "exec-early";

   function Initial_State return States.State is
      Pipeline : Resolved.Pipeline;
   begin
      Pipeline.Name := To_Unbounded_String ("Parent");
      Pipeline.Steps.Append
        (Resolved.Step'
           (Name => To_Unbounded_String ("Build"), Harness => Harnesses.Claude,
            others => <>));
      return States.Initial (Pipeline, JSON.Null_Value);
   end Initial_State;

   --  Makes the record of the child S goes on with.
   procedure Add_Earlier (F : in out Fixture; S : Setting) is
      Was    : Resolved.Pipeline;
      Status : constant String := To_String (S.Earlier);
   begin
      Was.Name := S.Its_Name;
      Was.Steps.Append
        (Resolved.Step'
           (Name => S.Its_Step, Harness => Harnesses.Claude, others => <>));
      Assert
        (F.Registry.Create (Earlier_Id) = Registry_Store.Created
         and then F.Registry.Write_Description
                    (Earlier_Id,
                     JSON.To_String
                       (Descriptions.Describe
                          (Was, Configs.Config'(others => <>))))
         and then F.Registry.Replace_Summary
                    (Earlier_Id,
                     "{""id"":""" & Earlier_Id & """,""pipeline"":"""
                     & To_String (S.Its_Name) & """,""status"":""" & Status
                     & """,""directory"":""/project"",""parent"":"
                     & "{""execution"":""exec-parent"",""step"":""Build"","
                     & """visit"":"
                     & Ada.Strings.Fixed.Trim
                         (S.Its_Visit'Image, Ada.Strings.Left)
                     & "},""state"":"
                     & (if Status = "completed"
                        then "{""previous_output"":{""outcome"":""Built"","
                             & """summary"":""early"",""data"":{}},"
                             & """failure"":null}"
                        else JSON.To_String
                               (States.To_JSON
                                  (States.Initial (Was, JSON.Null_Value))))
                     & "}"),
         "the earlier child's record is made");
      F.Registry.Set_Holder
        (Earlier_Id,
         (if S.Lives then Registry_Store.Yes else Registry_Store.No));
   end Add_Earlier;

   --  Runs the child of step Build's second visit, first attempt, with S,
   --  and hands Check what the fixture holds afterwards, the result and the
   --  runner's Last.
   procedure Run_One
     (S     : Setting;
      Check : not null access procedure
        (F      : in out Fixture;
         Result : Child_Runs.Child_Result;
         Last   : Child_Runs.Child_Result))
   is
      F : aliased Fixture;
   begin
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_PATH", "/defs");
      F.Files.Add_File
        ("/defs/Task.synapse",
         "Pipeline Task [Input => {""fields"": {"
         & """task"": {""type"": ""string"", ""required"": true, "
         & """description"": ""The task.""}}}] "
         & "{ Build [Harness => Claude, Prompt => ""Build.""]; }");
      Assert
        (F.Registry.Create ("exec-parent") = Registry_Store.Created,
         "the parent's record is made");
      if Length (S.Summary) > 0 then
         Assert
           (F.Registry.Create (Child_Id) = Registry_Store.Created
            and then F.Registry.Replace_Summary
                       (Child_Id, To_String (S.Summary)),
            "the child's record is made");
      end if;
      if Length (S.Unfinished) > 0 then
         Add_Earlier (F, S);
      end if;
      if S.Again then
         F.Sessions.Outcomes.Append (Fake_Process.Exited ("", 1));
      end if;
      if S.Starts then
         F.Sessions.Outcomes.Append
           (Fake_Process.Exited ("", S.Exit_Code, To_String (S.Errors)));
      end if;
      F.Terminal.Ticks.Append
        (Fake_Terminal.Tick'(Ends => False, others => <>));
      F.Terminal.Ticks.Append
        (Fake_Terminal.Tick'(Ends => True, Code => S.Exit_Code, others => <>));
      declare
         E        : aliased Environment := Env (F);
         Context  : aliased Contexts.Execution_Context;
         Recorder : aliased Recorders.Recorder
           (Context'Access, F.Registry'Access, F.Base.Clock'Access);
         R        : Runner (E'Access, Recorder'Access);
      begin
         E.Argv0 := To_Unbounded_String (Program);
         Recorder.Start ("exec-parent", True, JSON.Null_Value, Initial_State);
         R.Id := To_Unbounded_String ("exec-parent");
         R.Depth := S.Depth;
         R.Answering := S.Answering;
         R.Wait_For_Quota := S.Waits;
         R.Selection := S.Selection;
         R.Records_Root := To_Unbounded_String ("/records");
         R.Poll := 0.0;
         R.New_Id := Child_Id'Access;
         if Length (S.Unfinished) > 0 then
            R.Unfinished := Synapse.Core.Optional_Text.Of_Value (S.Unfinished);
            R.Directory := To_Unbounded_String ("/project");
         end if;
         declare
            Request : Child_Runs.Child_Request :=
              (Pipeline  => To_Unbounded_String ("Task"),
               Step      => To_Unbounded_String ("Build"),
               Visit     => 2,
               Attempt   => 1,
               Data      => Parsed (To_String (S.Data)),
               Picked_By => S.Picked_By,
               Position  => S.Position);
            Result  : Child_Runs.Child_Result := R.Run_Child (Request);
         begin
            if S.Again then
               Request.Attempt := 2;
               Result := R.Run_Child (Request);
            end if;
            Check (F, Result, R.Last);
         end;
      end;
   end Run_One;

   function Command_Line
     (Request : Session_Process.Process_Request) return String
   is
      Text : Unbounded_String := Request.Program;
   begin
      for Argument of Request.Arguments loop
         Append (Text, " " & Argument);
      end loop;
      return To_String (Text);
   end Command_Line;

   function Events (F : Fixture) return String is
      Held : constant Registry_Store.Maybe_Content :=
        F.Registry.Read_Events ("exec-parent");
   begin
      return (if Held.Found then To_String (Held.Value) else "");
   end Events;

   Started_Event : constant String :=
     """kind"":""child.started"",""step"":""Build"",""detail"":"
     & "{""pipeline"":""Task"",""child"":""exec-child"",""visit"":2,"
     & """attempt"":1}";

   Plain_Line : constant String :=
     Program & " run Task --input " & Input_Path
     & " --id exec-child --parent exec-parent/Build/2 --depth 2";

   procedure An_Autonomous_Parent_Runs_The_Child_As_A_Process
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Check
        (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
      is
         pragma Unreferenced (Result, Last);
      begin
         Assert
           (Natural (F.Sessions.Requests.Length) = 1
            and then F.Terminal.Requests.Is_Empty,
            "one process, nothing on the terminal");
         Assert
           (Command_Line (F.Sessions.Requests (1)) = Plain_Line,
            "the command line: " & Command_Line (F.Sessions.Requests (1)));
         Assert
           (F.Sessions.Requests (1).Timeout_Seconds = Positive'Last,
            "no time limit of its own");
         Assert
           (Length (F.Sessions.Requests (1).Directory) = 0,
            "it runs where the parent does");
      end Check;
   begin
      Run_One ((others => <>), Check'Access);
   end An_Autonomous_Parent_Runs_The_Child_As_A_Process;

   procedure An_Unattended_Parent_Starts_Its_Child_Unattended
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Check
        (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
      is
         pragma Unreferenced (Result, Last);
      begin
         Assert
           (Natural (F.Sessions.Requests.Length) = 1
            and then F.Terminal.Requests.Is_Empty,
            "one process, nothing on the terminal");
         Assert
           (Command_Line (F.Sessions.Requests (1)) =
            Plain_Line & " --unattended",
            "the command line: " & Command_Line (F.Sessions.Requests (1)));
      end Check;
   begin
      Run_One ((Answering => Prompts.Nobody, others => <>), Check'Access);
   end An_Unattended_Parent_Starts_Its_Child_Unattended;

   procedure A_Child_Waits_For_A_Quota_As_Its_Parent
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Check_Line (S : Setting; Expected : String) is
         procedure Check
           (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
         is
            pragma Unreferenced (Result, Last);
         begin
            Assert
              (Command_Line (F.Sessions.Requests (1)) = Expected,
               "the command line: " & Command_Line (F.Sessions.Requests (1)));
         end Check;
      begin
         Run_One (S, Check'Access);
      end Check_Line;

      Options : constant String := " --unattended --wait-for-quota";
   begin
      Check_Line
        ((Answering => Prompts.Nobody, Waits => True, others => <>),
         Plain_Line & Options);
      Check_Line
        ((Answering  => Prompts.Nobody, Waits => True,
          Unfinished => To_Unbounded_String (Earlier_Id), others => <>),
         Program & " run --continue " & Earlier_Id & Options);
      --  One that a person answers waits without being told.
      Check_Line ((Waits => True, others => <>), Plain_Line);
   end A_Child_Waits_For_A_Quota_As_Its_Parent;

   procedure An_Interactive_Parent_Runs_The_Child_On_Its_Terminal
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Check
        (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
      is
         pragma Unreferenced (Last);
      begin
         Assert
           (Natural (F.Terminal.Requests.Length) = 1
            and then F.Sessions.Requests.Is_Empty,
            "on the terminal, not as a process");
         Assert
           (Command_Line (F.Terminal.Requests (1)) =
            Plain_Line & " --interactive --harness codex --model m "
            & "--effort high",
            "the command line: " & Command_Line (F.Terminal.Requests (1)));
         Assert (F.Terminal.Looks = 2, "it waited for the child to end");
         Assert
           (F.Terminal.Uses = Fake_Terminal.Input_Use_Vectors.To_Vector
                                (Fake_Terminal.Readied, 1),
            "and readied the terminal after it");
         Assert
           (Result.Ending = Child_Runs.Child_Completed,
            "the child's end is read from its record");
      end Check;
   begin
      Run_One
        ((Answering => Prompts.In_Terminal,
          Selection   =>
            (Chosen  => True,
             Harness => Harnesses.Codex,
             Model   =>
               Synapse.Core.Optional_Text.Of_Value
                 (To_Unbounded_String ("m")),
             Effort  =>
               Synapse.Core.Optional_Text.Of_Value
                 (To_Unbounded_String ("high"))),
          others => <>),
         Check'Access);
   end An_Interactive_Parent_Runs_The_Child_On_Its_Terminal;

   procedure A_Completed_Child_Gives_Its_Output
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Check
        (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
      is
         Text : constant String := Events (F);
      begin
         Assert
           (Result.Ending = Child_Runs.Child_Completed,
            "the child completed");
         Assert
           (To_String (Result.Execution_Id) = "exec-child"
            and then To_String (Result.Pipeline) = "Task",
            "with its id and pipeline");
         Assert
           (Result.Output =
            Parsed
              ("{""outcome"": ""Built"", ""summary"": ""ok"", "
               & """data"": {}}"),
            "its output is its last result");
         Assert
           (Last.Ending = Child_Runs.Child_Completed
            and then Last.Output = Result.Output,
            "the runner keeps it as the last child");
         Assert (Has (Text, Started_Event), "child.started: " & Text);
         Assert
           (Has
              (Text,
               """kind"":""child.finished"",""step"":""Build"",""detail"":"
               & "{""pipeline"":""Task"",""child"":""exec-child"","
               & """visit"":2,""attempt"":1,""status"":""completed"","
               & """outcome"":""Built""}"),
            "child.finished: " & Text);
         Assert
           (Ada.Strings.Fixed.Index (Text, "child.started")
            < Ada.Strings.Fixed.Index (Text, "child.finished"),
            "in that order");
      end Check;
   begin
      Run_One ((others => <>), Check'Access);
   end A_Completed_Child_Gives_Its_Output;

   procedure A_Chosen_Child_Says_Which_Case_Picked_It
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      --  child.started ends in Ending, and only it has a case.
      procedure Check_Event (F : Fixture; Ending : String) is
         Text : constant String := Events (F);
      begin
         Assert
           (Has
              (Text,
               """kind"":""child.started"",""step"":""Build"",""detail"":"
               & "{""pipeline"":""Task"",""child"":""exec-child"","
               & """visit"":2,""attempt"":1,""case"":" & Ending & "}"),
            "child.started: " & Text);
         Assert
           (Has (Text, "child.finished")
            and then Ada.Strings.Fixed.Count (Text, """case"":") = 1,
            "child.finished has no case: " & Text);
      end Check_Event;

      procedure Check_Case
        (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
      is
         pragma Unreferenced (Result, Last);
      begin
         Check_Event (F, "2");
      end Check_Case;

      procedure Check_Else
        (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
      is
         pragma Unreferenced (Result, Last);
      begin
         Check_Event (F, """else""");
      end Check_Else;
   begin
      Run_One
        ((Picked_By => Choices.By_Case, Position => 2, others => <>),
         Check_Case'Access);
      Run_One
        ((Picked_By => Choices.By_Else, others => <>), Check_Else'Access);
   end A_Chosen_Child_Says_Which_Case_Picked_It;

   procedure A_Failed_Child_Gives_Its_Failure (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check
        (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
      is
         pragma Unreferenced (Last);
         Text : constant String := Events (F);
      begin
         Assert (Result.Ending = Child_Runs.Child_Failed, "the child failed");
         Assert
           (Result.Failure.Kind = Failures.Result_Contract_Failure
            and then To_String (Result.Failure.Step) = "Review"
            and then To_String (Result.Failure.Message) = "bad result"
            and then not Result.Failure.Reset.Found,
            "with its kind, step and message: "
            & To_String (Result.Failure.Message));
         Assert
           (To_String (Result.Execution_Id) = "exec-child", "and its id");
         Assert
           (Has
              (Text,
               """attempt"":1,""status"":""failed"","
               & """kind"":""result_contract_failure"",""step"":""Review"","
               & """message"":""bad result""}"),
            "child.finished: " & Text);
      end Check;
   begin
      Run_One
        ((Summary =>
            To_Unbounded_String
              ("{""status"": ""failed"", ""state"": {""previous_output"": "
               & "null, ""failure"": {""kind"": ""result_contract_failure"", "
               & """step"": ""Review"", ""message"": ""bad result"", "
               & """reset"": null}}}"),
          others => <>),
         Check'Access);
   end A_Failed_Child_Gives_Its_Failure;

   procedure A_Child_Still_Running_Was_Stopped (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Check
        (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
      is
         pragma Unreferenced (F, Last);
      begin
         Assert (Result.Ending = Child_Runs.Child_Failed, "the child failed");
         Assert
           (Result.Failure.Kind = Failures.Execution_Error
            and then To_String (Result.Failure.Message) =
                     "child run exec-child was stopped (exit code 137)",
            "it was stopped: " & To_String (Result.Failure.Message));
      end Check;
   begin
      Run_One
        ((Summary =>
            To_Unbounded_String
              ("{""status"": ""running"", ""state"": {""failure"": null}}"),
          Exit_Code => 137,
          others => <>),
         Check'Access);
   end A_Child_Still_Running_Was_Stopped;

   procedure A_Child_Without_A_Record_Ended_Without_One
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Check
        (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
      is
         pragma Unreferenced (Last);
      begin
         Assert (Result.Ending = Child_Runs.Child_Failed, "the child failed");
         Assert
           (Result.Failure.Kind = Failures.Execution_Error
            and then To_String (Result.Failure.Message) =
                     "child run exec-child ended without a record "
                     & "(exit code 1): second; third; "
                     & "error: execution exec-child already exists",
            "ended without a record, with the last three lines it printed: "
            & To_String (Result.Failure.Message));
         Assert
           (Has (Events (F), """status"":""failed"""),
            "child.finished says it failed: " & Events (F));
      end Check;
   begin
      Run_One
        ((Summary   => Null_Unbounded_String,
          Exit_Code => 1,
          Errors    =>
            To_Unbounded_String
              ("first" & ASCII.LF & "second" & ASCII.LF & ASCII.LF & "third"
               & ASCII.LF & "error: execution exec-child already exists"
               & ASCII.LF),
          others    => <>),
         Check'Access);
   end A_Child_Without_A_Record_Ended_Without_One;

   procedure A_Child_That_Cannot_Be_Started_Says_Why
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Check
        (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
      is
         pragma Unreferenced (F, Last);
      begin
         Assert (Result.Ending = Child_Runs.Child_Failed, "the child failed");
         Assert
           (To_String (Result.Failure.Message) =
            "child run exec-child could not be started: "
            & "the fake has nothing to run"
            and then To_String (Result.Execution_Id) = "exec-child",
            "it could not be started: " & To_String (Result.Failure.Message));
      end Check;
   begin
      Run_One
        ((Summary => Null_Unbounded_String, Starts => False, others => <>),
         Check'Access);
   end A_Child_That_Cannot_Be_Started_Says_Why;

   procedure A_Child_Too_Deep_Is_Not_Started (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check
        (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
      is
         pragma Unreferenced (Last);
      begin
         Assert (Result.Ending = Child_Runs.Child_Failed, "it failed");
         Assert
           (To_String (Result.Failure.Message) =
            "would be nested deeper than 5 runs"
            and then Length (Result.Execution_Id) = 0,
            "too deep, with no id: " & To_String (Result.Failure.Message));
         Assert
           (F.Sessions.Requests.Is_Empty and then F.Terminal.Requests.Is_Empty,
            "no process");
         Assert (not Has (Events (F), "child."), "no event");
      end Check;
   begin
      Run_One ((Depth => 5, others => <>), Check'Access);
   end A_Child_Too_Deep_Is_Not_Started;

   procedure A_Refused_Input_Starts_Nothing (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check
        (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
      is
         pragma Unreferenced (Last);
      begin
         Assert (Result.Ending = Child_Runs.Child_Failed, "it failed");
         Assert
           (Has
              (To_String (Result.Failure.Message),
               "input.task: required field is missing")
            and then Length (Result.Execution_Id) = 0,
            "the missing field: " & To_String (Result.Failure.Message));
         Assert
           (F.Sessions.Requests.Is_Empty and then F.Terminal.Requests.Is_Empty,
            "no process");
         Assert
           (not F.Registry.Read_Output
                  ("exec-parent", "2-Build-1-child-input.json").Found,
            "no input kept");
         Assert (not Has (Events (F), "child."), "no event");
      end Check;
   begin
      Run_One
        ((Data => To_Unbounded_String ("{""other"": 1}"), others => <>),
         Check'Access);
   end A_Refused_Input_Starts_Nothing;

   procedure The_Input_File_Holds_Only_Declared_Fields
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Check
        (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
      is
         pragma Unreferenced (Result, Last);
         Held : constant Registry_Store.Maybe_Content :=
           F.Registry.Read_Output
             ("exec-parent", "2-Build-1-child-input.json");
      begin
         Assert (Held.Found, "the input is kept in the parent's record");
         Assert
           (Parsed (To_String (Held.Value)) = Parsed ("{""task"": ""x""}"),
            "only the declared field: " & To_String (Held.Value));
      end Check;
   begin
      Run_One ((others => <>), Check'Access);
   end The_Input_File_Holds_Only_Declared_Fields;

   Early : constant Unbounded_String := To_Unbounded_String (Earlier_Id);

   procedure A_Completed_Child_Is_Taken_With_Its_Result
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Check
        (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
      is
         Text : constant String := Events (F);
      begin
         Assert
           (F.Sessions.Requests.Is_Empty and then F.Terminal.Requests.Is_Empty,
            "nothing is started");
         Assert
           (Result.Ending = Child_Runs.Child_Completed
            and then To_String (Result.Execution_Id) = Earlier_Id
            and then Has (JSON.To_String (Result.Output), """early""")
            and then Last.Ending = Child_Runs.Child_Completed
            and then Last.Output = Result.Output,
            "its result is the child's");
         Assert
           (not Has (Text, "child.started")
            and then Has
                       (Text,
                        """child"":""exec-early"",""visit"":2,""attempt"":1,"
                        & """status"":""completed"",""outcome"":""Built""}"),
            "the record says how it ended: " & Text);
      end Check;
   begin
      for Mode in Prompts.Answer_Mode loop
         Run_One
           ((Answering  => Mode,
             Unfinished => Early,
             Earlier    => To_Unbounded_String ("completed"),
             others     => <>),
            Check'Access);
      end loop;
   end A_Completed_Child_Is_Taken_With_Its_Result;

   procedure An_Unfinished_Child_Is_Continued (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check_Mode (Mode : Prompts.Answer_Mode; Option : String) is
         procedure Check
           (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
         is
            pragma Unreferenced (Last);
            On_Terminal : constant Boolean := Mode in Prompts.In_Terminal;
            Text        : constant String := Events (F);
         begin
            Assert
              (Natural (F.Terminal.Requests.Length)
               = (if On_Terminal then 1 else 0)
               and then Natural (F.Sessions.Requests.Length)
                        = (if On_Terminal then 0 else 1),
               "one program, started as the parent is answered");
            declare
               Started : constant Session_Process.Process_Request :=
                 (if On_Terminal then F.Terminal.Requests (1)
                  else F.Sessions.Requests (1));
            begin
               Assert
                 (Command_Line (Started)
                  = Program & " run --continue exec-early" & Option,
                  "the command line: " & Command_Line (Started));
               Assert
                 (To_String (Started.Directory) = "/project",
                  "in the parent's folder: "
                  & To_String (Started.Directory));
            end;
            Assert
              (Has
                 (Text,
                  """child"":""exec-early"",""visit"":2,""attempt"":1,"
                  & """case"":2,""continued"":true}"),
               "child.started: " & Text);
            --  The fake program leaves the record as it was.
            Assert
              (Result.Ending = Child_Runs.Child_Failed
               and then To_String (Result.Failure.Message)
                        = "child run exec-early was stopped (exit code 3)"
               and then Has
                          (Text,
                           """child"":""exec-early"",""visit"":2,"
                           & """attempt"":1,""status"":""failed"""),
               "how it ended is read from its record: " & Text);
            Assert
              (not F.Registry.Read_Output
                     ("exec-parent", "2-Build-1-child-input.json").Found,
               "its input is in its own record");
         end Check;
      begin
         Run_One
           ((Answering  => Mode,
             Unfinished => Early,
             Exit_Code  => 3,
             Picked_By  => Choices.By_Case,
             Position   => 2,
             others     => <>),
            Check'Access);
      end Check_Mode;
   begin
      Check_Mode (Prompts.By_Question, "");
      Check_Mode (Prompts.Nobody, " --unattended");
      Check_Mode (Prompts.In_Terminal, " --interactive");
   end An_Unfinished_Child_Is_Continued;

   procedure Any_Other_Child_Is_Left_And_A_New_One_Starts
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Check_New (S : Setting; What : String) is
         procedure Check
           (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
         is
            pragma Unreferenced (Last);
            Text : constant String := Events (F);
            Line : constant String :=
              (if not F.Terminal.Requests.Is_Empty
               then Command_Line (F.Terminal.Requests (1))
               elsif not F.Sessions.Requests.Is_Empty
               then Command_Line (F.Sessions.Requests (1))
               else "");
         begin
            Assert
              (Has (Line, Plain_Line)
               and then Result.Ending = Child_Runs.Child_Completed
               and then To_String (Result.Execution_Id) = "exec-child",
               What & ": a new child starts: " & Line);
            Assert
              (Has (Text, Started_Event)
               and then not Has (Text, Earlier_Id)
               and then not Has (Text, """continued"""),
               What & ": and only that is recorded: " & Text);
         end Check;
      begin
         for Mode in Prompts.Answer_Mode loop
            declare
               Asked : Setting := S;
            begin
               Asked.Answering := Mode;
               Run_One (Asked, Check'Access);
            end;
         end loop;
      end Check_New;
   begin
      Check_New
        ((Unfinished => Early,
          Its_Step   => To_Unbounded_String ("Compile"),
          others     => <>),
         "other steps");
      Check_New
        ((Unfinished => Early, Lives => True, others => <>),
         "its program is there");
      Check_New
        ((Unfinished => Early,
          Its_Name   => To_Unbounded_String ("Chore"),
          others     => <>),
         "another pipeline");
      Check_New
        ((Unfinished => Early,
          Its_Visit  => 1,
          Earlier    => To_Unbounded_String ("completed"),
          others     => <>),
         "another visit");
      Check_New
        ((Unfinished => To_Unbounded_String ("exec-gone"), others => <>),
         "no record");
   end Any_Other_Child_Is_Left_And_A_New_One_Starts;

   procedure Only_The_First_Attempt_Continues_The_Child
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Check
        (F : in out Fixture; Result, Last : Child_Runs.Child_Result)
      is
         pragma Unreferenced (Last);
      begin
         Assert
           (Natural (F.Sessions.Requests.Length) = 2
            and then Has
                       (Command_Line (F.Sessions.Requests (1)),
                        "run --continue exec-early")
            and then Has
                       (Command_Line (F.Sessions.Requests (2)),
                        "run Task --input "
                        & "memory:exec-parent/outputs/2-Build-2-child-input"
                        & ".json --id exec-child"),
            "the second attempt starts a new child");
         Assert
           (Result.Ending = Child_Runs.Child_Completed
            and then To_String (Result.Execution_Id) = "exec-child",
            "and its result counts");
      end Check;
   begin
      Run_One
        ((Unfinished => Early, Again => True, others => <>), Check'Access);
   end Only_The_First_Attempt_Continues_The_Child;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Commands.Children");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, An_Autonomous_Parent_Runs_The_Child_As_A_Process'Access,
         "An autonomous parent runs the child as a process");
      Register_Routine
        (T, An_Unattended_Parent_Starts_Its_Child_Unattended'Access,
         "An unattended parent starts its child unattended");
      Register_Routine
        (T, An_Interactive_Parent_Runs_The_Child_On_Its_Terminal'Access,
         "An interactive parent runs the child on its terminal");
      Register_Routine
        (T, A_Completed_Child_Gives_Its_Output'Access,
         "A completed child gives its output");
      Register_Routine
        (T, A_Chosen_Child_Says_Which_Case_Picked_It'Access,
         "A chosen child says which case picked it");
      Register_Routine
        (T, A_Failed_Child_Gives_Its_Failure'Access,
         "A failed child gives its failure");
      Register_Routine
        (T, A_Child_Still_Running_Was_Stopped'Access,
         "A child still running was stopped");
      Register_Routine
        (T, A_Child_Without_A_Record_Ended_Without_One'Access,
         "A child without a record ended without one");
      Register_Routine
        (T, A_Child_That_Cannot_Be_Started_Says_Why'Access,
         "A child that cannot be started says why");
      Register_Routine
        (T, A_Child_Too_Deep_Is_Not_Started'Access,
         "A child too deep is not started");
      Register_Routine
        (T, A_Refused_Input_Starts_Nothing'Access,
         "A refused input starts nothing");
      Register_Routine
        (T, The_Input_File_Holds_Only_Declared_Fields'Access,
         "The input file holds only the declared fields");
      Register_Routine
        (T, A_Completed_Child_Is_Taken_With_Its_Result'Access,
         "A completed child is taken with its result");
      Register_Routine
        (T, An_Unfinished_Child_Is_Continued'Access,
         "An unfinished child is continued");
      Register_Routine
        (T, Any_Other_Child_Is_Left_And_A_New_One_Starts'Access,
         "Any other child is left and a new one starts");
      Register_Routine
        (T, Only_The_First_Attempt_Continues_The_Child'Access,
         "Only the first attempt continues the child");
      Register_Routine
        (T, A_Child_Waits_For_A_Quota_As_Its_Parent'Access,
         "A child waits for a quota as its parent");
   end Register_Tests;

end Synapse.Pipeline.Commands.Children.Tests;
