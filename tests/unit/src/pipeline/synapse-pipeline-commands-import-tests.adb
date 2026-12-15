with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Pipeline.Commands.Export;
with Synapse.Pipeline.Commands.Requirements.Tests;
with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Fake_Files;
with Synapse.Pipeline.Test_Environment;

package body Synapse.Pipeline.Commands.Import.Tests is

   use AUnit.Assertions;
   use Synapse.Pipeline.Commands.Requirements.Tests;
   use Synapse.Pipeline.Test_Environment;

   use type Fake_Files.Contents.Map;
   use type Synapse.Core.JSON.Kind;

   package JSON renames Synapse.Core.JSON;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   Directory : constant String := "/cfg/synapse-pipeline/";

   Main_File     : constant String := Directory & "Main.synapse";
   Reviewer_File : constant String := Directory & "Reviewer.synapse";
   Export_File   : constant String := "/share/main.json";

   Main_Text : constant String :=
     "--  Reviews." & LF
     & "Pipeline Main { A [Harness => Claude, Agent => Reviewer, "
     & "Prompt => ""Do it.""]; }" & LF;

   Reviewer_Text : constant String :=
     "Agent Reviewer [Prompt => ""Review.""];" & LF;

   --  Another text for Reviewer.
   Mine : constant String := "Agent Reviewer [Prompt => ""My own.""];" & LF;

   Skills_Warning : constant String :=
     "warning: prompts may rely on skills that have to be installed here; "
     & "they cannot be found reliably, so read the prompts" & LF;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   --  The export of Main with Reviewer, made on a machine of its own.
   function Exported return String is
      F : aliased Fixture;
   begin
      F.Base.Vars.Set ("XDG_CONFIG_HOME", "/cfg");
      F.Files.Add_File (Main_File, Main_Text);
      F.Files.Add_File (Reviewer_File, Reviewer_Text);
      Assert
        (Commands.Export.Run (Env (F), Args ("Main")) = 0,
         "the export: " & F.Base.Console.Err_Text);
      return F.Base.Console.Out_Text;
   end Exported;

   --  A machine that has Claude, no definitions, and the export in
   --  Export_File.
   procedure Set_Up (F : in out Fixture) is
   begin
      F.Base.Vars.Set ("XDG_CONFIG_HOME", "/cfg");
      F.Base.Vars.Set ("PATH", "/usr/bin");
      F.Files.Add_File ("/usr/bin/claude", "");
      F.Files.Add_File (Export_File, Exported);
   end Set_Up;

   --  What F holds at Path, or that it holds nothing.
   function Content (F : Fixture; Path : String) return String is
     (if F.Files.Files.Contains (Path) then F.Files.Files.Element (Path)
      else "<no file>");

   procedure Expect (Got, Wanted, What : String) is
   begin
      Assert (Got = Wanted, What & ": " & Got);
   end Expect;

   --  The document on standard output, which holds nothing else.
   function Document_Of (F : Fixture) return JSON.Value is
      Parsed : constant JSON.Parse_Result :=
        JSON.Parse (F.Base.Console.Out_Text);
   begin
      Assert (Parsed.Ok, "one document: " & F.Base.Console.Out_Text);
      return Parsed.Item;
   end Document_Of;

   --  The member Key of Object as JSON text.
   function Shown (Object : JSON.Value; Key : String) return String is
     (JSON.To_String (JSON.Member_Value (Object, Key)));

   procedure An_Export_Is_Imported_Where_Nothing_Is
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Memory_Runner;
   begin
      Set_Up (F);
      Assert
        (Run (Env_With (F, R), Args (Export_File)) = 0,
         "it succeeds: " & F.Base.Console.Err_Text);
      Expect (Content (F, Main_File), Main_Text, "the same bytes");
      Expect (Content (F, Reviewer_File), Reviewer_Text, "of both");
      Assert
        (Ada.Strings.Fixed.Index
           (F.Base.Console.Out_Text,
            "new pipeline Main  " & Main_File & LF
            & "new agent Reviewer  " & Reviewer_File & LF
            & Skills_Warning & "pipeline Main  " & Main_File & LF) = 1,
         "the preview, the warnings, then the check: "
         & F.Base.Console.Out_Text);
      Expect (F.Base.Console.Err_Text, "", "nothing to complain about");
   end An_Export_Is_Imported_Where_Nothing_Is;

   procedure Dash_Reads_Standard_Input (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Memory_Runner;
   begin
      F.Base.Vars.Set ("XDG_CONFIG_HOME", "/cfg");
      F.Base.Console.Set_Stdin (Exported);
      Assert
        (Run (Env_With (F, R), Args ("-")) = 0,
         "it succeeds: " & F.Base.Console.Err_Text);
      Expect (Content (F, Main_File), Main_Text, "and is imported");
      Assert
        (Has
           (F.Base.Console.Out_Text,
            "warning: claude is not installed here, and the pipeline uses it"
            & LF),
         "with what is missing here: " & F.Base.Console.Out_Text);
   end Dash_Reads_Standard_Input;

   procedure A_Dry_Run_Writes_Nothing (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Memory_Runner;
   begin
      Set_Up (F);
      F.Files.Add_File (Reviewer_File, Mine);
      declare
         Before : constant Fake_Files.Contents.Map := F.Files.Files;
      begin
         Assert
           (Run (Env_With (F, R), Args (Export_File, "--dry-run")) = 0,
            "it succeeds, a difference or not: " & F.Base.Console.Err_Text);
         Assert (F.Files.Files = Before, "nothing is written");
      end;
      Expect
        (F.Base.Console.Out_Text,
         "new pipeline Main  " & Main_File & LF
         & "different agent Reviewer  " & Reviewer_File & LF
         & Skills_Warning,
         "only the preview");
      Expect (F.Base.Console.Err_Text, "", "and no error");
   end A_Dry_Run_Writes_Nothing;

   procedure The_Same_Text_Is_Left_As_It_Is (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Memory_Runner;
   begin
      Set_Up (F);
      F.Files.Add_File (Reviewer_File, Reviewer_Text);

      --  A write to it would fail.
      F.Files.Unwritable.Include (Reviewer_File);
      Assert
        (Run (Env_With (F, R), Args (Export_File)) = 0,
         "it is not written: " & F.Base.Console.Err_Text);
      Assert
        (Has
           (F.Base.Console.Out_Text,
            "same agent Reviewer  " & Reviewer_File & LF),
         "and said to be the same: " & F.Base.Console.Out_Text);
      Expect (Content (F, Main_File), Main_Text, "the new one is written");
   end The_Same_Text_Is_Left_As_It_Is;

   procedure A_Different_Definition_Stops_The_Import
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      R : aliased Memory_Runner;
   begin
      Set_Up (F);
      F.Files.Add_File (Reviewer_File, Mine);
      Assert (Run (Env_With (F, R), Args (Export_File)) = 1, "code 1");
      Expect
        (F.Base.Console.Err_Text,
         "error: agent Reviewer is different here; nothing was imported "
         & "(replace it with --replace Reviewer)" & LF,
         "says which and what to do");
      Expect (Content (F, Reviewer_File), Mine, "it stays");
      Expect
        (Content (F, Main_File), "<no file>", "the new one is not written");
   end A_Different_Definition_Stops_The_Import;

   procedure Replace_Replaces_Only_What_It_Names
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      My_Main : constant String :=
        "Pipeline Main { A [Harness => Claude, Prompt => ""Mine.""]; }";
      F       : aliased Fixture;
      G       : aliased Fixture;
      R       : aliased Memory_Runner;
   begin
      Set_Up (F);
      F.Files.Add_File (Reviewer_File, Mine);
      F.Files.Add_File (Main_File, My_Main);
      Assert
        (Run (Env_With (F, R), Args (Export_File, "--replace", "Reviewer"))
         = 1,
         "one of two is not enough");
      Assert
        (Has (F.Base.Console.Err_Text, "pipeline Main is different here")
         and then not Has (F.Base.Console.Err_Text, "Reviewer"),
         "only the other is an error: " & F.Base.Console.Err_Text);
      Expect (Content (F, Reviewer_File), Mine, "and nothing is replaced");

      --  Where the definition is, also outside the configuration directory.
      Set_Up (G);
      G.Base.Vars.Set ("SYNAPSE_PIPELINE_PATH", "/defs");
      G.Files.Add_File ("/defs/Reviewer.synapse", Mine);
      G.Files.Add_File (Main_File, My_Main);
      Assert
        (Run
           (Env_With (G, R),
            Args ("--replace", "Main", "Reviewer", "--dry-run", Export_File))
         = 0,
         "several names, up to the next option");
      Assert
        (Run
           (Env_With (G, R),
            Args (Export_File, "--replace", "Main", "--replace", "Reviewer"))
         = 0,
         "or one at a time: " & G.Base.Console.Err_Text);
      Expect
        (Content (G, "/defs/Reviewer.synapse"), Reviewer_Text,
         "replaced in place");
      Expect (Content (G, Main_File), Main_Text, "both of them");
      Expect (Content (G, Reviewer_File), "<no file>", "without a second");
   end Replace_Replaces_Only_What_It_Names;

   --  The import of F fails with Reason, says nothing on standard output and
   --  leaves the files as they are.
   procedure Refuses
     (F      : aliased in out Fixture;
      Given  : Lists.Vector;
      Reason : String;
      What   : String)
   is
      R      : aliased Memory_Runner;
      Before : constant Fake_Files.Contents.Map := F.Files.Files;
   begin
      Assert (Run (Env_With (F, R), Given) = 1, What & ": code 1");
      Expect (F.Base.Console.Err_Text, "error: " & Reason & LF, What);
      Expect (F.Base.Console.Out_Text, "", What & " prints nothing else");
      Assert (F.Files.Files = Before, What & " writes nothing");
   end Refuses;

   procedure Replace_Of_A_Name_That_Is_Not_Inside_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Refuses
        (F, Args (Export_File, "--json", "--replace", "Main", "Other"),
         "--replace names 'Other', which the export does not hold",
         "a name that is not inside");
   end Replace_Of_A_Name_That_Is_Not_Inside_Is_Refused;

   procedure An_Unknown_Format_Is_Refused (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F       : aliased Fixture;
      Missing : aliased Fixture;
      Broken  : aliased Fixture;
   begin
      Set_Up (F);
      F.Files.Add_File
        ("/share/new.json", "{""format"": ""synapse-pipeline-export/v2""}");
      Refuses
        (F, Args ("/share/new.json"),
         "the export has the format ""synapse-pipeline-export/v2"", and only "
         & """synapse-pipeline-export/v1"" is known here",
         "an unknown format");
      Refuses
        (Missing, Args ("/share/none.json"), "cannot read /share/none.json",
         "a file that is not there");

      --  A name that failed to load here cannot be compared.
      Set_Up (Broken);
      Broken.Files.Add_File (Reviewer_File, "Agent Reviewer [");
      declare
         R : aliased Memory_Runner;
      begin
         Assert
           (Run (Env_With (Broken, R), Args (Export_File)) = 1
            and then Has
                       (Broken.Base.Console.Err_Text,
                        "error: 'Reviewer' cannot be compared"),
            "a plan that cannot be made: " & Broken.Base.Console.Err_Text);
         Expect (Broken.Base.Console.Out_Text, "", "without a preview");
      end;
   end An_Unknown_Format_Is_Refused;

   --  An export of a pipeline whose agent it does not hold.
   Incomplete : constant String :=
     "{""format"": ""synapse-pipeline-export/v1"", ""pipeline"": ""Alone"", "
     & """definitions"": [{""kind"": ""pipeline"", ""name"": ""Alone"", "
     & """text"": ""Pipeline Alone { A [Harness => Claude, Agent => Nobody, "
     & "Prompt => \""Do it.\""]; }""}]}";

   procedure The_Pipeline_Is_Checked_Afterwards
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      G : aliased Fixture;
      R : aliased Memory_Runner;
   begin
      Set_Up (F);
      F.Base.Console.Set_Stdin (Incomplete);
      Assert (Run (Env_With (F, R), Args ("-")) = 1, "code 1");
      Assert
        (Has (F.Base.Console.Err_Text, "error: ")
         and then Has (F.Base.Console.Err_Text, "Nobody"),
         "its problem: " & F.Base.Console.Err_Text);
      Assert
        (F.Files.Is_File (Directory & "Alone.synapse"), "and it is written");

      Set_Up (G);
      G.Base.Console.Set_Stdin (Incomplete);
      Assert (Run (Env_With (G, R), Args ("-", "--json")) = 1, "as JSON too");
      Expect
        (Shown (Document_Of (G), "imported") & " "
         & Shown (Document_Of (G), "check_passed"),
         "true false", "imported, but it cannot run");
      Assert
        (Has (G.Base.Console.Err_Text, "Nobody"),
         "the problem is on standard error: " & G.Base.Console.Err_Text);
   end The_Pipeline_Is_Checked_Afterwards;

   procedure A_Failed_Write_Says_What_Was_Written
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      G : aliased Fixture;
      R : aliased Memory_Runner;
   begin
      Set_Up (F);
      F.Files.Unwritable.Include (Main_File);
      Assert (Run (Env_With (F, R), Args (Export_File)) = 1, "code 1");
      Expect
        (F.Base.Console.Err_Text,
         "error: cannot write " & Main_File
         & "; already written: agent Reviewer" & LF,
         "the pipeline comes last");
      Expect (Content (F, Reviewer_File), Reviewer_Text, "which is true");

      Set_Up (G);
      G.Files.Unwritable.Include (Reviewer_File);
      Assert
        (Run (Env_With (G, R), Args (Export_File, "--json")) = 1, "code 1");
      Expect
        (G.Base.Console.Err_Text,
         "error: cannot write " & Reviewer_File & "; nothing was written"
         & LF,
         "the first one");
      Expect (Content (G, Main_File), "<no file>", "it stops there");
      Expect (G.Base.Console.Out_Text, "", "and there is no document");
   end A_Failed_Write_Says_What_Was_Written;

   procedure Json_Gives_The_Preview_And_The_Result
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      --  Reviewer here, with a byte that is not UTF-8.
      Odd : constant String :=
        "--  " & Character'Val (16#FF#) & LF & Mine;

      --  Runs the import with Option and checks the members that differ.
      procedure Gives
        (Option, Name                      : String;
         Code                              : Exit_Code;
         Dry_Run, Imported, Passed         : String;
         What                              : String)
      is
         F : aliased Fixture;
         R : aliased Memory_Runner;
      begin
         Set_Up (F);
         F.Files.Add_File (Reviewer_File, Odd);
         Assert
           (Run (Env_With (F, R), Args (Export_File, "--json", Option, Name))
            = Code,
            What & " has its code: " & F.Base.Console.Err_Text);
         declare
            Item  : constant JSON.Value := Document_Of (F);
            List  : constant JSON.Value :=
              JSON.Member_Value (Item, "definitions");
            Main  : constant JSON.Value := JSON.Element (List, 1);
            Agent : constant JSON.Value := JSON.Element (List, 2);
         begin
            Expect
              (Shown (Item, "format") & Shown (Item, "pipeline"),
               """synapse-pipeline-import/v1""""Main""", What);
            Assert
              (Has (Shown (Item, "exported_by"), "synapse-pipeline "),
               What & " says who exported it");
            Expect
              (Shown (Item, "dry_run") & " " & Shown (Item, "imported") & " "
               & Shown (Item, "check_passed"),
               Dry_Run & " " & Imported & " " & Passed, What);
            Assert
              (JSON.Length (JSON.Member_Value (Item, "warnings")) = 1
               and then not Has (Shown (Item, "warnings"), "warning: "),
               What & " has the warnings: " & Shown (Item, "warnings"));
            Assert (JSON.Length (List) = 2, What & " has both definitions");
            Expect
              (Shown (Main, "kind") & Shown (Main, "name")
               & Shown (Main, "state") & Shown (Main, "file")
               & Shown (Main, "here") & Shown (Main, "written"),
               """pipeline""""Main""""new""""" & Main_File & """null"
               & Imported,
               What & ", the new one");
            Expect
              (JSON.As_String (JSON.Member_Value (Main, "text")), Main_Text,
               What & ", its text");
            Expect
              (Shown (Agent, "kind") & Shown (Agent, "state")
               & Shown (Agent, "written"),
               """agent""""different""" & Imported,
               What & ", the different one");
            Assert
              (JSON.Kind_Of (JSON.Member_Value (Agent, "here"))
               = JSON.JSON_String
               and then Has (Shown (Agent, "here"), "My own."),
               What & ", the text here: " & Shown (Agent, "here"));
         end;
      end Gives;
   begin
      Gives
        ("--dry-run", "", 0, "true", "false", "null", "a dry run");
      Gives ("", "", 1, "false", "false", "null", "a stopped import");
      Gives
        ("--replace", "Reviewer", 0, "false", "true", "true", "an import");
   end Json_Gives_The_Preview_And_The_Result;

   procedure Bad_Arguments_Are_A_Usage_Error (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Refuses (Given : Lists.Vector; What : String) is
         F : aliased Fixture;
         R : aliased Memory_Runner;
      begin
         Set_Up (F);
         Assert (Run (Env_With (F, R), Given) = 2, What);
         Assert
           (F.Base.Console.Err_Text = Usage.Synopsis (Usage.Import_Help)
            and then F.Base.Console.Out_Text = "",
            What & " says how: " & F.Base.Console.Err_Text);
      end Refuses;
   begin
      Refuses (Args, "no file");
      Refuses (Args ("--dry-run"), "an option but no file");
      Refuses (Args (Export_File, "-"), "two sources");
      Refuses (Args (Export_File, "--replace"), "--replace without a name");
      Refuses
        (Args (Export_File, "--replace", "--json"),
         "--replace with an option after it");
      Refuses (Args ("--replace", "Main", Export_File), "a file as a name");
      Refuses (Args (Export_File, "--json", "--json"), "--json twice");
      Refuses (Args (Export_File, "--force"), "an unknown option");
      Refuses (Args (Export_File, "-n"), "a short one");
   end Bad_Arguments_Are_A_Usage_Error;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Commands.Import");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, An_Export_Is_Imported_Where_Nothing_Is'Access,
         "An export is imported where nothing is");
      Register_Routine
        (T, Dash_Reads_Standard_Input'Access, "- reads standard input");
      Register_Routine
        (T, A_Dry_Run_Writes_Nothing'Access, "A dry run writes nothing");
      Register_Routine
        (T, The_Same_Text_Is_Left_As_It_Is'Access,
         "The same text is left as it is");
      Register_Routine
        (T, A_Different_Definition_Stops_The_Import'Access,
         "A different definition stops the import and nothing is written");
      Register_Routine
        (T, Replace_Replaces_Only_What_It_Names'Access,
         "--replace replaces only what it names");
      Register_Routine
        (T, Replace_Of_A_Name_That_Is_Not_Inside_Is_Refused'Access,
         "--replace of a name that is not inside is refused");
      Register_Routine
        (T, An_Unknown_Format_Is_Refused'Access,
         "An unknown format is refused");
      Register_Routine
        (T, The_Pipeline_Is_Checked_Afterwards'Access,
         "The pipeline is checked afterwards");
      Register_Routine
        (T, A_Failed_Write_Says_What_Was_Written'Access,
         "A failed write says what was written");
      Register_Routine
        (T, Json_Gives_The_Preview_And_The_Result'Access,
         "--json gives the preview and the result");
      Register_Routine
        (T, Bad_Arguments_Are_A_Usage_Error'Access,
         "Bad arguments are a usage error");
   end Register_Tests;

end Synapse.Pipeline.Commands.Import.Tests;
