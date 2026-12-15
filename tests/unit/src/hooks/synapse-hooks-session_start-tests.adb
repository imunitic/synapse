with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with GNAT.OS_Lib;
with Synapse.Adapters.Code_Index_Store;
with Synapse.Adapters.File_Bytes;
with Synapse.Core.Code_Index;
with Synapse.Core.Command_Map;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;
with Synapse.Test_Repo;
with Synapse.Test_Vault;
with Synapse.Hooks.Common;
with AUnit.Assertions;

package body Synapse.Hooks.Session_Start.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   --  The stand-in `synapse` is a `sh` script, which Windows cannot run: there
   --  the checks that it ran are left out, and the rest of each test stays.
   function On_Windows return Boolean is
     (GNAT.OS_Lib.Directory_Separator = '\');

   use Ada.Strings.Unbounded;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;
   use Synapse.Test_Repo;
   use Synapse.Test_Vault;

   LF : constant Character := Character'Val (10);

   Remote : constant String := "https://example.com/o/widget.git";

   Engine_Source : constant String :=
     "pub fn start() void {}" & LF & "pub fn stop() void {}" & LF &
     "const x = 1;" & LF;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   --  The context pinned to a checkout on `main`, with no code index yet.
   procedure Pin (F : aliased in out Fixture; Dir : Scratch) is
   begin
      Use_Vault (F, Dir);
      F.Clock.Now := To_Unbounded_String ("2026-09-07T14:32:05+02:00");
      F.Vars.Set ("SYNAPSE_WORK_DIR", Path (Dir, Synapse.Test_Repo.Root_Rel));
      F.Vars.Set ("SYNAPSE_NAMESPACE", Synapse.Test_Repo.Namespace);
      Put_File (Dir, "src/engine.ext", Engine_Source);
      Put_File (Dir, "src/render.ext", "paint" & LF);
      Put_File (Dir, "README.md", "hello" & LF);
      Commit_All (Dir);
      F.Vars.Set ("SYNAPSE_NAMESPACE", "widget@main");
      F.Vars.Set ("SYNAPSE_REPO_ROOT", Repo (Dir));
      F.Vars.Set ("SYNAPSE_BRANCH", "main");
      F.Vars.Set ("SYNAPSE_REMOTE", Remote);
   end Pin;

   --  `<dir>/bin/synapse`, a script that appends its arguments and working
   --  directory to `<dir>/ran.txt`, beside the `synapse-hook` the
   --  environment names: no real refresh runs under test.
   --  Written once: a second write while a detached run of the first still
   --  executes it fails on Linux with "Text file busy".
   procedure Put_Fake_Synapse (Dir : Scratch) is
      Script : constant String := Path (Dir, "bin/synapse");
   begin
      if Ada.Directories.Exists (Script) then
         return;
      end if;
      Ada.Directories.Create_Path (Path (Dir, "bin"));
      Synapse.Adapters.File_Bytes.Write
        (Script,
         "#!/bin/sh" & LF & "echo ""$* in $PWD"" >> '" &
         Path (Dir, "ran.txt") & "'" & LF);
      GNAT.OS_Lib.Set_Executable (Script);
   end Put_Fake_Synapse;

   function Hook_Env
     (F : aliased in out Fixture; Dir : Scratch)
      return Synapse.Commands.Environment
   is
   begin
      Put_Fake_Synapse (Dir);
      return
        (Console    => F.Console'Access, Vars => F.Vars'Access,
         Runner     => F.Runner'Access, Clock => F.Clock'Access,
         Extractors => F.Extractors'Access,
         Argv0      => To_Unbounded_String (Path (Dir, "bin/synapse-hook")));
   end Hook_Env;

   --  What the fake `synapse` was run with, waiting up to five seconds for a
   --  detached one; "" when it never ran.
   function Ran (Dir : Scratch) return String is
   begin
      for Attempt in 1 .. 50 loop
         if Ada.Directories.Exists (Path (Dir, "ran.txt")) then
            return
              Synapse.Adapters.File_Bytes.Read
                (Path (Dir, "ran.txt"), 100_000);
         end if;
         delay 0.1;
      end loop;
      return "";
   end Ran;

   function Sample return Synapse.Core.Code_Index.Index is
      I : Synapse.Core.Code_Index.Index;
      C : Synapse.Core.Code_Index.Cluster;
      A : Synapse.Core.Code_Index.Area;
   begin
      C.Key    := To_Unbounded_String ("src");
      C.Folder := To_Unbounded_String ("src");
      C.Name   := To_Unbounded_String ("The engine");
      C.Area   := To_Unbounded_String ("src");
      C.Files.Append (To_Unbounded_String ("src/engine.ext"));
      C.Files.Append (To_Unbounded_String ("src/render.ext"));
      A.Key        := To_Unbounded_String ("src");
      A.Folder     := To_Unbounded_String ("src");
      A.Name       := To_Unbounded_String ("The engine");
      A.File_Count := 2;
      A.Clusters.Append (To_Unbounded_String ("src"));
      I.Repo   := To_Unbounded_String ("widget");
      I.Branch := To_Unbounded_String ("main");
      I.Clusters.Append (C);
      I.Areas.Append (A);
      return I;
   end Sample;

   procedure Put_Index (Dir : Scratch) is
   begin
      Synapse.Adapters.Code_Index_Store.Write
        (Path (Dir, Synapse.Test_Repo.Work_Rel), Sample, "2026-12-15 09:00");
   end Put_Index;

   Building : constant String :=
     "The code index for this checkout is being built; synapse index map " &
     "shows it when it is done.";

   procedure With_An_Index_It_Is_Refreshed_And_The_Maps_Are_Injected
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      Put_Index (Dir);
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "vault/Index.md"), "# vault index" & LF);
      declare
         Text : constant String :=
           To_String (Build (Hook_Env (F, Dir), Repo (Dir)).Value);
      begin
         Assert
           (Has
              (Text,
               "Synapse Vault index (" & Path (Dir, "vault/Index.md") & ")"),
            "the vault index: " & Text);
         Assert
           (Has
              (Text,
               Synapse.Core.Code_Index.Render_Area_Map (Sample) & LF &
               Synapse.Core.Command_Map.Render),
            "the area map, then the command map: " & Text);
         Assert
           (Has (Text, "Code index for widget@main (1 areas, 1 clusters):")
            and then Has (Text, "- The engine -- src/ | 1 cluster, 2 files")
            and then Has (Text, "`synapse index show <area>` lists its"),
            "the area heading, its line and the closing line: " & Text);
         Assert (not Has (Text, Building), "nothing is being built");
         Assert (not Has (Text, "Synapse namespace"), "and no graph pointer");
      end;
      if not On_Windows then
         Assert
           (Has (Ran (Dir), "index refresh in "),
            "a refresh was run and waited for: " & Ran (Dir));
      end if;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end With_An_Index_It_Is_Refreshed_And_The_Maps_Are_Injected;

   procedure Without_An_Index_One_Is_Started_And_Said_To_Be_Built
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      declare
         Text : constant String :=
           To_String (Build (Hook_Env (F, Dir), Repo (Dir)).Value);
      begin
         Assert (Has (Text, Building), "the building line: " & Text);
         Assert
           (Has (Text, Synapse.Core.Command_Map.Render),
            "and the command map");
         Assert (not Has (Text, "Code index for"), "but no area map");
      end;
      if not On_Windows then
         Assert
           (Has (Ran (Dir), "index refresh"),
            "a refresh was started: " & Ran (Dir));
      end if;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Without_An_Index_One_Is_Started_And_Said_To_Be_Built;

   procedure Without_A_Vault_The_Code_Part_Is_Still_There
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      Put_Index (Dir);
      F.Vars.Set ("SYNAPSE_VAULT_DIR", Path (Dir, "nowhere"));
      declare
         Text : constant String :=
           To_String (Build (Hook_Env (F, Dir), Repo (Dir)).Value);
      begin
         Assert (Has (Text, "isn't configured"), "the warning: " & Text);
         Assert
           (Has (Text, Synapse.Core.Code_Index.Render_Area_Map (Sample)),
            "and the area map");
         Assert
           (Has (Text, Synapse.Core.Command_Map.Render),
            "and the command map");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Without_A_Vault_The_Code_Part_Is_Still_There;

   procedure Outside_A_Repository_There_Is_No_Code_Part
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make_Outside_Git;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      F.Vars.Set ("SYNAPSE_WORK_DIR", Path (Dir, Synapse.Test_Repo.Root_Rel));
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "vault/Index.md"), "# vault index" & LF);
      declare
         Text : constant String :=
           To_String (Build (Hook_Env (F, Dir), Path (Dir)).Value);
      begin
         Assert (Has (Text, "# vault index"), "the vault index: " & Text);
         Assert (not Has (Text, Building), "nothing is built");
         Assert (not Has (Text, "Synapse commands by question:"),
                 "and no command map");
      end;
      delay 0.5;
      Assert
        (not Ada.Directories.Exists (Path (Dir, "ran.txt")),
         "no refresh was started");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Outside_A_Repository_There_Is_No_Code_Part;

   procedure Without_A_Vault_It_Says_How_To_Configure_One
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      F.Vars.Set ("SYNAPSE_VAULT_DIR", Path (Dir, "nowhere"));
      declare
         Text : constant Common.Maybe_Text :=
           Build (Hook_Env (F, Dir), Repo (Dir));
      begin
         Assert (Text.Found, "says it");
         Assert
           (Has
              (To_String (Text.Value),
               "Synapse Vault isn't configured, or its directory isn't reachable"),
            "named: " & To_String (Text.Value));
         Assert
           (not Has (To_String (Text.Value), "Synapse namespace"),
            "and nothing of the graph");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Without_A_Vault_It_Says_How_To_Configure_One;

   procedure A_Vault_With_No_Index_Offers_To_Seed_One
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      declare
         Where : constant Common.Maybe_Text :=
           Build (Hook_Env (F, Dir), Repo (Dir));
      begin
         Assert
           (Has
              (To_String (Where.Value),
               "No Index.md found at " & Path (Dir, "vault/Index.md") &
               " -- the configured Synapse Vault has no index yet. Offer to seed it from the shipped default ("),
            "offered: " & To_String (Where.Value));
      end;
      F.Vars.Set ("CLAUDE_PLUGIN_ROOT", Path (Dir, "plugin"));
      Assert
        (Has
           (To_String (Build (Hook_Env (F, Dir), Repo (Dir)).Value),
            "(" & Path (Dir, "plugin") & "/Index.md.template)"),
         "from the plugin root");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Vault_With_No_Index_Offers_To_Seed_One;

   procedure The_Standing_Instructions_Come_From_The_First_Root_That_Has_Them
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Pin (F, Dir);
      Ada.Directories.Create_Path (Path (Dir, "content"));
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "content/synapse-claude.md"), "FROM OLD NAME" & LF);
      Assert
        (Has
           (To_String (Build (Hook_Env (F, Dir), Repo (Dir)).Value),
            "FROM OLD NAME"),
         "the name from before the rename, when the new one is missing");
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "content/synapse-instructions.md"), "FROM CONTENT" & LF);
      Assert
        (Has
           (To_String (Build (Hook_Env (F, Dir), Repo (Dir)).Value),
            "FROM CONTENT")
         and then not Has
           (To_String (Build (Hook_Env (F, Dir), Repo (Dir)).Value),
            "FROM OLD NAME"),
         "the content root, the new name before the old");
      Ada.Directories.Create_Path (Path (Dir, "plugin"));
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "plugin/synapse-instructions.md"), "FROM PLUGIN" & LF);
      F.Vars.Set ("CLAUDE_PLUGIN_ROOT", Path (Dir, "plugin"));
      Assert
        (Has
           (To_String (Build (Hook_Env (F, Dir), Repo (Dir)).Value),
            "FROM PLUGIN"),
         "the plugin root first");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Standing_Instructions_Come_From_The_First_Root_That_Has_Them;

   procedure Nothing_Is_Said_Outside_A_Repository_With_Nothing_Configured
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      F.Vars.Set ("SYNAPSE_VAULT_DIR", "");
      F.Vars.Set ("HOME", Path (Dir, "empty-home"));
      declare
         Text : constant Common.Maybe_Text :=
           Build (Hook_Env (F, Dir), Path (Dir));
      begin
         Assert
           (Text.Found
            and then Has (To_String (Text.Value), "isn't configured"),
            "only the warning");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Nothing_Is_Said_Outside_A_Repository_With_Nothing_Configured;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Hooks.Session_Start");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, With_An_Index_It_Is_Refreshed_And_The_Maps_Are_Injected'Access,
         "With an index it is refreshed and the maps are injected");
      Register_Routine
        (T, Without_An_Index_One_Is_Started_And_Said_To_Be_Built'Access,
         "Without an index one is started and said to be built");
      Register_Routine
        (T, Without_A_Vault_The_Code_Part_Is_Still_There'Access,
         "Without a vault the code part is still there");
      Register_Routine
        (T, Outside_A_Repository_There_Is_No_Code_Part'Access,
         "Outside a repository there is no code part");
      Register_Routine
        (T, Without_A_Vault_It_Says_How_To_Configure_One'Access,
         "Without a vault it says how to configure one");
      Register_Routine
        (T, A_Vault_With_No_Index_Offers_To_Seed_One'Access,
         "A vault with no index offers to seed one");
      Register_Routine
        (T,
         The_Standing_Instructions_Come_From_The_First_Root_That_Has_Them'
           Access,
         "The standing instructions come from the first root that has them");
      Register_Routine
        (T,
         Nothing_Is_Said_Outside_A_Repository_With_Nothing_Configured'Access,
         "Nothing is said outside a repository with nothing configured");
   end Register_Tests;

end Synapse.Hooks.Session_Start.Tests;
