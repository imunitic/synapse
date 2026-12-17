with Ada.Containers.Vectors;
with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Fake_Process;
with Synapse.Pipeline.Fake_Registry;
with Synapse.Pipeline.Fake_Terminal;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Session_Process;
with Synapse.Pipeline.Terminal_Process;
with Synapse.Pipeline.Test_Environment;

package body Synapse.Pipeline.Commands.Run.Tests is

   use AUnit.Assertions;
   use Synapse.Pipeline.Test_Environment;
   use Ada.Strings.Unbounded;
   use type Registry_Store.Create_Result;
   use type Fake_Terminal.Input_Use_Vectors.Vector;

   package JSON renames Synapse.Core.JSON;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function Done (Outcome, Summary : String) return String is
     ("{""outcome"":""" & Outcome & """,""summary"":""" & Summary
      & """,""data"":{}}");

   --  A development pipeline, and a script that goes round it once.
   procedure Set_Up (F : in out Fixture; Script : String) is
   begin
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_PATH", "/defs");
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_RUNNER", "scripted");
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_SCRIPT", "/answers.json");
      F.Files.Add_File
        ("/defs/Dev.synapse",
         "Pipeline Dev {"
         & " Develop [Harness => Claude, Prompt => ""Implement.""];"
         & " Review [Harness => Codex, Prompt => ""Review.""];"
         & " Review -> Develop [When => Changes_Requested, "
         & "Max_Iterations => 3]; }");
      F.Files.Add_File ("/answers.json", Script);
   end Set_Up;

   Round_Once : constant String :=
     "{""Develop"":[" & Done ("Done", "first") & "," & Done ("Done", "second")
     & "],""Review"":[" & Done ("Changes_Requested", "two issues") & ","
     & Done ("Approved", "looks good") & "]}";

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   function Progress_Lines (Text : String) return Natural is
      Count : Natural := 0;
   begin
      for C of Text loop
         if C = Character'Val (10) then
            Count := Count + 1;
         end if;
      end loop;
      return Count;
   end Progress_Lines;

   LF : constant Character := Character'Val (10);

   --  Text, what a run wrote on standard error, without the lines of its
   --  progress that a run without a terminal adds: `run <id>` and
   --  `step <Step> (<harness>, <model>)`. What is left is what every run
   --  writes: a line for each finished step, warnings and errors.
   function Finished (Text : String) return String is
      Kept  : Unbounded_String;
      First : Positive := Text'First;

      function Is_Progress (Line : String) return Boolean is
        ((Line'Length > 4
          and then Line (Line'First .. Line'First + 3) = "run ")
         or else
           (Line'Length > 5
            and then Line (Line'First .. Line'First + 4) = "step "
            and then Ada.Strings.Fixed.Index (Line, " (") > 0
            and then Ada.Strings.Fixed.Index (Line, ":") = 0));
   begin
      for I in Text'Range loop
         if Text (I) = LF then
            if not Is_Progress (Text (First .. I - 1)) then
               Append (Kept, Text (First .. I));
            end if;
            First := I + 1;
         end if;
      end loop;
      if First <= Text'Last then
         Append (Kept, Text (First .. Text'Last));
      end if;
      return To_String (Kept);
   end Finished;

   --  A child run's process that ends at once, as completed: it writes the
   --  child's summary for the id it was started with, since that id is
   --  drawn. Each command line it was given is kept, joined with spaces.
   type Child_Process
     (Registry : not null access Fake_Registry.Fake_Registry)
   is limited new Session_Process.Process with record
      Started : Fake_Registry.Texts.Vector;
   end record;

   overriding
   function Run
     (P       : in out Child_Process;
      Request : Session_Process.Process_Request)
      return Session_Process.Process_Outcome;

   overriding
   function Run
     (P       : in out Child_Process;
      Request : Session_Process.Process_Request)
      return Session_Process.Process_Outcome
   is
      Line : Unbounded_String := Request.Program;
      Id   : Unbounded_String;
   begin
      for I in Request.Arguments.First_Index .. Request.Arguments.Last_Index
      loop
         Append (Line, " " & Request.Arguments (I));
         if To_String (Request.Arguments (I)) = "--id"
           and then I < Request.Arguments.Last_Index
         then
            Id := Request.Arguments (I + 1);
         end if;
      end loop;
      P.Started.Append (To_String (Line));
      if P.Registry.Create (To_String (Id)) = Registry_Store.Created
        and then P.Registry.Replace_Summary
                   (To_String (Id),
                    "{""status"": ""completed"", ""state"": "
                    & "{""previous_output"": {""outcome"": ""Done"", "
                    & """summary"": ""ok"", ""data"": {}}, "
                    & """failure"": null}}")
      then
         return Fake_Process.Exited ("", 0);
      end if;
      return Fake_Process.Exited ("", 1);
   end Run;

   procedure A_Pipeline_Is_Run_To_Its_End (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      Assert (Run (Env (F), Args ("Dev")) = 0, "it completes");
      Assert
        (F.Base.Console.Out_Text =
         "{""outcome"":""Approved"",""summary"":""looks good"",""data"":{}}"
         & LF,
         "the last step's result is the output: " & F.Base.Console.Out_Text);
      Assert
        (Finished (F.Base.Console.Err_Text) =
         "step Develop: Done -> Review" & LF
         & "step Review: Changes_Requested -> Develop" & LF
         & "step Develop: Done -> Review" & LF
         & "step Review: Approved -> done" & LF,
         "one line a step, going round the loop once: "
         & F.Base.Console.Err_Text);
   end A_Pipeline_Is_Run_To_Its_End;

   procedure A_Failed_Run_Says_Where_And_Why (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up
        (F,
         "{""Develop"":[" & Done ("Done", "ok") & "],""Review"":["
         & "{""fail"":""quota_exhausted"",""message"":""limit reached"","
         & """reset"":""09:00""}]}");
      Assert (Run (Env (F), Args ("Dev")) = 1, "it fails");
      Assert (F.Base.Console.Out_Text = "", "with nothing on standard output");
      Assert
        (Has (F.Base.Console.Err_Text, "step Develop: Done -> Review" & LF)
         and then Has
                    (F.Base.Console.Err_Text,
                     "error: step Review failed: quota_exhausted: limit "
                     & "reached (resets at 09:00)"),
         "the step that finished, then why the next failed: "
         & F.Base.Console.Err_Text);
   end A_Failed_Run_Says_Where_And_Why;

   procedure A_Script_That_Runs_Out_Fails_The_Run (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up
        (F,
         "{""Develop"":[" & Done ("Done", "ok") & "],""Review"":["
         & Done ("Changes_Requested", "again") & "]}");
      Assert (Run (Env (F), Args ("Dev")) = 1, "it fails");
      Assert
        (Has
           (F.Base.Console.Err_Text,
            "error: step Develop failed: execution_error: the script has no "
            & "more answers for step 'Develop'"),
         "going back to Develop finds its answers used up: "
         & F.Base.Console.Err_Text);
   end A_Script_That_Runs_Out_Fails_The_Run;

   procedure A_Pipeline_That_Cannot_Run_Is_Refused_Before_Any_Session
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Files.Add_File
        ("/defs/Bad.synapse",
         "Pipeline Bad { A [Harness => Claude, Colour => Red]; }");
      Assert (Run (Env (F), Args ("Bad")) = 1, "refused");
      Assert
        (Has (F.Base.Console.Err_Text, "unknown attribute 'Colour'")
         and then Has (F.Base.Console.Err_Text, "no instructions")
         and then not Has (F.Base.Console.Err_Text, "step A:")
         and then F.Base.Console.Out_Text = "",
         "every problem, and no step run: " & F.Base.Console.Err_Text);
      Assert (Run (Env (F), Args ("Nope")) = 1, "an unknown pipeline");
   end A_Pipeline_That_Cannot_Run_Is_Refused_Before_Any_Session;

   procedure A_Broken_Definition_Elsewhere_Is_Only_A_Warning
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Files.Add_File ("/defs/Broken.synapse", "Agent Broken [Prompt => ];");
      Assert (Run (Env (F), Args ("Dev")) = 0, "the run goes ahead");
      Assert
        (Has
           (F.Base.Console.Err_Text,
            "warning: /defs/Broken.synapse:1:25: expected a value"),
         "and the warning is given");
   end A_Broken_Definition_Elsewhere_Is_Only_A_Warning;

   procedure Interactive_Starts_Each_Harness_On_The_Terminal
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_RUNNER", "process");
      F.Base.Vars.Set ("HOME", "/home/u");
      F.Terminal.Refusal := To_Unbounded_String ("'claude' was not found");
      Assert
        (Run (Env (F), Args ("Dev", "--interactive")) = 1,
         "no harness answers");
      Assert
        (Natural (F.Terminal.Requests.Length) = 1
         and then F.Sessions.Requests.Is_Empty
         and then Has (F.Base.Console.Err_Text, "cannot run Claude"),
         "the first step was started on the terminal, not as a process: "
         & F.Base.Console.Err_Text);
      Assert
        (Run (Env (F), Args ("Dev", "--interactive", "--interactive")) = 2
         and then Run (Env (F), Args ("--interactive")) = 2,
         "the flag is given once, with a pipeline");
   end Interactive_Starts_Each_Harness_On_The_Terminal;

   procedure Interactive_Needs_The_Process_Runner
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      Assert
        (Run (Env (F), Args ("Dev", "--interactive")) = 1
         and then Has
                    (F.Base.Console.Err_Text,
                     "--interactive needs the process runner")
         and then F.Terminal.Requests.Is_Empty,
         "a scripted run has no terminal to use: " & F.Base.Console.Err_Text);
   end Interactive_Needs_The_Process_Runner;

   procedure The_Runner_Must_Be_Available (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_RUNNER", "process");
      Assert (Run (Env (F), Args ("Dev")) = 1, "no harness answers");
      Assert
        (Natural (F.Sessions.Requests.Length) = 1
         and then To_String (F.Sessions.Requests (1).Program) = "claude"
         and then Has (F.Base.Console.Err_Text, "cannot run Claude"),
         "the first step was started as its harness: "
         & F.Base.Console.Err_Text);
      F.Base.Console.Clear;
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_RUNNER", "scripted");
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_SCRIPT", "/missing.json");
      Assert (Run (Env (F), Args ("Dev")) = 1, "a script that is not there");
      Assert
        (Has
           (F.Base.Console.Err_Text,
            "script /missing.json cannot be read"),
         "is named");
      F.Base.Console.Clear;
      F.Files.Add_File ("/bad.json", "{""Develop"": 3}");
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_SCRIPT", "/bad.json");
      Assert (Run (Env (F), Args ("Dev")) = 1, "a script that is wrong");
      Assert
        (Has
           (F.Base.Console.Err_Text,
            "script.Develop: expected a list of answers"),
         "says where");
   end The_Runner_Must_Be_Available;

   procedure A_Setting_That_Is_Wrong_Stops_The_Run_At_Once
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_TIMEOUT", "soon");
      Assert (Run (Env (F), Args ("Dev")) = 1, "it stops");
      Assert
        (Has (F.Base.Console.Err_Text, "SYNAPSE_PIPELINE_TIMEOUT is 'soon'")
         and then Progress_Lines (F.Base.Console.Err_Text) = 1,
         "with only that said: " & F.Base.Console.Err_Text);
   end A_Setting_That_Is_Wrong_Stops_The_Run_At_Once;

   procedure The_Input_Is_Read_From_A_File_Or_Standard_Input
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Files.Add_File ("/in.json", "{""task"": ""x""}");
      Assert
        (Run (Env (F), Args ("Dev", "--input", "/in.json")) = 0,
         "from a file");
      Assert
        (Run (Env (F), Args ("--input", "/in.json", "Dev")) = 0,
         "the option may come first");
      declare
         G : aliased Fixture;
      begin
         Set_Up (G, Round_Once);
         G.Base.Console.Set_Stdin ("{""task"": ""y""}");
         Assert
           (Run (Env (G), Args ("Dev", "--input", "-")) = 0,
            "from standard input");
      end;
      F.Base.Console.Clear;
      Assert
        (Run (Env (F), Args ("Dev", "--input", "/nope.json")) = 1
         and then Has
                    (F.Base.Console.Err_Text,
                     "--input /nope.json cannot be read"),
         "a file that is not there");
      F.Base.Console.Clear;
      F.Files.Add_File ("/junk.json", "{""task"":");
      Assert
        (Run (Env (F), Args ("Dev", "--input", "/junk.json")) = 1
         and then Has (F.Base.Console.Err_Text, "is not JSON"),
         "a file that is not JSON");
   end The_Input_Is_Read_From_A_File_Or_Standard_Input;

   --  A pipeline that declares its input: a required task id in a set
   --  shape, and optional instructions.
   procedure Add_Declared (F : in out Fixture) is
   begin
      F.Files.Add_File
        ("/defs/Declared.synapse",
         "Pipeline Declared [Input => {""fields"": {"
         & """task_id"": {""type"": ""string"", ""required"": true, "
         & """pattern"": ""^[a-z]+-[0-9]+$"", "
         & """description"": ""The task to implement.""}, "
         & """instructions"": {""type"": ""string"", "
         & """description"": ""Extra requirements.""}}}] "
         & "{ Develop [Harness => Claude, Prompt => ""Implement.""]; }");
   end Add_Declared;

   procedure A_Missing_Required_Field_Is_Refused_With_No_Record
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      Add_Declared (F);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_RUNNER", "process");
      F.Files.Add_File ("/in.json", "{""instructions"": ""be quick""}");
      Assert
        (Run (Env (F), Args ("Declared", "--input", "/in.json")) = 2,
         "refused with code 2: " & F.Base.Console.Err_Text);
      Assert
        (F.Base.Console.Err_Text =
         "error: input.task_id: required field is missing" & LF,
         "the problem, and nothing else: " & F.Base.Console.Err_Text);
      Assert (F.Base.Console.Out_Text = "", "nothing on standard output");
      Assert
        (F.Registry.Held.Is_Empty and then F.Sessions.Requests.Is_Empty,
         "no record and no session");
      F.Base.Console.Clear;
      Assert
        (Run (Env (F), Args ("Declared")) = 2
         and then Has
                    (F.Base.Console.Err_Text,
                     "error: input.task_id: required field is missing"),
         "no input at all is checked as {}: " & F.Base.Console.Err_Text);
   end A_Missing_Required_Field_Is_Refused_With_No_Record;

   procedure An_Unknown_Field_Is_Refused (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      Add_Declared (F);
      F.Files.Add_File
        ("/in.json", "{""task_id"": ""synapse-1"", ""task"": ""x""}");
      Assert
        (Run (Env (F), Args ("Declared", "--input", "/in.json")) = 2,
         "refused");
      Assert
        (F.Base.Console.Err_Text = "error: input.task: unknown field" & LF,
         "names the field: " & F.Base.Console.Err_Text);
   end An_Unknown_Field_Is_Refused;

   procedure A_Plain_String_Becomes_The_One_Required_Field
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      Add_Declared (F);
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_RUNNER", "process");
      F.Files.Add_File ("/in.json", """synapse-70""");
      Assert
        (Run (Env (F), Args ("Declared", "--input", "/in.json")) = 1,
         "accepted, then fails as no harness answers: "
         & F.Base.Console.Err_Text);
      Assert
        (Natural (F.Sessions.Requests.Length) = 1
         and then Has
                    (To_String (F.Sessions.Requests (1).Standard_Input),
                     "- task_id: synapse-70" & LF
                     & "  The task to implement." & LF
                     & "- instructions: (not given)"),
         "the step is started with the string as task_id: "
         & To_String (F.Sessions.Requests (1).Standard_Input));
   end A_Plain_String_Becomes_The_One_Required_Field;

   procedure Every_Input_Problem_Is_Reported (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      Add_Declared (F);
      F.Files.Add_File
        ("/in.json",
         "{""task_id"": ""Not A Task"", ""instructions"": 3, ""x"": 1}");
      Assert
        (Run (Env (F), Args ("Declared", "--input", "/in.json")) = 2,
         "refused");
      Assert
        (Has (F.Base.Console.Err_Text, "error: input.x: unknown field" & LF)
         and then Has
                    (F.Base.Console.Err_Text,
                     "error: input.task_id: does not match required pattern"
                     & LF)
         and then Has
                    (F.Base.Console.Err_Text,
                     "error: input.instructions: expected string" & LF)
         and then Progress_Lines (F.Base.Console.Err_Text) = 3,
         "one line a problem: " & F.Base.Console.Err_Text);
   end Every_Input_Problem_Is_Reported;

   procedure A_Pipeline_Without_Input_Runs_Any_Input
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_RUNNER", "process");
      F.Files.Add_File ("/in.json", "[1, ""two""]");
      Assert
        (Run (Env (F), Args ("Dev", "--input", "/in.json")) = 1,
         "it is not refused, it fails as no harness answers: "
         & F.Base.Console.Err_Text);
      Assert
        (Natural (F.Sessions.Requests.Length) = 1
         and then Has
                    (To_String (F.Sessions.Requests (1).Standard_Input),
                     "[1,""two""]"),
         "the step gets the input as it is: "
         & To_String (F.Sessions.Requests (1).Standard_Input));
   end A_Pipeline_Without_Input_Runs_Any_Input;

   procedure A_Run_Is_Offered_To_Introspection (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Assert (Run (Env (F), Args ("Dev")) = 0, "it completes");
      Assert
        (Has (To_String (F.Inspector.Endpoint), "/work/pipelines/exec-")
         and then Has (To_String (F.Inspector.Endpoint), ".fake"),
         "it listened where the transport puts a run: "
         & To_String (F.Inspector.Endpoint));
      Assert (F.Inspector.Closed, "and stopped when the run was done");
      Assert
        (Finished (F.Base.Console.Err_Text) =
         "step Develop: Done -> Review" & LF
         & "step Review: Changes_Requested -> Develop" & LF
         & "step Develop: Done -> Review" & LF
         & "step Review: Approved -> done" & LF,
         "with the run's output as it always is");
   end A_Run_Is_Offered_To_Introspection;

   procedure A_Run_With_Only_A_Home_Is_Recorded_In_The_Default_Root
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("HOME", "/home/u");
      Assert (Run (Env (F), Args ("Dev")) = 0, "it completes");
      Assert
        (To_String (F.Registry.Work) = "/home/u/.cache/synapse/work",
         "it is recorded under the default root: "
         & To_String (F.Registry.Work));
      Assert
        (Has
           (To_String (F.Inspector.Endpoint),
            "/home/u/.cache/synapse/work/pipelines/exec-"),
         "and listens where the transport puts a run there");
   end A_Run_With_Only_A_Home_Is_Recorded_In_The_Default_Root;

   procedure A_Run_Is_Recorded_In_The_Registry (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Assert (Run (Env (F), Args ("Dev")) = 0, "it completes");
      Assert
        (To_String (F.Registry.Work) = "/work",
         "the registry was told where the work is kept");
      Assert
        (Natural (F.Registry.Held.Length) = 1,
         "one execution was recorded");
      declare
         Id      : constant String := To_String (F.Registry.Ids.First_Element);
         Summary : constant Registry_Store.Maybe_Content :=
           F.Registry.Read_Summary (Id);
         Events  : constant Registry_Store.Maybe_Content :=
           F.Registry.Read_Events (Id);
      begin
         Assert
           (Summary.Found
            and then Has
                       (To_String (Summary.Value), """status"":""completed"""),
            "its summary says it completed");
         Assert
           (Events.Found
            and then Has (To_String (Events.Value), """kind"":""run.started""")
            and then Has
              (To_String (Events.Value), """kind"":""run.completed"""),
            "and its events run from the start to the end");
         Assert
           (F.Registry.Read_Description (Id).Found
            and then Has
              (To_String (F.Registry.Read_Description (Id).Value),
               """name"":""Dev"""),
            "and the pipeline it ran is described");
         Assert
           (F.Registry.Read_Definition (Id, "synapse-pipeline/Dev.synapse")
              .Found
            and then Has
              (To_String
                 (F.Registry.Read_Definition
                    (Id, "synapse-pipeline/Dev.synapse").Value),
               "Pipeline Dev {"),
            "and the file it was loaded from is kept as it was");
      end;
   end A_Run_Is_Recorded_In_The_Registry;

   --  The output the only recorded execution of F keeps as Name, empty when
   --  it keeps none.
   function Output_Of (F : Fixture; Name : String) return String is
      Id   : constant String := To_String (F.Registry.Ids.First_Element);
      Kept : constant Registry_Store.Maybe_Content :=
        F.Registry.Read_Output (Id, Name);
   begin
      return (if Kept.Found then To_String (Kept.Value) else "");
   end Output_Of;

   function Outputs_Kept (F : Fixture) return Natural is
     (Natural
        (F.Registry.Held (To_String (F.Registry.Ids.First_Element))
           .Outputs.Length));

   procedure Each_Visit_Keeps_Its_Output (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up
        (F,
         "{""Develop"":[" & Done ("Done", "built") & "],""Review"":["
         & Done ("Approved", "looks good") & "]}");
      F.Files.Add_File
        ("/defs/Two.synapse",
         "Pipeline Two {"
         & " Develop [Harness => Claude, Prompt => ""Implement.""];"
         & " Review [Harness => Codex, Prompt => ""Review.""]; }");
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Assert (Run (Env (F), Args ("Two")) = 0, "it completes");
      Assert
        (Output_Of (F, "1-Develop-1.json") = Done ("Done", "built"),
         "the first visit keeps what it reported: "
         & Output_Of (F, "1-Develop-1.json"));
      Assert
        (Output_Of (F, "2-Review-1.json") = Done ("Approved", "looks good"),
         "and so does the second: " & Output_Of (F, "2-Review-1.json"));
      Assert (Outputs_Kept (F) = 2, "and nothing else is kept");
      declare
         Events : constant String :=
           To_String
             (F.Registry.Read_Events
                (To_String (F.Registry.Ids.First_Element)).Value);
      begin
         Assert
           (Has
              (Events, """detail"":{""outcome"":""Done"",""next"":""Review""}")
            and then Has
              (Events, """detail"":{""outcome"":""Approved"",""next"":""""}"),
            "the step.finished events still hold only outcome and next: "
            & Events);
      end;
   end Each_Visit_Keeps_Its_Output;

   procedure Only_The_Accepted_Try_Keeps_Its_Output
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up
        (F,
         "{""Develop"":[" & Done ("Nope", "wrong word") & ","
         & Done ("Done", "right word") & "]}");
      F.Files.Add_File
        ("/defs/Retry.synapse",
         "Pipeline Retry {"
         & " Develop [Harness => Claude, Prompt => ""Implement."","
         & " Outcomes => {""Done"": ""It is done.""}, Retries => 1]; }");
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Assert (Run (Env (F), Args ("Retry")) = 0, "the retry completes it");
      Assert
        (Output_Of (F, "1-Develop-2.json") = Done ("Done", "right word"),
         "the try the run routed on is kept: "
         & Output_Of (F, "1-Develop-2.json"));
      Assert (Outputs_Kept (F) = 1, "and the refused try is not");
   end Only_The_Accepted_Try_Keeps_Its_Output;

   procedure A_Failed_Step_Keeps_No_Output (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up
        (F,
         "{""Develop"":[{""fail"":""quota_exhausted"","
         & """message"":""limit reached""}]}");
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Assert (Run (Env (F), Args ("Dev")) = 1, "it fails");
      Assert (Outputs_Kept (F) = 0, "and keeps no output");
   end A_Failed_Step_Keeps_No_Output;

   procedure A_Registry_That_Fails_Leaves_The_Run_As_It_Was
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Expected : constant String :=
        "step Develop: Done -> Review" & LF
        & "step Review: Changes_Requested -> Develop" & LF
        & "step Develop: Done -> Review" & LF
        & "step Review: Approved -> done" & LF;
   begin
      declare
         F : aliased Fixture;
      begin
         Set_Up (F, Round_Once);
         F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
         F.Registry.Fail (Fake_Registry.Create_Op);
         Assert
           (Run (Env (F), Args ("Dev")) = 0
            and then Finished (F.Base.Console.Err_Text) = Expected,
            "a directory that cannot be made changes nothing");
         Assert (F.Registry.Held.Is_Empty, "and nothing was recorded");
      end;
      declare
         F : aliased Fixture;
      begin
         Set_Up (F, Round_Once);
         F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
         F.Registry.Fail (Fake_Registry.Replace_Op);
         F.Registry.Fail (Fake_Registry.Append_Op);
         F.Registry.Fail (Fake_Registry.Transcript_Op);
         Assert
           (Run (Env (F), Args ("Dev")) = 0
            and then Finished (F.Base.Console.Err_Text) = Expected,
            "writes that cannot be made change nothing");
      end;
   end A_Registry_That_Fails_Leaves_The_Run_As_It_Was;

   procedure Without_A_Work_Directory_There_Is_Nowhere_To_Listen
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      Assert (Run (Env (F), Args ("Dev")) = 0, "it completes");
      Assert
        (Length (F.Inspector.Endpoint) = 0 and then not F.Inspector.Closed,
         "nothing was listened on");
   end Without_A_Work_Directory_There_Is_Nowhere_To_Listen;

   procedure Introspection_That_Fails_Leaves_The_Run_As_It_Was
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Plain : aliased Fixture;
      Cannot : aliased Fixture;
      Crashes : aliased Fixture;
   begin
      Set_Up (Plain, Round_Once);
      Set_Up (Cannot, Round_Once);
      Set_Up (Crashes, Round_Once);
      Plain.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Cannot.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Crashes.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Cannot.Inspector.Refuse := True;
      Crashes.Inspector.Crash := True;
      Assert (Run (Env (Plain), Args ("Dev")) = 0, "with an inspector");
      Assert (Run (Env (Cannot), Args ("Dev")) = 0, "one that cannot listen");
      Assert (Run (Env (Crashes), Args ("Dev")) = 0, "one that crashes");
      Assert
        (Cannot.Base.Console.Out_Text = Plain.Base.Console.Out_Text
         and then Crashes.Base.Console.Out_Text = Plain.Base.Console.Out_Text,
         "the result is the same in all three");
      Assert
        (Has
           (Finished (Cannot.Base.Console.Err_Text),
            "warning: introspection is unavailable: the fake refuses")
         and then Finished (Crashes.Base.Console.Err_Text)
                    = Finished (Plain.Base.Console.Err_Text),
         "and only a place that cannot be had is said to be so: "
         & Cannot.Base.Console.Err_Text);
   end Introspection_That_Fails_Leaves_The_Run_As_It_Was;

   procedure The_Arguments_Are_Checked (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      Assert (Run (Env (F), Args) = 2, "no pipeline");
      Assert
        (F.Base.Console.Err_Text = Usage.Synopsis (Usage.Run_Help),
         "says how");
      Assert (Run (Env (F), Args ("A", "B")) = 2, "two pipelines");
      Assert (Run (Env (F), Args ("Dev", "--input")) = 2, "--input alone");
      Assert
        (Run (Env (F), Args ("Dev", "--input", "a", "--input", "b")) = 2,
         "--input twice");
      Assert (Run (Env (F), Args ("Dev", "--quiet")) = 2, "another option");
   end The_Arguments_Are_Checked;

   procedure A_Run_Records_Its_Parent_And_Process
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Assert
        (Run
           (Env (F),
            Args ("Dev", "--id", "exec-b", "--parent", "exec-a/Build/2",
                  "--depth", "2")) = 0,
         "it completes: " & F.Base.Console.Err_Text);
      declare
         Summary : constant String :=
           To_String (F.Registry.Read_Summary ("exec-b").Value);
      begin
         Assert
           (Has
              (Summary,
               """parent"":{""execution"":""exec-a"",""step"":""Build"","
               & """visit"":2}")
            and then Has (Summary, """pid"":"),
           "its summary names the parent and the process: " & Summary);
      end;
   end A_Run_Records_Its_Parent_And_Process;

   procedure Parent_Depth_And_Data_Are_Checked (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Files.Add_File ("/data.json", "{}");
      Assert
        (Run (Env (F), Args ("Dev", "--parent", "exec-a/Build")) = 2
         and then Run (Env (F), Args ("Dev", "--parent", "exec-a/Build/0"))
                  = 2
         and then Run (Env (F), Args ("Dev", "--parent", "exec a/Build/1"))
                  = 2
         and then Run (Env (F), Args ("Dev", "--parent", "exec-a/1x/1")) = 2
         and then Run (Env (F), Args ("Dev", "--parent")) = 2,
         "a malformed --parent is a usage error");
      Assert
        (Run (Env (F), Args ("Dev", "--depth", "0")) = 2
         and then Run (Env (F), Args ("Dev", "--depth", "x")) = 2,
         "--depth 0 is a usage error");
      Assert
        (Run
           (Env (F),
            Args ("Dev", "--data", "/data.json", "--input", "/data.json"))
         = 2
         and then Run
           (Env (F),
            Args ("Dev", "--input", "/data.json", "--data", "/data.json"))
         = 2,
         "--data with --input is a usage error");
      F.Base.Console.Clear;
      Assert
        (Run (Env (F), Args ("Dev", "--depth", "6")) = 1,
         "--depth 6 fails");
      Assert
        (F.Base.Console.Err_Text =
         "error: a run can be nested at most 5 levels deep" & LF
         and then F.Sessions.Requests.Is_Empty,
         "with the message, and nothing runs: " & F.Base.Console.Err_Text);
   end Parent_Depth_And_Data_Are_Checked;

   procedure Data_Gives_Only_The_Declared_Fields (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, "{""Work"":[" & Done ("Done", "ok") & "]}");
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      F.Files.Add_File
        ("/defs/Task.synapse",
         "Pipeline Task [Input => {""fields"": {"
         & """task"": {""type"": ""string"", ""required"": true, "
         & """description"": ""The task.""}}}] "
         & "{ Work [Harness => Claude, Prompt => ""Work.""]; }");
      F.Files.Add_File ("/data.json", "{""task"": ""x"", ""extra"": 1}");
      Assert
        (Run
           (Env (F), Args ("Task", "--data", "/data.json", "--id", "t-1"))
         = 0,
         "it completes: " & F.Base.Console.Err_Text);
      declare
         Summary : constant String :=
           To_String (F.Registry.Read_Summary ("t-1").Value);
      begin
         Assert
           (Has (Summary, """initial_input"":{""task"":""x""}"),
            "the input is the declared field alone: " & Summary);
      end;
   end Data_Gives_Only_The_Declared_Fields;

   procedure Data_That_Is_Not_An_Object_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;

      procedure Refused (Path : String) is
      begin
         Assert
           (Run (Env (F), Args ("Task", "--data", Path, "--id", "t-1")) = 2,
            Path & " is refused");
         Assert
           (Has
              (F.Base.Console.Err_Text,
               "error: --data " & Path & " is not a JSON object"),
            "it says why: " & F.Base.Console.Err_Text);
      end Refused;
   begin
      Set_Up (F, "{""Work"":[" & Done ("Done", "ok") & "]}");
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      F.Files.Add_File
        ("/defs/Task.synapse",
         "Pipeline Task { Work [Harness => Claude, Prompt => ""Work.""]; }");
      F.Files.Add_File ("/list.json", "[1, 2]");
      F.Files.Add_File ("/text.json", """task""");
      Refused ("/list.json");
      Refused ("/text.json");
      Assert
        (not F.Registry.Read_Summary ("t-1").Found, "no run was recorded");
   end Data_That_Is_Not_An_Object_Is_Refused;

   procedure A_Pipeline_Step_Runs_Its_Child_Then_Converts
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F       : aliased Fixture;
      Process : aliased Child_Process (F.Registry'Access);
   begin
      Set_Up (F, "{""Build"":[" & Done ("Built", "converted") & "]}");
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      F.Files.Add_File
        ("/defs/Task.synapse",
         "Pipeline Task { Work [Harness => Claude, Prompt => ""Work.""]; }");
      F.Files.Add_File
        ("/defs/Outer.synapse",
         "Pipeline Outer { Build [Pipeline => Task, Harness => Claude, "
         & "Prompt => ""Convert.""]; }");
      declare
         E : constant Environment :=
           (Console   => F.Base.Console'Access, Vars => F.Base.Vars'Access,
            Runner    => F.Base.Runner'Access, Clock => F.Base.Clock'Access,
            Files     => F.Files'Access, Inspector => F.Inspector'Access,
            Sessions  => Process'Access, Registry => F.Registry'Access,
            Terminal  => F.Terminal'Access, Trees => F.Trees'Access,
            Argv0     => To_Unbounded_String ("/bin/synapse-pipeline"));
      begin
         Assert
           (Run (E, Args ("Outer", "--id", "exec-p")) = 0,
            "it completes: " & F.Base.Console.Err_Text);
      end;
      Assert
        (Natural (Process.Started.Length) = 1
         and then Has
           (Process.Started.First_Element,
            "--parent exec-p/Build/1 --depth 2"),
         "one child run was started, with its parent and level");
      declare
         Events   : constant String :=
           To_String (F.Registry.Read_Events ("exec-p").Value);
         Started  : constant Natural :=
           Ada.Strings.Fixed.Index (Events, """kind"":""child.started""");
         Finished : constant Natural :=
           Ada.Strings.Fixed.Index (Events, """kind"":""child.finished""");
         Session  : constant Natural :=
           Ada.Strings.Fixed.Index (Events, """kind"":""session.started""");
      begin
         Assert
           (Started > 0 and then Finished > Started
            and then Session > Finished,
            "the child started, finished, then the conversion session: "
            & Events);
         Assert
           (Has (Events, """status"":""completed""")
            and then Has (Events, """kind"":""run.completed"""),
            "the child completed, and so did the run: " & Events);
      end;
      Assert
        (Has (F.Base.Console.Out_Text, """outcome"":""Built"""),
         "the conversion session's result is the run's: "
         & F.Base.Console.Out_Text);
   end A_Pipeline_Step_Runs_Its_Child_Then_Converts;

   procedure A_Run_Takes_The_Id_It_Is_Given (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Assert
        (Run (Env (F), Args ("Dev", "--id", "nightly-1")) = 0,
         "it completes");
      Assert
        (Natural (F.Registry.Held.Length) = 1
         and then F.Registry.Held.Contains ("nightly-1"),
         "and is recorded under that id and no other");
      Assert
        (Has
           (To_String (F.Registry.Read_Summary ("nightly-1").Value),
            """id"":""nightly-1"""),
         "its summary names it");
   end A_Run_Takes_The_Id_It_Is_Given;

   procedure An_Id_That_Is_Taken_Is_An_Error_And_Nothing_Runs
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Assert
        (F.Registry.Create ("nightly-1") = Registry_Store.Created, "taken");
      Assert
        (Run (Env (F), Args ("Dev", "--id", "nightly-1")) = 1,
         "the run is refused");
      Assert
        (F.Base.Console.Err_Text =
         "error: execution nightly-1 already exists" & LF,
         "and says why: " & F.Base.Console.Err_Text);
      Assert
        (F.Base.Console.Out_Text = ""
         and then not F.Registry.Read_Summary ("nightly-1").Found
         and then Natural (F.Registry.Held.Length) = 1,
         "no session ran and the taken id was left as it was");
   end An_Id_That_Is_Taken_Is_An_Error_And_Nothing_Runs;

   procedure A_Run_Is_Recorded_Under_The_Records_Root
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_WORK_DIR", "/records");
      Assert
        (Run (Env (F), Args ("Dev", "--id", "card-1")) = 0, "it completes");
      Assert
        (To_String (F.Registry.Work) = "/records"
         and then F.Registry.Held.Contains ("card-1"),
         "it claims and records its id under the records root: "
         & To_String (F.Registry.Work));
      Assert
        (Has (To_String (F.Inspector.Endpoint), "/records/pipelines/card-1"),
         "and listens there: " & To_String (F.Inspector.Endpoint));
   end A_Run_Is_Recorded_Under_The_Records_Root;

   procedure An_Id_Needs_A_Work_Directory (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      Assert
        (Run (Env (F), Args ("Dev", "--id", "nightly-1")) = 1,
         "the run is refused");
      Assert
        (F.Base.Console.Err_Text =
         "error: --id needs a work directory; set SYNAPSE_WORK_DIR" & LF
         and then F.Base.Console.Out_Text = "",
         "and says why: " & F.Base.Console.Err_Text);
   end An_Id_Needs_A_Work_Directory;

   procedure A_Directory_That_Cannot_Be_Made_Refuses_The_Id
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      F.Registry.Fail (Fake_Registry.Create_Op);
      Assert
        (Run (Env (F), Args ("Dev", "--id", "nightly-1")) = 1,
         "the run is refused, since it was asked to be recorded by name");
      Assert
        (Has
           (F.Base.Console.Err_Text,
            "the record of execution nightly-1 could not be made")
         and then F.Base.Console.Out_Text = "",
         "and says why: " & F.Base.Console.Err_Text);
   end A_Directory_That_Cannot_Be_Made_Refuses_The_Id;

   procedure An_Id_That_Is_Not_Plain_Is_A_Usage_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      --  Whether the run is turned away as a usage error for this id.
      procedure Refuse (Id : String) is
      begin
         Assert
           (Run (Env (F), Args ("Dev", "--id", Id)) = 2,
            "an id that is not plain is a usage error: " & Id);
      end Refuse;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Refuse ("");
      Refuse ("../x");
      Refuse ("a b");
      Refuse ("a/b");
      Refuse ("a:b");
      Refuse ([1 .. 65 => 'a']);
      Assert
        (Has (F.Base.Console.Err_Text, "error: --id must be 1 to 64 letters")
         and then F.Registry.Held.Is_Empty,
         "it says what an id may be and nothing is recorded");
      Assert (Run (Env (F), Args ("Dev", "--id")) = 2, "--id alone");
      Assert
        (Run (Env (F), Args ("Dev", "--id", "a", "--id", "b")) = 2,
         "--id twice");
      Assert
        (Run (Env (F), Args ("Dev", "--id", [1 .. 64 => 'a'])) = 0,
         "64 characters are allowed");
   end An_Id_That_Is_Not_Plain_Is_A_Usage_Error;

   procedure A_Run_Given_A_Name_Records_It (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Assert
        (Run
           (Env (F),
            Args ("Dev", "--id", "nightly-1", "--name", "Fix login")) = 0,
         "it completes");
      Assert
        (F.Registry.Read_Name ("nightly-1").Found
         and then To_String (F.Registry.Read_Name ("nightly-1").Value)
                  = "Fix login",
         "the name is kept for the run's id");
      Assert
        (not Has (F.Base.Console.Err_Text, "warning: cannot record the name"),
         "with no warning: " & F.Base.Console.Err_Text);
   end A_Run_Given_A_Name_Records_It;

   procedure A_Run_Without_A_Name_Records_None (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Assert (Run (Env (F), Args ("Dev")) = 0, "it completes");
      Assert
        (Natural (F.Registry.Held.Length) = 1
         and then not F.Registry.Read_Name
                        (To_String (F.Registry.Ids.First_Element)).Found,
         "and has no name");
   end A_Run_Without_A_Name_Records_None;

   procedure A_Name_That_Is_Too_Long_Is_A_Usage_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Assert
        (Run (Env (F), Args ("Dev", "--name", [1 .. 121 => 'a'])) = 2,
         "121 characters are a usage error");
      Assert
        (Has (F.Base.Console.Err_Text, "error: --name must be one line")
         and then F.Base.Console.Out_Text = ""
         and then F.Registry.Held.Is_Empty,
         "it says what a name may be, and nothing ran or was recorded: "
         & F.Base.Console.Err_Text);
   end A_Name_That_Is_Too_Long_Is_A_Usage_Error;

   procedure A_Selection_Starts_Every_Step_With_Its_Choices
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      G : aliased Fixture;

      function Has_Argument
        (Request : Session_Process.Process_Request; Argument : String)
         return Boolean is
      begin
         for A of Request.Arguments loop
            if To_String (A) = Argument then
               return True;
            end if;
         end loop;
         return False;
      end Has_Argument;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_RUNNER", "process");
      Assert
        (Run
           (Env (F),
            Args ("Dev", "--harness", "codex", "--model", "m", "--effort",
                  "high")) = 1,
         "no harness answers");
      Assert
        (Natural (F.Sessions.Requests.Length) = 1
         and then To_String (F.Sessions.Requests (1).Program) = "codex"
         and then Has_Argument (F.Sessions.Requests (1), "m")
         and then Has_Argument
                    (F.Sessions.Requests (1),
                     "model_reasoning_effort=""high""")
         and then Has (F.Base.Console.Err_Text, "cannot run Codex"),
         "the first step, declared for Claude, was started as Codex with the "
         & "choices: " & F.Base.Console.Err_Text);

      Set_Up (G, Round_Once);
      G.Base.Vars.Set ("SYNAPSE_PIPELINE_RUNNER", "process");
      Assert (Run (Env (G), Args ("Dev")) = 1, "no harness answers");
      Assert
        (Natural (G.Sessions.Requests.Length) = 1
         and then To_String (G.Sessions.Requests (1).Program) = "claude"
         and then not Has_Argument (G.Sessions.Requests (1), "--model"),
         "without flags the step runs as it declares");
   end A_Selection_Starts_Every_Step_With_Its_Choices;

   procedure A_Selection_That_Is_Refused_Starts_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_RUNNER", "process");
      Assert
        (Run (Env (F), Args ("Dev", "--model", "m")) = 2
         and then Has (F.Base.Console.Err_Text, "a model needs a harness")
         and then F.Sessions.Requests.Is_Empty,
         "a model without a harness: " & F.Base.Console.Err_Text);
      Assert
        (Run (Env (F), Args ("Dev", "--harness", "claude", "--effort", "huge"))
         = 2
         and then Run (Env (F), Args ("Dev", "--harness")) = 2
         and then Run
                    (Env (F),
                     Args ("Dev", "--harness", "claude", "--harness", "codex"))
                  = 2
         and then F.Sessions.Requests.Is_Empty,
         "an effort the harness does not offer, a flag without a value or "
         & "twice");
   end A_Selection_That_Is_Refused_Starts_Nothing;

   procedure A_Name_Given_Twice_Is_A_Usage_Error (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Round_Once);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Assert
        (Run (Env (F), Args ("Dev", "--name", "a", "--name", "b")) = 2,
         "--name twice");
      Assert (Run (Env (F), Args ("Dev", "--name")) = 2, "--name alone");
      Assert
        (F.Registry.Held.Is_Empty and then F.Base.Console.Out_Text = "",
         "nothing ran");
   end A_Name_Given_Twice_Is_A_Usage_Error;

   procedure A_Gate_Can_End_The_Run_Early (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, "{""Check"":[" & Done ("Discussing", "not yet") & "]}");
      F.Files.Add_File
        ("/defs/Gate.synapse",
         "Pipeline Gate {"
         & " Check [Harness => Claude, Prompt => ""Is it ready?""];"
         & " Build [Harness => Claude, Prompt => ""Build it.""];"
         & " Check -> End [When => Discussing]; }");
      Assert (Run (Env (F), Args ("Gate")) = 0, "ending early is a success");
      Assert
        (F.Base.Console.Out_Text =
         "{""outcome"":""Discussing"",""summary"":""not yet"",""data"":{}}"
         & LF,
         "the result of the step that ended it: " & F.Base.Console.Out_Text);
      Assert
        (Finished (F.Base.Console.Err_Text)
         = "step Check: Discussing -> done" & LF,
         "one line, and Build never ran: " & F.Base.Console.Err_Text);
   end A_Gate_Can_End_The_Run_Early;

   --  A pipeline whose review can send work back by two edges, one after the
   --  other, each once on its own and, when Extended, further on a yes. The
   --  last edge ends the run.
   procedure Add_Bounded
     (F : in out Fixture; Extended : Boolean; Last_Guard : String) is
   begin
      F.Files.Add_File
        ("/defs/Bounded.synapse",
         "Pipeline Bounded {"
         & " Develop [Harness => Claude, Prompt => ""Implement.""];"
         & " Review [Harness => Codex, Prompt => ""Review.""];"
         & " Review -> Develop [When => Changes_Requested, "
         & "Max_Iterations => 1"
         & (if Extended then ", Max_Extensions => 2" else "") & "];"
         & " Review -> Develop [When => Changes_Requested, "
         & "Max_Iterations => 1"
         & (if Extended then ", Max_Extensions => 1" else "") & "];"
         & " Review -> End [When => " & Last_Guard & "]; }");
   end Add_Bounded;

   Always_Sent_Back : constant String :=
     "{""Develop"":[" & Done ("Done", "first") & ","
     & Done ("Done", "second") & "," & Done ("Done", "third")
     & "],""Review"":[" & Done ("Changes_Requested", "one") & ","
     & Done ("Changes_Requested", "two") & ","
     & Done ("Changes_Requested", "three") & "]}";

   --  The recorded events that say how the run was routed, one a line, each
   --  without its sequence number.
   function Routing_Events_Of
     (Registry : Fake_Registry.Fake_Registry'Class) return String
   is
      Events : constant String :=
        To_String
          (Registry.Read_Events
             (To_String (Registry.Ids.First_Element)).Value);
      Kept   : Unbounded_String;
      First  : Positive := Events'First;
   begin
      for I in Events'Range loop
         if Events (I) = LF then
            declare
               Line : constant String := Events (First .. I - 1);
               Kind : constant Natural :=
                 Ada.Strings.Fixed.Index (Line, """kind"":");
            begin
               if Has (Line, """kind"":""edge.")
                 or else Has (Line, """kind"":""step.finished""")
                 or else Has (Line, """kind"":""run.completed""")
                 or else Has (Line, """kind"":""run.failed""")
               then
                  Append (Kept, Line (Kind .. Line'Last) & LF);
               end if;
            end;
            First := I + 1;
         end if;
      end loop;
      return To_String (Kept);
   end Routing_Events_Of;

   function Routing_Events (F : Fixture) return String is
     (Routing_Events_Of (F.Registry));

   function Event (Kind, Detail : String) return String is
     ("""kind"":""" & Kind & """,""step"":""Review"",""detail"":" & Detail
      & "}" & LF);

   function Developed return String is
     ("""kind"":""step.finished"",""step"":""Develop"",""detail"":"
      & "{""outcome"":""Done"",""next"":""Review""}}" & LF);

   function Sent_Back (Next : String) return String is
     (Event
        ("step.finished",
         "{""outcome"":""Changes_Requested"",""next"":""" & Next & """}"));

   --  The two events of the question about the edge numbered Edge.
   function Refused (Edge, Maximum : String) return String is
      Asked : constant String :=
        "{""edge"":" & Edge & ",""from"":""Review"",""to"":""Develop"","
        & """extension"":1,""max_extensions"":" & Maximum;
   begin
      return
        Event ("edge.asked", Asked & "}")
        & Event ("edge.answered", Asked & ",""answer"":""no""}");
   end Refused;

   procedure A_Run_Nobody_Watches_Takes_The_Route_Without_Extensions
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Plain    : aliased Fixture;
      Extended : aliased Fixture;
   begin
      Set_Up (Plain, Always_Sent_Back);
      Set_Up (Extended, Always_Sent_Back);
      Add_Bounded (Plain, False, "Changes_Requested");
      Add_Bounded (Extended, True, "Changes_Requested");
      Extended.Base.Console.Set_Stdin ("yes" & LF & "yes" & LF & "yes" & LF);
      Assert (Run (Env (Plain), Args ("Bounded")) = 0, "without extensions");
      Assert (Run (Env (Extended), Args ("Bounded")) = 0, "with them");
      Assert
        (Finished (Extended.Base.Console.Err_Text)
         = Finished (Plain.Base.Console.Err_Text)
         and then Progress_Lines (Finished (Plain.Base.Console.Err_Text)) = 6
         and then Has
                    (Finished (Plain.Base.Console.Err_Text),
                     "step Review: Changes_Requested -> done" & LF),
         "the same steps and nothing more said: "
         & Extended.Base.Console.Err_Text);
      Assert
        (Extended.Base.Console.Out_Text = Plain.Base.Console.Out_Text,
         "and the same result: " & Extended.Base.Console.Out_Text);
      Assert
        (Extended.Terminal.Requests.Is_Empty
         and then Extended.Terminal.Looks = 0
         and then Extended.Terminal.Uses.Is_Empty,
         "the terminal is left alone, and nothing is readied or read");
   end A_Run_Nobody_Watches_Takes_The_Route_Without_Extensions;

   procedure Each_Question_Is_Recorded_With_Its_Answer
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Always_Sent_Back);
      Add_Bounded (F, True, "Changes_Requested");
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      for I in 1 .. 20 loop
         F.Trees.Snapshots.Append (To_Unbounded_String ("tree"));
      end loop;
      F.Trees.Patch := To_Unbounded_String ("changed");
      F.Trees.Patch_Known := True;
      Assert (Run (Env (F), Args ("Bounded")) = 0, "it completes");
      Assert
        (Routing_Events (F)
         = Developed & Sent_Back ("Develop")
           & Developed & Refused ("0", "2") & Sent_Back ("Develop")
           & Developed & Refused ("0", "2") & Refused ("1", "1")
           & Sent_Back ("") & Event ("run.completed", "null"),
         "each question and its answer, before the step is said to be over: "
         & Routing_Events (F));
      declare
         Id      : constant String := To_String (F.Registry.Ids.First_Element);
         Summary : constant String :=
           To_String (F.Registry.Read_Summary (Id).Value);
      begin
         Assert
           (Has (Summary, """status"":""completed""")
            and then not Has (Summary, """asking"""),
            "the state published is the one after the answers: " & Summary);
         Assert
           (F.Registry.Read_Patch (Id, "run.patch").Found,
            "a run that ends on a no keeps its patch");
         Assert
           (Output_Of (F, "6-Review-1.json")
            = Done ("Changes_Requested", "three"),
            "and the result it was asked about");
      end;
   end Each_Question_Is_Recorded_With_Its_Answer;

   --  The state the record of the one run holds.
   function Recorded_State (F : Fixture) return String is
      Id : constant String := To_String (F.Registry.Ids.First_Element);
   begin
      return JSON.To_String
        (JSON.Member_Value
           (JSON.Parse
              (To_String (F.Registry.Read_Summary (Id).Value)).Item,
            "state"));
   end Recorded_State;

   procedure A_Guard_That_Fails_After_A_No_Fails_The_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F, Plain : aliased Fixture;

      --  The last guard gives the summary, which is not true or false; it is
      --  reached once both edges before it have been passed over.
      Last_Guard : constant String := "{""var"": ""summary""}";
   begin
      Set_Up (F, Always_Sent_Back);
      Set_Up (Plain, Always_Sent_Back);
      Add_Bounded (F, True, Last_Guard);
      Add_Bounded (Plain, False, Last_Guard);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Plain.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Assert (Run (Env (F), Args ("Bounded")) = 1, "it fails");
      Assert (Run (Env (Plain), Args ("Bounded")) = 1, "so does the other");
      Assert
        (Recorded_State (F) = Recorded_State (Plain),
         "in the state it fails in without the extensions: "
         & Recorded_State (F));
      Assert
        (Has
           (F.Base.Console.Err_Text,
            "error: step Review failed: execution_error:")
         and then F.Base.Console.Out_Text = "",
         "at the step asked about: " & F.Base.Console.Err_Text);
      declare
         Events : constant String := Routing_Events (F);
         Before : constant String :=
           Developed & Sent_Back ("Develop")
           & Developed & Refused ("0", "2") & Sent_Back ("Develop")
           & Developed & Refused ("0", "2") & Refused ("1", "1")
           & """kind"":""run.failed"",""step"":""Review""";
      begin
         Assert
           (Ada.Strings.Fixed.Index (Events, Before) = Events'First
            and then Progress_Lines (Events) = Progress_Lines (Before) + 1,
            "the answers come first, and the step is not said to be over: "
            & Events);
      end;
   end A_Guard_That_Fails_After_A_No_Fails_The_Run;

   ---------------------------------------------------------------------------
   --  A failure caught by a handler
   ---------------------------------------------------------------------------

   --  A pipeline whose Build has the handler Diagnose, which ends the run
   --  when it gives up; Script says what Build and Diagnose end with.
   procedure Set_Up_Handled (F : in out Fixture; Script : String) is
   begin
      Set_Up (F, Script);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      F.Files.Add_File
        ("/defs/Handled.synapse",
         "Pipeline Handled {"
         & " Build [Harness => Claude, Prompt => ""Build it."","
         & " On_Fail => Diagnose];"
         & " Diagnose [Harness => Claude, Prompt => ""Find out why.""];"
         & " Diagnose -> End [When => Gave_Up]; }");
   end Set_Up_Handled;

   Build_Fails : constant String :=
     """Build"":[{""fail"":""execution_error"",""message"":""it broke""}]";

   --  The recorded events that say where the run went, one a line, each
   --  without its sequence number.
   function Step_Events (F : Fixture) return String is
      Events : constant String :=
        To_String
          (F.Registry.Read_Events
             (To_String (F.Registry.Ids.First_Element)).Value);
      Kept   : Unbounded_String;
      First  : Positive := Events'First;
   begin
      for I in Events'Range loop
         if Events (I) = LF then
            declare
               Line : constant String := Events (First .. I - 1);
               Kind : constant Natural :=
                 Ada.Strings.Fixed.Index (Line, """kind"":");
            begin
               if Has (Line, """kind"":""step.")
                 or else Has (Line, """kind"":""failure.caught""")
                 or else Has (Line, """kind"":""run.completed""")
                 or else Has (Line, """kind"":""run.failed""")
               then
                  Append (Kept, Line (Kind .. Line'Last) & LF);
               end if;
            end;
            First := I + 1;
         end if;
      end loop;
      return To_String (Kept);
   end Step_Events;

   function Step_Event (Kind, Step, Detail : String) return String is
     ("""kind"":""" & Kind & """,""step"":""" & Step & """,""detail"":"
      & Detail & "}" & LF);

   Caught_Build : constant String :=
     Step_Event ("step.started", "Build", "null")
     & Step_Event
         ("failure.caught", "Build",
          "{""kind"":""execution_error"",""message"":""it broke"","
          & """handler"":""Diagnose"",""visit"":1,""child"":null}")
     & Step_Event ("step.started", "Diagnose", "null");

   procedure A_Caught_Failure_Is_Recorded_And_The_Handler_Runs
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up_Handled
        (F,
         "{" & Build_Fails & ",""Diagnose"":["
         & Done ("Gave_Up", "cannot fix") & "]}");
      Assert (Run (Env (F), Args ("Handled")) = 0, "it completes");
      Assert
        (F.Base.Console.Out_Text = Done ("Gave_Up", "cannot fix") & LF,
         "with the handler's result: " & F.Base.Console.Out_Text);
      Assert
        (Finished (F.Base.Console.Err_Text) =
         "step Build failed: execution_error: it broke -> Diagnose" & LF
         & "step Diagnose: Gave_Up -> done" & LF,
         "the failure is said with the handler it went to: "
         & F.Base.Console.Err_Text);
      Assert
        (Step_Events (F)
         = Caught_Build
           & Step_Event
               ("step.finished", "Diagnose",
                "{""outcome"":""Gave_Up"",""next"":""""}")
           & Step_Event ("run.completed", "Diagnose", "null"),
         "the failed visit is recorded as caught, not finished: "
         & Step_Events (F));
      Assert
        (Outputs_Kept (F) = 1,
         "only the handler's visit keeps an output");
   end A_Caught_Failure_Is_Recorded_And_The_Handler_Runs;

   procedure A_Handler_That_Takes_No_Edge_Fails_With_The_Caught_Failure
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up_Handled
        (F,
         "{" & Build_Fails & ",""Diagnose"":["
         & Done ("Fixed", "try again") & "]}");
      Assert (Run (Env (F), Args ("Handled")) = 1, "it fails");
      Assert (F.Base.Console.Out_Text = "", "with nothing on standard output");
      Assert
        (Finished (F.Base.Console.Err_Text) =
         "step Build failed: execution_error: it broke -> Diagnose" & LF
         & "error: step Build failed: execution_error: it broke" & LF,
         "with the failure the handler caught: " & F.Base.Console.Err_Text);
      Assert
        (Step_Events (F)
         = Caught_Build
           & Step_Event
               ("run.failed", "Diagnose",
                "{""kind"":""execution_error"",""message"":""it broke""}"),
         "the run fails at the handler: " & Step_Events (F));
   end A_Handler_That_Takes_No_Edge_Fails_With_The_Caught_Failure;

   ---------------------------------------------------------------------------
   --  Asking the person at the terminal
   ---------------------------------------------------------------------------

   --  What `opencode session export` prints once a step's agent has ended its
   --  turn with a result of Outcome, Summary and the JSON object Data.
   function Export
     (Outcome, Summary : String; Data : String := "{}")
      return Session_Process.Process_Outcome
   is
      function Text (Item : String) return String is
        (JSON.To_String (JSON.Make_String (Item)));

      Result : constant String :=
        "{""outcome"":" & Text (Outcome) & ",""summary"":" & Text (Summary)
        & ",""data"":" & Data & "}";
   begin
      return Fake_Process.Exited
        ("{""info"":{},""messages"":[{""type"":""assistant"",""content"":["
         & "{""type"":""text"",""text"":" & Text (Result) & "}]},"
         & "{""type"":""idle"",""outcome"":""succeeded""}]}");
   end Export;

   --  An interactive run of a pipeline whose review sends work back once on
   --  its own and twice more on a yes, and ends the run on a no. Each of the
   --  Rounds is the development and a review that asks for changes.
   procedure Set_Up_Interactive
     (F : in out Fixture; Rounds : Positive; Max_Steps : String := "")
   is
   begin
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_PATH", "/defs");
      F.Base.Vars.Set ("HOME", "/home/u");
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      F.Files.Add_File
        ("/defs/Ask.synapse",
         "Pipeline Ask"
         & (if Max_Steps = "" then ""
            else " [Max_Steps => " & Max_Steps & "]")
         & " { Develop [Harness => Opencode, Prompt => ""Implement.""];"
         & " Review [Harness => Opencode, Prompt => ""Review.""];"
         & " Review -> Develop [When => Changes_Requested, "
         & "Max_Iterations => 1, Max_Extensions => 2];"
         & " Review -> End [When => Changes_Requested]; }");
      for Round in 1 .. Rounds loop
         F.Sessions.Outcomes.Append (Export ("Done", "built"));
         F.Sessions.Outcomes.Append
           (Export ("Changes_Requested", "one issue", "{""left"":1}"));
      end loop;
   end Set_Up_Interactive;

   function Asked_Text (Extension : String) return String is
     ("Step Review asks to take the edge Review -> Develop once more: "
      & "extension " & Extension & " of 2." & LF
      & "outcome: Changes_Requested" & LF
      & "summary: one issue" & LF
      & "data: {""left"":1}" & LF
      & "Take it? [y/N] ");

   function Times (Text, Part : String) return Natural is
     (Ada.Strings.Fixed.Count (Text, Part));

   --  The two events of the question about the extension Extension.
   function Answered (Extension, Answer : String) return String is
      Asked : constant String :=
        "{""edge"":0,""from"":""Review"",""to"":""Develop"","
        & """extension"":" & Extension & ",""max_extensions"":2";
   begin
      return
        Event ("edge.asked", Asked & "}")
        & Event
            ("edge.answered", Asked & ",""answer"":""" & Answer & """}");
   end Answered;

   --  What was typed and read at the terminal, Count times over.
   function Reads (Count : Positive)
      return Fake_Terminal.Input_Use_Vectors.Vector
   is
      Result : Fake_Terminal.Input_Use_Vectors.Vector;
   begin
      for I in 1 .. Count loop
         Result.Append (Fake_Terminal.Readied);
         Result.Append (Fake_Terminal.Line_Read);
      end loop;
      return Result;
   end Reads;

   procedure Type_Line (F : in out Fixture; Line : String) is
   begin
      F.Terminal.Lines.Append (To_Unbounded_String (Line));
   end Type_Line;

   procedure The_Person_Is_Asked_And_A_Yes_And_A_No_Are_Taken
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up_Interactive (F, Rounds => 3);
      Type_Line (F, "y");
      Type_Line (F, "n");
      Assert
        (Run (Env (F), Args ("Ask", "--interactive")) = 0,
         "it completes: " & F.Base.Console.Err_Text);
      Assert
        (F.Base.Console.Err_Text =
         "step Develop: Done -> Review" & LF
         & "step Review: Changes_Requested -> Develop" & LF
         & "step Develop: Done -> Review" & LF
         & Asked_Text ("1")
         & "step Review: Changes_Requested -> Develop" & LF
         & "step Develop: Done -> Review" & LF
         & Asked_Text ("2")
         & "step Review: Changes_Requested -> done" & LF,
         "asked past the edge's own limit, once for each extension: "
         & F.Base.Console.Err_Text);
      Assert
        (F.Terminal.Uses = Reads (2),
         "the terminal is readied before each read");
      Assert
        (Routing_Events (F)
         = Developed & Sent_Back ("Develop")
           & Developed & Answered ("1", "yes") & Sent_Back ("Develop")
           & Developed & Answered ("2", "no") & Sent_Back ("")
           & Event ("run.completed", "null"),
         "each question and its answer, in order: " & Routing_Events (F));
      declare
         Events : constant String :=
           To_String
             (F.Registry.Read_Events
                (To_String (F.Registry.Ids.First_Element)).Value);
      begin
         Assert
           (not Has (Events, """session.waiting""")
            and then not Has (Events, """session.resumed"""),
            "no session waits for the question: " & Events);
      end;
   end The_Person_Is_Asked_And_A_Yes_And_A_No_Are_Taken;

   procedure Only_Y_And_Yes_Are_A_Yes (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      --  The answer recorded for the first question when Line is typed, or
      --  when the input ends for no Line at all.
      procedure Check (Line : String; Typed : Boolean; Answer : String) is
         F : aliased Fixture;
      begin
         Set_Up_Interactive (F, Rounds => 3);
         if Typed then
            Type_Line (F, Line);
         end if;
         Assert
           (Run (Env (F), Args ("Ask", "--interactive")) = 0,
            "it completes: " & F.Base.Console.Err_Text);
         Assert
           (Has (Routing_Events (F), Answered ("1", Answer)),
            "'" & Line & "' is " & Answer & ": " & Routing_Events (F));
         Assert
           (Times (F.Base.Console.Err_Text, Asked_Text ("1")) = 1,
            "'" & Line & "' answers the question at once: "
            & F.Base.Console.Err_Text);
      end Check;

      Tab : constant Character := Character'Val (9);
   begin
      Check ("y", True, "yes");
      Check ("YES", True, "yes");
      Check (Tab & " Yes  ", True, "yes");
      Check ("", True, "no");
      Check ("   ", True, "no");
      Check ("n", True, "no");
      Check (" No" & Tab, True, "no");
      Check ("", False, "no");
   end Only_Y_And_Yes_Are_A_Yes;

   procedure The_End_Of_The_Input_Ends_The_Questions_Line
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up_Interactive (F, Rounds => 2);
      Assert
        (Run (Env (F), Args ("Ask", "--interactive")) = 0, "it completes");
      Assert
        (Has
           (F.Base.Console.Err_Text,
            Asked_Text ("1") & LF
            & "step Review: Changes_Requested -> done" & LF),
         "what follows starts on a line of its own: "
         & F.Base.Console.Err_Text);
   end The_End_Of_The_Input_Ends_The_Questions_Line;

   procedure Anything_Else_Asks_Again (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up_Interactive (F, Rounds => 3);
      Type_Line (F, "maybe");
      Type_Line (F, "yes please");
      Type_Line (F, "y");
      Type_Line (F, "n");
      Assert
        (Run (Env (F), Args ("Ask", "--interactive")) = 0, "it completes");
      Assert
        (Has
           (F.Base.Console.Err_Text,
            Asked_Text ("1") & Asked_Text ("1") & Asked_Text ("1")
            & "step Review: Changes_Requested -> Develop" & LF),
         "the question again until it is answered: "
         & F.Base.Console.Err_Text);
      Assert
        (F.Terminal.Uses = Reads (4), "readied before every read");
      Assert
        (Routing_Events (F)
         = Developed & Sent_Back ("Develop")
           & Developed & Answered ("1", "yes") & Sent_Back ("Develop")
           & Developed & Answered ("2", "no") & Sent_Back ("")
           & Event ("run.completed", "null"),
         "one question each time, however often it is put: "
         & Routing_Events (F));
   end Anything_Else_Asks_Again;

   procedure The_Result_Cannot_Drive_The_Terminal
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      Escape : constant Character := Character'Val (27);
      Delete : constant Character := Character'Val (127);
      --  U+009B, which a terminal can read as the start of a sequence, and
      --  U+00A9, which is printed.
      Control : constant String := [Character'Val (16#C2#),
                                    Character'Val (16#9B#)];
      Sign    : constant String := [Character'Val (16#C2#),
                                    Character'Val (16#A9#)];
   begin
      Set_Up_Interactive (F, Rounds => 1);
      F.Sessions.Outcomes.Clear;
      F.Sessions.Outcomes.Append (Export ("Done", "built"));
      F.Sessions.Outcomes.Append (Export ("Changes_Requested", "x"));
      F.Sessions.Outcomes.Append (Export ("Done", "built"));
      F.Sessions.Outcomes.Append
        (Export
           ("Changes_Requested",
            "a" & Escape & "[6n" & LF & "b" & Character'Val (13) & "c"
            & Character'Val (9) & Delete & Control & Sign,
            "{""k"":""" & Delete & Control & Sign & """}"));
      Assert
        (Run (Env (F), Args ("Ask", "--interactive")) = 0, "it completes");
      Assert
        (Has
           (F.Base.Console.Err_Text,
            "summary: a?[6n" & LF & "b?c" & Character'Val (9) & "??" & Sign
            & LF & "data: {""k"":""??" & Sign & """}" & LF),
         "controls are shown as marks, the rest as it is: "
         & F.Base.Console.Err_Text);
   end The_Result_Cannot_Drive_The_Terminal;

   --  What a run's record and the console held at one moment.
   type Moment is record
      Summary : Unbounded_String;
      Events  : Unbounded_String;
      Output  : Unbounded_String;
      Errors  : Unbounded_String;
      Uses    : Natural := 0;
   end record;

   package Moment_Vectors is new Ada.Containers.Vectors (Positive, Moment);

   --  A terminal that notes how the run stands each time an answer is read
   --  from it and each time a harness is started on it.
   type Watching_Terminal is limited new Fake_Terminal.Fake_Terminal with
   record
      Watched : access Fixture;
      Reads   : Moment_Vectors.Vector;
      Starts  : Moment_Vectors.Vector;
   end record;

   overriding
   function Start
     (T       : in out Watching_Terminal;
      Request : Session_Process.Process_Request)
      return Terminal_Process.Launch;

   overriding
   function Read_Line
     (T : in out Watching_Terminal) return Synapse.Core.Optional_Text.Option;

   function Now (T : Watching_Terminal) return Moment is
      Id : constant String :=
        To_String (T.Watched.Registry.Ids.First_Element);

      function Kept (Item : Registry_Store.Maybe_Content)
         return Unbounded_String is
        (if Item.Found then Item.Value else Null_Unbounded_String);
   begin
      return
        (Summary => Kept (T.Watched.Registry.Read_Summary (Id)),
         Events  => Kept (T.Watched.Registry.Read_Events (Id)),
         Output  =>
           Kept (T.Watched.Registry.Read_Output (Id, "4-Review-1.json")),
         Errors  =>
           To_Unbounded_String (T.Watched.Base.Console.Err_Text),
         Uses    => Natural (T.Uses.Length));
   end Now;

   overriding
   function Start
     (T       : in out Watching_Terminal;
      Request : Session_Process.Process_Request)
      return Terminal_Process.Launch is
   begin
      T.Starts.Append (Now (T));
      --  Each harness is a program of its own, running until it is stopped.
      T.Stopped := False;
      return Fake_Terminal.Start
        (Fake_Terminal.Fake_Terminal (T), Request);
   end Start;

   overriding
   function Read_Line
     (T : in out Watching_Terminal) return Synapse.Core.Optional_Text.Option
   is
   begin
      T.Reads.Append (Now (T));
      return Fake_Terminal.Read_Line (Fake_Terminal.Fake_Terminal (T));
   end Read_Line;

   procedure A_Run_That_Asks_Says_It_Is_Waiting (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F     : aliased Fixture;
      Spy   : aliased Watching_Terminal;
      Where : constant Environment :=
        (Console => F.Base.Console'Access, Vars => F.Base.Vars'Access,
         Runner  => F.Base.Runner'Access, Clock => F.Base.Clock'Access,
         Files   => F.Files'Access, Inspector => F.Inspector'Access,
         Sessions => F.Sessions'Access, Registry => F.Registry'Access,
         Terminal => Spy'Access, Trees => F.Trees'Access,
         Argv0   => <>);
   begin
      Set_Up_Interactive (F, Rounds => 3);
      Spy.Watched := F'Unchecked_Access;
      Spy.Lines.Append (To_Unbounded_String ("y"));
      Assert (Run (Where, Args ("Ask", "--interactive")) = 0, "it completes");
      Assert
        (Natural (Spy.Reads.Length) = 2
         and then Natural (Spy.Starts.Length) = 6,
         "two questions among six steps");
      declare
         Asking  : constant Moment := Spy.Reads (1);
         Summary : constant String := To_String (Asking.Summary);
         Events  : constant String := To_String (Asking.Events);
         Errors  : constant String := To_String (Asking.Errors);
         Reason  : constant String :=
           """attention"":{""state"":""waiting"",""reason"":"
           & JSON.To_String (JSON.Make_String (Asked_Text ("1")));
      begin
         Assert
           (Has (Summary, """status"":""running""")
            and then Has (Summary, """status"":""asking""")
            and then Has (Summary, """current_step"":""Review""")
            and then Has (Summary, """asking"":{""edge"":0,"),
            "the record holds the asking state: " & Summary);
         Assert
           (Has (Summary, Reason),
            "and is waiting, with the question as the reason: " & Summary);
         Assert
           (Ada.Strings.Fixed.Index (Events, """kind"":""edge.asked""") > 0
            and then Times (Events, """kind"":""edge.answered""") = 0,
            "the question is recorded, and no answer yet: " & Events);
         Assert
           (To_String (Asking.Output)
            = "{""outcome"":""Changes_Requested"",""summary"":""one issue"","
              & """data"":{""left"":1}}",
            "the step's output can be read: " & To_String (Asking.Output));
         Assert
           (Errors'Length >= Asked_Text ("1")'Length
            and then Errors
                       (Errors'Last - Asked_Text ("1")'Length + 1
                        .. Errors'Last) = Asked_Text ("1")
            and then Asking.Uses = 1,
            "the terminal is readied, then asked: " & Errors);
      end;
      declare
         Summary : constant String := To_String (Spy.Starts (5).Summary);
         Events  : constant String := To_String (Spy.Starts (5).Events);
      begin
         Assert
           (Has (Summary, """attention"":{""state"":""running""")
            and then not Has (Summary, """asking""")
            and then Has (Summary, """current_step"":""Develop"""),
            "after the answer the run goes on: " & Summary);
         Assert
           (Has (Events, """answer"":""yes"""),
            "with the answer recorded: " & Events);
      end;
   end A_Run_That_Asks_Says_It_Is_Waiting;

   procedure A_Yes_Past_The_Step_Ceiling_Fails_The_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up_Interactive (F, Rounds => 2, Max_Steps => "4");
      Type_Line (F, "y");
      Assert
        (Run (Env (F), Args ("Ask", "--interactive")) = 1, "it fails");
      Assert
        (Has
           (F.Base.Console.Err_Text,
            Asked_Text ("1")
            & "step Review: Changes_Requested -> Develop" & LF
            & "error: step Develop failed: ceiling_reached:"),
         "the yes is taken and the next step is not run: "
         & F.Base.Console.Err_Text);
      Assert
        (Natural (F.Terminal.Requests.Length) = 4, "four harnesses started");
   end A_Yes_Past_The_Step_Ceiling_Fails_The_Run;

   ---------------------------------------------------------------------------
   --  Asking before an edge with Ask
   ---------------------------------------------------------------------------

   --  A pipeline whose development can end the run on Blocked, asking first,
   --  and otherwise goes on to a review.
   Gate_With_Ask : constant String :=
     "Pipeline Held {"
     & " Develop [Harness => Opencode, Prompt => ""Implement.""];"
     & " Review [Harness => Opencode, Prompt => ""Review.""];"
     & " Develop -> End [When => Blocked, Ask => True]; }";

   --  An interactive run of Gate_With_Ask, whose sessions end with Exports
   --  in turn.
   procedure Set_Up_Held (F : in out Fixture) is
   begin
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_PATH", "/defs");
      F.Base.Vars.Set ("HOME", "/home/u");
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      F.Files.Add_File ("/defs/Held.synapse", Gate_With_Ask);
   end Set_Up_Held;

   Held_Text : constant String :=
     "Step Develop ended and would take the edge Develop -> End." & LF
     & "outcome: Blocked" & LF
     & "summary: stuck" & LF
     & "data: {}" & LF
     & "Press Enter to take it, or type instructions for the agent: ";

   function Develop_Event (Kind, Detail : String) return String is
     ("""kind"":""" & Kind & """,""step"":""Develop"",""detail"":" & Detail
      & "}" & LF);

   Held_Asked : constant String :=
     "{""edge"":0,""from"":""Develop"",""to"":""End"",""ask"":true";

   --  The two events of the question about the edge with Ask, answered
   --  with Answer: the members after the question's own.
   function Held (Answer : String) return String is
     (Develop_Event ("edge.asked", Held_Asked & "}")
      & Develop_Event ("edge.answered", Held_Asked & "," & Answer & "}"));

   Taken : constant String := """answer"":""take""";

   function Blocked_Ended return String is
     (Develop_Event
        ("step.finished", "{""outcome"":""Blocked"",""next"":""""}")
      & Develop_Event ("run.completed", "null"));

   procedure An_Unattended_Run_Takes_An_Ask_Edge_At_Once
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, "{""Develop"":[" & Done ("Blocked", "stuck") & "]}");
      F.Files.Add_File ("/defs/Held.synapse", Gate_With_Ask);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Assert
        (Run (Env (F), Args ("Held", "--unattended")) = 0, "it completes");
      Assert
        (Finished (F.Base.Console.Err_Text)
         = "step Develop: Blocked -> done" & LF,
         "the edge is taken and nothing is asked: "
         & F.Base.Console.Err_Text);
      Assert
        (Routing_Events (F) = Blocked_Ended,
         "no question is recorded: " & Routing_Events (F));
      Assert
        (F.Terminal.Requests.Is_Empty and then F.Terminal.Uses.Is_Empty,
         "the terminal is left alone");
   end An_Unattended_Run_Takes_An_Ask_Edge_At_Once;

   procedure Enter_Takes_An_Ask_Edge (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up_Held (F);
      F.Sessions.Outcomes.Append (Export ("Blocked", "stuck"));
      Type_Line (F, "  ");
      Assert
        (Run (Env (F), Args ("Held", "--interactive")) = 0,
         "it completes: " & F.Base.Console.Err_Text);
      Assert
        (F.Base.Console.Err_Text =
         Held_Text & "step Develop: Blocked -> done" & LF,
         "the question, as it is put, then the edge taken: "
         & F.Base.Console.Err_Text);
      Assert (F.Terminal.Uses = Reads (1), "one question");
      Assert
        (Routing_Events (F) = Held (Taken) & Blocked_Ended,
         "the question and its answer: " & Routing_Events (F));
      Assert
        (Natural (F.Terminal.Requests.Length) = 1, "one session, and no more");
   end Enter_Takes_An_Ask_Edge;

   procedure The_End_Of_The_Input_Takes_An_Ask_Edge
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up_Held (F);
      F.Sessions.Outcomes.Append (Export ("Blocked", "stuck"));
      Assert
        (Run (Env (F), Args ("Held", "--interactive")) = 0, "it completes");
      Assert
        (F.Base.Console.Err_Text =
         Held_Text & LF & "step Develop: Blocked -> done" & LF,
         "the question's line is ended and the edge taken: "
         & F.Base.Console.Err_Text);
      Assert
        (Routing_Events (F) = Held (Taken) & Blocked_Ended,
         "recorded as taken: " & Routing_Events (F));
   end The_End_Of_The_Input_Takes_An_Ask_Edge;

   --  The arguments the terminal started the harness of request Index with,
   --  one line each.
   function Started_With (F : Fixture; Index : Positive) return String is
      Result : Unbounded_String;
   begin
      for Item of F.Terminal.Requests (Index).Arguments loop
         Append (Result, Item & LF);
      end loop;
      return To_String (Result);
   end Started_With;

   procedure Instructions_Continue_The_Step (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up_Held (F);
      F.Sessions.Outcomes.Append (Export ("Blocked", "stuck"));
      F.Sessions.Outcomes.Append (Export ("Done", "built"));
      F.Sessions.Outcomes.Append (Export ("Approved", "fine"));
      Type_Line (F, " use the branch ");
      Assert
        (Run (Env (F), Args ("Held", "--interactive")) = 0,
         "it completes: " & F.Base.Console.Err_Text);
      Assert
        (F.Base.Console.Err_Text =
         Held_Text
         & "step Develop: Done -> Review" & LF
         & "step Review: Approved -> done" & LF,
         "the step goes on and the run is routed on its new result: "
         & F.Base.Console.Err_Text);
      Assert
        (Natural (F.Terminal.Requests.Length) = 3,
         "a second session of Develop, then the review");
      declare
         Second : constant String := Started_With (F, 2);
      begin
         Assert
           (Has (Second,
                 "Your previous attempt ended with this result. A person "
                 & "has looked at it and gives you these instructions:")
            and then Has (Second, "outcome: Blocked" & LF & "summary: stuck")
            and then Has (Second, "use the branch")
            and then not Has (Second, " use the branch "),
            "the session is given the last result and the instructions: "
            & Second);
      end;
      Assert
        (Routing_Events (F)
         = Held ("""answer"":""instructions"","
                 & """instructions"":""use the branch""")
           & Develop_Event
               ("step.finished", "{""outcome"":""Done"",""next"":""Review""}")
           & Event
               ("step.finished", "{""outcome"":""Approved"",""next"":""""}")
           & Event ("run.completed", "null"),
         "the instructions are recorded with the answer: "
         & Routing_Events (F));
      Assert
        (Output_Of (F, "1-Develop-1.json") = Done ("Done", "built")
         and then Output_Of (F, "2-Review-1.json") = Done ("Approved", "fine")
         and then Output_Of (F, "2-Develop-1.json") = "",
         "the continued session is the same visit, and its output is the "
         & "result the run routed on");
      declare
         Id      : constant String := To_String (F.Registry.Ids.First_Element);
         Summary : constant String :=
           To_String (F.Registry.Read_Summary (Id).Value);
      begin
         Assert
           (Has (Summary, """steps_run"":2")
            and then Has (Summary, """instructed"":1"),
            "two visits, and the instructions counted: " & Summary);
      end;
   end Instructions_Continue_The_Step;

   procedure A_Second_Blocked_Asks_Again (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up_Held (F);
      F.Sessions.Outcomes.Append (Export ("Blocked", "stuck"));
      F.Sessions.Outcomes.Append (Export ("Blocked", "stuck"));
      Type_Line (F, "try again");
      Type_Line (F, "");
      Assert
        (Run (Env (F), Args ("Held", "--interactive")) = 0,
         "it completes: " & F.Base.Console.Err_Text);
      Assert
        (F.Base.Console.Err_Text =
         Held_Text & Held_Text & "step Develop: Blocked -> done" & LF,
         "asked once for each Blocked: " & F.Base.Console.Err_Text);
      Assert (F.Terminal.Uses = Reads (2), "two questions");
      Assert
        (Routing_Events (F)
         = Held ("""answer"":""instructions"","
                 & """instructions"":""try again""")
           & Held (Taken) & Blocked_Ended,
         "each question and its answer: " & Routing_Events (F));
      Assert
        (Output_Of (F, "1-Develop-1.json") = Done ("Blocked", "stuck"),
         "one visit, keeping its last result");
   end A_Second_Blocked_Asks_Again;

   ---------------------------------------------------------------------------
   --  A run without a terminal asks a person through its record
   ---------------------------------------------------------------------------

   --  A registry in which a person answers each wait at once: when the run
   --  writes what it waits for, the next of Replies is put in `reply.json`.
   type Replying_Registry is limited new Fake_Registry.Fake_Registry with
   record
      Replies : Fake_Registry.Texts.Vector;
   end record;

   overriding
   function Replace_Waiting
     (F : in out Replying_Registry; Id, Content : String) return Boolean;

   overriding
   function Replace_Waiting
     (F : in out Replying_Registry; Id, Content : String) return Boolean
   is
      Written : constant Boolean :=
        Fake_Registry.Fake_Registry (F).Replace_Waiting (Id, Content);
   begin
      if Written and then not F.Replies.Is_Empty then
         declare
            Reply : constant String := F.Replies.First_Element;
         begin
            F.Replies.Delete_First;
            return Fake_Registry.Fake_Registry (F).Replace_Reply (Id, Reply);
         end;
      end if;
      return Written;
   end Replace_Waiting;

   --  The environment of F, with Registry in place of its own.
   function Env_With
     (F        : aliased in out Fixture;
      Registry : not null access Registry_Store.Store'Class)
      return Environment
   is
     (Console => F.Base.Console'Access, Vars => F.Base.Vars'Access,
      Runner  => F.Base.Runner'Access, Clock => F.Base.Clock'Access,
      Files   => F.Files'Access, Inspector => F.Inspector'Access,
      Sessions => F.Sessions'Access, Registry => Registry,
      Terminal => F.Terminal'Access, Trees => F.Trees'Access,
      Argv0   => <>);

   --  A one-step pipeline Asking, whose step Build is scripted with Answers,
   --  run with a work directory.
   procedure Set_Up_Asking (F : in out Fixture; Answers : String) is
   begin
      Set_Up (F, "{""Build"":[" & Answers & "]}");
      F.Files.Add_File
        ("/defs/Asking.synapse",
         "Pipeline Asking {"
         & " Build [Harness => Claude, Prompt => ""Build.""]; }");
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
   end Set_Up_Asking;

   Which_Branch : constant String := "{""question"":""Which branch?""}";

   function Events_Of (Registry : Fake_Registry.Fake_Registry'Class)
      return String
   is
     (To_String
        (Registry.Read_Events
           (To_String (Registry.Ids.First_Element)).Value));

   procedure A_Step_That_Asks_Waits_For_The_Answer
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Replying_Registry;
   begin
      Set_Up_Asking (F, Which_Branch & "," & Done ("Done", "built"));
      R.Replies.Append ("{""answer"": ""yes""}");
      Assert
        (Run (Env_With (F, R'Access), Args ("Asking")) = 0,
         "it completes: " & F.Base.Console.Err_Text);
      declare
         Id     : constant String := To_String (R.Ids.First_Element);
         Errors : constant String := F.Base.Console.Err_Text;
      begin
         Assert
           (Has (Errors, "run " & Id & LF)
            and then Has (Errors, "step Build (Claude, default model)" & LF)
            and then Has (Errors, "Which branch?" & LF)
            and then Has
                       (Errors,
                        "answer with: synapse-pipeline answer " & Id
                        & " ""<text>""" & LF)
            and then Has
                       (Errors,
                        "or open it: synapse-pipeline attach " & Id & LF)
            and then not Has (Errors, "--take")
            and then Has (Errors, "step Build: Done -> done" & LF),
            "the run, the step, the question and how to answer it: "
            & Errors);
      end;
      Assert
        (Has (Events_Of (R), """kind"":""session.waiting""")
         and then Has (Events_Of (R), """kind"":""session.answered"""),
         "the wait and the answer are recorded: " & Events_Of (R));
   end A_Step_That_Asks_Waits_For_The_Answer;

   --  On a terminal, the step's status line is drawn and cleared with escape
   --  codes, and a question's own control characters are left out.
   procedure On_A_Terminal_The_Status_Line_Is_Drawn
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Replying_Registry;
      Clear_Line : constant String := ASCII.CR & ASCII.ESC & "[K";
   begin
      Set_Up_Asking
        (F,
         "{""question"":""Which\u001b[2J branch?""},"
         & Done ("Done", "built"));
      F.Terminal.Error_Terminal := True;
      R.Replies.Append ("{""answer"": ""yes""}");
      Assert
        (Run (Env_With (F, R'Access), Args ("Asking")) = 0,
         "it completes: " & F.Base.Console.Err_Text);
      declare
         Errors : constant String := F.Base.Console.Err_Text;
      begin
         Assert
           (Has (Errors,
                 "step Build (Claude, default model)" & LF & Clear_Line
                 & "  0m00s"),
            "the status line is drawn under the step: " & Errors);
         Assert
           (Has (Errors, Clear_Line & "Which[2J branch?" & LF)
            and then not Has (Errors, ASCII.ESC & "[2J"),
            "it is cleared before the question, which has no escape code: "
            & Errors);
      end;
   end On_A_Terminal_The_Status_Line_Is_Drawn;

   procedure An_Unattended_Run_Waits_For_Nobody
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Replying_Registry;
   begin
      Set_Up_Asking (F, Which_Branch & "," & Done ("Done", "built"));
      R.Replies.Append ("{""answer"": ""yes""}");
      Assert
        (Run (Env_With (F, R'Access), Args ("Asking", "--unattended")) = 1,
         "it fails");
      Assert
        (Has (F.Base.Console.Err_Text, "result_contract_failure"),
         "a question is not a result: " & F.Base.Console.Err_Text);
      Assert
        (not Has (Events_Of (R), "session.waiting")
         and then Natural (R.Replies.Length) = 1,
         "and nothing was waited for: " & Events_Of (R));
   end An_Unattended_Run_Waits_For_Nobody;

   procedure A_Wait_Past_Its_Limit_Fails_The_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Replying_Registry;
   begin
      Set_Up_Asking (F, Which_Branch & "," & Done ("Done", "built"));
      Assert
        (Run
           (Env_With (F, R'Access), Args ("Asking", "--wait-limit", "0s"))
         = 1,
         "it fails");
      Assert
        (Has (F.Base.Console.Err_Text, "failed: unanswered: "),
         "as unanswered: " & F.Base.Console.Err_Text);
      Assert
        (not R.Read_Waiting (To_String (R.Ids.First_Element)).Found,
         "and waits for nothing any more");
   end A_Wait_Past_Its_Limit_Fails_The_Run;

   --  Gate_With_Ask run from a script with a work directory, so that its
   --  Ask edge waits for a person.
   procedure Set_Up_Held_Script (F : in out Fixture; Script : String) is
   begin
      Set_Up (F, Script);
      F.Files.Add_File ("/defs/Held.synapse", Gate_With_Ask);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
   end Set_Up_Held_Script;

   procedure A_Person_Takes_An_Ask_Edge_Through_The_Record
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Replying_Registry;
   begin
      Set_Up_Held_Script
        (F, "{""Develop"":[" & Done ("Blocked", "stuck") & "]}");
      R.Replies.Append ("{""take"": true}");
      Assert
        (Run (Env_With (F, R'Access), Args ("Held")) = 0,
         "it completes: " & F.Base.Console.Err_Text);
      declare
         Id     : constant String := To_String (R.Ids.First_Element);
         Errors : constant String := F.Base.Console.Err_Text;
      begin
         Assert
           (Has (Errors,
                 "Step Develop ended and would take the edge Develop -> End."
                 & LF & "outcome: Blocked" & LF & "summary: stuck" & LF
                 & "data: {}" & LF & "answer with: ")
            and then not Has (Errors, "Press Enter")
            and then Has
                       (Errors,
                        "take the edge: synapse-pipeline answer " & Id
                        & " --take" & LF)
            and then Has (Errors, "step Develop: Blocked -> done" & LF),
            "the step's result, the edge and the three commands: " & Errors);
      end;
      Assert
        (Routing_Events_Of (R) = Held (Taken) & Blocked_Ended,
         "the edge is taken, as recorded: " & Routing_Events_Of (R));
   end A_Person_Takes_An_Ask_Edge_Through_The_Record;

   procedure A_Person_Instructs_The_Step_Through_The_Record
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Replying_Registry;
   begin
      Set_Up_Held_Script
        (F,
         "{""Develop"":[" & Done ("Blocked", "stuck") & ","
         & Done ("Done", "fixed") & "],""Review"":["
         & Done ("Approved", "fine") & "]}");
      R.Replies.Append ("{""answer"": ""fix the test""}");
      Assert
        (Run (Env_With (F, R'Access), Args ("Held")) = 0,
         "it completes: " & F.Base.Console.Err_Text);
      Assert
        (Routing_Events_Of (R)
         = Held ("""answer"":""instructions"","
                 & """instructions"":""fix the test""")
           & Develop_Event
               ("step.finished", "{""outcome"":""Done"",""next"":""Review""}")
           & Event
               ("step.finished", "{""outcome"":""Approved"",""next"":""""}")
           & Event ("run.completed", "null"),
         "the step goes on with the instructions and is routed on its new "
         & "result: " & Routing_Events_Of (R));
   end A_Person_Instructs_The_Step_Through_The_Record;

   procedure An_Edge_Taken_For_The_Person_Says_By_Whom
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Replying_Registry;
   begin
      Set_Up_Held_Script
        (F, "{""Develop"":[" & Done ("Blocked", "stuck") & "]}");
      R.Replies.Append ("{""take"": true, ""by"": ""claude""}");
      Assert
        (Run (Env_With (F, R'Access), Args ("Held")) = 0,
         "it completes: " & F.Base.Console.Err_Text);
      Assert
        (Routing_Events_Of (R)
         = Held (Taken & ",""by"":""claude""") & Blocked_Ended,
         "the answer has who gave it: " & Routing_Events_Of (R));
   end An_Edge_Taken_For_The_Person_Says_By_Whom;

   --  Develop is blocked and is given instructions, then blocked again and
   --  its edge is taken: what its resumed session is told, what the record
   --  says, and what the transcript keeps, for a Reply with By, "" for the
   --  person's own.
   procedure Check_Instructions_By (By : String) is
      F : aliased Fixture;
      R : aliased Replying_Registry;

      Told : constant String :=
        (if By = "" then "fix the test"
         else "Answered by " & By & ", an agent that watches this run for "
              & "the person:" & LF & LF & "fix the test");

      --  The member that says who answered, "" for the person's own.
      Giver : constant String :=
        (if By = "" then "" else ",""by"":""" & By & """");

      function Text (Item : String) return String is
        (JSON.To_String (JSON.Make_String (Item)));

      --  What OpenCode prints for a turn that ends with Result.
      function Said (Result : String) return Session_Process.Process_Outcome is
        (Fake_Process.Exited
           ("{""type"":""text"",""sessionID"":""ses_1"",""part"":{"
            & """messageID"":""m"",""text"":" & Text (Result) & "}}" & LF));

      --  Whether the process of request Index is given Part, as an argument
      --  or on its standard input.
      function Given (Index : Positive; Part : String) return Boolean is
        (Has (To_String (F.Sessions.Requests (Index).Standard_Input), Part)
         or else (for some A of F.Sessions.Requests (Index).Arguments =>
                    Has (To_String (A), Part)));
   begin
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_PATH", "/defs");
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      F.Files.Add_File ("/defs/Held.synapse", Gate_With_Ask);
      F.Sessions.Outcomes.Append (Said (Done ("Blocked", "stuck")));
      F.Sessions.Outcomes.Append (Said (Done ("Blocked", "still stuck")));
      R.Replies.Append ("{""answer"":""fix the test""" & Giver & "}");
      R.Replies.Append ("{""take"":true}");
      Assert
        (Run (Env_With (F, R'Access), Args ("Held")) = 0,
         "it completes: " & F.Base.Console.Err_Text);
      Assert
        (Natural (F.Sessions.Requests.Length) = 2
         and then Given (2, Told)
         and then (By /= "" or else not Given (2, "Answered by")),
         "the resumed session is told " & Told);
      Assert
        (Routing_Events_Of (R)
         = Held ("""answer"":""instructions"","
                 & """instructions"":""fix the test""" & Giver)
           & Held (Taken) & Blocked_Ended,
         "the record has the instructions as they were given: "
         & Routing_Events_Of (R));
      Assert
        (Has
           (R.Held.Element (To_String (R.Ids.First_Element))
              .Transcripts.Element ("1-Develop-1.jsonl"),
            "{""type"":""synapse.answer"",""text"":" & Text (Told) & Giver
            & "}" & LF),
         "the transcript has what the session was told");
   end Check_Instructions_By;

   procedure Instructions_Given_For_The_Person_Say_By_Whom
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Check_Instructions_By ("claude");
      Check_Instructions_By ("");
   end Instructions_Given_For_The_Person_Say_By_Whom;

   procedure Unattended_And_A_Wait_Limit_Are_Checked
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Refuse (A2, A3, A4 : String) is
         F : aliased Fixture;
      begin
         Set_Up_Asking (F, Done ("Done", "built"));
         Assert
           (Run (Env (F), Args ("Asking", A2, A3, A4)) = 2
            and then F.Registry.Ids.Is_Empty,
            A2 & " " & A3 & " " & A4 & " is a usage error that runs nothing");
      end Refuse;
   begin
      Refuse ("--interactive", "--unattended", "");
      Refuse ("--unattended", "--wait-limit", "1h");
      Refuse ("--interactive", "--wait-limit", "1h");
      Refuse ("--wait-limit", "soon", "");
      Refuse ("--unattended", "--unattended", "");
   end Unattended_And_A_Wait_Limit_Are_Checked;

   ---------------------------------------------------------------------------
   --  A run that is paused between two steps
   ---------------------------------------------------------------------------

   --  What happens to `pause.json` when the run records an event whose line
   --  has Seen in it: Content is written there, or the file goes when
   --  Content is empty.
   type Pause_Change is record
      Seen    : Unbounded_String;
      Content : Unbounded_String;
   end record;

   package Pause_Change_Vectors is new Ada.Containers.Vectors
     (Positive, Pause_Change);

   --  A registry in which a person pauses the run and lets it go on as its
   --  events come, each of Changes once and in order. It notes the summary
   --  and whether there is a `pause.json` as each event is recorded.
   type Pausing_Registry is limited new Fake_Registry.Fake_Registry with
   record
      Changes   : Pause_Change_Vectors.Vector;

      --  After so many reads of `pause.json` it says that the run may go
      --  on; 0 never does.
      Held_For  : Natural := 0;
      Lines     : Fake_Registry.Texts.Vector;
      Summaries : Fake_Registry.Texts.Vector;
      Requests  : Fake_Registry.Texts.Vector;
   end record;

   --  How often a Pausing_Registry read `pause.json`.
   Pause_Reads : Natural := 0;

   overriding
   function Append_Event
     (F : in out Pausing_Registry; Id, Line : String) return Boolean;

   overriding
   function Read_Pause
     (F : Pausing_Registry; Id : String) return Registry_Store.Maybe_Content;

   Pause_It  : constant String :=
     "{""paused"":true,""since"":""2026-12-17T13:50:00+01:00""}";
   Let_It_Go : constant String :=
     "{""paused"":false,""since"":""2026-12-17T13:51:00+01:00""}";
   Claude_Pauses : constant String :=
     "{""paused"":true,""by"":""claude"","
     & """since"":""2026-12-17T13:50:00+01:00""}";
   Claude_Lets_Go : constant String :=
     "{""paused"":false,""by"":""claude"","
     & """since"":""2026-12-17T13:51:00+01:00""}";

   overriding
   function Append_Event
     (F : in out Pausing_Registry; Id, Line : String) return Boolean
   is
      Request : constant Registry_Store.Maybe_Content :=
        Fake_Registry.Fake_Registry (F).Read_Pause (Id);
      Changed : Boolean := True;
   begin
      F.Lines.Append (Line);
      F.Summaries.Append (To_String (F.Read_Summary (Id).Value));
      F.Requests.Append
        (if Request.Found then To_String (Request.Value) else "");
      if not F.Changes.Is_Empty
        and then Has (Line, To_String (F.Changes.First_Element.Seen))
      then
         declare
            Content : constant String :=
              To_String (F.Changes.First_Element.Content);
         begin
            F.Changes.Delete_First;
            Changed :=
              (if Content = "" then F.Remove_Pause (Id)
               else F.Replace_Pause (Id, Content));
         end;
      end if;
      return Fake_Registry.Fake_Registry (F).Append_Event (Id, Line)
        and then Changed;
   end Append_Event;

   overriding
   function Read_Pause
     (F : Pausing_Registry; Id : String) return Registry_Store.Maybe_Content
   is
   begin
      Pause_Reads := Pause_Reads + 1;
      if F.Held_For > 0 and then Pause_Reads > F.Held_For then
         return (Found => True, Value => To_Unbounded_String (Claude_Lets_Go));
      end if;
      return Fake_Registry.Fake_Registry (F).Read_Pause (Id);
   end Read_Pause;

   --  When the event Kind of Step is recorded, Content is asked for.
   procedure On
     (R : in out Pausing_Registry; Kind, Step, Content : String) is
   begin
      R.Changes.Append
        (Pause_Change'
           (Seen    =>
              To_Unbounded_String
                ("""kind"":""" & Kind & """,""step"":""" & Step & """"),
            Content => To_Unbounded_String (Content)));
   end On;

   --  The place of the event Kind of Step among those R recorded, 0 when it
   --  is not there.
   function Place
     (R : Pausing_Registry; Kind, Step : String) return Natural is
   begin
      for I in R.Lines.First_Index .. R.Lines.Last_Index loop
         if Has (R.Lines (I),
                 """kind"":""" & Kind & """,""step"":""" & Step & """")
         then
            return I;
         end if;
      end loop;
      return 0;
   end Place;

   --  Whether R recorded that the run held right before Step started, and
   --  each of the two events with Detail.
   function Held_Before
     (R : Pausing_Registry; Step, Detail : String) return Boolean
   is
      Paused : constant Natural := Place (R, "run.paused", Step);
   begin
      return Paused > 0
        and then Place (R, "run.resumed", Step) = Paused + 1
        and then Place (R, "step.started", Step) = Paused + 2
        and then Has (R.Lines (Paused), """detail"":" & Detail & "}")
        and then Has (R.Lines (Paused + 1), """detail"":" & Detail & "}");
   end Held_Before;

   function Never_Held (R : Pausing_Registry) return Boolean is
     (not Has (Events_Of (R), """kind"":""run.paused""")
      and then not Has (Events_Of (R), """kind"":""run.resumed"""));

   function Request_Is_Gone (R : Pausing_Registry) return Boolean is
     (not Fake_Registry.Fake_Registry (R).Read_Pause
            (To_String (R.Ids.First_Element)).Found);

   Is_Paused : constant String := """attention"":{""state"":""paused"",";

   --  Develop, then Review, which approves.
   Straight : constant String :=
     "{""Develop"":[" & Done ("Done", "first") & "],""Review"":["
     & Done ("Approved", "looks good") & "]}";

   procedure Set_Up_Pausing (F : in out Fixture; Script : String) is
   begin
      Pause_Reads := 0;
      Set_Up (F, Script);
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
   end Set_Up_Pausing;

   procedure A_Paused_Run_Holds_Between_Two_Steps
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Pausing_Registry;
   begin
      Set_Up_Pausing (F, Straight);
      On (R, "step.started", "Develop", Claude_Pauses);
      --  Read before Develop, before Review, as the run starts to hold, and
      --  once more a second later.
      R.Held_For := 3;
      Assert
        (Run (Env_With (F, R'Access), Args ("Dev")) = 0,
         "it completes: " & F.Base.Console.Err_Text);
      Assert
        (Held_Before (R, "Review", "{""by"":""claude""}")
         and then Place (R, "run.paused", "Review")
                  = Place (R, "step.finished", "Develop") + 1,
         "Develop ended, then the run held before Review: " & Events_Of (R));
      Assert (Pause_Reads = 4, "it read again until it could go on");
      declare
         Paused : constant Positive := Place (R, "run.paused", "Review");
      begin
         Assert
           (Has (R.Summaries (Paused), Is_Paused)
            and then Has (R.Summaries (Paused), """status"":""running""")
            and then Has
                       (R.Summaries (Paused), """current_step"":""Review"""),
            "the record says so: " & R.Summaries (Paused));
         Assert
           (Has (R.Summaries (Paused + 1),
                 """attention"":{""state"":""running"",")
            and then R.Requests (Paused + 1) = "",
            "then it runs again, with the request gone: "
            & R.Summaries (Paused + 1));
      end;
   end A_Paused_Run_Holds_Between_Two_Steps;

   procedure A_Run_Can_Hold_Before_Its_First_Step
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Pausing_Registry;
   begin
      Set_Up_Pausing (F, Straight);
      On (R, "run.started", "Develop", Pause_It);
      On (R, "run.paused", "Develop", "");
      Assert
        (Run (Env_With (F, R'Access), Args ("Dev")) = 0,
         "it completes: " & F.Base.Console.Err_Text);
      Assert
        (Held_Before (R, "Develop", "null"),
         "it held until the request was gone, for the person: "
         & Events_Of (R));
   end A_Run_Can_Hold_Before_Its_First_Step;

   procedure A_Pause_Taken_Back_In_Time_Holds_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Pausing_Registry;
   begin
      Set_Up_Pausing (F, Straight);
      On (R, "step.started", "Develop", Pause_It);
      On (R, "step.finished", "Develop", Let_It_Go);
      Assert
        (Run (Env_With (F, R'Access), Args ("Dev")) = 0,
         "it completes: " & F.Base.Console.Err_Text);
      Assert (Never_Held (R), "it never held: " & Events_Of (R));
      Assert
        (R.Requests (Place (R, "step.finished", "Develop")) = Pause_It
         and then R.Requests (Place (R, "step.started", "Review")) = "",
         "and the request was gone before the next step");
   end A_Pause_Taken_Back_In_Time_Holds_Nothing;

   procedure A_Pause_During_The_Last_Step_Is_Ignored
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Check (Script : String; Code : Exit_Code) is
         F : aliased Fixture;
         R : aliased Pausing_Registry;
      begin
         Set_Up_Pausing (F, Script);
         On (R, "step.started", "Review", Pause_It);
         Assert
           (Run (Env_With (F, R'Access), Args ("Dev")) = Code,
            "it ends as it would have: " & F.Base.Console.Err_Text);
         Assert
           (R.Changes.Is_Empty and then Never_Held (R),
            "it never held: " & Events_Of (R));
         Assert (Request_Is_Gone (R), "and the request is gone");
      end Check;
   begin
      Check (Straight, 0);
      Check
        ("{""Develop"":[" & Done ("Done", "first") & "],""Review"":["
         & "{""fail"":""quota_exhausted"",""message"":""limit""}]}",
         1);
   end A_Pause_During_The_Last_Step_Is_Ignored;

   procedure A_Run_Can_Hold_After_A_Caught_Failure
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Pausing_Registry;
   begin
      Pause_Reads := 0;
      Set_Up_Handled
        (F,
         "{" & Build_Fails & ",""Diagnose"":["
         & Done ("Gave_Up", "cannot fix") & "]}");
      On (R, "step.started", "Build", Pause_It);
      On (R, "run.paused", "Diagnose", Let_It_Go);
      Assert
        (Run (Env_With (F, R'Access), Args ("Handled")) = 0,
         "it completes: " & F.Base.Console.Err_Text);
      Assert
        (Held_Before (R, "Diagnose", "null")
         and then Place (R, "run.paused", "Diagnose")
                  = Place (R, "failure.caught", "Build") + 1,
         "it held before the handler: " & Events_Of (R));
   end A_Run_Can_Hold_After_A_Caught_Failure;

   procedure An_Unattended_Run_Says_It_Is_Paused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Pausing_Registry;
   begin
      Set_Up_Pausing (F, Straight);
      On (R, "step.started", "Develop", Pause_It);
      On (R, "run.paused", "Review", Let_It_Go);
      Assert
        (Run (Env_With (F, R'Access), Args ("Dev", "--unattended")) = 0,
         "it completes: " & F.Base.Console.Err_Text);
      Assert
        (Held_Before (R, "Review", "null"),
         "it held before Review: " & Events_Of (R));
      declare
         Paused : constant Positive := Place (R, "run.paused", "Review");
      begin
         Assert
           (not Has (R.Summaries (Paused - 1), """attention""")
            and then Has (R.Summaries (Paused), Is_Paused)
            and then not Has (R.Summaries (Paused + 1), """attention"""),
            "it has attention only while it holds: "
            & R.Summaries (Paused));
      end;
   end An_Unattended_Run_Says_It_Is_Paused;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Commands.Run");
   end Name;

   procedure A_Read_Only_Run_Nothing_Can_Check_Warns_On_Standard_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, "{""Look"":[" & Done ("Done", "seen") & "]}");
      F.Files.Add_File
        ("/defs/Look.synapse",
         "Pipeline Look { Look [Harness => Claude, Prompt => ""Look."", "
         & "Permissions => Read_Only]; }");
      Assert (Run (Env (F), Args ("Look")) = 0, "it completes");
      Assert
        (Has
           (F.Base.Console.Err_Text,
            "warning: step Look is Read_Only, but nothing checks")
         and then not Has (F.Base.Console.Out_Text, "warning"),
         "the warning is on standard error: " & F.Base.Console.Err_Text);
   end A_Read_Only_Run_Nothing_Can_Check_Warns_On_Standard_Error;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Pipeline_Is_Run_To_Its_End'Access,
         "A pipeline is run to its end");
      Register_Routine
        (T, A_Read_Only_Run_Nothing_Can_Check_Warns_On_Standard_Error'Access,
         "A read only run nothing can check warns on standard error");
      Register_Routine
        (T, A_Failed_Run_Says_Where_And_Why'Access,
         "A failed run says where and why");
      Register_Routine
        (T, A_Script_That_Runs_Out_Fails_The_Run'Access,
         "A script that runs out fails the run");
      Register_Routine
        (T, A_Pipeline_That_Cannot_Run_Is_Refused_Before_Any_Session'Access,
         "A pipeline that cannot run is refused before any session");
      Register_Routine
        (T, A_Broken_Definition_Elsewhere_Is_Only_A_Warning'Access,
         "A broken definition elsewhere is only a warning");
      Register_Routine
        (T, An_Unattended_Run_Takes_An_Ask_Edge_At_Once'Access,
         "An unattended run takes an Ask edge at once");
      Register_Routine
        (T, A_Step_That_Asks_Waits_For_The_Answer'Access,
         "A step that asks waits for the answer");
      Register_Routine
        (T, On_A_Terminal_The_Status_Line_Is_Drawn'Access,
         "On a terminal the status line is drawn");
      Register_Routine
        (T, An_Unattended_Run_Waits_For_Nobody'Access,
         "An unattended run waits for nobody");
      Register_Routine
        (T, A_Wait_Past_Its_Limit_Fails_The_Run'Access,
         "A wait past its limit fails the run");
      Register_Routine
        (T, A_Person_Takes_An_Ask_Edge_Through_The_Record'Access,
         "A person takes an Ask edge through the record");
      Register_Routine
        (T, A_Person_Instructs_The_Step_Through_The_Record'Access,
         "A person instructs the step through the record");
      Register_Routine
        (T, An_Edge_Taken_For_The_Person_Says_By_Whom'Access,
         "An edge taken for the person says by whom");
      Register_Routine
        (T, Instructions_Given_For_The_Person_Say_By_Whom'Access,
         "Instructions given for the person say by whom");
      Register_Routine
        (T, Unattended_And_A_Wait_Limit_Are_Checked'Access,
         "Unattended and a wait limit are checked");
      Register_Routine
        (T, Enter_Takes_An_Ask_Edge'Access, "Enter takes an Ask edge");
      Register_Routine
        (T, The_End_Of_The_Input_Takes_An_Ask_Edge'Access,
         "The end of the input takes an Ask edge");
      Register_Routine
        (T, Instructions_Continue_The_Step'Access,
         "Instructions continue the step");
      Register_Routine
        (T, A_Second_Blocked_Asks_Again'Access,
         "A second Blocked asks again");
      Register_Routine
        (T, Interactive_Starts_Each_Harness_On_The_Terminal'Access,
         "Interactive starts each harness on the terminal");
      Register_Routine
        (T, Interactive_Needs_The_Process_Runner'Access,
         "Interactive needs the process runner");
      Register_Routine
        (T, The_Runner_Must_Be_Available'Access,
         "The runner must be available");
      Register_Routine
        (T, A_Setting_That_Is_Wrong_Stops_The_Run_At_Once'Access,
         "A setting that is wrong stops the run at once");
      Register_Routine
        (T, The_Input_Is_Read_From_A_File_Or_Standard_Input'Access,
         "The input is read from a file or standard input");
      Register_Routine
        (T, A_Run_With_Only_A_Home_Is_Recorded_In_The_Default_Root'Access,
         "A run with only a home is recorded in the default root");
      Register_Routine
        (T, A_Run_Is_Offered_To_Introspection'Access,
         "A run is offered to introspection");
      Register_Routine
        (T, Without_A_Work_Directory_There_Is_Nowhere_To_Listen'Access,
         "Without a work directory there is nowhere to listen");
      Register_Routine
        (T, Introspection_That_Fails_Leaves_The_Run_As_It_Was'Access,
         "Introspection that fails leaves the run as it was");
      Register_Routine
        (T, A_Run_Is_Recorded_In_The_Registry'Access,
         "A run is recorded in the registry");
      Register_Routine
        (T, Each_Visit_Keeps_Its_Output'Access,
         "Each visit keeps its output");
      Register_Routine
        (T, Only_The_Accepted_Try_Keeps_Its_Output'Access,
         "Only the accepted try keeps its output");
      Register_Routine
        (T, A_Failed_Step_Keeps_No_Output'Access,
         "A failed step keeps no output");
      Register_Routine
        (T, A_Registry_That_Fails_Leaves_The_Run_As_It_Was'Access,
         "A registry that fails leaves the run as it was");
      Register_Routine
        (T, The_Arguments_Are_Checked'Access, "The arguments are checked");
      Register_Routine
        (T, A_Gate_Can_End_The_Run_Early'Access,
         "A gate can end the run early");
      Register_Routine
        (T, A_Run_Records_Its_Parent_And_Process'Access,
         "A run records its parent and process");
      Register_Routine
        (T, Parent_Depth_And_Data_Are_Checked'Access,
         "--parent, --depth and --data are checked");
      Register_Routine
        (T, Data_Gives_Only_The_Declared_Fields'Access,
         "--data gives only the declared fields");
      Register_Routine
        (T, Data_That_Is_Not_An_Object_Is_Refused'Access,
         "--data that is not a JSON object is refused");
      Register_Routine
        (T, A_Pipeline_Step_Runs_Its_Child_Then_Converts'Access,
         "A pipeline step runs its child, then converts its result");
      Register_Routine
        (T, A_Run_Takes_The_Id_It_Is_Given'Access,
         "A run takes the id it is given");
      Register_Routine
        (T, An_Id_That_Is_Taken_Is_An_Error_And_Nothing_Runs'Access,
         "An id that is taken is an error and nothing runs");
      Register_Routine
        (T, A_Run_Is_Recorded_Under_The_Records_Root'Access,
         "A run is recorded under the records root");
      Register_Routine
        (T, An_Id_Needs_A_Work_Directory'Access,
         "An id needs a work directory");
      Register_Routine
        (T, A_Directory_That_Cannot_Be_Made_Refuses_The_Id'Access,
         "A directory that cannot be made refuses the id");
      Register_Routine
        (T, An_Id_That_Is_Not_Plain_Is_A_Usage_Error'Access,
         "An id that is not plain is a usage error");
      Register_Routine
        (T, A_Run_Given_A_Name_Records_It'Access,
         "A run given a name records it");
      Register_Routine
        (T, A_Run_Without_A_Name_Records_None'Access,
         "A run without a name records none");
      Register_Routine
        (T, A_Name_That_Is_Too_Long_Is_A_Usage_Error'Access,
         "A name that is too long is a usage error and nothing runs");
      Register_Routine
        (T, A_Selection_Starts_Every_Step_With_Its_Choices'Access,
         "a selection starts every step with its choices");
      Register_Routine
        (T, A_Selection_That_Is_Refused_Starts_Nothing'Access,
         "a selection that is refused starts nothing");
      Register_Routine
        (T, A_Name_Given_Twice_Is_A_Usage_Error'Access,
         "--name given twice is a usage error");
      Register_Routine
        (T, A_Missing_Required_Field_Is_Refused_With_No_Record'Access,
         "An input missing a required field is refused with code 2 and no "
         & "record");
      Register_Routine
        (T, An_Unknown_Field_Is_Refused'Access,
         "An unknown field is refused");
      Register_Routine
        (T, A_Plain_String_Becomes_The_One_Required_Field'Access,
         "A plain string becomes the one required field");
      Register_Routine
        (T, Every_Input_Problem_Is_Reported'Access,
         "Every problem is reported");
      Register_Routine
        (T, A_Pipeline_Without_Input_Runs_Any_Input'Access,
         "A pipeline without Input runs any input as before");
      Register_Routine
        (T, A_Run_Nobody_Watches_Takes_The_Route_Without_Extensions'Access,
         "A run nobody watches takes the route it takes without extensions");
      Register_Routine
        (T, Each_Question_Is_Recorded_With_Its_Answer'Access,
         "Each question is recorded with its answer");
      Register_Routine
        (T, A_Guard_That_Fails_After_A_No_Fails_The_Run'Access,
         "A guard that fails after a no fails the run");
      Register_Routine
        (T, A_Caught_Failure_Is_Recorded_And_The_Handler_Runs'Access,
         "A caught failure is recorded and the handler runs");
      Register_Routine
        (T,
         A_Handler_That_Takes_No_Edge_Fails_With_The_Caught_Failure'Access,
         "A handler that takes no edge fails with the caught failure");
      Register_Routine
        (T, The_Person_Is_Asked_And_A_Yes_And_A_No_Are_Taken'Access,
         "The person is asked, and a yes and a no are taken");
      Register_Routine
        (T, Only_Y_And_Yes_Are_A_Yes'Access, "Only y and yes are a yes");
      Register_Routine
        (T, The_End_Of_The_Input_Ends_The_Questions_Line'Access,
         "The end of the input ends the question's line");
      Register_Routine
        (T, Anything_Else_Asks_Again'Access, "Anything else asks again");
      Register_Routine
        (T, The_Result_Cannot_Drive_The_Terminal'Access,
         "The result cannot drive the terminal");
      Register_Routine
        (T, A_Run_That_Asks_Says_It_Is_Waiting'Access,
         "A run that asks says it is waiting");
      Register_Routine
        (T, A_Yes_Past_The_Step_Ceiling_Fails_The_Run'Access,
         "A yes past the step ceiling fails the run");
      Register_Routine
        (T, A_Paused_Run_Holds_Between_Two_Steps'Access,
         "A paused run holds between two steps");
      Register_Routine
        (T, A_Run_Can_Hold_Before_Its_First_Step'Access,
         "A run can hold before its first step");
      Register_Routine
        (T, A_Pause_Taken_Back_In_Time_Holds_Nothing'Access,
         "A pause taken back in time holds nothing");
      Register_Routine
        (T, A_Pause_During_The_Last_Step_Is_Ignored'Access,
         "A pause during the last step is ignored");
      Register_Routine
        (T, A_Run_Can_Hold_After_A_Caught_Failure'Access,
         "A run can hold after a caught failure");
      Register_Routine
        (T, An_Unattended_Run_Says_It_Is_Paused'Access,
         "An unattended run says it is paused");
   end Register_Tests;

end Synapse.Pipeline.Commands.Run.Tests;
