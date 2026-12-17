with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Pipeline.Commands.Run;
with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Test_Environment;

package body Synapse.Pipeline.Commands.Next.Tests is

   use AUnit.Assertions;
   use Synapse.Pipeline.Test_Environment;

   package JSON renames Synapse.Core.JSON;
   use type JSON.Kind;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   function Done (Outcome, Summary : String) return String is
     ("{""outcome"":""" & Outcome & """,""summary"":""" & Summary
      & """,""data"":{}}");

   --  Implement asks before it ends the run on Blocked, and else goes on to
   --  Review.
   Asked_Pipeline : constant String :=
     "Pipeline Asked {"
     & " Implement [Harness => Claude, Prompt => ""Implement.""];"
     & " Review [Harness => Claude, Prompt => ""Review.""];"
     & " Implement -> End [When => Blocked, Ask => True]; }";

   --  Build's failures go to the handler Diagnose, which ends the run;
   --  Ship has no handler.
   Caught_Pipeline : constant String :=
     "Pipeline Caught {"
     & " Build [Harness => Claude, Prompt => ""Build."", "
     & "On_Fail => Diagnose];"
     & " Ship [Harness => Claude, Prompt => ""Ship.""];"
     & " Diagnose [Harness => Claude, Prompt => ""Diagnose.""];"
     & " Diagnose -> End; }";

   --  Caught, with an edge from Build whose guard gives the summary, which
   --  is not true or false.
   Guarded_Pipeline : constant String :=
     "Pipeline Guarded {"
     & " Build [Harness => Claude, Prompt => ""Build."", "
     & "On_Fail => Diagnose];"
     & " Ship [Harness => Claude, Prompt => ""Ship.""];"
     & " Diagnose [Harness => Claude, Prompt => ""Diagnose.""];"
     & " Build -> Ship [When => {""var"": ""summary""}];"
     & " Diagnose -> End; }";

   --  A development pipeline that loops from Review back to Develop, and
   --  other pipelines beside it.
   procedure Set_Up (F : in out Fixture) is
   begin
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_PATH", "/defs");
      F.Files.Add_File
        ("/defs/Dev.synapse",
         "Pipeline Dev {"
         & " Develop [Harness => Claude, Prompt => ""Implement.""];"
         & " Review [Harness => Codex, Prompt => ""Review.""];"
         & " Review -> Develop [When => Changes_Requested, "
         & "Max_Iterations => 3]; }");
      F.Files.Add_File
        ("/defs/Other.synapse",
         "Pipeline Other { Only [Harness => Claude, Prompt => ""Do.""]; }");
      F.Files.Add_File ("/defs/Asked.synapse", Asked_Pipeline);
      F.Files.Add_File ("/defs/Caught.synapse", Caught_Pipeline);
      F.Files.Add_File ("/defs/Guarded.synapse", Guarded_Pipeline);
   end Set_Up;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   function Parsed (Text : String) return JSON.Value is
      Result : constant JSON.Parse_Result := JSON.Parse (Text);
   begin
      Assert (Result.Ok, "standard output is one JSON document: " & Text);
      return Result.Item;
   end Parsed;

   --  The state `next` prints for the given state and result, as the text
   --  and the code. A fresh environment each time, as each call is a new
   --  process.
   procedure Advance_By
     (Pipeline : String; State, Result : String; Max_Steps : String;
      Printed  : out Ada.Strings.Unbounded.Unbounded_String;
      Code     : out Exit_Code)
   is
      F : aliased Fixture;
   begin
      Set_Up (F);
      if Max_Steps /= "" then
         F.Base.Vars.Set ("SYNAPSE_PIPELINE_MAX_STEPS", Max_Steps);
      end if;
      F.Files.Add_File ("/state.json", State);
      F.Files.Add_File ("/result.json", Result);
      Code :=
        Run
          (Env (F),
           Args (Pipeline, "--state", "/state.json", "--result",
                 "/result.json"));
      Printed :=
        Ada.Strings.Unbounded.To_Unbounded_String (F.Base.Console.Out_Text);
   end Advance_By;

   function Started return String is
      F : aliased Fixture;
   begin
      Set_Up (F);
      Assert
        (Run (Env (F), Args ("Dev")) = 0, "a run starts: "
         & F.Base.Console.Err_Text);
      return F.Base.Console.Out_Text;
   end Started;

   procedure It_Takes_An_Input_Or_A_State_And_Result
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Assert (Run (Env (F), Args) = 2, "none");
      Assert
        (Has (F.Base.Console.Err_Text, "usage: synapse-pipeline next "),
         "says how");
      Assert (Run (Env (F), Args ("Dev", "Other")) = 2, "two pipelines");
      Assert
        (Run (Env (F), Args ("Dev", "--state", "/s")) = 2,
         "a state with no result");
      Assert
        (Run (Env (F), Args ("Dev", "--result", "/r")) = 2,
         "a result with no state");
      Assert
        (Run (Env (F), Args ("Dev", "--input", "/i", "--state", "/s",
                             "--result", "/r")) = 2,
         "an input beside a state");
      Assert
        (Run (Env (F), Args ("Dev", "--state", "-", "--result", "-")) = 2,
         "both read from standard input");
      Assert (Run (Env (F), Args ("Dev", "--bogus")) = 2, "an option");
   end It_Takes_An_Input_Or_A_State_And_Result;

   procedure A_Run_Starts_At_The_First_Step_With_Its_Input
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      F.Files.Add_File ("/in.json", "{""task"":""x""}");
      Assert
        (Run (Env (F), Args ("Dev", "--input", "/in.json")) = 0,
         "it starts: " & F.Base.Console.Err_Text);
      declare
         State : constant JSON.Value := Parsed (F.Base.Console.Out_Text);
      begin
         Assert
           (JSON.As_String (JSON.Member_Value (State, "format")) =
            "synapse-pipeline-state/v1"
            and then JSON.As_String (JSON.Member_Value (State, "status")) =
                     "running"
            and then JSON.As_String
                       (JSON.Member_Value (State, "current_step")) =
                     "Develop"
            and then JSON.As_String
                       (JSON.Member_Value
                          (JSON.Member_Value (State, "initial_input"),
                           "task")) = "x",
            "the first step, running, with the input: "
            & F.Base.Console.Out_Text);
      end;
   end A_Run_Starts_At_The_First_Step_With_Its_Input;

   procedure Going_Round_The_Loop_Ends_As_A_Run_Does
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      Answers : constant array (1 .. 4) of Unbounded_String :=
        [To_Unbounded_String (Done ("Done", "first")),
         To_Unbounded_String (Done ("Changes_Requested", "two issues")),
         To_Unbounded_String (Done ("Done", "second")),
         To_Unbounded_String (Done ("Approved", "looks good"))];
      State   : Unbounded_String := To_Unbounded_String (Started);
      Printed : Unbounded_String;
      Code    : Exit_Code;
   begin
      for Answer of Answers loop
         Advance_By
           ("Dev", To_String (State), To_String (Answer), "", Printed, Code);
         Assert (Code = 0, "a step is advanced");
         State := Printed;
      end loop;
      declare
         Final : constant JSON.Value := Parsed (To_String (State));
      begin
         Assert
           (JSON.As_String (JSON.Member_Value (Final, "status")) = "completed"
            and then JSON.As_Integer
                       (JSON.Member_Value (Final, "steps_run")) = 4
            and then JSON.To_String (JSON.Member_Value (Final, "fired")) =
                     "[1]",
            "four steps, the loop edge fired once, and the run is over: "
            & To_String (State));
         declare
            F : aliased Fixture;
         begin
            Set_Up (F);
            F.Base.Vars.Set ("SYNAPSE_PIPELINE_RUNNER", "scripted");
            F.Base.Vars.Set ("SYNAPSE_PIPELINE_SCRIPT", "/answers.json");
            F.Files.Add_File
              ("/answers.json",
               "{""Develop"":[" & Done ("Done", "first") & ","
               & Done ("Done", "second") & "],""Review"":["
               & Done ("Changes_Requested", "two issues") & ","
               & Done ("Approved", "looks good") & "]}");
            Assert
              (Synapse.Pipeline.Commands.Run.Run (Env (F), Args ("Dev")) = 0,
               "the same answers through run complete");
            Assert
              (F.Base.Console.Out_Text =
               JSON.To_String (JSON.Member_Value (Final, "previous_output"))
               & LF,
               "run's result is the result in the state next ended with");
         end;
      end;
   end Going_Round_The_Loop_Ends_As_A_Run_Does;

   procedure Anything_It_Cannot_Use_Is_One_Error_And_No_Output
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      Begun   : constant String := Started;
      Good    : constant String := Done ("Done", "x");
      Printed : Unbounded_String;
      Code    : Exit_Code;
   begin
      Advance_By ("Dev", Begun, "{""outcome"":""Done""}", "", Printed, Code);
      Assert
        (Code = 1 and then Length (Printed) = 0, "a result that is short");
      Advance_By ("Dev", Begun, "not json", "", Printed, Code);
      Assert (Code = 1 and then Length (Printed) = 0, "a result that is text");
      Advance_By ("Dev", "not json", Good, "", Printed, Code);
      Assert (Code = 1 and then Length (Printed) = 0, "a state that is text");
      Advance_By ("Other", Begun, Good, "", Printed, Code);
      Assert
        (Code = 1 and then Length (Printed) = 0,
         "a state of another pipeline");
      Advance_By ("Nothing_Like_It", Begun, Good, "", Printed, Code);
      Assert (Code = 1 and then Length (Printed) = 0, "a pipeline not found");
      declare
         Over : Unbounded_String;
      begin
         Advance_By ("Dev", Begun, Good, "", Over, Code);
         Advance_By
           ("Dev", To_String (Over), Done ("Approved", "z"), "", Printed,
            Code);
         Assert
           (Code = 0 and then Has (To_String (Printed), """completed"""),
            "two steps complete the run");
         Advance_By
           ("Dev", To_String (Printed), Good, "", Over, Code);
         Assert
           (Code = 1 and then Length (Over) = 0, "a run that is over");
      end;
   end Anything_It_Cannot_Use_Is_One_Error_And_No_Output;

   procedure A_Result_For_A_State_That_Is_Asking_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      F.Files.Add_File
        ("/state.json",
         "{""format"":""synapse-pipeline-state/v1"",""pipeline"":""Dev"","
         & """status"":""asking"",""current_step"":""Review"","
         & """initial_input"":null,""previous_output"":"
         & Done ("Changes_Requested", "x") & ",""fired"":[3],"
         & """steps_run"":8,""asking"":{""edge"":0,""from"":""Review"","
         & """to"":""Develop"",""extension"":1,""max_extensions"":1},"
         & """failure"":null}");
      F.Files.Add_File ("/result.json", Done ("Done", "x"));
      Assert
        (Run
           (Env (F),
            Args ("Dev", "--state", "/state.json", "--result",
                  "/result.json")) = 1
         and then F.Base.Console.Out_Text = "",
         "refused, with nothing printed");
      Assert
        (Has (F.Base.Console.Err_Text,
              "the run is asking about an edge, so there is no step to give "
              & "a result for"),
         "it says why: " & F.Base.Console.Err_Text);
   end A_Result_For_A_State_That_Is_Asking_Is_Refused;

   procedure A_Run_That_Reaches_The_Ceiling_Is_A_Failed_State
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      State   : Unbounded_String := To_Unbounded_String (Started);
      Printed : Unbounded_String;
      Code    : Exit_Code;
   begin
      Advance_By
        ("Dev", To_String (State), Done ("Done", "a"), "2", Printed, Code);
      Assert
        (Code = 0
         and then Has (To_String (Printed), """status"":""running"""),
         "one step below the ceiling of two");
      Advance_By
        ("Dev", To_String (Printed), Done ("Changes_Requested", "b"), "2",
         State, Code);
      Assert (Code = 0, "a failed run is a state, not an error");
      declare
         Failed : constant JSON.Value := Parsed (To_String (State));
      begin
         Assert
           (JSON.As_String (JSON.Member_Value (Failed, "status")) = "failed"
            and then JSON.As_String
                       (JSON.Member_Value
                          (JSON.Member_Value (Failed, "failure"), "kind")) =
                     "ceiling_reached",
            "at the ceiling the run fails, as run's does: "
            & To_String (State));
      end;
   end A_Run_That_Reaches_The_Ceiling_Is_A_Failed_State;

   procedure Without_A_Limit_No_State_Is_Over_It
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      Many    : constant String := """steps_run"":100000,";
      Given   : Unbounded_String := To_Unbounded_String (Started);
      Printed : Unbounded_String;
      Code    : Exit_Code;
      At_Run  : constant Natural :=
        Index (Given, """steps_run"":0,");
   begin
      Replace_Slice
        (Given, At_Run, At_Run + String'("""steps_run"":0,")'Length - 1,
         Many);
      Advance_By
        ("Dev", To_String (Given), Done ("Done", "a"), "", Printed, Code);
      Assert
        (Code = 0
         and then Has (To_String (Printed), """status"":""running"""),
         "no limit by default: " & To_String (Printed));
      Advance_By
        ("Dev", To_String (Given), Done ("Done", "a"), "5", Printed, Code);
      Assert
        (Has (To_String (Printed), """kind"":""ceiling_reached"""),
         "a limit that is set holds: " & To_String (Printed));
      Replace_Slice
        (Given, At_Run, At_Run + Many'Length - 1,
         Many & """extra_steps"":100000,");
      Advance_By
        ("Dev", To_String (Given), Done ("Done", "a"), "5", Printed, Code);
      Assert
        (Has (To_String (Printed), """status"":""running""")
         and then Has (To_String (Printed), """extra_steps"":100000"),
         "unless a person allowed more, which is kept: "
         & To_String (Printed));
   end Without_A_Limit_No_State_Is_Over_It;

   procedure Next_Is_In_The_Usage (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (Has (Usage.Text, LF & "  next <pipeline>"), "listed");
   end Next_Is_In_The_Usage;

   procedure A_Result_Off_The_Declared_Outcomes_Is_An_Error_And_No_Output
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      F.Files.Add_File
        ("/defs/Judged.synapse",
         "Pipeline Judged { Judge [Harness => Claude, Prompt => ""Judge."","
         & " Outcomes => {""Approved"": ""Fine."", ""Rejected"": ""No.""}];"
         & " Fix [Harness => Claude, Prompt => ""Fix.""];"
         & " Judge -> Fix [When => Rejected]; }");
      Assert (Run (Env (F), Args ("Judged")) = 0, "a run starts");
      declare
         G : aliased Fixture;
      begin
         Set_Up (G);
         G.Files.Add_File
           ("/defs/Judged.synapse",
            "Pipeline Judged { Judge [Harness => Claude, Prompt => ""Judge."","
            & " Outcomes => {""Approved"": ""Fine."", ""Rejected"": ""No.""}];"
            & " Fix [Harness => Claude, Prompt => ""Fix.""];"
            & " Judge -> Fix [When => Rejected]; }");
         G.Files.Add_File ("/state.json", F.Base.Console.Out_Text);
         G.Files.Add_File ("/bad.json", Done ("Maybe", "unsure"));
         G.Files.Add_File ("/good.json", Done ("Rejected", "no good"));
         Assert
           (Run (Env (G),
                 Args ("Judged", "--state", "/state.json", "--result",
                       "/bad.json")) = 1
            and then G.Base.Console.Out_Text = ""
            and then Has
                       (G.Base.Console.Err_Text,
                        "--result is not a valid result: the outcome "
                        & "'Maybe' is not one this step declares: Approved, "
                        & "Rejected"),
            "a word the step did not declare: " & G.Base.Console.Err_Text);
      end;
      declare
         G : aliased Fixture;
      begin
         Set_Up (G);
         G.Files.Add_File
           ("/defs/Judged.synapse",
            "Pipeline Judged { Judge [Harness => Claude, Prompt => ""Judge."","
            & " Outcomes => {""Approved"": ""Fine."", ""Rejected"": ""No.""}];"
            & " Fix [Harness => Claude, Prompt => ""Fix.""];"
            & " Judge -> Fix [When => Rejected]; }");
         G.Files.Add_File ("/state.json", F.Base.Console.Out_Text);
         G.Files.Add_File ("/good.json", Done ("Rejected", "no good"));
         Assert
           (Run (Env (G),
                 Args ("Judged", "--state", "/state.json", "--result",
                       "/good.json")) = 0
            and then Has (G.Base.Console.Out_Text, """current_step"":""Fix"""),
            "a declared word goes on: " & G.Base.Console.Err_Text);
      end;
   end A_Result_Off_The_Declared_Outcomes_Is_An_Error_And_No_Output;

   --  A pipeline that declares one required task id.
   procedure Add_Declared (F : in out Fixture) is
   begin
      F.Files.Add_File
        ("/defs/Declared.synapse",
         "Pipeline Declared [Input => {""fields"": {"
         & """task_id"": {""type"": ""string"", ""required"": true, "
         & """description"": ""The task.""}, "
         & """instructions"": {""type"": ""string"", "
         & """description"": ""Extra requirements.""}}}] "
         & "{ Develop [Harness => Claude, Prompt => ""Implement.""]; }");
   end Add_Declared;

   procedure Next_Input_Refuses_A_Bad_Input (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Add_Declared (F);
      F.Files.Add_File ("/in.json", "{""task"": ""x""}");
      Assert
        (Run (Env (F), Args ("Declared", "--input", "/in.json")) = 2,
         "refused with code 2: " & F.Base.Console.Err_Text);
      Assert
        (F.Base.Console.Out_Text = "",
         "nothing on standard output: " & F.Base.Console.Out_Text);
      Assert
        (Has (F.Base.Console.Err_Text, "error: input.task: unknown field" & LF)
         and then Has
                    (F.Base.Console.Err_Text,
                     "error: input.task_id: required field is missing" & LF),
         "every problem: " & F.Base.Console.Err_Text);
   end Next_Input_Refuses_A_Bad_Input;

   procedure Next_Input_Starts_With_The_Accepted_Input
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Add_Declared (F);
      F.Files.Add_File ("/in.json", """synapse-70""");
      Assert
        (Run (Env (F), Args ("Declared", "--input", "/in.json")) = 0,
         "it starts: " & F.Base.Console.Err_Text);
      declare
         State   : constant JSON.Value := Parsed (F.Base.Console.Out_Text);
         Initial : constant JSON.Value :=
           JSON.Member_Value (State, "initial_input");
      begin
         Assert
           (JSON.As_String (JSON.Member_Value (Initial, "task_id"))
            = "synapse-70"
            and then not JSON.Has_Member (Initial, "instructions"),
            "the string as task_id: " & F.Base.Console.Out_Text);
      end;
      declare
         G : aliased Fixture;
      begin
         Set_Up (G);
         Add_Declared (G);
         G.Files.Add_File
           ("/in.json", "{""task_id"": ""a-1"", ""instructions"": """"}");
         Assert
           (Run (Env (G), Args ("Declared", "--input", "/in.json")) = 0,
            "it starts: " & G.Base.Console.Err_Text);
         Assert
           (not JSON.Has_Member
                  (JSON.Member_Value
                     (Parsed (G.Base.Console.Out_Text), "initial_input"),
                   "instructions"),
            "an empty optional field is dropped: "
            & G.Base.Console.Out_Text);
      end;
   end Next_Input_Starts_With_The_Accepted_Input;

   --  A pipeline whose first step declares one required data field.
   Data_Pipeline : constant String :=
     "Pipeline Handed { Make [Harness => Claude, Prompt => ""Make."","
     & " Data => {""fields"": {""task_note"": {""type"": ""string"","
     & " ""required"": true, ""description"": ""The note.""}}}];"
     & " Use [Harness => Claude, Prompt => ""Use.""]; }";

   --  The code and the standard output and error of `next` for a result of
   --  Handed's first step.
   procedure Advance_Handed
     (Result : String; Code : out Exit_Code;
      Printed, Complained : out Ada.Strings.Unbounded.Unbounded_String)
   is
      F : aliased Fixture;
   begin
      Set_Up (F);
      F.Files.Add_File ("/defs/Handed.synapse", Data_Pipeline);
      Assert (Run (Env (F), Args ("Handed")) = 0, "a run starts");
      declare
         G : aliased Fixture;
      begin
         Set_Up (G);
         G.Files.Add_File ("/defs/Handed.synapse", Data_Pipeline);
         G.Files.Add_File ("/state.json", F.Base.Console.Out_Text);
         G.Files.Add_File ("/result.json", Result);
         Code :=
           Run (Env (G),
                Args ("Handed", "--state", "/state.json", "--result",
                      "/result.json"));
         Printed :=
           Ada.Strings.Unbounded.To_Unbounded_String
             (G.Base.Console.Out_Text);
         Complained :=
           Ada.Strings.Unbounded.To_Unbounded_String
             (G.Base.Console.Err_Text);
      end;
   end Advance_Handed;

   procedure Next_Refuses_Data_That_Breaks_The_Steps_Data
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      Code       : Exit_Code;
      Printed    : Unbounded_String;
      Complained : Unbounded_String;
   begin
      Advance_Handed
        ("{""outcome"":""Done"",""summary"":""made"","
         & """data"":{""note"":""x""}}",
         Code, Printed, Complained);
      Assert
        (Code = 1 and then To_String (Printed) = "",
         "refused with code 1 and no output: " & To_String (Printed));
      Assert
        (Has (To_String (Complained),
              "error: --result is not a valid result: ")
         and then Has (To_String (Complained),
                       "data.task_note: required field is missing")
         and then Has (To_String (Complained), "; ")
         and then Has (To_String (Complained), "data.note"),
         "every problem on one line: " & To_String (Complained));
   end Next_Refuses_Data_That_Breaks_The_Steps_Data;

   procedure Next_Accepts_Data_That_Matches_The_Steps_Data
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      Code       : Exit_Code;
      Printed    : Unbounded_String;
      Complained : Unbounded_String;
   begin
      Advance_Handed
        ("{""outcome"":""Done"",""summary"":""made"","
         & """data"":{""task_note"":""tasks/a""}}",
         Code, Printed, Complained);
      Assert
        (Code = 0
         and then Has (To_String (Printed), """current_step"":""Use""")
         and then Has (To_String (Printed), """task_note"":""tasks/a"""),
         "it goes on with the data: " & To_String (Complained)
         & To_String (Printed));
   end Next_Accepts_Data_That_Matches_The_Steps_Data;

   --  Review sends the run back to Develop once and twice more on a yes, then
   --  to Close once and once more on a yes, and else ends it.
   Bounded_Pipeline : constant String :=
     "Pipeline Bounded {"
     & " Develop [Harness => Claude, Prompt => ""Implement.""];"
     & " Review [Harness => Claude, Prompt => ""Review.""];"
     & " Close [Harness => Claude, Prompt => ""Close.""];"
     & " Review -> Develop [When => Changes_Requested, "
     & "Max_Iterations => 1, Max_Extensions => 2];"
     & " Review -> Close [When => Changes_Requested, "
     & "Max_Iterations => 1, Max_Extensions => 1];"
     & " Review -> End [When => Changes_Requested]; }";

   --  Work repeats while data.left falls, and once more on a yes.
   Falling_Pipeline : constant String :=
     "Pipeline Falling { Work [Harness => Claude, Prompt => ""Work."","
     & " Data => {""fields"": {""left"": {""type"": ""integer"", "
     & """required"": true, ""description"": ""What is left.""}}}];"
     & " Work -> Work [While_Decreasing => left, "
     & "Max_Extensions => 1]; }";

   procedure Add_Bounded (F : in out Fixture) is
   begin
      F.Files.Add_File ("/defs/Bounded.synapse", Bounded_Pipeline);
      F.Files.Add_File ("/defs/Falling.synapse", Falling_Pipeline);
   end Add_Bounded;

   --  `next` for State with --answer Answer, in a fresh environment, as each
   --  call is a new process.
   procedure Answer_By
     (Pipeline, State, Answer, Max_Steps : String;
      Printed, Complained : out Ada.Strings.Unbounded.Unbounded_String;
      Code : out Exit_Code)
   is
      use Ada.Strings.Unbounded;
      F : aliased Fixture;
   begin
      Set_Up (F);
      Add_Bounded (F);
      if Max_Steps /= "" then
         F.Base.Vars.Set ("SYNAPSE_PIPELINE_MAX_STEPS", Max_Steps);
      end if;
      F.Files.Add_File ("/state.json", State);
      Code :=
        Run
          (Env (F),
           Args (Pipeline, "--state", "/state.json", "--answer", Answer));
      Printed := To_Unbounded_String (F.Base.Console.Out_Text);
      Complained := To_Unbounded_String (F.Base.Console.Err_Text);
   end Answer_By;

   --  The state printed for State and the answer Answer.
   function Answered
     (Pipeline, State, Answer : String; Max_Steps : String := "")
      return String
   is
      use Ada.Strings.Unbounded;
      Printed, Complained : Unbounded_String;
      Code                : Exit_Code;
   begin
      Answer_By
        (Pipeline, State, Answer, Max_Steps, Printed, Complained, Code);
      Assert
        (Code = 0 and then To_String (Complained) = "",
         "an answer is taken: " & To_String (Complained));
      return To_String (Printed);
   end Answered;

   --  The member Key of State, as JSON; empty when the state has none.
   function Member_Text (State, Key : String) return String is
      Document : constant JSON.Value := Parsed (State);
   begin
      return
        (if JSON.Has_Member (Document, Key)
         then JSON.To_String (JSON.Member_Value (Document, Key)) else "");
   end Member_Text;

   function Question
     (Edge : String := "0"; From : String := "Review";
      To : String := "Develop"; Extension : String := "1";
      Max : String := "2") return String is
     ("{""edge"":" & Edge & ",""from"":""" & From & """,""to"":""" & To
      & """,""extension"":" & Extension & ",""max_extensions"":" & Max & "}");

   --  A state of Bounded asking at Current.
   function Asking_State
     (Fired   : String := "[1,0,0]";
      Asked   : String := Question;
      Current : String := "Review") return String is
     ("{""format"":""synapse-pipeline-state/v1"",""pipeline"":""Bounded"","
      & """status"":""asking"",""current_step"":""" & Current & ""","
      & """initial_input"":null,""previous_output"":"
      & Done ("Changes_Requested", "one left") & ",""fired"":" & Fired & ","
      & """steps_run"":4,""asking"":" & Asked & ",""failure"":null}");

   --  The state `next` prints once Bounded's first edge has fired its own
   --  time and its guard holds again.
   function Reached_The_Question return String is
      use Ada.Strings.Unbounded;
      Outcomes : constant Lists.Vector :=
        Args ("Done", "Changes_Requested", "Done", "Changes_Requested");
      State    : Unbounded_String;
   begin
      declare
         F : aliased Fixture;
      begin
         Set_Up (F);
         Add_Bounded (F);
         Assert (Run (Env (F), Args ("Bounded")) = 0, "a run starts");
         State := To_Unbounded_String (F.Base.Console.Out_Text);
      end;
      for Outcome of Outcomes loop
         declare
            F : aliased Fixture;
         begin
            Set_Up (F);
            Add_Bounded (F);
            F.Files.Add_File ("/state.json", To_String (State));
            F.Files.Add_File
              ("/result.json", Done (To_String (Outcome), "round"));
            Assert
              (Run (Env (F),
                    Args ("Bounded", "--state", "/state.json", "--result",
                          "/result.json")) = 0,
               "a step is advanced: " & F.Base.Console.Err_Text);
            State := To_Unbounded_String (F.Base.Console.Out_Text);
         end;
      end loop;
      return To_String (State);
   end Reached_The_Question;

   procedure A_Yes_Takes_The_Edge_Asked_About
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Asking : constant String := Reached_The_Question;
   begin
      Assert
        (Member_Text (Asking, "status") = """asking"""
         and then Member_Text (Asking, "asking") = Question,
         "a result past the limit prints the question: " & Asking);
      declare
         After : constant String := Answered ("Bounded", Asking, "yes");
      begin
         Assert
           (Member_Text (After, "status") = """running"""
            and then Member_Text (After, "current_step") = """Develop"""
            and then Member_Text (After, "fired") = "[2,0,0]"
            and then Member_Text (After, "steps_run") = "4"
            and then Member_Text (After, "asking") = "",
            "the edge is taken and counted: " & After);
      end;
   end A_Yes_Takes_The_Edge_Asked_About;

   procedure A_No_Goes_On_With_The_Edges_After
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      After : constant String := Answered ("Bounded", Asking_State, "no");
   begin
      Assert
        (Member_Text (After, "status") = """running"""
         and then Member_Text (After, "current_step") = """Close"""
         and then Member_Text (After, "fired") = "[1,1,0]",
         "the next edge is taken: " & After);
   end A_No_Goes_On_With_The_Edges_After;

   procedure An_Answer_May_Bring_A_Second_Question
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Second : constant String :=
        Answered ("Bounded", Asking_State (Fired => "[1,1,0]"), "no");
   begin
      Assert
        (Member_Text (Second, "status") = """asking"""
         and then Member_Text (Second, "current_step") = """Review"""
         and then Member_Text (Second, "asking") =
                  Question ("1", To => "Close", Max => "1")
         and then Member_Text (Second, "fired") = "[1,1,0]",
         "the later edge is asked about: " & Second);
      declare
         Last : constant String := Answered ("Bounded", Second, "no");
      begin
         Assert
           (Member_Text (Last, "status") = """completed"""
            and then Member_Text (Last, "fired") = "[1,1,1]",
            "and a second no takes the way to End: " & Last);
      end;
   end An_Answer_May_Bring_A_Second_Question;

   procedure An_Answer_Goes_With_A_State_From_Standard_Input
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Add_Bounded (F);
      F.Base.Console.Set_Stdin (Asking_State);
      Assert
        (Run (Env (F),
              Args ("Bounded", "--state", "-", "--answer", "yes")) = 0
         and then Has (F.Base.Console.Out_Text,
                       """current_step"":""Develop"""),
         "taken: " & F.Base.Console.Err_Text);
   end An_Answer_Goes_With_A_State_From_Standard_Input;

   procedure A_Yes_Is_Held_To_The_Ceiling (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Stopped : constant String :=
        Answered ("Bounded", Asking_State, "yes", Max_Steps => "4");
      Gone_On : constant String :=
        Answered ("Bounded", Asking_State, "yes", Max_Steps => "5");
   begin
      Assert
        (Member_Text (Stopped, "status") = """failed"""
         and then Has (Stopped, """kind"":""ceiling_reached"""),
         "the step a yes starts counts: " & Stopped);
      Assert
        (Member_Text (Gone_On, "status") = """running""",
         "below the ceiling it goes on: " & Gone_On);
   end A_Yes_Is_Held_To_The_Ceiling;

   procedure An_Answer_That_Cannot_Be_Used_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;

      procedure Refused
        (State, Said : String; Pipeline : String := "Bounded") is
      begin
         for Answer of Args ("yes", "no") loop
            declare
               Printed, Complained : Unbounded_String;
               Code                : Exit_Code;
            begin
               Answer_By
                 (Pipeline, State, To_String (Answer), "", Printed,
                  Complained, Code);
               Assert
                 (Code = 1 and then Length (Printed) = 0
                  and then Has (To_String (Complained), Said),
                  Said & ": " & To_String (Complained)
                  & To_String (Printed));
            end;
         end loop;
      end Refused;

      Unfit : constant String :=
        "error: --state asks a question that does not fit the pipeline: ";
      Idle  : constant String :=
        "error: the run is not asking about an edge, so there is nothing to "
        & "answer";
   begin
      Refused (Started, Idle, Pipeline => "Dev");
      Refused (Answered ("Bounded", Asking_State, "yes"), Idle);
      Refused
        (Answered
           ("Bounded",
            Asking_State
              (Fired => "[1,1,0]",
               Asked => Question ("1", To => "Close", Max => "1")),
            "no"),
         Idle);
      Refused
        (Asking_State (Asked => Question ("3")),
         Unfit & "edge 3 does not leave step 'Review'");
      Refused
        (Asking_State (Current => "Develop"),
         Unfit & "edge 0 does not leave step 'Develop'");
      Refused
        (Asking_State (Asked => Question (From => "Develop")),
         Unfit & "edge 0 starts at 'Review', not at 'Develop'");
      Refused
        (Asking_State (Asked => Question (To => "Close")),
         Unfit & "edge 0 leads to 'Develop', not to 'Close'");
      Refused
        (Asking_State (Asked => Question (Extension => "2")),
         Unfit & "the next extension of edge 0 is 1, not 2");
      Refused
        (Asking_State (Fired => "[2,0,0]"),
         Unfit & "the next extension of edge 0 is 2, not 1");
      Refused
        (Asking_State
           (Fired => "[3,0,0]",
            Asked => Question (Extension => "3", Max => "3")),
         Unfit & "extension 3 of edge 0 is over its limit of 2");
      Refused
        (Asking_State (Asked => Question (Max => "3")),
         Unfit & "edge 0 has 2 extensions, not 3");
      Refused
        (Asking_State (Asked => Question ("2", To => "End", Max => "1")),
         Unfit & "extension 1 of edge 2 is over its limit of 0");
      Refused ("not json", "error: --state is not a run state: ");
      Refused
        (Asking_State, "error: --state is a run of 'Bounded', not of 'Dev'",
         Pipeline => "Dev");
   end An_Answer_That_Cannot_Be_Used_Is_Refused;

   procedure A_Falling_Edges_Extensions_Are_Those_The_State_Counts
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;

      function State (Extensions : String) return String is
        ("{""format"":""synapse-pipeline-state/v1"",""pipeline"":""Falling"","
         & """status"":""asking"",""current_step"":""Work"","
         & """initial_input"":null,""previous_output"":"
         & "{""outcome"":""Done"",""summary"":""x"",""data"":{""left"":4}},"
         & """fired"":[5],""steps_run"":6,""last_values"":[4],"
         & Extensions
         & """asking"":"
         & Question ("0", From => "Work", To => "Work", Max => "1")
         & ",""failure"":null}");

      After : constant String := Answered ("Falling", State (""), "yes");
      Printed, Complained : Unbounded_String;
      Code                : Exit_Code;
   begin
      Assert
        (Member_Text (After, "status") = """running"""
         and then Member_Text (After, "fired") = "[6]"
         and then Member_Text (After, "extensions") = "[1]",
         "five firings use no extension, and the yes counts one: " & After);
      Answer_By
        ("Falling", State ("""extensions"":[1],"), "yes", "", Printed,
         Complained, Code);
      Assert
        (Code = 1 and then Length (Printed) = 0
         and then Has (To_String (Complained),
                       "the next extension of edge 0 is 2, not 1"),
         "one used is counted: " & To_String (Complained));
   end A_Falling_Edges_Extensions_Are_Those_The_State_Counts;

   procedure An_Answer_Is_Yes_Or_No_And_Goes_With_A_State_Alone
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;

      procedure Misused (Given : Lists.Vector; Label : String) is
      begin
         Assert (Run (Env (F), Given) = 2, Label);
      end Misused;
   begin
      Set_Up (F);
      Add_Bounded (F);
      F.Files.Add_File ("/s", Asking_State);
      F.Files.Add_File ("/r", Done ("Done", "x"));
      Misused (Args ("Bounded", "--answer", "yes"), "no state");
      Misused (Args ("Bounded", "--state", "/s", "--answer"), "no word");
      Misused
        (Args ("Bounded", "--state", "/s", "--answer", "yes", "--result",
               "/r"),
         "beside a result");
      Misused
        (Args ("Bounded", "--state", "/s", "--answer", "yes", "--input",
               "/r"),
         "beside an input");
      Misused
        (Args ("Bounded", "--state", "/s", "--answer", "yes", "--answer",
               "no"),
         "twice");
      Misused
        (Args ("Bounded", "--state", "/s", "--answer", "maybe"), "maybe");
      Misused (Args ("Bounded", "--state", "/s", "--answer", "Yes"), "Yes");
      Misused (Args ("Bounded", "--state", "/s", "--answer", "y"), "y");
      Assert
        (F.Base.Console.Out_Text = "",
         "nothing is printed: " & F.Base.Console.Out_Text);
   end An_Answer_Is_Yes_Or_No_And_Goes_With_A_State_Alone;

   --  `next` for State with --instructions Text, in a fresh environment.
   procedure Instruct_By
     (Pipeline, State, Text : String;
      Printed, Complained : out Ada.Strings.Unbounded.Unbounded_String;
      Code : out Exit_Code)
   is
      use Ada.Strings.Unbounded;
      F : aliased Fixture;
   begin
      Set_Up (F);
      Add_Bounded (F);
      F.Files.Add_File ("/state.json", State);
      Code :=
        Run
          (Env (F),
           Args (Pipeline, "--state", "/state.json", "--instructions", Text));
      Printed := To_Unbounded_String (F.Base.Console.Out_Text);
      Complained := To_Unbounded_String (F.Base.Console.Err_Text);
   end Instruct_By;

   --  The state of Asked once Implement has ended Blocked.
   function Asked_Before_The_Edge return String is
      use Ada.Strings.Unbounded;
      Begun   : Unbounded_String;
      Printed : Unbounded_String;
      Code    : Exit_Code;
   begin
      declare
         F : aliased Fixture;
      begin
         Set_Up (F);
         Add_Bounded (F);
         Assert (Run (Env (F), Args ("Asked")) = 0, "a run starts");
         Begun := To_Unbounded_String (F.Base.Console.Out_Text);
      end;
      Advance_By
        ("Asked", To_String (Begun), Done ("Blocked", "stuck"), "", Printed,
         Code);
      Assert (Code = 0, "Blocked is advanced: " & To_String (Printed));
      return To_String (Printed);
   end Asked_Before_The_Edge;

   procedure An_Ask_Question_Is_Answered_With_Take
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Asking : constant String := Asked_Before_The_Edge;
   begin
      Assert
        (Member_Text (Asking, "status") = """asking"""
         and then Member_Text (Asking, "asking") =
                  "{""edge"":0,""from"":""Implement"",""to"":""End"","
                  & """ask"":true}",
         "the question has ask and no extension members: " & Asking);
      declare
         After : constant String := Answered ("Asked", Asking, "take");
      begin
         Assert
           (Member_Text (After, "status") = """completed""",
            "take takes the edge to End: " & After);
      end;
   end An_Ask_Question_Is_Answered_With_Take;

   procedure Instructions_Go_On_At_The_Same_Step
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      Asking  : constant String := Asked_Before_The_Edge;
      Printed, Complained : Unbounded_String;
      Code    : Exit_Code;
   begin
      Instruct_By
        ("Asked", Asking, "use the branch", Printed, Complained, Code);
      declare
         After : constant String := To_String (Printed);
      begin
         Assert
           (Code = 0 and then Length (Complained) = 0
            and then Member_Text (After, "status") = """running"""
            and then Member_Text (After, "current_step") = """Implement"""
            and then Natural'Value (Member_Text (After, "steps_run")) + 1 =
                     Natural'Value (Member_Text (Asking, "steps_run"))
            and then Member_Text (After, "instructed") = "1"
            and then Member_Text (After, "asking") = "",
            "running at the same step, the visit not yet counted again: "
            & To_String (Complained) & After);
         Advance_By
           ("Asked", After, Done ("Done", "fixed"), "", Printed, Code);
         Assert
           (Code = 0
            and then Member_Text (To_String (Printed), "current_step") =
                     """Review""",
            "the next result routes on: " & To_String (Printed));
      end;
   end Instructions_Go_On_At_The_Same_Step;

   procedure An_Answer_The_Question_Does_Not_Take_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      Asking : constant String := Asked_Before_The_Edge;
      For_Ask : constant String :=
        "error: the run asks whether to take edge 0; answer it with "
        & "--answer take or --instructions <text>";
      For_Extension : constant String :=
        "error: the run asks about an extension of edge 0; answer it with "
        & "--answer yes or no";

      procedure Refused
        (Printed, Complained : Unbounded_String; Code : Exit_Code;
         Said : String) is
      begin
         Assert
           (Code = 1 and then Length (Printed) = 0
            and then To_String (Complained) = Said & LF,
            Said & ": " & To_String (Complained) & To_String (Printed));
      end Refused;

      Printed, Complained : Unbounded_String;
      Code                : Exit_Code;
   begin
      for Answer of Args ("yes", "no") loop
         Answer_By
           ("Asked", Asking, To_String (Answer), "", Printed, Complained,
            Code);
         Refused (Printed, Complained, Code, For_Ask);
      end loop;
      Answer_By
        ("Bounded", Asking_State, "take", "", Printed, Complained, Code);
      Refused (Printed, Complained, Code, For_Extension);
      Instruct_By
        ("Bounded", Asking_State, "go on", Printed, Complained, Code);
      Refused (Printed, Complained, Code, For_Extension);
   end An_Answer_The_Question_Does_Not_Take_Is_Refused;

   procedure Instructions_Go_With_A_State_Alone
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;

      procedure Misused (Given : Lists.Vector; Label : String) is
      begin
         Assert (Run (Env (F), Given) = 2, Label);
      end Misused;
   begin
      Set_Up (F);
      Add_Bounded (F);
      F.Files.Add_File ("/s", Asked_Before_The_Edge);
      F.Files.Add_File ("/r", Done ("Done", "x"));
      Misused (Args ("Asked", "--instructions", "go"), "no state");
      Misused
        (Args ("Asked", "--state", "/s", "--instructions"), "no text");
      Misused
        (Args ("Asked", "--state", "/s", "--instructions", "go",
               "--result", "/r"),
         "beside a result");
      Misused
        (Args ("Asked", "--state", "/s", "--instructions", "go",
               "--answer", "take"),
         "beside an answer");
      Misused
        (Args ("Asked", "--state", "/s", "--instructions", "go",
               "--instructions", "again"),
         "twice");
      Assert
        (F.Base.Console.Out_Text = "",
         "nothing is printed: " & F.Base.Console.Out_Text);
   end Instructions_Go_With_A_State_Alone;

   --  `next Caught` for State with --failure Failure, in a fresh
   --  environment, as each call is a new process.
   procedure Fail_By
     (State, Failure       : String;
      Printed, Complained  : out Ada.Strings.Unbounded.Unbounded_String;
      Code                 : out Exit_Code)
   is
      use Ada.Strings.Unbounded;
      F : aliased Fixture;
   begin
      Set_Up (F);
      F.Files.Add_File ("/state.json", State);
      F.Files.Add_File ("/failure.json", Failure);
      Code :=
        Run
          (Env (F),
           Args ("Caught", "--state", "/state.json", "--failure",
                 "/failure.json"));
      Printed := To_Unbounded_String (F.Base.Console.Out_Text);
      Complained := To_Unbounded_String (F.Base.Console.Err_Text);
   end Fail_By;

   --  The state a run of Caught starts in, at Build.
   function Caught_At_Build return String is
      F : aliased Fixture;
   begin
      Set_Up (F);
      Assert
        (Run (Env (F), Args ("Caught")) = 0,
         "a run starts: " & F.Base.Console.Err_Text);
      return F.Base.Console.Out_Text;
   end Caught_At_Build;

   --  The state printed for State and Failure, which must be taken.
   function Failed_With (State, Failure : String) return JSON.Value is
      use Ada.Strings.Unbounded;
      Printed, Complained : Unbounded_String;
      Code                : Exit_Code;
   begin
      Fail_By (State, Failure, Printed, Complained, Code);
      Assert
        (Code = 0 and then To_String (Complained) = "",
         "a failure is taken: " & To_String (Complained));
      return Parsed (To_String (Printed));
   end Failed_With;

   function Text_Of (Item : JSON.Value; Key : String) return String is
     (JSON.As_String (JSON.Member_Value (Item, Key)));

   procedure A_Failure_With_A_Handler_Goes_To_The_Handler
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Next   : constant JSON.Value :=
        Failed_With
          (Caught_At_Build,
           "{""kind"": ""execution_error"", ""message"": ""m""}");
   begin
      Assert
        (Text_Of (Next, "status") = "running"
         and then Text_Of (Next, "current_step") = "Diagnose",
         "running at the handler: " & JSON.To_String (Next));
      Assert
        (JSON.Has_Member (Next, "caught"), "it holds the failure caught");
      declare
         Held : constant JSON.Value := JSON.Member_Value (Next, "caught");
      begin
         Assert
           (Text_Of (Held, "kind") = "execution_error"
            and then Text_Of (Held, "step") = "Build"
            and then Text_Of (Held, "message") = "m"
            and then JSON.Kind_Of (JSON.Member_Value (Held, "child"))
                     = JSON.JSON_Null,
            "the failure caught: " & JSON.To_String (Held));
      end;
   end A_Failure_With_A_Handler_Goes_To_The_Handler;

   procedure A_Failure_Without_A_Handler_Fails_The_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      At_Ship : Unbounded_String;
      Code    : Exit_Code;
   begin
      Advance_By
        ("Caught", Caught_At_Build, Done ("Done", "built"), "", At_Ship,
         Code);
      Assert
        (Code = 0 and then Has (To_String (At_Ship), """Ship"""),
         "the run goes on to Ship: " & To_String (At_Ship));
      declare
         Next  : constant JSON.Value :=
           Failed_With
             (To_String (At_Ship),
              "{""kind"": ""execution_error"", ""message"": ""m""}");
         Cause : constant JSON.Value := JSON.Member_Value (Next, "failure");
      begin
         Assert
           (Text_Of (Next, "status") = "failed"
            and then Text_Of (Cause, "kind") = "execution_error"
            and then Text_Of (Cause, "step") = "Ship"
            and then Text_Of (Cause, "message") = "m"
            and then not JSON.Has_Member (Next, "caught"),
            "the run fails with that failure: " & JSON.To_String (Next));
      end;
   end A_Failure_Without_A_Handler_Fails_The_Run;

   procedure A_Guard_That_Fails_Goes_To_The_Handler
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      F       : aliased Fixture;
      Printed : Unbounded_String;
      Code    : Exit_Code;
   begin
      Set_Up (F);
      Assert
        (Run (Env (F), Args ("Guarded")) = 0,
         "a run starts: " & F.Base.Console.Err_Text);
      Advance_By
        ("Guarded", F.Base.Console.Out_Text, Done ("Done", "built"), "",
         Printed, Code);
      declare
         Next : constant JSON.Value := Parsed (To_String (Printed));
      begin
         Assert
           (Code = 0
            and then Text_Of (Next, "status") = "running"
            and then Text_Of (Next, "current_step") = "Diagnose",
            "running at the handler: " & To_String (Printed));
         Assert
           (JSON.Has_Member (Next, "caught")
            and then Text_Of (JSON.Member_Value (Next, "caught"), "kind")
                     = "execution_error"
            and then Text_Of (JSON.Member_Value (Next, "caught"), "step")
                     = "Build",
            "it holds the guard's failure: " & To_String (Printed));
      end;
   end A_Guard_That_Fails_Goes_To_The_Handler;

   procedure A_Quota_Failure_Is_Not_Caught (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Next : constant JSON.Value :=
        Failed_With
          (Caught_At_Build,
           "{""kind"": ""quota_exhausted"", ""message"": ""m""}");
   begin
      Assert
        (Text_Of (Next, "status") = "failed"
         and then Text_Of (JSON.Member_Value (Next, "failure"), "kind")
                  = "quota_exhausted",
         "the run fails: " & JSON.To_String (Next));
   end A_Quota_Failure_Is_Not_Caught;

   procedure A_Failed_Child_Is_Held_In_The_Caught_Failure
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Next : constant JSON.Value :=
        Failed_With
          (Caught_At_Build,
           "{""kind"": ""execution_error"", ""message"": ""m"", "
           & """child"": ""exec-x""}");
   begin
      Assert
        (Text_Of (JSON.Member_Value (Next, "caught"), "child") = "exec-x",
         "caught.child: " & JSON.To_String (Next));
   end A_Failed_Child_Is_Held_In_The_Caught_Failure;

   procedure A_Failure_That_Cannot_Be_Used_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      Printed, Complained : Unbounded_String;
      Code                : Exit_Code;
   begin
      Fail_By
        (Caught_At_Build, "{""kind"": ""nope"", ""message"": ""m""}",
         Printed, Complained, Code);
      Assert
        (Code = 1 and then Length (Printed) = 0
         and then To_String (Complained)
                  = "error: --failure is not a failure: 'nope' is not a "
                    & "kind of failure" & LF,
         "an unknown kind: " & To_String (Complained));
      Fail_By
        (Caught_At_Build, "{""kind"": ""execution_error""}", Printed,
         Complained, Code);
      Assert
        (Code = 1 and then Length (Printed) = 0
         and then Has (To_String (Complained),
                       "error: --failure is not a failure: "),
         "no message: " & To_String (Complained));
      declare
         Bounded : constant String := Asking_State (Current => "Build");
         At_Name : constant Natural :=
           Ada.Strings.Fixed.Index (Bounded, "Bounded");
      begin
         Fail_By
           (Ada.Strings.Fixed.Replace_Slice
              (Bounded, At_Name, At_Name + 6, "Caught"),
            "{""kind"": ""execution_error"", ""message"": ""m""}", Printed,
            Complained, Code);
      end;
      Assert
        (Code = 1 and then Length (Printed) = 0
         and then Has (To_String (Complained),
                       "the run is asking about an edge, so there is no "
                       & "step to give a result for"),
         "a state that is asking: " & To_String (Complained));
   end A_Failure_That_Cannot_Be_Used_Is_Refused;

   procedure A_Failure_Goes_With_A_State_Alone (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      F.Files.Add_File ("/s", Caught_At_Build);
      F.Files.Add_File
        ("/f", "{""kind"":""execution_error"",""message"":""m""}");
      F.Files.Add_File ("/r", Done ("Done", "x"));
      Assert
        (Run (Env (F), Args ("Caught", "--failure", "/f")) = 2, "no state");
      Assert
        (Run
           (Env (F),
            Args ("Caught", "--state", "/s", "--failure", "/f", "--result",
                  "/r")) = 2,
         "beside a result");
      Assert
        (Run
           (Env (F),
            Args ("Caught", "--state", "/s", "--failure", "/f", "--answer",
                  "yes")) = 2,
         "beside an answer");
      Assert
        (Run
           (Env (F),
            Args ("Caught", "--state", "-", "--failure", "-")) = 2,
         "both from standard input");
      Assert
        (F.Base.Console.Out_Text = "",
         "nothing is printed: " & F.Base.Console.Out_Text);
   end A_Failure_Goes_With_A_State_Alone;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Commands.Next");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T,
         A_Result_Off_The_Declared_Outcomes_Is_An_Error_And_No_Output'Access,
         "A result off the declared outcomes is an error and no output");
      Register_Routine
        (T, It_Takes_An_Input_Or_A_State_And_Result'Access,
         "It takes a pipeline and either an input or a state and result");
      Register_Routine
        (T, A_Run_Starts_At_The_First_Step_With_Its_Input'Access,
         "A run starts at the first step with its input");
      Register_Routine
        (T, Going_Round_The_Loop_Ends_As_A_Run_Does'Access,
         "Going round the loop ends as a run does");
      Register_Routine
        (T, Anything_It_Cannot_Use_Is_One_Error_And_No_Output'Access,
         "Anything it cannot use is one error and no output");
      Register_Routine
        (T, A_Result_For_A_State_That_Is_Asking_Is_Refused'Access,
         "A result for a state that is asking is refused");
      Register_Routine
        (T, A_Yes_Takes_The_Edge_Asked_About'Access,
         "A yes takes the edge asked about");
      Register_Routine
        (T, A_No_Goes_On_With_The_Edges_After'Access,
         "A no goes on with the edges after");
      Register_Routine
        (T, An_Answer_May_Bring_A_Second_Question'Access,
         "An answer may bring a second question");
      Register_Routine
        (T, An_Answer_Goes_With_A_State_From_Standard_Input'Access,
         "An answer goes with a state from standard input");
      Register_Routine
        (T, A_Yes_Is_Held_To_The_Ceiling'Access,
         "A yes is held to the step ceiling");
      Register_Routine
        (T, An_Answer_That_Cannot_Be_Used_Is_Refused'Access,
         "An answer that cannot be used is refused");
      Register_Routine
        (T, A_Falling_Edges_Extensions_Are_Those_The_State_Counts'Access,
         "A falling edge's extensions are those the state counts");
      Register_Routine
        (T, An_Answer_Is_Yes_Or_No_And_Goes_With_A_State_Alone'Access,
         "An answer is yes or no and goes with a state alone");
      Register_Routine
        (T, An_Ask_Question_Is_Answered_With_Take'Access,
         "An Ask question is answered with take");
      Register_Routine
        (T, Instructions_Go_On_At_The_Same_Step'Access,
         "Instructions go on at the same step");
      Register_Routine
        (T, An_Answer_The_Question_Does_Not_Take_Is_Refused'Access,
         "An answer the question does not take is refused");
      Register_Routine
        (T, Instructions_Go_With_A_State_Alone'Access,
         "Instructions go with a state alone");
      Register_Routine
        (T, A_Run_That_Reaches_The_Ceiling_Is_A_Failed_State'Access,
         "A run that reaches the ceiling is a failed state");
      Register_Routine
        (T, Without_A_Limit_No_State_Is_Over_It'Access,
         "Without a limit no state is over it");
      Register_Routine
        (T, Next_Is_In_The_Usage'Access, "Next is in the usage");
      Register_Routine
        (T, A_Failure_With_A_Handler_Goes_To_The_Handler'Access,
         "A failure with a handler goes to the handler");
      Register_Routine
        (T, A_Failure_Without_A_Handler_Fails_The_Run'Access,
         "A failure without a handler fails the run");
      Register_Routine
        (T, A_Guard_That_Fails_Goes_To_The_Handler'Access,
         "A guard that fails goes to the handler");
      Register_Routine
        (T, A_Quota_Failure_Is_Not_Caught'Access,
         "A quota failure is not caught");
      Register_Routine
        (T, A_Failed_Child_Is_Held_In_The_Caught_Failure'Access,
         "A failed child is held in the caught failure");
      Register_Routine
        (T, A_Failure_That_Cannot_Be_Used_Is_Refused'Access,
         "A failure that cannot be used is refused");
      Register_Routine
        (T, A_Failure_Goes_With_A_State_Alone'Access,
         "A failure goes with a state alone");
      Register_Routine
        (T, Next_Input_Refuses_A_Bad_Input'Access,
         "next --input refuses a bad input with code 2");
      Register_Routine
        (T, Next_Input_Starts_With_The_Accepted_Input'Access,
         "next --input starts with the accepted input");
      Register_Routine
        (T, Next_Refuses_Data_That_Breaks_The_Steps_Data'Access,
         "next refuses a result whose data breaks the step's Data");
      Register_Routine
        (T, Next_Accepts_Data_That_Matches_The_Steps_Data'Access,
         "next accepts a result whose data matches the step's Data");
   end Register_Tests;

end Synapse.Pipeline.Commands.Next.Tests;
