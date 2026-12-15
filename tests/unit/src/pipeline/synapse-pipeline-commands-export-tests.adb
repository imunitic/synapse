with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse_Config;

with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Exports;
with Synapse.Pipeline.Test_Environment;

package body Synapse.Pipeline.Commands.Export.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Pipeline.Test_Environment;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   --  Main can run and needs Reviewer. Broken_Main refers to an agent that
   --  is not there.
   procedure Set_Up (F : in out Fixture) is
   begin
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_PATH", "/defs");
      F.Base.Vars.Set ("XDG_CONFIG_HOME", "/cfg");
      F.Files.Add_File
        ("/defs/Main.synapse",
         "Pipeline Main { A [Harness => Claude, Agent => Reviewer, "
         & "Prompt => ""Do it.""]; }");
      F.Files.Add_File
        ("/defs/Reviewer.synapse", "Agent Reviewer [Prompt => ""Review.""];");
      F.Files.Add_File
        ("/defs/Broken_Main.synapse",
         "Pipeline Broken_Main { A [Harness => Claude, Agent => Nobody, "
         & "Prompt => ""Do it.""]; }");
   end Set_Up;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   procedure An_Export_Goes_To_Standard_Output (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Assert
        (Run (Env (F), Args ("Main")) = 0,
         "it succeeds: " & F.Base.Console.Err_Text);
      Assert (F.Base.Console.Err_Text = "", "nothing to complain about");
      declare
         Read : constant Exports.Export_Results.Result :=
           Exports.Parse (F.Base.Console.Out_Text);
      begin
         Assert
           (Exports.Export_Results.Is_Success (Read),
            "an export: " & F.Base.Console.Out_Text);
         declare
            Item : constant Exports.Export :=
              Exports.Export_Results.Value (Read);
         begin
            Assert (To_String (Item.Pipeline) = "Main", "of the pipeline");
            Assert
              (To_String (Item.Exported_By) =
               "synapse-pipeline " & Synapse_Config.Crate_Version,
               "that says which program wrote it: "
               & To_String (Item.Exported_By));
            Assert
              (Natural (Item.Definitions.Length) = 2
               and then To_String (Item.Definitions (2).Name) = "Reviewer",
               "with the agent it needs");
         end;
      end;
   end An_Export_Goes_To_Standard_Output;

   procedure Out_Writes_The_Same_Text_To_The_File
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      G : aliased Fixture;
   begin
      Set_Up (F);
      Set_Up (G);
      G.Files.Add_File ("/share/main.json", "an older export");
      Assert (Run (Env (F), Args ("Main")) = 0, "to standard output");
      Assert
        (Run (Env (G), Args ("Main", "--out", "/share/main.json")) = 0,
         "to a file: " & G.Base.Console.Err_Text);
      Assert
        (G.Files.Files.Element ("/share/main.json") = F.Base.Console.Out_Text,
         "the same text, in place of what was there");
      Assert
        (G.Base.Console.Out_Text = "", "and nothing on standard output");
   end Out_Writes_The_Same_Text_To_The_File;

   procedure A_Pipeline_That_Does_Not_Pass_Check_Is_Not_Exported
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Assert
        (Run (Env (F), Args ("Broken_Main", "--out", "/share/main.json")) = 1,
         "code 1");
      Assert
        (Has (F.Base.Console.Err_Text, "error: ")
         and then Has (F.Base.Console.Err_Text, "Nobody"),
         "its problem: " & F.Base.Console.Err_Text);
      Assert
        (F.Base.Console.Out_Text = ""
         and then not F.Files.Is_File ("/share/main.json"),
         "and nothing is written");
      Assert (Run (Env (F), Args ("Missing")) = 1, "nor is one not there");
      Assert (F.Base.Console.Out_Text = "", "to standard output either");
   end A_Pipeline_That_Does_Not_Pass_Check_Is_Not_Exported;

   procedure A_File_That_Cannot_Be_Written_Is_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      F.Files.Unwritable.Include ("/share/main.json");
      Assert
        (Run (Env (F), Args ("Main", "--out", "/share/main.json")) = 1,
         "code 1");
      Assert
        (F.Base.Console.Err_Text =
         "error: cannot write /share/main.json" & Usage.LF
         and then F.Base.Console.Out_Text = "",
         "says which file: " & F.Base.Console.Err_Text);
   end A_File_That_Cannot_Be_Written_Is_An_Error;

   procedure Bad_Arguments_Are_A_Usage_Error (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Refuses (Given : Lists.Vector; What : String) is
         F : aliased Fixture;
      begin
         Set_Up (F);
         Assert (Run (Env (F), Given) = 2, What);
         Assert
           (F.Base.Console.Err_Text = Usage.Synopsis (Usage.Export_Help)
            and then F.Base.Console.Out_Text = "",
            What & " says how: " & F.Base.Console.Err_Text);
      end Refuses;
   begin
      Refuses (Args, "no name");
      Refuses (Args ("--out", "/a.json"), "a file but no name");
      Refuses (Args ("Main", "Other"), "two names");
      Refuses (Args ("Main", "--out"), "--out without a value");
      Refuses
        (Args ("Main", "--out", "/a.json", "--out", "/b.json"),
         "--out twice");
      Refuses (Args ("Main", "--json"), "an unknown option");
   end Bad_Arguments_Are_A_Usage_Error;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Commands.Export");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, An_Export_Goes_To_Standard_Output'Access,
         "An export goes to standard output");
      Register_Routine
        (T, Out_Writes_The_Same_Text_To_The_File'Access,
         "--out writes the same text to the file");
      Register_Routine
        (T, A_Pipeline_That_Does_Not_Pass_Check_Is_Not_Exported'Access,
         "A pipeline that does not pass check is not exported");
      Register_Routine
        (T, A_File_That_Cannot_Be_Written_Is_An_Error'Access,
         "A file that cannot be written is an error");
      Register_Routine
        (T, Bad_Arguments_Are_A_Usage_Error'Access,
         "Bad arguments are a usage error");
   end Register_Tests;

end Synapse.Pipeline.Commands.Export.Tests;
