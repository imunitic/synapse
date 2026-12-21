with Ada.Strings.Unbounded;

with Acceptance.Fixtures;

package body Acceptance.Cli_Usage_Tests is

   use Acceptance.Fixtures;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   procedure Build_Refs_Help_And_Bad_Flag (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Assert_Exit (Run_Fake (F, "build-refs", "--help"), 0, "--help");
      Assert_Exit (Run_Fake (F, "build-refs", "--nonsense"), 2, "bad flag");
   end Build_Refs_Help_And_Bad_Flag;

   procedure Doctor_Help_Needs_No_Environment (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Keep_Only_Path (F);
      declare
         R : constant Result :=
           Run (F, Synapse_Bin, Args ("doctor", "--help"), Root (F));
      begin
         Assert_Exit (R, 0, "doctor --help");
         Assert_Contains (Both (R), "usage: synapse doctor", "usage");
      end;
   end Doctor_Help_Needs_No_Environment;


   procedure Graph_Clean_Outside_A_Repo (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Assert_Exit
        (Run_Synapse_Outside_Repo (F, "graph-clean"), 1, "outside a repo");
      Make_Repo (F);
      Assert_Exit (Run_Fake (F, "graph-clean", "--bogus"), 2, "unknown flag");
   end Graph_Clean_Outside_A_Repo;



   --  A subcommand missing from the dispatch table falls through to
   --  "unknown subcommand", exit 2: the same code a bad flag gives. Only help
   --  exits 0, and only once dispatch reaches the command itself.
   procedure Vault_Commands_Are_Reachable (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;

      procedure Reaches (Command : String) is
         R : constant Result := Run_Fake (F, Command, "--help");
      begin
         Assert_Exit (R, 0, Command & " --help");
         Assert_Lacks (Both (R), "unknown subcommand", Command);
      end Reaches;
   begin
      Reaches ("vault-check");
      Reaches ("vault-ambiguous");
      Reaches ("vault-rename");
      Reaches ("schema");
   end Vault_Commands_Are_Reachable;

   procedure Tags_Cache_Without_Arguments (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Make_Repo (F);
      Assert_Exit
        (Run_Fake (F, "tags-cache", "--repo-root", Repo (F)), 2,
         "missing --cache and --paths");
   end Tags_Cache_Without_Arguments;

   procedure Callers_Without_A_Name (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
      R : constant Result := Run_Fake (F, "callers");
   begin
      Assert_Exit (R, 2, "callers");
      Assert_Contains
        (To_String (R.Errors), "`synapse callers <name> --all`",
         "the question-to-command entries");
   end Callers_Without_A_Name;

   --  The settings are read back as written, through the program that reads
   --  them everywhere else.
   procedure Config_Sets_And_Lists_A_Setting (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F    : Fixture;
      Set  : constant Result :=
        Run_Fake (F, "config", "set", "SYNAPSE_GRAMMAR_LOCK_TRIES", "42");
      List : constant Result :=
        Run_Fake (F, "config", "list", "--format", "json");
   begin
      Assert_Exit (Set, 0, "config set");
      Assert_Exit (List, 0, "config list");
      Assert_Contains
        (To_String (List.Output), """value"":""42"",""source"":""file""",
         "the number is read back from the file");
      Assert_Contains
        (To_String (List.Output), """format"":""synapse-config/v1""",
         "the format is named");
      Assert_Exit
        (Run_Fake (F, "config", "set", "SYNAPSE_VAULT_PUSH_EVERY", "often"), 1,
         "a value that is not a number");
      Assert_Exit (Run_Fake (F, "config", "set", "NOT_A_KEY", "1"), 1,
                   "a key that is not a setting");
      Assert_Exit (Run_Fake (F, "config"), 2, "config alone is a usage error");
   end Config_Sets_And_Lists_A_Setting;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Acceptance: usage and exit codes");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Build_Refs_Help_And_Bad_Flag'Access,
         "build-refs: --help is exit 0, a bad flag is exit 2");
      Register_Routine
        (T, Doctor_Help_Needs_No_Environment'Access,
         "doctor: --help works outside a repo with no environment");
      Register_Routine
        (T, Graph_Clean_Outside_A_Repo'Access,
         "graph-clean: outside a repo exits 1, an unknown flag exits 2");
      Register_Routine
        (T, Vault_Commands_Are_Reachable'Access,
         "vault-check, vault-ambiguous, vault-rename, schema are reachable");
      Register_Routine
        (T, Tags_Cache_Without_Arguments'Access,
         "tags-cache: missing arguments is exit 2");
      Register_Routine
        (T, Config_Sets_And_Lists_A_Setting'Access,
         "config: set and list a setting through the binary");
      Register_Routine
        (T, Callers_Without_A_Name'Access,
         "callers with no name exits 2 and prints the map entries");
   end Register_Tests;

end Acceptance.Cli_Usage_Tests;
