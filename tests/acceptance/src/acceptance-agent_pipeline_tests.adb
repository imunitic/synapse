with Ada.Calendar;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Core.Text_Lists;

with AUnit.Assertions;

with Acceptance.Fixtures;

package body Acceptance.Agent_Pipeline_Tests is

   use Acceptance.Fixtures;
   use Ada.Strings.Unbounded;
   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   function Out_Of (R : Result) return String is (To_String (R.Output));

   function Err_Of (R : Result) return String is (To_String (R.Errors));

   --  Text without the progress lines a run without a terminal prints on
   --  standard error ("run <id>" and "step <name> (<harness>, ...)"), so
   --  that what is left is the line each finished step prints.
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

   ---------------------------------------------------------------------------
   --  A scratch tree to run in
   ---------------------------------------------------------------------------

   procedure Set_Up (F : in out Fixture) is
   begin
      Unset_Env (F, "SYNAPSE_PIPELINE_HARNESS");
      Unset_Env (F, "SYNAPSE_PIPELINE_TIMEOUT");
      Unset_Env (F, "SYNAPSE_PIPELINE_IDLE_TIMEOUT");
      Unset_Env (F, "SYNAPSE_PIPELINE_COMMAND_TIMEOUT");
      Unset_Env (F, "SYNAPSE_PIPELINE_MAX_STEPS");
      Unset_Env (F, "SYNAPSE_PIPELINE_RUNNER");
      Unset_Env (F, "SYNAPSE_PIPELINE_SCRIPT");
      Unset_Env (F, "SYNAPSE_PIPELINE_CHANGES_FILE_LIMIT");
      Set_Env (F, "SYNAPSE_PIPELINE_PATH", Root (F) & "/defs");
      Set_Env (F, "SYNAPSE_WORK_DIR", Work_Root (F));
   end Set_Up;

   procedure Define (F : Fixture; Name, Text : String) is
   begin
      Write_File (Root (F) & "/defs/" & Name & ".synapse", Text);
   end Define;

   --  A development pipeline whose review can send work back.
   procedure Define_Dev (F : Fixture) is
   begin
      Define
        (F, "Dev",
         "Pipeline Dev {" & LF
         & "   Develop [Harness => Claude, Prompt => ""Implement the "
         & "feature.""];" & LF
         & "   Review  [Harness => Claude, Prompt => ""Review it.""];" & LF
         & "   Review -> Develop [When => Changes_Requested, "
         & "Max_Iterations => 3];" & LF & "}" & LF);
   end Define_Dev;

   procedure Use_Script (F : in out Fixture; Text : String) is
   begin
      Write_File (Root (F) & "/answers.json", Text);
      Set_Env (F, "SYNAPSE_PIPELINE_RUNNER", "scripted");
      Set_Env (F, "SYNAPSE_PIPELINE_SCRIPT", Root (F) & "/answers.json");
   end Use_Script;

   function Answer
     (Outcome, Summary : String; Delay_Seconds : String := "") return String is
     ("{""outcome"":""" & Outcome & """,""summary"":""" & Summary
      & """,""data"":{}"
      & (if Delay_Seconds = "" then ""
         else ",""delay_seconds"":" & Delay_Seconds) & "}");

   Review_Loop : constant String :=
     "{""Develop"":[" & Answer ("Done", "first") & ","
     & Answer ("Done", "second") & "],""Review"":["
     & Answer ("Changes_Requested", "two issues") & ","
     & Answer ("Approved", "looks good") & "]}";

   --  A `claude` that answers as the real one prints, ahead of any other on
   --  PATH, with Body as the rest of its script after the prompt is read.
   procedure Install_Claude (F : in out Fixture; Script_Body : String) is
      Path : constant String := Root (F) & "/bin/claude";
   begin
      Write_File
        (Path,
         "#!/bin/sh" & LF & "prompt=$(cat)" & LF & Script_Body & LF);
      Make_Executable (Path);
      Set_Env (F, "PATH", Root (F) & "/bin:/usr/bin:/bin");
   end Install_Claude;

   Says_Done : constant String :=
     "printf '%s' '{""type"":""result"","
       & """is_error"":false,""structured_output"":"
     & "{""outcome"":""Done"",""summary"":""did it"",""data"":{}},"
     & """usage"":{""input_tokens"":1,""output_tokens"":1}}'";

   ---------------------------------------------------------------------------
   --  check
   ---------------------------------------------------------------------------

   procedure Check_Shows_What_A_Pipeline_Would_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define
        (F, "Tester",
         "Agent Tester [Prompt => ""You are a tester.""];" & LF);
      Define
        (F, "Careful",
         "System Careful [Harness => Codex, Permissions => Read_Only];" & LF);
      Define
        (F, "Gate",
         "Pipeline Gate {" & LF
         & "   Test [Agent => Tester, System => Careful, Prompt => ""Test "
         & "it.""];" & LF & "}" & LF);
      declare
         R : constant Result := Run_Pipeline (F, "check", "Gate");
      begin
         Assert_Exit (R, 0, "check");
         Assert_Contains
           (Out_Of (R), "pipeline Gate  " & Root (F) & "/defs/Gate.synapse",
            "the pipeline and its file");
         Assert_Contains
           (Out_Of (R), "step Test  harness Codex", "the harness");
         Assert_Contains
           (Out_Of (R), Root (F) & "/defs/Careful.synapse",
            "where the system came from");
         Assert_Contains
           (Out_Of (R), Root (F) & "/defs/Tester.synapse",
            "where the agent came from");
      end;
   end Check_Shows_What_A_Pipeline_Would_Run;

   procedure Check_Reports_Every_Problem_Where_It_Is
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define
        (F, "Bad",
         "Pipeline Bad {" & LF
         & "   One [Harness => Claude, Permissions => Anything, "
         & "Prompt => ""x""];" & LF
         & "   One -> Nowhere;" & LF & "}" & LF);
      declare
         R : constant Result := Run_Pipeline (F, "check", "Bad");
      begin
         Assert_Exit (R, 1, "check");
         Assert_Contains
           (Err_Of (R), Root (F) & "/defs/Bad.synapse:2:",
            "the first problem has its file and line");
         Assert_Contains
           (Err_Of (R), "'Anything' is not a permission level",
            "and says what is wrong");
         Assert_Contains
           (Err_Of (R), "Nowhere", "the second problem is reported too");
         Assert_Equal (Out_Of (R), "", "nothing is printed as if all is well");
      end;
   end Check_Reports_Every_Problem_Where_It_Is;

   ---------------------------------------------------------------------------
   --  run, from a script
   ---------------------------------------------------------------------------

   procedure A_Scripted_Run_Follows_Its_Guards (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define_Dev (F);
      Use_Script (F, Review_Loop);
      declare
         R : constant Result := Run_Pipeline (F, "run", "Dev");
      begin
         Assert_Exit (R, 0, "run");
         Assert_Equal
           (Finished (Err_Of (R)),
            "step Develop: Done -> Review" & LF
            & "step Review: Changes_Requested -> Develop" & LF
            & "step Develop: Done -> Review" & LF
            & "step Review: Approved -> done" & LF,
            "a line for each step, on standard error");
         Assert_Equal
           (Out_Of (R),
            "{""outcome"":""Approved"",""summary"":""looks good"","
            & """data"":{}}" & LF,
            "the last result, on standard output");
      end;
   end A_Scripted_Run_Follows_Its_Guards;

   procedure A_Step_That_Fails_Stops_The_Run (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define_Dev (F);
      Use_Script
        (F, "{""Develop"":[" & Answer ("Done", "first") & "],""Review"":[]}");
      declare
         R : constant Result := Run_Pipeline (F, "run", "Dev");
      begin
         Assert_Exit (R, 1, "run");
         Assert_Contains
           (Err_Of (R), "error: step Review failed: execution_error:",
            "the step and the kind of failure");
         Assert_Equal (Out_Of (R), "", "no result is printed");
      end;
   end A_Step_That_Fails_Stops_The_Run;

   procedure A_Pipeline_That_Cannot_Run_Starts_No_Session
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Use_Script (F, Review_Loop);
      declare
         R : constant Result := Run_Pipeline (F, "run", "Missing");
      begin
         Assert_Exit (R, 1, "run");
         Assert_Contains
           (Err_Of (R), "there is no pipeline named 'Missing'", "it says so");
      end;
   end A_Pipeline_That_Cannot_Run_Starts_No_Session;

   ---------------------------------------------------------------------------
   --  run, through a harness program
   ---------------------------------------------------------------------------

   procedure A_Harness_Is_Run_As_A_Program_With_The_Settings_It_Needs
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define
        (F, "One",
         "Pipeline One { Work [Harness => Claude, Prompt => ""Do it.""]; }"
         & LF);
      Install_Claude
        (F,
         "{ printf 'args:'; for a in ""$@""; do printf ' %s' ""$a""; done;"
         & " echo; echo ""cwd:$(pwd)""; echo ""work:$SYNAPSE_WORK_DIR"";"
         & " echo ""prompt:$prompt""; } > """ & Root (F) & "/seen.log""" & LF
         & Says_Done);
      declare
         R    : constant Result := Run_Pipeline (F, "run", "One");
         Seen : constant String := Read_File (Root (F) & "/seen.log");
      begin
         Assert_Exit (R, 0, "run");
         Assert_Contains
           (Out_Of (R), """summary"":""did it""", "the harness's result");
         Assert_Contains (Seen, "args: -p ", "headless");
         Assert_Contains
           (Seen, "--permission-mode auto",
            "a step with no level is left to Claude's auto mode");
         Assert
           (Contains (Seen, "cwd:" & Repo (F))
            or else Contains (Seen, "cwd:/private" & Repo (F)),
            "in the working directory: " & Seen);
         Assert_Contains
           (Seen, "work:" & Work_Root (F), "with the work directory it was given");
         Assert_Contains (Seen, "Do it.", "the step's prompt");
      end;
   end A_Harness_Is_Run_As_A_Program_With_The_Settings_It_Needs;

   procedure The_Input_Reaches_The_First_Session (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define
        (F, "One",
         "Pipeline One { Work [Harness => Claude, Prompt => ""Do it.""]; }"
         & LF);
      Install_Claude
        (F,
         "case ""$prompt"" in *'""task"":""build""'*) s=input-seen;;"
         & " *) s=input-missing;; esac" & LF
         & "printf '{""type"":""result"","
           & """is_error"":false,""structured_output"":"
         & "{""outcome"":""Done"",""summary"":""%s"",""data"":{}}}' ""$s""");
      Write_File (Root (F) & "/input.json", "{""task"":""build""}");
      declare
         From_File  : constant Result :=
           Run_Pipeline (F, "run", "One", "--input", Root (F) & "/input.json");
         From_Stdin : constant Result :=
           Run_Pipeline_Stdin
             (F, "{""task"":""build""}", "run", "One", "--input", "-");
         Without    : constant Result := Run_Pipeline (F, "run", "One");
      begin
         Assert_Contains (Out_Of (From_File), "input-seen", "from a file");
         Assert_Contains (Out_Of (From_Stdin), "input-seen", "from stdin");
         Assert_Contains (Out_Of (Without), "input-missing", "or none");
      end;
   end The_Input_Reaches_The_First_Session;

   --  How many files and directories Dir holds; none when it is not there.
   function Entries_In (Dir : String) return Natural is
      Count  : Natural := 0;
      Search : Ada.Directories.Search_Type;
      Item   : Ada.Directories.Directory_Entry_Type;
   begin
      if not Ada.Directories.Exists (Dir) then
         return 0;
      end if;
      Ada.Directories.Start_Search (Search, Dir, "");
      while Ada.Directories.More_Entries (Search) loop
         Ada.Directories.Get_Next_Entry (Search, Item);
         if Ada.Directories.Simple_Name (Item) not in "." | ".." then
            Count := Count + 1;
         end if;
      end loop;
      Ada.Directories.End_Search (Search);
      return Count;
   end Entries_In;

   procedure A_Bad_Input_Is_Refused_Before_Anything_Starts
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define
        (F, "Declared",
         "Pipeline Declared [Input => {""fields"": {""task_id"": "
         & "{""type"": ""string"", ""required"": true, "
         & """description"": ""The task.""}}}] {" & LF
         & "   Work [Harness => Claude, Prompt => ""Do it.""];" & LF
         & "}" & LF);
      Install_Claude
        (F, "touch """ & Root (F) & "/started""" & LF & Says_Done);
      Write_File (Root (F) & "/input.json", "{""task"":""build""}");
      declare
         R : constant Result :=
           Run_Pipeline
             (F, "run", "Declared", "--input", Root (F) & "/input.json");
         Runs : constant String := Work (F) & "/pipelines";
      begin
         Assert_Exit (R, 2, "run");
         Assert_Contains
           (Err_Of (R), "error: input.task: unknown field",
            "the unknown field");
         Assert_Contains
           (Err_Of (R), "error: input.task_id: required field is missing",
            "and the missing one");
         Assert (Out_Of (R) = "", "nothing on standard output: " & Out_Of (R));
         Assert
           (not Ada.Directories.Exists (Root (F) & "/started"),
            "no session started");
         Assert
           (Entries_In (Runs) = 0, "no execution in the work directory");
      end;
   end A_Bad_Input_Is_Refused_Before_Anything_Starts;

   --  A step's `Data` with one required string field Name, described as
   --  Description.
   function Data_With (Name, Description : String) return String is
     ("{""fields"": {""" & Name & """: {""type"": ""string"", "
      & """required"": true, ""description"": """ & Description & """}}}");

   --  A `claude` body that keeps the prompt of its Nth session in
   --  prompt-N.txt under the root, and answers Done with First_Data in its
   --  first session and with Later_Data in every later one.
   function Numbering_Sessions
     (F : Fixture; First_Data, Later_Data : String) return String
   is
      Dir : constant String := Root (F);
      function Says (Data : String) return String is
        ("printf '%s' '{""type"":""result"",""is_error"":false,"
         & """structured_output"":{""outcome"":""Done"",""summary"":"
         & """did it"",""data"":" & Data & "}}'");
   begin
      return
        "n=$(cat """ & Dir & "/count"" 2>/dev/null || echo 0); n=$((n+1));"
        & " echo $n > """ & Dir & "/count""" & LF
        & "printf '%s' ""$prompt"" > """ & Dir & "/prompt-$n.txt""" & LF
        & "if [ $n -eq 1 ]; then " & Says (First_Data) & "; else "
        & Says (Later_Data) & "; fi";
   end Numbering_Sessions;

   procedure A_Steps_Data_Reaches_The_Next_Step (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define
        (F, "Handing",
         "Pipeline Handing {" & LF
         & "   Find [Harness => Claude, Prompt => ""Find the note."", "
         & "Data => " & Data_With ("task_note", "The task note.") & "];" & LF
         & "   Work [Harness => Claude, Prompt => ""Work on it."", "
         & "Data => " & Data_With ("item", "The item worked on.") & "];"
         & LF & "}" & LF);
      Install_Claude
        (F,
         Numbering_Sessions
           (F, "{""task_note"":""tasks/t.md""}", "{""item"":""first""}"));
      declare
         R      : constant Result := Run_Pipeline (F, "run", "Handing");
         First  : constant String := Read_File (Root (F) & "/prompt-1.txt");
         Second : constant String := Read_File (Root (F) & "/prompt-2.txt");
      begin
         Assert_Exit (R, 0, "run");
         Assert_Contains
           (First,
            "Put these fields in data:" & LF
            & "- task_note (string, required): The task note.",
            "the first step is told what data to hand on");
         Assert_Contains
           (Second, """task_note"":""tasks/t.md""",
            "the second step sees the first step's task_note");
         Assert_Contains
           (Second,
            "Put these fields in data:" & LF
            & "- item (string, required): The item worked on.",
            "and its own data contract");
         Assert_Contains
           (Out_Of (R), """item"":""first""", "the last result has its data");
      end;
   end A_Steps_Data_Reaches_The_Next_Step;

   procedure Data_That_Breaks_A_Steps_Data_Fails_The_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define
        (F, "Strict",
         "Pipeline Strict {" & LF
         & "   Work [Harness => Claude, Prompt => ""Do it."", Retries => 1, "
         & "Data => " & Data_With ("item", "The item.") & "];" & LF
         & "}" & LF);
      Install_Claude (F, Numbering_Sessions (F, "{}", "{}"));
      declare
         R : constant Result := Run_Pipeline (F, "run", "Strict");
      begin
         Assert_Exit (R, 1, "run");
         Assert_Equal
           (Read_File (Root (F) & "/count"), "2" & LF, "two sessions ran");
         Assert
           (not Contains
                  (Read_File (Root (F) & "/prompt-1.txt"),
                   "Your last answer was refused:"),
            "the first prompt refuses nothing");
         Assert_Contains
           (Read_File (Root (F) & "/prompt-2.txt"),
            "Your last answer was refused:" & LF
            & "- data.item: required field is missing",
            "the retry names the problem");
         Assert_Contains
           (Err_Of (R),
            "error: step Work failed: result_contract_failure: "
            & "data.item: required field is missing",
            "the run fails with that kind");
         Assert_Equal (Out_Of (R), "", "no result is printed");
      end;
   end Data_That_Breaks_A_Steps_Data_Fails_The_Run;

   procedure Check_Refuses_A_Guard_That_Reads_An_Undeclared_Data_Field
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define
        (F, "Guarded",
         "Pipeline Guarded {" & LF
         & "   Work [Harness => Claude, Prompt => ""Do it."", "
         & "Data => " & Data_With ("item", "The item.") & "];" & LF
         & "   Again [Harness => Claude, Prompt => ""Again.""];" & LF
         & "   Work -> Again [When => {""=="": [{""var"": ""data.other""}, "
         & """x""]}];" & LF
         & "   Work -> End;" & LF & "}" & LF);
      declare
         R : constant Result := Run_Pipeline (F, "check", "Guarded");
      begin
         Assert_Exit (R, 1, "check");
         Assert_Contains
           (Err_Of (R), Root (F) & "/defs/Guarded.synapse:4:",
            "at the guard");
         Assert_Contains
           (Err_Of (R),
            "step 'Work' does not declare the data field 'other'",
            "naming the field");
      end;
   end Check_Refuses_A_Guard_That_Reads_An_Undeclared_Data_Field;

   --  A pipeline header that declares the field Name in its `Data`, as
   --  Data_With describes it.
   function Declaring (Pipeline, Name, Description : String) return String is
     ("Pipeline " & Pipeline & " [Data => " & Data_With (Name, Description)
      & "] {" & LF);

   procedure A_Steps_Named_Data_Reaches_The_Next_Step
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define
        (F, "Naming",
         Declaring ("Naming", "task_note", "The task note.")
         & "   Find [Harness => Claude, Prompt => ""Find the note."", "
         & "Data => [""task_note""]];" & LF
         & "   Work [Harness => Claude, Prompt => ""Work on it.""];" & LF
         & "}" & LF);
      Install_Claude
        (F, Numbering_Sessions (F, "{""task_note"":""tasks/t.md""}", "{}"));
      declare
         R      : constant Result := Run_Pipeline (F, "run", "Naming");
         First  : constant String := Read_File (Root (F) & "/prompt-1.txt");
         Second : constant String := Read_File (Root (F) & "/prompt-2.txt");
      begin
         Assert_Exit (R, 0, "run");
         Assert_Contains
           (First,
            "Put these fields in data:" & LF
            & "- task_note (string, required): The task note.",
            "the first step is told the declared field");
         Assert_Contains
           (Second, """task_note"":""tasks/t.md""",
            "the second step sees the first step's task_note");
      end;
   end A_Steps_Named_Data_Reaches_The_Next_Step;

   procedure Check_Refuses_A_Step_That_Names_An_Undeclared_Data_Field
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define
        (F, "Undeclared",
         Declaring ("Undeclared", "task_note", "The task note.")
         & "   Work [Harness => Claude, Prompt => ""Do it."", "
         & "Data => [""task_note"", ""item""]];" & LF
         & "}" & LF);
      declare
         R : constant Result := Run_Pipeline (F, "check", "Undeclared");
      begin
         Assert_Exit (R, 1, "check");
         Assert_Contains
           (Err_Of (R), Root (F) & "/defs/Undeclared.synapse:2:",
            "at the step");
         Assert_Contains
           (Err_Of (R),
            "step 'Work' names the data field 'item', which the pipeline "
            & "does not declare",
            "naming the field");
      end;
   end Check_Refuses_A_Step_That_Names_An_Undeclared_Data_Field;

   procedure Check_Refuses_An_Inline_Field_Under_A_Declared_Name
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define
        (F, "Shadowed",
         Declaring ("Shadowed", "task_note", "The task note.")
         & "   Work [Harness => Claude, Prompt => ""Do it."", "
         & "Data => " & Data_With ("task_note", "Another note.") & "];" & LF
         & "}" & LF);
      declare
         R : constant Result := Run_Pipeline (F, "check", "Shadowed");
      begin
         Assert_Exit (R, 1, "check");
         Assert_Contains
           (Err_Of (R),
            "step 'Work' declares the data field 'task_note' inline, which "
            & "the pipeline declares; name it instead",
            "naming the field");
      end;
   end Check_Refuses_An_Inline_Field_Under_A_Declared_Name;

   procedure Check_Warns_About_A_Declared_Data_Field_No_Step_Names
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define
        (F, "Unused",
         Declaring ("Unused", "task_note", "The task note.")
         & "   Work [Harness => Claude, Prompt => ""Do it.""];" & LF
         & "}" & LF);
      declare
         R : constant Result := Run_Pipeline (F, "check", "Unused");
      begin
         Assert_Exit (R, 0, "check");
         Assert_Contains
           (Err_Of (R),
            "warning: " & Root (F) & "/defs/Unused.synapse:1:",
            "a warning at the pipeline");
         Assert_Contains
           (Err_Of (R),
            "the pipeline declares the data field 'task_note', which no "
            & "step names",
            "naming the field");
      end;
   end Check_Warns_About_A_Declared_Data_Field_No_Step_Names;

   procedure A_Session_Past_Its_Limit_Is_Stopped (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F       : Fixture;
      Started : constant Ada.Calendar.Time := Ada.Calendar.Clock;
   begin
      Set_Up (F);
      Define
        (F, "Slow",
         "Pipeline Slow { Hang [Harness => Claude, Prompt => ""Wait."", "
         & "Timeout => ""2s""]; }" & LF);
      Install_Claude (F, "sleep 60");
      declare
         R     : constant Result := Run_Pipeline (F, "run", "Slow");
         Taken : constant Duration :=
           Ada.Calendar."-" (Ada.Calendar.Clock, Started);
      begin
         Assert_Exit (R, 1, "run");
         Assert_Contains
            (Err_Of (R),
             "step Hang failed: execution_error: timed out after 2 s",
            "it says which limit");
         Assert
           (Taken < 30.0,
            "and did not wait for the program:" & Taken'Image);
      end;
   end A_Session_Past_Its_Limit_Is_Stopped;

   procedure A_Quota_Is_Reported_With_When_It_Resets
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define
        (F, "Limited",
         "Pipeline Limited { Work [Harness => Claude, Prompt => ""x""]; }"
         & LF);
      Install_Claude
        (F,
         "printf '%s' '{""type"":""result"","
           & """is_error"":true,""result"":""You have hit your "
         & "limit. resets 9am""}'; exit 1");
      declare
         R : constant Result := Run_Pipeline (F, "run", "Limited");
      begin
         Assert_Exit (R, 1, "run");
         Assert_Contains
           (Err_Of (R), "quota_exhausted", "told from other errors");
         Assert_Contains (Err_Of (R), "resets at 9am", "with when it resets");
      end;
   end A_Quota_Is_Reported_With_When_It_Resets;

   procedure A_Harness_That_Is_Not_Installed_Is_Named
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define_Dev (F);
      Set_Env (F, "PATH", "/usr/bin:/bin");
      declare
         R : constant Result := Run_Pipeline (F, "run", "Dev");
      begin
         Assert_Exit (R, 1, "run");
         Assert_Contains
           (Err_Of (R), "cannot run Claude: 'claude' was not found",
            "the harness is named");
      end;
   end A_Harness_That_Is_Not_Installed_Is_Named;

   ---------------------------------------------------------------------------
   --  list and info, against a run in progress
   ---------------------------------------------------------------------------

   --  The execution id of the one run `list` shows, once it shows one.
   function Await_Run (F : Fixture) return String is
   begin
      for Try in 1 .. 100 loop
         declare
            R : constant Result := Run_Pipeline (F, "list");
         begin
            if Contains (Out_Of (R), "exec-") then
               declare
                  Text  : constant String := Out_Of (R);
                  Start : constant Natural :=
                    Ada.Strings.Fixed.Index (Text, "exec-");
               begin
                  return Text (Start .. Start + 12);
               end;
            end if;
         end;
         delay 0.1;
      end loop;
      return "";
   end Await_Run;

   --  How many executions under Pipelines still hold a socket.
   function Sockets_In (Pipelines : String) return Natural is
      Count  : Natural := 0;
      Search : Ada.Directories.Search_Type;
      Item   : Ada.Directories.Directory_Entry_Type;
   begin
      if not Ada.Directories.Exists (Pipelines) then
         return 0;
      end if;
      Ada.Directories.Start_Search
        (Search, Pipelines, "",
         [Ada.Directories.Directory => True, others => False]);
      while Ada.Directories.More_Entries (Search) loop
         Ada.Directories.Get_Next_Entry (Search, Item);
         if Ada.Directories.Exists
              (Ada.Directories.Full_Name (Item) & "/execution.sock")
         then
            Count := Count + 1;
         end if;
      end loop;
      Ada.Directories.End_Search (Search);
      return Count;
   end Sockets_In;

   procedure A_Run_Can_Be_Inspected_While_It_Goes (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F    : Fixture;
      Goes : Background;
   begin
      Set_Up (F);
      Define_Dev (F);
      Use_Script
        (F,
         "{""Develop"":[" & Answer ("Done", "first", "3") & "],""Review"":["
         & Answer ("Approved", "looks good", "1") & "]}");
      Start (Goes, Pipeline_Bin, Args ("run", "Dev"), Repo (F));
      declare
         Id : constant String := Await_Run (F);
      begin
         Assert
           (Id'Length = 13, "a run is listed while it goes: '" & Id & "'");
         declare
            Listed  : constant Result := Run_Pipeline (F, "list");
            Brief   : constant Result := Run_Pipeline (F, "info", Id);
            Json    : constant Result :=
              Run_Pipeline (F, "info", Id, "--format", "json");
            Queried : constant Result :=
              Run_Pipeline
                (F, "info", Id, "--query", "{""var"":""current_step""}");
            Refused : constant Result :=
              Run_Pipeline (F, "info", Id, "--query", "{""stop"":[1]}");
            Missing : constant Result := Run_Pipeline (F, "info", "exec-none");
         begin
            Assert_Exit (Listed, 0, "list");
            Assert_Contains
              (Out_Of (Listed), "EXECUTION", "a heading");
            Assert_Contains
              (Out_Of (Listed), "Dev", "the pipeline");
            Assert_Contains (Out_Of (Listed), "running", "its status");
            Assert_Exit (Brief, 0, "info");
            Assert_Contains
              (Out_Of (Brief), "execution  " & Id, "the run in brief");
            Assert_Contains (Out_Of (Brief), "pipeline   Dev", "its pipeline");
            Assert_Exit (Json, 0, "info --format json");
            Assert_Contains
              (Out_Of (Json), """pipeline"":""Dev""", "JSON for a program");
            Assert_Exit (Queried, 0, "info --query");
            Assert_Contains
               (Out_Of (Queried), "Develop", "the first step is current");
            Assert_Exit (Refused, 1, "a rule the run does not know");
            Assert_Equal (Out_Of (Refused), "", "prints no answer");
            Assert_Exit (Missing, 1, "a run that is not there");
            Assert_Contains
              (Err_Of (Missing), "no run named 'exec-none' is listening",
               "is named");
         end;
      end;
      declare
         Done : constant Result := Await (Goes);
      begin
         Assert_Exit (Done, 0, "the run itself is not disturbed");
         Assert_Contains (Out_Of (Done), "looks good", "and finishes");
      end;
      declare
         After : constant Result := Run_Pipeline (F, "list");
      begin
         Assert_Exit (After, 0, "list after");
         Assert_Equal (Out_Of (After), "", "nothing is left listed");
         Assert
           (Sockets_In (Work (F) & "/pipelines") = 0,
            "and the endpoint is gone");
      end;
   end A_Run_Can_Be_Inspected_While_It_Goes;

   procedure A_Run_Without_A_Terminal_Answers_A_Question
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F    : Fixture;
      Goes : Background;

      --  Whether `info` shows the run waiting for a person, once it does.
      function Await_Waiting (Id : String) return Boolean is
      begin
         for Try in 1 .. 100 loop
            if Contains
                 (Out_Of (Run_Pipeline (F, "info", Id, "--format", "json")),
                  """state"":""waiting""")
            then
               return True;
            end if;
            delay 0.1;
         end loop;
         return False;
      end Await_Waiting;
   begin
      Set_Up (F);
      Define
        (F, "Asking",
         "Pipeline Asking { Ask [Harness => Claude, Prompt => ""Ask.""]; }"
         & LF);
      Use_Script
        (F,
         "{""Ask"":[{""question"":""Go on?""}," & Answer ("Done", "went on")
         & "]}");
      --  No mode given: a run without a terminal may ask.
      Start (Goes, Pipeline_Bin, Args ("run", "Asking"), Repo (F));
      declare
         Id : constant String := Await_Run (F);
      begin
         Assert (Id'Length = 13, "the run is listed: '" & Id & "'");
         Assert (Await_Waiting (Id), "info shows the run waiting");
         declare
            Answered : constant Result :=
              Run_Pipeline (F, "answer", Id, "yes");
         begin
            Assert_Exit (Answered, 0, "answer");
         end;
      end;
      declare
         Done : constant Result := Await (Goes);
      begin
         Assert_Exit (Done, 0, "the answered run completes");
         Assert_Contains (Out_Of (Done), "went on", "with the step's result");
      end;
   end A_Run_Without_A_Terminal_Answers_A_Question;

   --  The id of the first execution `list --all` shows.
   function First_Id (Listing : String) return String is
      Start : constant Natural := Ada.Strings.Fixed.Index (Listing, "" & LF);
   begin
      if Start = 0 then
         return "";
      end if;
      declare
         Row : constant String := Listing (Start + 1 .. Listing'Last);
         Stop : constant Natural := Ada.Strings.Fixed.Index (Row, " ");
      begin
         return (if Stop = 0 then Row else Row (Row'First .. Stop - 1));
      end;
   end First_Id;

   --  A `codex` that logs its arguments, one line a session, and answers
   --  as the real one prints.
   procedure Install_Codex (F : in out Fixture) is
      Path : constant String := Root (F) & "/bin/codex";
   begin
      Write_File
        (Path,
         "#!/bin/sh" & LF & "cat > /dev/null" & LF
         & "echo ""$@"" >> """ & Root (F) & "/codex.log""" & LF
         & "printf '%s\n' "
         & "'{""type"":""item.completed"",""item"":{""type"":"
         & """agent_message"",""text"":""{\""outcome\"":\""Done\"","
         & "\""summary\"":\""did it\"",\""data\"":{}}""}}' "
         & "'{""type"":""turn.completed"",""usage"":{""input_tokens"":1,"
         & """output_tokens"":1}}'" & LF);
      Make_Executable (Path);
      Set_Env (F, "PATH", Root (F) & "/bin:/usr/bin:/bin");
   end Install_Codex;

   procedure A_Chosen_Harness_Model_And_Effort_Replace_Every_Steps
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define
        (F, "Pair",
         "Pipeline Pair {" & LF
         & "   First [Harness => Claude, Model => ""declared"", "
         & "Prompt => ""One.""];" & LF
         & "   Second [Harness => Claude, Prompt => ""Two.""];" & LF
         & "}" & LF);
      Install_Codex (F);
      declare
         Checked : constant Result :=
           Run_Pipeline
             (F, "check", "Pair", "--harness", "codex", "--model", "m",
              "--effort", "high");
         R       : constant Result :=
           Run_Pipeline
             (F, "run", "Pair", "--harness", "codex", "--model", "m",
              "--effort", "high");
         Seen    : constant String := Read_File (Root (F) & "/codex.log");
         Id      : constant String :=
           First_Id (Out_Of (Run_Pipeline (F, "list", "--all")));
      begin
         Assert_Exit (Checked, 0, "check");
         Assert_Contains
           (Out_Of (Checked),
            "step First  harness Codex  model m  effort high",
            "check names the selection for the first step");
         Assert_Contains
           (Out_Of (Checked),
            "step Second  harness Codex  model m  effort high",
            "and for the second");
         Assert_Exit (R, 0, "run");
         Assert_Equal
           (Natural'Image (Ada.Strings.Fixed.Count (Seen, "exec --json")),
            " 2", "Codex was started for each step");
         Assert_Equal
           (Natural'Image (Ada.Strings.Fixed.Count (Seen, "-m m ")),
            " 2", "with the chosen model");
         Assert_Equal
           (Natural'Image
              (Ada.Strings.Fixed.Count
                 (Seen, "model_reasoning_effort=""high""")),
            " 2", "and the chosen effort");
         Assert
           (not Contains (Seen, "declared"),
            "and not the model the step declared");
         Assert_Contains
           (Read_File (Work (F) & "/pipelines/" & Id & "/execution.json"),
            """selection"":{""harness"":""Codex"",""model"":""m"","
            & """effort"":""high""}",
            "the record names the selection");
      end;
   end A_Chosen_Harness_Model_And_Effort_Replace_Every_Steps;

   function Holds (Names : Synapse.Core.Text_Lists.Vector; Name : String)
      return Boolean is
   begin
      for Item of Names loop
         if To_String (Item) = Name then
            return True;
         end if;
      end loop;
      return False;
   end Holds;

   procedure A_Run_Can_Be_Given_Its_Id (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define_Dev (F);
      Use_Script (F, Review_Loop);
      Assert_Exit
        (Run_Pipeline (F, "run", "Dev", "--id", "nightly-1"), 0, "the run");
      declare
         Dir  : constant String := Work (F) & "/pipelines/nightly-1";
         Info : constant Result := Run_Pipeline (F, "info", "nightly-1");
      begin
         Assert
           (Holds (Files_In (Dir), "execution.json"),
            "its record is under the id it was given");
         Assert_Exit (Info, 0, "info reads it by that id");
         Assert_Contains (Out_Of (Info), "status     completed", "info");
      end;
      Assert_Exit
        (Run_Pipeline (F, "run", "Dev", "--id", "nightly-1"), 1,
         "the same id again is refused");
      Assert_Exit
        (Run_Pipeline (F, "run", "Dev", "--id", "../escape"), 2,
         "an id that is not plain is a usage error");
   end A_Run_Can_Be_Given_Its_Id;

   procedure A_Run_Leaves_A_Record_That_Can_Be_Read_And_Removed
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define_Dev (F);
      Use_Script (F, Review_Loop);
      Assert_Exit (Run_Pipeline (F, "run", "Dev"), 0, "the run");
      declare
         Listing : constant Result := Run_Pipeline (F, "list", "--all");
         Id      : constant String := First_Id (Out_Of (Listing));
         Dir     : constant String := Work (F) & "/pipelines/" & Id;
      begin
         Assert_Exit (Listing, 0, "list --all");
         Assert (Id'Length > 0, "an execution is listed: " & Out_Of (Listing));
         Assert_Contains (Out_Of (Listing), "completed", "and it completed");
         Assert
           (Holds (Files_In (Dir), "execution.json")
            and then Holds (Files_In (Dir), "events.jsonl"),
            "its directory holds the summary and the events");
         Assert_Contains
           (Read_File (Dir & "/execution.json"), """interactive"":false",
            "and the summary says the run was not interactive");
         Assert
           (Holds (Files_In (Dir), "description.json")
            and then Holds
              (Files_In (Dir & "/definitions/synapse-pipeline"),
               "Dev.synapse"),
            "and the pipeline it ran is described and the file it was loaded "
            & "from is kept");
         Assert
           (Sockets_In (Work (F) & "/pipelines") = 0,
            "and no socket is left in it");
         declare
            Brief  : constant Result := Run_Pipeline (F, "info", Id);
            Events : constant Result :=
              Run_Pipeline (F, "info", Id, "--events");
         begin
            Assert_Exit (Brief, 0, "info");
            Assert_Contains (Out_Of (Brief), "status     completed", "info");
            Assert_Exit (Events, 0, "info --events");
            Assert_Contains
              (Out_Of (Events), """kind"":""run.completed""",
               "the events end with the run");
            Assert_Contains
              (Out_Of (Events), """kind"":""session.finished""",
               "and hold each session");
            Assert
              (Ada.Strings.Fixed.Index
                 (Out_Of (Events), """kind"":""session.started""") in 1 ..
                 Ada.Strings.Fixed.Index
                   (Out_Of (Events), """kind"":""session.finished""") - 1,
               "which begins with a session.started before its finish");
         end;
         declare
            Dry  : constant Result :=
              Run_Pipeline (F, "cleanup", "--dry-run");
            Gone : constant Result := Run_Pipeline (F, "cleanup", "--all");
         begin
            Assert_Equal
              (Out_Of (Dry), "", "a new execution is not old enough");
            Assert_Exit (Gone, 0, "cleanup --all");
            Assert_Contains (Out_Of (Gone), "removed " & Id, "it is removed");
         end;
         Assert
           (not Ada.Directories.Exists (Dir),
            "and its directory is gone");
         Assert_Equal
           (Out_Of (Run_Pipeline (F, "list", "--all")), "",
            "so there is nothing left to list");
      end;
   end A_Run_Leaves_A_Record_That_Can_Be_Read_And_Removed;

   --  A development pipeline whose review sends work back once on its own and
   --  twice more on a yes, and else ends the run.
   procedure Define_Bounded (F : Fixture) is
   begin
      Define
        (F, "Bounded",
         "Pipeline Bounded {" & LF
         & "   Develop [Harness => Claude, Prompt => ""Implement.""];" & LF
         & "   Review  [Harness => Claude, Prompt => ""Review.""];" & LF
         & "   Close   [Harness => Claude, Prompt => ""Close.""];" & LF
         & "   Review -> Develop [When => Changes_Requested, "
         & "Max_Iterations => 1, Max_Extensions => 2];" & LF
         & "   Review -> End [When => Changes_Requested];" & LF & "}" & LF);
   end Define_Bounded;

   procedure A_Scripted_Run_Answers_No_To_An_Extension
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define_Bounded (F);
      Use_Script
        (F,
         "{""Develop"":[" & Answer ("Done", "first") & ","
         & Answer ("Done", "second") & "],""Review"":["
         & Answer ("Changes_Requested", "two issues") & ","
         & Answer ("Changes_Requested", "one left") & "]}");
      declare
         R       : constant Result := Run_Pipeline (F, "run", "Bounded");
         Listing : constant Result := Run_Pipeline (F, "list", "--all");
         Events  : constant String :=
           Out_Of
             (Run_Pipeline
                (F, "info", First_Id (Out_Of (Listing)), "--events"));
         Asked   : constant String :=
           """detail"":{""edge"":0,""from"":""Review"",""to"":""Develop"","
           & """extension"":1,""max_extensions"":2";
         First   : constant Natural :=
           Ada.Strings.Fixed.Index
             (Events,
              """kind"":""edge.asked"",""step"":""Review""," & Asked & "}");
         Second  : constant Natural :=
           Ada.Strings.Fixed.Index
             (Events,
              """kind"":""edge.answered"",""step"":""Review""," & Asked
              & ",""answer"":""no""}");
      begin
         Assert_Exit (R, 0, "run");
         Assert_Equal
           (Finished (Err_Of (R)),
            "step Develop: Done -> Review" & LF
            & "step Review: Changes_Requested -> Develop" & LF
            & "step Develop: Done -> Review" & LF
            & "step Review: Changes_Requested -> done" & LF,
            "past its limit the edge is passed over for the next");
         Assert_Equal
           (Out_Of (R),
            "{""outcome"":""Changes_Requested"",""summary"":""one left"","
            & """data"":{}}" & LF,
            "and the run ends with the result it was asked about");
         Assert
           (First > 0 and then Second > First
            and then Ada.Strings.Fixed.Index
                       (Events, """kind"":""run.completed""") > Second,
            "the question and its answer come before the end: " & Events);
      end;
   end A_Scripted_Run_Answers_No_To_An_Extension;

   procedure Next_Stops_At_A_Question_And_Goes_On_With_The_Answer
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F       : Fixture;
      State   : constant String := "state.json";
      Outcome : constant String := "result.json";
   begin
      Set_Up (F);
      Define_Bounded (F);
      declare
         --  Keeps what a call printed as the state for the next.
         procedure Keep (R : Result; Label : String) is
         begin
            Assert_Exit (R, 0, Label);
            Write_File (Root (F) & "/" & State, Out_Of (R));
         end Keep;

         procedure Advance (Word : String) is
         begin
            Write_File (Root (F) & "/" & Outcome, Answer (Word, "round"));
            Keep
              (Run_Pipeline
                 (F, "next", "Bounded", "--state", Root (F) & "/" & State,
                  "--result", Root (F) & "/" & Outcome),
               "next with a result");
         end Advance;

         function Answered (Word : String) return Result is
           (Run_Pipeline
              (F, "next", "Bounded", "--state", Root (F) & "/" & State,
               "--answer", Word));
      begin
         Keep (Run_Pipeline (F, "next", "Bounded"), "next starts a run");
         Advance ("Done");
         Advance ("Changes_Requested");
         Advance ("Done");
         Advance ("Changes_Requested");
         Assert_Contains
           (Read_File (Root (F) & "/" & State),
            """asking"":{""edge"":0,""from"":""Review"",""to"":""Develop"","
            & """extension"":1,""max_extensions"":2}",
            "past its limit the edge is asked about");
         declare
            Unsure : constant Result := Answered ("maybe");
         begin
            Assert_Exit (Unsure, 2, "an answer that is neither");
            Assert_Equal (Out_Of (Unsure), "", "prints no state");
         end;
         Keep (Answered ("yes"), "next with a yes");
         Assert_Contains
           (Read_File (Root (F) & "/" & State),
            """status"":""running"",""current_step"":""Develop""",
            "a yes takes the edge");
         declare
            Idle : constant Result := Answered ("yes");
         begin
            Assert_Exit (Idle, 1, "an answer with nothing asked");
            Assert_Equal (Out_Of (Idle), "", "prints no state");
            Assert_Contains (Err_Of (Idle), "error: ", "and says why");
         end;
         Advance ("Done");
         Advance ("Changes_Requested");
         Assert_Contains
           (Read_File (Root (F) & "/" & State),
            """extension"":2,""max_extensions"":2",
            "the second extension is asked about");
         Keep (Answered ("no"), "next with a no");
         Assert_Contains
           (Read_File (Root (F) & "/" & State),
            """status"":""completed""",
            "a no takes the way to End");
      end;
   end Next_Stops_At_A_Question_And_Goes_On_With_The_Answer;

   procedure A_Sessions_Output_Is_Kept_As_A_Transcript
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define_Dev (F);
      Install_Claude (F, Says_Done);
      Assert_Exit (Run_Pipeline (F, "run", "Dev"), 0, "the run");
      declare
         Listing : constant Result := Run_Pipeline (F, "list", "--all");
         Id      : constant String := First_Id (Out_Of (Listing));
         Dir     : constant String :=
           Work (F) & "/pipelines/" & Id & "/transcripts";
      begin
         Assert
           (Holds (Files_In (Dir), "1-Develop-1.jsonl")
            and then Holds (Files_In (Dir), "2-Review-1.jsonl"),
            "each step has a transcript for its first attempt");
         Assert_Contains
           (Read_File (Dir & "/1-Develop-1.jsonl"), "did it",
            "which holds what the harness printed");
      end;
   end A_Sessions_Output_Is_Kept_As_A_Transcript;

   procedure A_Dead_Runs_Endpoint_Is_Not_Listed (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Write_File (Work (F) & "/pipelines/exec-deadbeef/execution.sock", "");
      declare
         R : constant Result := Run_Pipeline (F, "list");
      begin
         Assert_Exit (R, 0, "list");
         Assert_Equal (Out_Of (R), "", "a file nobody listens at is no run");
      end;
   end A_Dead_Runs_Endpoint_Is_Not_Listed;

   ---------------------------------------------------------------------------
   --  Watching a run: wait, answer --by, pause and resume
   ---------------------------------------------------------------------------

   --  In these tests every program that was started has ended before the
   --  first assertion: one that still goes on would keep the test from
   --  ending when an assertion fails.

   function Record_Of (F : Fixture; Id : String) return String is
     (Work (F) & "/pipelines/" & Id);

   --  Starts Pipeline as the run Id, which may ask, and returns once it has
   --  a record.
   procedure Start_Recorded
     (F : Fixture; Goes : in out Background; Pipeline, Id : String) is
   begin
      Start
        (Goes, Pipeline_Bin,
         Args ("run", Pipeline, "--id", Id, "--wait-limit", "30s"), Repo (F));
      for Try in 1 .. 100 loop
         exit when Exists (Record_Of (F, Id) & "/execution.json");
         delay 0.1;
      end loop;
   end Start_Recorded;

   function Events_Of (F : Fixture; Id : String) return String is
     (Out_Of (Run_Pipeline (F, "info", Id, "--events")));

   --  What `--after` takes from the report of a `wait`.
   function After_In (Report : String) return String is
      Label : constant String := "after: ";
   begin
      for Line of Lines (Report) loop
         if Starts_With (To_String (Line), Label) then
            return Slice (Line, Label'Length + 1, Length (Line));
         end if;
      end loop;
      return "";
   end After_In;

   procedure Wait_Ends_With_A_Question_And_Then_With_The_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F      : Fixture;
      Goes   : Background;
      Waiter : Background;
      Id     : constant String := "asking-1";
      Before, Asked, Answered, Ended, Done : Result;
   begin
      Set_Up (F);
      Define
        (F, "Asking",
         "Pipeline Asking {" & LF
         & "   Plan [Harness => Claude, Prompt => ""Plan.""];" & LF
         & "   Ask  [Harness => Claude, Prompt => ""Ask.""];" & LF & "}" & LF);
      Use_Script
        (F,
         "{""Plan"":[" & Answer ("Done", "planned", "3")
         & "],""Ask"":[{""question"":""Go on?""},"
         & Answer ("Done", "went on", "1") & "]}");
      Start_Recorded (F, Goes, "Asking", Id);
      Start
        (Waiter, Pipeline_Bin, Args ("wait", Id, "--timeout", "30s"),
         Repo (F));
      Before := Run_Pipeline (F, "info", Id, "--events");
      Asked := Await (Waiter);
      Answered := Run_Pipeline (F, "answer", Id, "--by", "claude", "yes");
      Ended :=
        Run_Pipeline
          (F, "wait", Id, "--after", After_In (Out_Of (Asked)), "--timeout",
           "30s");
      Done := Await (Goes);

      Assert_Lacks
        (Out_Of (Before), "Go on?", "wait starts before the run asks");
      Assert_Exit (Asked, 0, "wait ends when the run asks");
      Assert_Contains (Out_Of (Asked), "status     question", "with that");
      Assert_Contains (Out_Of (Asked), "step       Ask", "the step");
      Assert_Contains (Out_Of (Asked), "Go on?", "and the question");
      Assert
        (Starts_With (After_In (Out_Of (Asked)), Id & ":"),
         "and where the next wait starts: " & Out_Of (Asked));
      Assert_Exit (Answered, 0, "answer --by");
      Assert_Exit (Ended, 0, "the next wait ends with the run");
      Assert_Contains
        (Out_Of (Ended), "status     completed",
         "the answered question is not reported again");
      Assert_Contains (Out_Of (Ended), "went on", "with the run's result");
      Assert_Exit (Done, 0, "the run");
      declare
         Events : constant String := Events_Of (F, Id);
         Found  : Boolean := False;
      begin
         for Line of Lines (Events) loop
            Found := Found
              or else
                (Contains (To_String (Line), """kind"":""session.answered""")
                 and then Contains (To_String (Line), """by"":""claude"""));
         end loop;
         Assert (Found, "the event says who answered: " & Events);
      end;
   end Wait_Ends_With_A_Question_And_Then_With_The_Run;

   procedure A_Paused_Run_Holds_Between_Two_Steps_Until_It_Is_Resumed
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F       : Fixture;
      Goes    : Background;
      Id      : constant String := "holding-1";
      Request : constant String := Record_Of (F, Id) & "/pause.json";
      Starts  : constant String :=
        """kind"":""step.started"",""step"":""Second""";
      Asked, Held, Holding, Resumed, Ended, Done : Result;
   begin
      Set_Up (F);
      Define
        (F, "Holding",
         "Pipeline Holding {" & LF
         & "   First  [Harness => Claude, Prompt => ""Begin.""];" & LF
         & "   Second [Harness => Claude, Prompt => ""End.""];" & LF & "}"
         & LF);
      Use_Script
        (F,
         "{""First"":[" & Answer ("Done", "began", "3") & "],""Second"":["
         & Answer ("Done", "ended") & "]}");
      Start_Recorded (F, Goes, "Holding", Id);
      Asked := Run_Pipeline (F, "pause", Id, "--by", "claude");
      Held := Run_Pipeline (F, "wait", Id, "--timeout", "30s");
      --  Longer than the run takes to look at the request again.
      delay 2.0;
      Holding := Run_Pipeline (F, "info", Id, "--events");
      Resumed := Run_Pipeline (F, "resume", Id);
      Ended :=
        Run_Pipeline
          (F, "wait", Id, "--after", After_In (Out_Of (Held)), "--timeout",
           "30s");
      if Ended.Exit_Code /= 0 and then Exists (Request) then
         --  It would hold for ever, and this test with it.
         Delete_File (Request);
      end if;
      Done := Await (Goes);

      Assert_Exit (Asked, 0, "pause");
      Assert_Equal
        (Out_Of (Asked), Id & " holds after the step First" & LF,
         "pause says where the run will hold");
      Assert_Exit (Held, 0, "wait ends when the run holds");
      Assert_Contains (Out_Of (Held), "status     paused", "with that");
      Assert_Contains
        (Out_Of (Held), "step       Second", "and the step that comes next");
      Assert_Contains
        (Out_Of (Holding), """kind"":""run.paused""", "the pause is recorded");
      Assert_Contains
        (Out_Of (Holding), """by"":""claude""", "with who asked for it");
      Assert_Lacks
        (Out_Of (Holding), Starts, "the next step does not start");
      Assert_Exit (Resumed, 0, "resume");
      Assert_Equal
        (Out_Of (Resumed), Id & " goes on with the step Second" & LF,
         "resume says where the run goes on");
      Assert_Exit (Ended, 0, "the resumed run comes to its end");
      Assert_Contains (Out_Of (Ended), "status     completed", "completed");
      Assert_Exit (Done, 0, "the run");
      declare
         Events : constant String := Events_Of (F, Id);
         Again  : constant Natural :=
           Ada.Strings.Fixed.Index (Events, """kind"":""run.resumed""");
      begin
         Assert
           (Again > 0
            and then Ada.Strings.Fixed.Index (Events, Starts) > Again,
            "the step starts once the run was resumed: " & Events);
      end;
      Assert (not Exists (Request), "and the request is gone");
   end A_Paused_Run_Holds_Between_Two_Steps_Until_It_Is_Resumed;

   --  The process id in the summary of the run Id, "" when there is none.
   function Pid_Of (F : Fixture; Id : String) return String is
      Label   : constant String := """pid"":";
      Summary : constant String :=
        Read_File (Record_Of (F, Id) & "/execution.json");
      Start   : constant Natural := Ada.Strings.Fixed.Index (Summary, Label);
      First   : constant Natural := Start + Label'Length;
      Last    : Natural := First - 1;
   begin
      if Start = 0 then
         return "";
      end if;
      while Last < Summary'Last and then Summary (Last + 1) in '0' .. '9' loop
         Last := Last + 1;
      end loop;
      return Summary (First .. Last);
   end Pid_Of;

   procedure Wait_Ends_When_The_Run_Was_Killed (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F      : Fixture;
      Goes   : Background;
      Waiter : Background;
      Id     : constant String := "killed-1";
      Killed, Ended, Done : Result;
   begin
      Set_Up (F);
      Define
        (F, "Long",
         "Pipeline Long { Work [Harness => Claude, Prompt => ""Work.""]; }"
         & LF);
      Use_Script (F, "{""Work"":[" & Answer ("Done", "worked", "20") & "]}");
      Start_Recorded (F, Goes, "Long", Id);
      Start
        (Waiter, Pipeline_Bin, Args ("wait", Id, "--timeout", "15s"),
         Repo (F));
      --  Long enough for wait to have read the run while it goes.
      delay 1.5;
      declare
         Pid : constant String := Pid_Of (F, Id);
      begin
         --  Without a number, kill would be given none and only fail.
         Killed := Run (F, "/bin/kill", Args ("-KILL", Pid), Repo (F));
      end;
      Ended := Await (Waiter);
      Done := Await (Goes);

      Assert_Exit (Killed, 0, "the run is killed");
      Assert (Done.Exit_Code /= 0, "and does not end by itself");
      Assert_Exit (Ended, 1, "wait ends");
      Assert_Contains
        (Out_Of (Ended), "status     interrupted", "and says why");
   end Wait_Ends_When_The_Run_Was_Killed;

   procedure A_Run_Waits_For_A_Quota_Until_It_Is_Resumed
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F      : Fixture;
      Goes   : Background;
      Id     : constant String := "quota-1";
      Status : constant String :=
        "status     waiting for the quota until ";
      Held, Plain, Shown, Resumed, Ended, Done : Result;

      --  Whether the run could be stopped is seen from how it ended.
      Stopped : Result;
      pragma Unreferenced (Stopped);
   begin
      Set_Up (F);
      Define
        (F, "Limited",
         "Pipeline Limited {" & LF
         & "   Work [Harness => Claude, Prompt => ""Work.""];" & LF & "}"
         & LF);
      --  With no reset the wait is half an hour, longer than this test.
      Use_Script
        (F,
         "{""Work"":[{""fail"":""quota_exhausted"",""message"":""limit""},"
         & Answer ("Done", "worked") & "]}");
      Start_Recorded (F, Goes, "Limited", Id);
      Held := Run_Pipeline (F, "wait", Id, "--steps", "--timeout", "30s");
      Plain := Run_Pipeline (F, "wait", Id, "--timeout", "0s");
      Shown := Run_Pipeline (F, "info", Id);
      Resumed := Run_Pipeline (F, "resume", Id);
      Ended :=
        Run_Pipeline
          (F, "wait", Id, "--after", After_In (Out_Of (Held)), "--timeout",
           "30s");
      if Ended.Exit_Code /= 0 and then Pid_Of (F, Id) /= "" then
         --  It would wait for half an hour, and this test with it.
         Stopped :=
           Run (F, "/bin/kill", Args ("-KILL", Pid_Of (F, Id)), Repo (F));
      end if;
      Done := Await (Goes);

      Assert_Exit (Held, 0, "wait --steps ends when the run waits");
      Assert_Contains (Out_Of (Held), Status, "with that");
      Assert_Contains
        (Out_Of (Held), "try at once: synapse-pipeline resume " & Id,
         "and how to end it");
      Assert_Exit (Plain, 3, "a plain wait does not end for it");
      Assert_Contains (Out_Of (Shown), Status, "info shows it");
      Assert_Exit (Resumed, 0, "resume");
      Assert_Exit (Ended, 0, "the resumed run comes to its end");
      Assert_Contains (Out_Of (Ended), "status     completed", "completed");
      Assert_Exit (Done, 0, "the run");
      Assert_Contains
        (Events_Of (F, Id), """kind"":""quota.over""", "the wait is over");
   end A_Run_Waits_For_A_Quota_Until_It_Is_Resumed;

   ---------------------------------------------------------------------------
   --  Continuing a run: run --continue
   ---------------------------------------------------------------------------

   --  As above, every program that was started has ended before the first
   --  assertion.

   --  How often Needle is in Text.
   function Occurrences (Text, Needle : String) return Natural is
     (Ada.Strings.Fixed.Count (Text, Needle));

   --  Returns once the events of the run Id have Needle Times times, or after
   --  ten seconds.
   procedure Await_Event
     (F : Fixture; Id, Needle : String; Times : Positive := 1) is
   begin
      for Try in 1 .. 100 loop
         exit when Occurrences (Events_Of (F, Id), Needle) >= Times;
         delay 0.1;
      end loop;
   end Await_Event;

   --  Two steps, for a run that stops in the second.
   procedure Define_Two_Steps (F : Fixture) is
   begin
      Define
        (F, "Twosome",
         "Pipeline Twosome {" & LF
         & "   First  [Harness => Claude, Prompt => ""Begin.""];" & LF
         & "   Second [Harness => Claude, Prompt => ""End.""];" & LF & "}"
         & LF);
   end Define_Two_Steps;

   procedure A_Killed_Run_Goes_On_At_Its_Step (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F       : Fixture;
      Goes    : Background;
      Id      : constant String := "killed-2";
      Started : constant String := """kind"":""step.started"",""step"":";
      Killed, Stopped, Continued : Result;
   begin
      Set_Up (F);
      Define_Two_Steps (F);
      Use_Script
        (F,
         "{""First"":[" & Answer ("Done", "began") & "],""Second"":["
         & Answer ("Done", "too late", "20") & "]}");
      Start_Recorded (F, Goes, "Twosome", Id);
      Await_Event (F, Id, Started & """Second""");
      Killed :=
        Run (F, "/bin/kill", Args ("-KILL", Pid_Of (F, Id)), Repo (F));
      Stopped := Await (Goes);
      --  Without an answer for First, a run that repeats it fails.
      Use_Script (F, "{""Second"":[" & Answer ("Done", "ended") & "]}");
      Continued := Run_Pipeline (F, "run", "--continue", Id);

      Assert_Exit (Killed, 0, "the run is killed");
      Assert (Stopped.Exit_Code /= 0, "and does not end by itself");
      Assert_Exit (Continued, 0, "run --continue: " & Both (Continued));
      Assert_Contains (Out_Of (Continued), "ended", "with the run's result");
      declare
         Events : constant String := Events_Of (F, Id);
      begin
         Assert
           (Occurrences (Events, Started & """First""") = 1,
            "the finished step is not repeated: " & Events);
         Assert
           (Occurrences (Events, """kind"":""run.continued""") = 1,
            "the same record says that the run was continued: " & Events);
         Assert_Contains
           (Events, """after"":""interrupted""", "and after what");
         Assert_Contains
           (Events, """kind"":""run.completed""", "and that it completed");
      end;
   end A_Killed_Run_Goes_On_At_Its_Step;

   procedure A_Killed_Run_Asks_Its_Question_Again
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F       : Fixture;
      Goes    : Background;
      Again   : Background;
      Id      : constant String := "asking-2";
      Waiting : constant String := """kind"":""session.waiting""";
      Killed, Stopped, Answered, Continued : Result;
   begin
      Set_Up (F);
      Define
        (F, "Asking",
         "Pipeline Asking { Ask [Harness => Claude, Prompt => ""Ask.""]; }"
         & LF);
      --  Asks when its session begins, and is done when that is resumed.
      Install_Claude
        (F,
         "echo ""$*"" | tr '\n' ' ' >> """ & Root (F) & "/seen.log""" & LF
         & "echo >> """ & Root (F) & "/seen.log""" & LF
         & "case "" $* "" in" & LF
         & "*' --resume '*) answer='{""outcome"":""Done"","
         & """summary"":""went on"",""data"":{}}' ;;" & LF
         & "*) answer='{""question"":""Go on?""}' ;;" & LF & "esac" & LF
         & "printf '{""type"":""result"",""is_error"":false,"
         & """session_id"":""session-7"",""structured_output"":%s}' "
         & """$answer""");
      Start_Recorded (F, Goes, "Asking", Id);
      Await_Event (F, Id, Waiting);
      Killed :=
        Run (F, "/bin/kill", Args ("-KILL", Pid_Of (F, Id)), Repo (F));
      Stopped := Await (Goes);
      Start
        (Again, Pipeline_Bin,
         Args ("run", "--continue", Id, "--wait-limit", "30s"), Repo (F));
      Await_Event (F, Id, Waiting, Times => 2);
      Answered := Run_Pipeline (F, "answer", Id, "yes");
      Continued := Await (Again);

      Assert_Exit (Killed, 0, "the run is killed");
      Assert (Stopped.Exit_Code /= 0, "and does not end by itself");
      Assert_Exit (Answered, 0, "answer: " & Both (Answered));
      Assert_Exit (Continued, 0, "run --continue: " & Both (Continued));
      Assert_Contains
        (Out_Of (Continued), "went on", "with the result after the answer");
      declare
         Events : constant String := Events_Of (F, Id);
         Seen   : constant String := Read_File (Root (F) & "/seen.log");
      begin
         Assert
           (Occurrences (Events, """reason"":""Go on?""") = 2,
            "the same question is asked again: " & Events);
         Assert
           (Natural (Lines (Seen).Length) = 2,
            "without a session that asks it anew: " & Seen);
         Assert_Contains
           (Seen, "--resume session-7", "the answer goes to that session");
      end;
   end A_Killed_Run_Asks_Its_Question_Again;

   procedure Only_One_Program_Continues_A_Run (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F      : Fixture;
      One    : Background;
      Other  : Background;
      Id     : constant String := "failed-1";
      Again  : constant Synapse.Core.Text_Lists.Vector :=
        Args ("run", "--continue", Id, "--unattended");
      Failed, First, Second : Result;
   begin
      Set_Up (F);
      Define_Two_Steps (F);
      Use_Script
        (F,
         "{""First"":[" & Answer ("Done", "began")
         & "],""Second"":[{""fail"":""execution_error""}]}");
      Failed := Run_Pipeline (F, "run", "Twosome", "--id", Id);
      --  Longer than the other program tries to hold the record.
      Use_Script (F, "{""Second"":[" & Answer ("Done", "ended", "5") & "]}");
      Start (One, Pipeline_Bin, Again, Repo (F));
      Start (Other, Pipeline_Bin, Again, Repo (F));
      First := Await (One);
      Second := Await (Other);

      Assert_Exit (Failed, 1, "the run fails in its second step");
      Assert
        ((First.Exit_Code = 0) /= (Second.Exit_Code = 0),
         "one of the two goes on: " & Both (First) & Both (Second));
      declare
         Winner  : constant Result :=
           (if First.Exit_Code = 0 then First else Second);
         Refused : constant Result :=
           (if First.Exit_Code = 0 then Second else First);
      begin
         Assert_Contains (Out_Of (Winner), "ended", "and completes");
         Assert_Exit (Refused, 1, "the other is refused");
         Assert_Contains
           (Err_Of (Refused), "another program holds " & Id, "and says why");
      end;
      Assert
        (Occurrences (Events_Of (F, Id), """kind"":""run.continued""") = 1,
         "the run is continued once");
   end Only_One_Program_Continues_A_Run;

   --  The id of the first child run that Events name, "" when there is none.
   function Child_In (Events : String) return String is
      Label : constant String := """child"":""";
      Start : constant Natural := Ada.Strings.Fixed.Index (Events, Label);
   begin
      if Start = 0 then
         return "";
      end if;
      declare
         First : constant Positive := Start + Label'Length;
         Stop  : constant Natural :=
           Ada.Strings.Fixed.Index (Events, """", From => First);
      begin
         return Events (First .. Stop - 1);
      end;
   end Child_In;

   procedure A_Killed_Parent_Continues_Its_Child (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F       : Fixture;
      Goes    : Background;
      Id      : constant String := "parent-1";
      Started : constant String := """kind"":""step.started"",""step"":";
      Child   : Unbounded_String;
      Killed, Stopped, Gone, Continued : Result;
   begin
      Set_Up (F);
      Define_Two_Steps (F);
      Define
        (F, "Outer",
         "Pipeline Outer { Build [Pipeline => Twosome, Harness => Claude, "
         & "Prompt => ""Report.""]; }" & LF);
      Use_Script
        (F,
         "{""First"":[" & Answer ("Done", "began") & "],""Second"":["
         & Answer ("Done", "too late", "20") & "],""Build"":["
         & Answer ("Done", "too late") & "]}");
      Start_Recorded (F, Goes, "Outer", Id);
      Await_Event (F, Id, """kind"":""child.started""");
      Child := To_Unbounded_String (Child_In (Events_Of (F, Id)));
      Await_Event (F, To_String (Child), Started & """Second""");
      --  Both, as when the machine goes down.
      Killed :=
        Run
          (F, "/bin/kill",
           Args ("-KILL", Pid_Of (F, Id), Pid_Of (F, To_String (Child))),
           Repo (F));
      Stopped := Await (Goes);
      Gone :=
        Run_Pipeline (F, "wait", To_String (Child), "--timeout", "15s");
      Use_Script
        (F,
         "{""Second"":[" & Answer ("Done", "ended") & "],""Build"":["
         & Answer ("Done", "built") & "]}");
      Continued := Run_Pipeline (F, "run", "--continue", Id);

      Assert_Exit (Killed, 0, "the parent and its child are killed");
      Assert (Stopped.Exit_Code /= 0, "and do not end by themselves");
      Assert_Contains
        (Out_Of (Gone), "status     interrupted", "the child is gone");
      Assert_Exit (Continued, 0, "run --continue: " & Both (Continued));
      Assert_Contains (Out_Of (Continued), "built", "with the run's result");
      declare
         Events : constant String := Events_Of (F, Id);
         Inner  : constant String := Events_Of (F, To_String (Child));
         Named  : constant String :=
           """child"":""" & To_String (Child) & """";
      begin
         Assert
           (Occurrences (Events, """kind"":""child.started""") = 2
            and then Occurrences (Events, """child"":""")
                     = Occurrences (Events, Named),
            "the parent starts the same child again: " & Events);
         Assert_Contains
           (Events, """continued"":true", "and says that it was continued");
         Assert
           (Occurrences (Inner, Started & """First""") = 1,
            "the child does not repeat its finished step: " & Inner);
         Assert_Contains
           (Inner, """kind"":""run.completed""", "and completes");
      end;
   end A_Killed_Parent_Continues_Its_Child;

   ---------------------------------------------------------------------------
   --  Silence: a session is stopped when nobody is at work in it
   ---------------------------------------------------------------------------

   --  As above, every program that was started has ended before the first
   --  assertion.

   --  One step that may be silent for two seconds, or for three while a
   --  command runs.
   procedure Define_Quiet (F : Fixture) is
   begin
      Define
        (F, "Quiet",
         "Pipeline Quiet {" & LF
         & "   Work [Harness => Claude, Prompt => ""Work."", "
         & "Idle_Timeout => ""2s"", Command_Timeout => ""3s""];" & LF & "}"
         & LF);
   end Define_Quiet;

   --  A line of a stand-in's script: prints that `just test` was started,
   --  which has no result yet.
   Starts_A_Command : constant String :=
     "echo '{""type"":""assistant"",""message"":{""content"":["
     & "{""type"":""tool_use"",""id"":""toolu_1"",""name"":""Bash"","
     & """input"":{""command"":""just test""}}]}}'" & LF;

   procedure Silence_Stops_A_Session_That_Prints_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F       : Fixture;
      Started : constant Ada.Calendar.Time := Ada.Calendar.Clock;
   begin
      Set_Up (F);
      Define_Quiet (F);
      Install_Claude (F, "sleep 60");
      declare
         R     : constant Result := Run_Pipeline (F, "run", "Quiet");
         Taken : constant Duration :=
           Ada.Calendar."-" (Ada.Calendar.Clock, Started);
      begin
         Assert_Exit (R, 1, "run");
         Assert_Contains
           (Err_Of (R),
            "step Work failed: execution_error: stopped after 2 seconds "
            & "without output and without a running command",
            "it says which limit");
         Assert
           (Taken < 30.0,
            "and did not wait for the program:" & Taken'Image);
      end;
   end Silence_Stops_A_Session_That_Prints_Nothing;

   procedure Silence_Of_A_Long_Command_Is_A_Question
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F    : Fixture;
      Goes : Background;
      Id   : constant String := "silent-1";
      Asked, Taken, Done : Result;
   begin
      Set_Up (F);
      Define_Quiet (F);
      --  The command ends once the test says so, or after 20 seconds.
      Install_Claude
        (F,
         Starts_A_Command & "for i in $(seq 100); do" & LF
         & "   [ -e """ & Root (F) & "/ready"" ] && break" & LF
         & "   sleep 0.2" & LF & "done" & LF & Says_Done);
      Start_Recorded (F, Goes, "Quiet", Id);
      Asked := Run_Pipeline (F, "wait", Id, "--timeout", "15s");
      Taken := Run_Pipeline (F, "answer", Id, "--take");
      Write_File (Root (F) & "/ready", "");
      Done := Await (Goes);

      Assert_Exit (Asked, 0, "wait ends when the run asks");
      Assert_Contains
        (Out_Of (Asked), "status     command",
         "the open command is asked about and not stopped as idle");
      Assert_Contains
        (Out_Of (Asked), "The command ""just test"" has run for 0m0",
         "the question names it");
      Assert_Exit (Taken, 0, "answer --take: " & Both (Taken));
      Assert_Exit (Done, 0, "the run: " & Both (Done));
      Assert_Contains
        (Out_Of (Done), "did it", "the same session ends by itself");
   end Silence_Of_A_Long_Command_Is_A_Question;

   procedure Silence_Answered_With_A_Text_Resumes_The_Session
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F       : Fixture;
      Goes    : Background;
      Id      : constant String := "silent-2";
      Started : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      Ended   : Ada.Calendar.Time;
      Asked, Answered, Done : Result;
   begin
      Set_Up (F);
      Define_Quiet (F);
      --  Hangs in a command when its session begins, and is done when that
      --  is resumed.
      Install_Claude
        (F,
         "case "" $* "" in" & LF & "*' --resume '*)" & LF
         & "   echo ""$* $prompt"" > """ & Root (F) & "/resumed.log""" & LF
         & "   " & Says_Done & LF & "   exit ;;" & LF & "esac" & LF
         & Starts_A_Command & "sleep 60");
      Start_Recorded (F, Goes, "Quiet", Id);
      Asked := Run_Pipeline (F, "wait", Id, "--timeout", "15s");
      Answered := Run_Pipeline (F, "answer", Id, "Run one test only.");
      Done := Await (Goes);
      Ended := Ada.Calendar.Clock;

      Assert_Contains
        (Out_Of (Asked), "status     command", "the run asks");
      Assert_Exit (Answered, 0, "answer: " & Both (Answered));
      Assert_Exit (Done, 0, "the run: " & Both (Done));
      Assert_Contains
        (Out_Of (Done), "did it", "with the result of the resumed session");
      Assert_Contains
        (Read_File (Root (F) & "/resumed.log"), "Run one test only.",
         "which was given the text");
      Assert
        (Ada.Calendar."-" (Ended, Started) < 40.0,
         "and the command was stopped, not waited for");
   end Silence_Answered_With_A_Text_Resumes_The_Session;

   procedure Silence_Of_A_Command_Fails_An_Unattended_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define_Quiet (F);
      Install_Claude (F, Starts_A_Command & "sleep 60");
      declare
         R : constant Result :=
           Run_Pipeline (F, "run", "Quiet", "--unattended");
      begin
         Assert_Exit (R, 1, "run");
         Assert_Contains
           (Err_Of (R),
            "step Work failed: execution_error: stopped because the command "
            & """just test"" ran for more than 3 seconds",
            "it names the command");
      end;
   end Silence_Of_A_Command_Fails_An_Unattended_Run;

   ---------------------------------------------------------------------------
   --  result
   ---------------------------------------------------------------------------

   procedure Result_Builds_A_Result_And_Refuses_What_A_Step_Does_Not_Take
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define
        (F, "Decide",
         "Pipeline Decide {" & LF
         & "   Review [Harness => Claude, Prompt => ""Review it."", "
         & "Outcomes => {""Approved"": ""Nothing is wrong.""}];" & LF
         & "}" & LF);
      declare
         Built : constant Result :=
           Run_Pipeline_Stdin
             (F,
              "{""note"": ""it's \""quoted\"" and $HOME""}" & LF,
              "result", "--outcome", "Approved", "--summary", "fine",
              "--data", "-");
         Taken : constant Result :=
           Run_Pipeline
             (F, "result", "--outcome", "Approved", "--summary", "fine",
              "--pipeline", "Decide", "--step", "Review");
         Other : constant Result :=
           Run_Pipeline
             (F, "result", "--outcome", "Rejected", "--summary", "no",
              "--pipeline", "Decide", "--step", "Review");
      begin
         Assert_Exit (Built, 0, "data on standard input");
         Assert
           (Out_Of (Built) =
              "{""outcome"":""Approved"",""summary"":""fine"",""data"":"
              & "{""note"":""it's \""quoted\"" and $HOME""}}" & LF,
            "one line with the data as given: " & Out_Of (Built));
         Assert_Exit (Taken, 0, "an outcome the step declares");
         Assert_Exit (Other, 1, "an outcome it does not declare");
         Assert_Equal (Out_Of (Other), "", "no object is printed");
         Assert_Contains
           (Err_Of (Other), "error: ", "the problem is an error line");
         Assert_Contains (Err_Of (Other), "Rejected", "and names the word");
      end;
   end Result_Builds_A_Result_And_Refuses_What_A_Step_Does_Not_Take;

   procedure The_Execute_Skill_Ends_Its_Contract_As_The_Program_Does
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F     : Fixture;
      Skill : constant String :=
        Read_File
          (Checkout & "/packages/synapse-pipeline/skills/"
           & "synapse-pipeline-execute/SKILL.md");
   begin
      Set_Up (F);
      Define_Dev (F);
      declare
         Shown  : constant Result :=
           Run_Pipeline (F, "show", "Dev", "--step", "Review");
         Prompt : constant String := Trim (Out_Of (Shown));
         Names  : constant String := "--pipeline Dev --step Review";
         Start  : constant Natural :=
           Ada.Strings.Fixed.Index (Prompt, "Make that object");
         Named  : constant Natural := Ada.Strings.Fixed.Index (Prompt, Names);
      begin
         Assert_Exit (Shown, 0, "show --step");
         Assert
           (Start > 0 and then Named > Start,
            "the prompt names the step in the command: " & Prompt);
         declare
            Wanted : constant String :=
              Prompt (Start .. Named - 1)
              & "--pipeline <Pipeline> --step <Step>"
              & Prompt (Named + Names'Length .. Prompt'Last);
         begin
            for Line of Lines (Wanted) loop
               Assert
                 (Has_Line (Skill, To_String (Line)),
                  "the skill has the line: " & To_String (Line));
            end loop;
            Assert
              (Ada.Strings.Fixed.Count
                 (Skill, LF & LF & Wanted & LF & "```" & LF) = 2,
               "both forms of the contract end with the paragraph");
         end;
      end;
   end The_Execute_Skill_Ends_Its_Contract_As_The_Program_Does;

   ---------------------------------------------------------------------------
   --  help
   ---------------------------------------------------------------------------

   ---------------------------------------------------------------------------
   --  changes
   ---------------------------------------------------------------------------

   --  A repository with a pipeline of one step, Edit, whose agent runs Script
   --  in the repository and then answers.
   procedure Edit_Pipeline (F : in out Fixture; Script : String) is
   begin
      Set_Up (F);
      Make_Repo (F);
      Define
        (F, "Solo",
         "Pipeline Solo { Edit [Harness => Claude, Prompt => ""Edit.""]; }"
         & LF);
      Install_Claude (F, Script & LF & Says_Done);
   end Edit_Pipeline;

   procedure A_Steps_Changes_Are_Recorded_And_Printed
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Edit_Pipeline
        (F,
         "printf 'let x = 2\n' > src/foo.aa" & LF
         & "git -c user.name=A -c user.email=a@example.com commit -q -m x "
         & "src/foo.aa" & LF
         & "mkdir -p src/new" & LF
         & "printf 'one\ntwo\n' > src/new/b.aa");
      Assert_Exit
        (Run_Pipeline (F, "run", "Solo", "--id", "exec-chg"), 0, "run");
      declare
         R : constant Result := Run_Pipeline (F, "changes", "exec-chg");
      begin
         Assert_Exit (R, 0, "changes");
         Assert_Contains
           (Out_Of (R), "== step Edit (visit 1, attempt 1)", "the step");
         Assert_Contains
           (Out_Of (R), "diff --git a/src/foo.aa b/src/foo.aa",
            "the file that was changed");
         Assert_Contains
           (Out_Of (R), "-let x = 1" & LF & "+let x = 2", "what changed in it");
         Assert_Contains
           (Out_Of (R), "diff --git a/src/new/b.aa b/src/new/b.aa",
            "the file that is new");
         Assert_Contains
           (Out_Of (R), "+one" & LF & "+two", "with its content");
      end;
      declare
         R : constant Result :=
           Run_Pipeline (F, "changes", "exec-chg", "--format", "json");
      begin
         Assert_Exit (R, 0, "changes as data");
         Assert_Contains
           (Out_Of (R), "synapse-pipeline-changes/v1", "its format");
         Assert_Contains (Out_Of (R), """directory"":""", "the folder");
         Assert_Contains
           (Out_Of (R), """step"":""Edit""", "and the step of each patch");
      end;
      declare
         Whole : constant String :=
           Read_File (Work_Root (F) & "/pipelines/exec-chg/patches/run.patch");
      begin
         Assert_Contains
           (Whole, "-let x = 1" & LF & "+let x = 2",
            "the run's patch has what the run committed");
         Assert_Contains
           (Whole, "+one" & LF & "+two", "and what it left not committed");
      end;
      Assert
        (Git_Output (F, "stash", "list") = "",
         "with nothing stashed");
      Assert
        (Contains
           (Git_Output
              (F, "status", "--porcelain=v1", "--untracked-files=all"),
            "src/new/b.aa"),
         "and the files as the agent left them");
   end A_Steps_Changes_Are_Recorded_And_Printed;

   procedure A_New_File_Past_The_Limit_Keeps_Only_Its_Path_And_Lines
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Edit_Pipeline
        (F,
         "printf 'let x = 2\n' > src/foo.aa" & LF
         & "printf 'one\ntwo\nthree\n' > src/big.dat");
      Set_Env (F, "SYNAPSE_PIPELINE_CHANGES_FILE_LIMIT", "30");
      Assert_Exit
        (Run_Pipeline (F, "run", "Solo", "--id", "exec-big"), 0, "run");
      declare
         R : constant Result := Run_Pipeline (F, "changes", "exec-big");
      begin
         Assert_Exit (R, 0, "changes");
         Assert_Contains
           (Out_Of (R), "+let x = 2",
            "a file that existed is kept whole, whatever the limit");
         Assert_Contains
           (Out_Of (R), "diff --git a/src/big.dat b/src/big.dat",
            "the new file is there");
         Assert_Contains
           (Out_Of (R), "@@ -0,0 +1,3 @@", "with its number of lines");
         Assert_Contains
           (Out_Of (R), "Content not kept", "and that its content is not kept");
         Assert
           (not Contains (Out_Of (R), "+one"), "and not the content itself");
      end;
   end A_New_File_Past_The_Limit_Keeps_Only_Its_Path_And_Lines;

   procedure A_Step_That_Changes_Nothing_Leaves_No_Patch
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Edit_Pipeline (F, "true");
      --  What was there before the step is not the step's.
      Write_Repo_File (F, "src/foo.aa", "let x = 7" & LF);
      Write_Repo_File (F, "src/untracked.aa", "was here" & LF);
      Assert_Exit
        (Run_Pipeline (F, "run", "Solo", "--id", "exec-none"), 0, "run");
      declare
         R : constant Result := Run_Pipeline (F, "changes", "exec-none");
      begin
         Assert_Exit (R, 0, "changes");
         Assert
           (Out_Of (R) = "no changes were recorded" & LF,
            "a tree that was dirty already and was not changed: " & Out_Of (R));
      end;
      Assert_Equal
        (Read_File (Work_Root (F) & "/pipelines/exec-none/patches/run.patch"), "",
         "the run's patch is saved, and empty");
      Assert_Exit (Run_Pipeline (F, "changes", "exec-nope"), 1, "no such run");
   end A_Step_That_Changes_Nothing_Leaves_No_Patch;

   ---------------------------------------------------------------------------
   --  Read_Only
   ---------------------------------------------------------------------------

   --  A repository with a pipeline of one Read_Only step, Look, with a retry,
   --  whose agent runs Script in the repository and then answers. Each start
   --  of the agent adds a line to `starts` beside the repository.
   procedure Look_Pipeline (F : in out Fixture; Script : String) is
   begin
      Set_Up (F);
      Make_Repo (F);
      Define
        (F, "Look",
         "Pipeline Look { Look [Harness => Claude, Prompt => ""Look."", "
         & "Permissions => Read_Only, Retries => 1]; }" & LF);
      Install_Claude
        (F,
         "echo start >> """ & Root (F) & "/starts""" & LF
         & Script & LF & Says_Done);
   end Look_Pipeline;

   procedure A_Read_Only_Step_That_Changes_Files_Fails_The_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Look_Pipeline
        (F,
         "printf 'let x = 2\n' > src/foo.aa" & LF
         & "printf 'one\n' > src/added.aa");
      declare
         R : constant Result :=
           Run_Pipeline (F, "run", "Look", "--id", "exec-ro");
      begin
         Assert_Exit (R, 1, "run");
         Assert_Contains
           (Err_Of (R), "step Look failed: repository_changed", "the kind");
         Assert_Contains (Err_Of (R), "src/foo.aa", "the file edited");
         Assert_Contains (Err_Of (R), "src/added.aa", "and the file added");
      end;
      Assert_Equal
        (Read_File (Root (F) & "/starts"), "start" & LF,
         "the step is not tried again");
      Assert_Equal
        (Read_File (Repo (F) & "/src/foo.aa"), "let x = 2" & LF,
         "the edit stays");
      Assert_Equal
        (Read_File (Repo (F) & "/src/added.aa"), "one" & LF,
         "and the new file");
      declare
         R : constant Result := Run_Pipeline (F, "changes", "exec-ro");
      begin
         Assert_Exit (R, 0, "changes");
         Assert_Contains
           (Out_Of (R), "-let x = 1" & LF & "+let x = 2", "the patch");
         Assert_Contains
           (Out_Of (R), "diff --git a/src/added.aa b/src/added.aa",
            "with the new file");
      end;
   end A_Read_Only_Step_That_Changes_Files_Fails_The_Run;

   procedure A_Read_Only_Step_That_Only_Commits_Fails_The_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Look_Pipeline
        (F,
         "git -c user.name=A -c user.email=a@example.com commit -q -m x "
         & "src/foo.aa");
      Write_Repo_File (F, "src/foo.aa", "let x = 7" & LF);
      declare
         Was : constant String := Git_Output (F, "rev-parse", "HEAD");
         R   : constant Result := Run_Pipeline (F, "run", "Look");
         Now : constant String := Git_Output (F, "rev-parse", "HEAD");
      begin
         Assert_Exit (R, 1, "run");
         Assert (Was /= Now, "the commit stays");
         Assert_Contains
           (Err_Of (R),
            "HEAD was branch main at commit " & Was
            & " and is now branch main at commit " & Now,
            "what HEAD was and is");
         Assert
           (not Contains (Err_Of (R), "changed files"),
            "and no file differs: " & Err_Of (R));
      end;
   end A_Read_Only_Step_That_Only_Commits_Fails_The_Run;

   procedure A_Read_Only_Step_May_Write_Ignored_And_Temporary_Files
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Look_Pipeline
        (F,
         "mkdir -p build && echo out > build/out.o" & LF
         & "tmp=$(mktemp) && echo scratch > ""$tmp"" && rm ""$tmp""" & LF
         & "echo beside > ../beside.txt");
      Write_Repo_File (F, ".gitignore", "build/" & LF);
      Write_Repo_File (F, "src/foo.aa", "let x = 7" & LF);
      Write_Repo_File (F, "src/untracked.aa", "was here" & LF);
      Assert_Exit (Run_Pipeline (F, "run", "Look"), 0, "run");
      Assert_Equal
        (Read_File (Repo (F) & "/build/out.o"), "out" & LF,
         "the agent did write there");
   end A_Read_Only_Step_May_Write_Ignored_And_Temporary_Files;

   procedure A_Read_Only_Step_Outside_A_Repository_Runs_With_A_Warning
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Define
        (F, "Look",
         "Pipeline Look { Look [Harness => Claude, Prompt => ""Look."", "
         & "Permissions => Read_Only]; }" & LF);
      Install_Claude (F, Says_Done);
      declare
         R : constant Result := Run_Pipeline (F, "run", "Look");
      begin
         Assert_Exit (R, 0, "run");
         Assert_Contains
           (Err_Of (R),
            "warning: step Look is Read_Only, but nothing checks",
            "the warning names the step");
         Assert_Contains (Out_Of (R), "did it", "and the answer stands");
      end;
   end A_Read_Only_Step_Outside_A_Repository_Runs_With_A_Warning;

   procedure Every_Help_Needs_No_Environment (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;

      procedure Says_Its_Usage (Sub : String) is
         R : constant Result := Run_Pipeline (F, Sub, "--help");
      begin
         Assert_Exit (R, 0, Sub & " --help");
         Assert_Contains
           (Out_Of (R), "usage: synapse-pipeline " & Sub, "its own usage");
      end Says_Its_Usage;
   begin
      Keep_Only_Path (F);
      Says_Its_Usage ("check");
      Says_Its_Usage ("run");
      Says_Its_Usage ("list");
      Says_Its_Usage ("info");
      Says_Its_Usage ("result");
      Assert_Exit (Run_Pipeline (F, "--help"), 0, "--help");
      Assert_Exit (Run_Pipeline (F, "frobnicate"), 2, "an unknown subcommand");
   end Every_Help_Needs_No_Environment;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Acceptance.Agent_Pipeline");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Check_Shows_What_A_Pipeline_Would_Run'Access,
         "check shows what a pipeline would run");
      Register_Routine
        (T, Check_Reports_Every_Problem_Where_It_Is'Access,
         "check reports every problem where it is");
      Register_Routine
        (T, A_Scripted_Run_Follows_Its_Guards'Access,
         "a scripted run follows its guards");
      Register_Routine
        (T, A_Step_That_Fails_Stops_The_Run'Access,
         "a step that fails stops the run");
      Register_Routine
        (T, A_Pipeline_That_Cannot_Run_Starts_No_Session'Access,
         "a pipeline that cannot run starts no session");
      Register_Routine
        (T,
         A_Harness_Is_Run_As_A_Program_With_The_Settings_It_Needs'Access,
         "a harness is run as a program with the settings it needs");
      Register_Routine
        (T, The_Input_Reaches_The_First_Session'Access,
         "the input reaches the first session");
      Register_Routine
        (T, A_Session_Past_Its_Limit_Is_Stopped'Access,
         "a session past its limit is stopped");
      Register_Routine
        (T, A_Quota_Is_Reported_With_When_It_Resets'Access,
         "a quota is reported with when it resets");
      Register_Routine
        (T, A_Harness_That_Is_Not_Installed_Is_Named'Access,
         "a harness that is not installed is named");
      Register_Routine
        (T, A_Run_Can_Be_Inspected_While_It_Goes'Access,
         "a run can be inspected while it goes");
      Register_Routine
        (T, A_Run_Without_A_Terminal_Answers_A_Question'Access,
         "a run without a terminal answers a question");
      Register_Routine
        (T, A_Dead_Runs_Endpoint_Is_Not_Listed'Access,
         "a dead run's endpoint is not listed");
      Register_Routine
        (T, Wait_Ends_With_A_Question_And_Then_With_The_Run'Access,
         "wait ends with a question and then with the run");
      Register_Routine
        (T, A_Paused_Run_Holds_Between_Two_Steps_Until_It_Is_Resumed'Access,
         "a paused run holds between two steps until it is resumed");
      Register_Routine
        (T, A_Run_Waits_For_A_Quota_Until_It_Is_Resumed'Access,
         "quota: a run waits for the reset and goes on when it is resumed");
      Register_Routine
        (T, Wait_Ends_When_The_Run_Was_Killed'Access,
         "wait ends when the run was killed");
      Register_Routine
        (T, A_Killed_Run_Goes_On_At_Its_Step'Access,
         "continue: a killed run goes on at its step");
      Register_Routine
        (T, A_Killed_Run_Asks_Its_Question_Again'Access,
         "continue: a killed run asks its question again");
      Register_Routine
        (T, Only_One_Program_Continues_A_Run'Access,
         "continue: only one program continues a run");
      Register_Routine
        (T, A_Killed_Parent_Continues_Its_Child'Access,
         "continue: a killed parent continues its child");
      Register_Routine
        (T, A_Run_Leaves_A_Record_That_Can_Be_Read_And_Removed'Access,
         "A run leaves a record that can be read and removed");
      Register_Routine
        (T, A_Run_Can_Be_Given_Its_Id'Access, "A run can be given its id");
      Register_Routine
        (T, A_Scripted_Run_Answers_No_To_An_Extension'Access,
         "a scripted run answers no to an extension");
      Register_Routine
        (T, Next_Stops_At_A_Question_And_Goes_On_With_The_Answer'Access,
         "next stops at a question and goes on with the answer");
      Register_Routine
        (T, A_Sessions_Output_Is_Kept_As_A_Transcript'Access,
         "A session's output is kept as a transcript");
      Register_Routine
        (T, A_Steps_Changes_Are_Recorded_And_Printed'Access,
         "a step's changes are recorded and printed");
      Register_Routine
        (T, A_New_File_Past_The_Limit_Keeps_Only_Its_Path_And_Lines'Access,
         "a new file past the limit keeps only its path and lines");
      Register_Routine
        (T, A_Step_That_Changes_Nothing_Leaves_No_Patch'Access,
         "a step that changes nothing leaves no patch");
      Register_Routine
        (T, A_Read_Only_Step_That_Changes_Files_Fails_The_Run'Access,
         "a read only step that changes files fails the run");
      Register_Routine
        (T, A_Read_Only_Step_That_Only_Commits_Fails_The_Run'Access,
         "a read only step that only commits fails the run");
      Register_Routine
        (T, A_Read_Only_Step_May_Write_Ignored_And_Temporary_Files'Access,
         "a read only step may write ignored and temporary files");
      Register_Routine
        (T, A_Read_Only_Step_Outside_A_Repository_Runs_With_A_Warning'Access,
         "a read only step outside a repository runs with a warning");
      Register_Routine
        (T, Every_Help_Needs_No_Environment'Access,
         "every help needs no environment");
      Register_Routine
        (T,
         Result_Builds_A_Result_And_Refuses_What_A_Step_Does_Not_Take'Access,
         "result builds a result and refuses what a step does not take");
      Register_Routine
        (T, The_Execute_Skill_Ends_Its_Contract_As_The_Program_Does'Access,
         "the execute skill ends its contract as the program does");
      Register_Routine
        (T, A_Bad_Input_Is_Refused_Before_Anything_Starts'Access,
         "a bad input is refused before anything starts");
      Register_Routine
        (T, A_Steps_Data_Reaches_The_Next_Step'Access,
         "a step's data reaches the next step");
      Register_Routine
        (T, Data_That_Breaks_A_Steps_Data_Fails_The_Run'Access,
         "data that breaks a step's Data fails the run with "
         & "result_contract_failure");
      Register_Routine
        (T, A_Chosen_Harness_Model_And_Effort_Replace_Every_Steps'Access,
         "a chosen harness, model and effort replace every step's");
      Register_Routine
        (T, Check_Refuses_A_Guard_That_Reads_An_Undeclared_Data_Field'Access,
         "check refuses a guard that reads an undeclared data field");
      Register_Routine
        (T, A_Steps_Named_Data_Reaches_The_Next_Step'Access,
         "a step's named data reaches the next step");
      Register_Routine
        (T, Check_Refuses_A_Step_That_Names_An_Undeclared_Data_Field'Access,
         "check refuses a step that names an undeclared data field");
      Register_Routine
        (T, Check_Refuses_An_Inline_Field_Under_A_Declared_Name'Access,
         "check refuses an inline field under a declared name");
      Register_Routine
        (T, Check_Warns_About_A_Declared_Data_Field_No_Step_Names'Access,
         "check warns about a declared data field no step names");
      Register_Routine
        (T, Silence_Stops_A_Session_That_Prints_Nothing'Access,
         "silence: a session that prints nothing is stopped");
      Register_Routine
        (T, Silence_Of_A_Long_Command_Is_A_Question'Access,
         "silence: a long command is a question, and --take lets it end");
      Register_Routine
        (T, Silence_Answered_With_A_Text_Resumes_The_Session'Access,
         "silence: a text stops a long command and resumes the session");
      Register_Routine
        (T, Silence_Of_A_Command_Fails_An_Unattended_Run'Access,
         "silence: a long command fails an unattended run");
   end Register_Tests;

end Acceptance.Agent_Pipeline_Tests;
