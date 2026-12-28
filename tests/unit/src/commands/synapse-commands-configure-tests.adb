with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with GNAT.OS_Lib;

with Synapse.Adapters.File_Bytes;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;

package body Synapse.Commands.Configure.Tests is

   use AUnit.Assertions;
   use Synapse.Test_Scratch;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   procedure Put (File, Text : String) is
   begin
      Ada.Directories.Create_Path
        (Ada.Directories.Containing_Directory (File));
      Synapse.Adapters.File_Bytes.Write (File, Text);
   end Put;

   function Read (File : String) return String is
     (Synapse.Adapters.File_Bytes.Read (File, 1_000_000));

   function Exists (File : String) return Boolean is
     (Ada.Directories.Exists (File));

   Hook_Template : constant String :=
     "{""hooks"":{""SessionStart"":[{""hooks"":[{""type"":""command"","
     & """command"":""synapse-hook session-start""}]}],"
     & """PostToolUse"":[{""matcher"":""Write|Edit"",""hooks"":[{""type"":"
     & """command"",""command"":""synapse-hook staleness""}]}]}}";

   Plugin_Template : constant String :=
     "const HOOK_BIN = process.env.X || ""__SYNAPSE_HOOK_BIN__""" & LF;

   --  A machine: a home, the content that is installed, and a folder with this
   --  program and its hook program in it.
   subtype World is Scratch;

   function Home (W : World) return String is (Path (W, "home"));
   function Content (W : World) return String is (Path (W, "content"));
   function Bin (W : World) return String is (Path (W, "bin"));
   --  The hook program is `synapse-hook.exe` where programs have that suffix.
   Exe : constant String :=
     (if GNAT.OS_Lib.Directory_Separator = '\' then ".exe" else "");

   function Hook (W : World) return String is
     (Bin (W) & "/synapse-hook" & Exe);

   function Make_World return World is
   begin
      return W : constant World := Make do
         Ada.Directories.Create_Path (Home (W));
         Put (Content (W) & "/skills/alpha/SKILL.md", "alpha");
         Put (Content (W) & "/skills/beta/SKILL.md", "beta");
         Put (Content (W) & "/commands/one.md", "one");
         Put (Content (W) & "/commands/two.md", "two");
         Put (Content (W) & "/commands/notes.txt", "not a command");
         Put (Content (W) & "/harness/claude/hooks.json", Hook_Template);
         Put (Content (W) & "/harness/codex/hooks.json", Hook_Template);
         Put (Content (W) & "/harness/codex/skills/gamma/SKILL.md", "gamma");
         Put
           (Content (W) & "/harness/opencode/plugin/synapse.js",
            Plugin_Template);
         Put
           (Content (W) & "/synapse.conf.template",
            "SYNAPSE_VAULT_DIR=" & LF);
         Put (Bin (W) & "/synapse", "");
         Put (Hook (W), "");
      end return;
   end Make_World;

   --  Runs `configure Harness` in W's machine with this program started from
   --  Bin_Dir, and says what it returned.
   function Configure_From
     (W : World; Bin_Dir, Harness : String; Out_Text, Err_Text : out
        Ada.Strings.Unbounded.Unbounded_String) return Exit_Code
   is
      F : aliased Synapse.Test_Environment.Fixture;
   begin
      F.Vars.Set ("HOME", Home (W));
      F.Vars.Set ("SYNAPSE_CONTENT_ROOT", Content (W));
      declare
         Environment_Of_W : constant Synapse.Commands.Environment :=
           (Console    => F.Console'Access, Vars => F.Vars'Access,
            Runner     => F.Runner'Access, Clock => F.Clock'Access,
            Extractors => F.Extractors'Access,
            Argv0      =>
              Ada.Strings.Unbounded.To_Unbounded_String (Bin_Dir & "/synapse"));
         Code : constant Exit_Code :=
           Run (Environment_Of_W, Synapse.Test_Environment.Args (Harness));
      begin
         Out_Text := Ada.Strings.Unbounded.To_Unbounded_String (F.Console.Out_Text);
         Err_Text := Ada.Strings.Unbounded.To_Unbounded_String (F.Console.Err_Text);
         return Code;
      end;
   end Configure_From;

   function Configure
     (W : World; Harness : String; Out_Text, Err_Text : out
        Ada.Strings.Unbounded.Unbounded_String) return Exit_Code is
     (Configure_From (W, Bin (W), Harness, Out_Text, Err_Text));

   function Configure (W : World; Harness : String) return Exit_Code is
      Out_Text, Err_Text : Ada.Strings.Unbounded.Unbounded_String;
   begin
      return Configure (W, Harness, Out_Text, Err_Text);
   end Configure;

   procedure Claude_Gets_Skills_Hooks_And_The_Content_Root
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant World := Make_World;
      Said, Complained : Ada.Strings.Unbounded.Unbounded_String;
   begin
      Assert
        (Configure (W, "claude", Said, Complained) = 0,
         "it succeeds: " & Ada.Strings.Unbounded.To_String (Complained));
      Assert
        (Read (Home (W) & "/.claude/skills/alpha/SKILL.md") = "alpha"
         and then Read (Home (W) & "/.claude/skills/beta/SKILL.md") = "beta",
         "each skill");
      Assert
        (not Exists (Home (W) & "/.claude/commands"),
         "no commands, and no folder for them");
      Assert
        (Read (Home (W) & "/.claude/skills/.synapse-managed.json") =
         "[" & LF & "  ""alpha""," & LF & "  ""beta""" & LF & "]" & LF,
         "a manifest of the skills");
      declare
         Settings : constant String := Read (Home (W) & "/.claude/settings.json");
      begin
         Assert
           (Has (Settings, """command"": """ & Hook (W) & " session-start"""),
            "the hook program's path replaces its bare name: " & Settings);
         Assert
           (Has (Settings, """matcher"": ""Write|Edit"""),
            "a matcher is kept");
         Assert
           (Has
              (Settings,
               """env"": {" & LF & "    ""SYNAPSE_CONTENT_ROOT"": """
               & Content (W) & """" & LF & "  }"),
            "the content root is in the env");
      end;
      Assert
        (Has
           (Ada.Strings.Unbounded.To_String (Said),
            "installed 2 skills to ~/.claude" & LF)
         and then Has (Ada.Strings.Unbounded.To_String (Said), "restart Claude Code"),
         "it says what it did");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end Claude_Gets_Skills_Hooks_And_The_Content_Root;

   procedure Hooks_Are_Merged_Into_What_Is_There_And_A_Rerun_Adds_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant World := Make_World;
      Settings : constant String := Home (W) & "/.claude/settings.json";
      Original : constant String :=
        "{""theme"":""dark"",""hooks"":{""SessionStart"":[{""hooks"":"
        & "[{""type"":""command"",""command"":""other-tool start""}]},"
        & "{""hooks"":[{""type"":""command"",""command"":"
        & """/old/place/synapse-hook session-start""}]}],""Stop"":[]},"
        & """env"":{""FOO"":""1""}}";
   begin
      Put (Settings, Original);
      Assert (Configure (W, "claude") = 0, "first run");
      declare
         First : constant String := Read (Settings);
      begin
         Assert (Has (First, """theme"": ""dark"""), "other settings stay");
         Assert (Has (First, """FOO"": ""1"""), "and other variables");
         Assert (Has (First, "other-tool start"), "another tool's hook stays");
         Assert
           (not Has (First, "/old/place/synapse-hook"),
            "a group an earlier run wrote, at another path, is replaced");
         Assert (Read (Settings & ".bak") = Original, "a copy is kept");
         Assert (Configure (W, "claude") = 0, "second run");
         Assert (Read (Settings) = First, "a second run changes nothing");
      end;
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end Hooks_Are_Merged_Into_What_Is_There_And_A_Rerun_Adds_Nothing;

   --  How often Part is in Text.
   function Times (Text, Part : String) return Natural is
     (Ada.Strings.Fixed.Count (Text, Part));

   --  The hooks files that ship, over a setup of an earlier version whose
   --  hooks had no arguments.
   procedure The_Shipped_Hooks_Replace_Older_Ones_And_Keep_Their_Arguments
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W       : constant World := Make_World;
      Shipped : constant String := "../../packages/synapse/harness/";

      function Group (Command : String) return String is
        ("{""hooks"":[{""type"":""command"",""command"":""" & Command
         & """}]}");

      Older : constant String :=
        "{""hooks"":{""SessionStart"":["
        & Group ("/old/place/synapse-hook session-start") & "],"
        & """UserPromptSubmit"":["
        & Group ("/old/place/synapse-hook prompt-context") & "],"
        & """PostToolUse"":["
        & Group ("/old/place/synapse-hook staleness") & "],"
        & """Stop"":[" & Group ("/old/place/synapse-hook stop-nudge") & ","
        & Group ("other-tool stop") & "]}}";

      --  The file a harness reads, after Older was in it and `configure` ran.
      function Configured (Harness, File : String) return String is
      begin
         Put
           (Content (W) & "/harness/" & Harness & "/hooks.json",
            Read (Shipped & Harness & "/hooks.json"));
         Put (Home (W) & File, Older);
         Assert (Configure (W, Harness) = 0, Harness & " is configured");
         return Read (Home (W) & File);
      end Configured;

      --  Asserts that Text has Hook with its harness, Count times.
      procedure Has_Hook
        (Text, Harness, Name : String; Count : Positive := 1) is
      begin
         Assert
           (Times
              (Text,
               """command"": """ & Hook (W) & " " & Name & " --harness "
               & Harness & """") = Count
            and then Times (Text, " " & Name) = Count,
            Harness & " has " & Name & ": " & Text);
      end Has_Hook;

      procedure Check
        (Harness, File : String; After_Command : Positive) is
         Text : constant String := Configured (Harness, File);
      begin
         Assert
           (not Has (Text, "/old/place/") and then Has (Text, "other-tool stop"),
            "the old hooks are gone and another tool's stays: " & Text);
         Has_Hook (Text, Harness, "session-start");
         Has_Hook (Text, Harness, "prompt-context");
         Has_Hook (Text, Harness, "before-command");
         Has_Hook (Text, Harness, "after-command", After_Command);
         Has_Hook (Text, Harness, "stop-nudge");
         Has_Hook (Text, Harness, "session-end");
         Assert
           (Times (Text, Hook (W) & " staleness""") = 1,
            "staleness stays as it was");
         Assert
           (Has (Text, """PostToolUseFailure""") = (Harness = "claude"),
            "only Claude Code has an event for a failed command");
         Assert
           (Configure (W, Harness) = 0
            and then Read (Home (W) & File) = Text,
            "a second run changes nothing");
      end Check;
   begin
      Check ("claude", "/.claude/settings.json", After_Command => 2);
      Check ("codex", "/.codex/hooks.json", After_Command => 1);
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end The_Shipped_Hooks_Replace_Older_Ones_And_Keep_Their_Arguments;

   --  A hook program kept in a folder whose name has a space is quoted, so that
   --  the shell reads the path as one word; a rerun still knows the hooks as its
   --  own, and so does a run from a folder with no space.
   procedure A_Hook_Path_With_A_Space_Is_Quoted_And_Still_Recognised
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W        : constant World := Make_World;
      Spaced   : constant String := Path (W, "my programs");
      Settings : constant String := Home (W) & "/.claude/settings.json";
      Out_Text, Err_Text : Ada.Strings.Unbounded.Unbounded_String;
   begin
      Put (Spaced & "/synapse", "");
      Put (Spaced & "/synapse-hook" & Exe, "");
      Assert
        (Configure_From (W, Spaced, "claude", Out_Text, Err_Text) = 0,
         "it succeeds: " & Ada.Strings.Unbounded.To_String (Err_Text));
      declare
         First : constant String := Read (Settings);
      begin
         Assert
           (Has
              (First,
               """command"": ""\""" & Spaced & "/synapse-hook" & Exe
               & "\"" session-start"""),
            "the path is one quoted word: " & First);
         Assert
           (Configure_From (W, Spaced, "claude", Out_Text, Err_Text) = 0
            and then Read (Settings) = First,
            "a second run knows the quoted hooks and changes nothing");
      end;
      Assert (Configure (W, "claude") = 0, "a run from a folder with no space");
      declare
         Last : constant String := Read (Settings);
      begin
         Assert
           (not Has (Last, "my programs")
            and then Has (Last, """command"": """ & Hook (W) & " session-start"""),
            "replaces the quoted hooks instead of adding to them: " & Last);
      end;
      --  A short Windows name has a `~` in it, which a shell reads only at the
      --  start of a word, so the path is not quoted.
      declare
         Short : constant String := Path (W, "RUNNER~1");
      begin
         Put (Short & "/synapse", "");
         Put (Short & "/synapse-hook" & Exe, "");
         Assert
           (Configure_From (W, Short, "claude", Out_Text, Err_Text) = 0
            and then Has
              (Read (Settings),
               """command"": """ & Short & "/synapse-hook" & Exe
               & " session-start"""),
            "a path with a tilde is not quoted: " & Read (Settings));
      end;
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_Hook_Path_With_A_Space_Is_Quoted_And_Still_Recognised;

   procedure Settings_That_Cannot_Be_Merged_Into_Stop_The_Run_Before_It_Writes
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant World := Make_World;
      Settings : constant String := Home (W) & "/.claude/settings.json";
      Said, Complained : Ada.Strings.Unbounded.Unbounded_String;
   begin
      Put (Settings, "{ not json");
      Assert
        (Configure (W, "claude", Said, Complained) = 1
         and then Has
           (Ada.Strings.Unbounded.To_String (Complained), "has invalid JSON"),
         "it says so: " & Ada.Strings.Unbounded.To_String (Complained));
      Assert
        (Read (Settings) = "{ not json"
         and then not Exists (Settings & ".bak")
         and then not Exists (Home (W) & "/.claude/skills"),
         "and has written nothing");
      Put (Settings, "[1]");
      Assert (Configure (W, "claude") = 1, "a list is not settings");
      Put (Settings, "{""hooks"":[]}");
      Assert (Configure (W, "claude") = 1, "hooks that are not an object");
      Put (Settings, "{""env"":3}");
      Assert (Configure (W, "claude") = 1, "an env that is not an object");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end Settings_That_Cannot_Be_Merged_Into_Stop_The_Run_Before_It_Writes;

   procedure A_Skill_No_Longer_Shipped_Is_Removed_And_Others_Stay
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant World := Make_World;
      Skills : constant String := Home (W) & "/.claude/skills";
   begin
      Put (Skills & "/mine/SKILL.md", "the user's own");
      Put (Skills & "/gone/SKILL.md", "an old one");
      Put (Skills & "/.synapse-managed.json", "[""alpha"",""gone"",""../x"","""","".""]");
      Put (Home (W) & "/.claude/x/keep.txt", "outside the folder");
      Assert (Configure (W, "claude") = 0, "it succeeds");
      Assert
        (not Exists (Skills & "/gone")
         and then Exists (Skills & "/mine/SKILL.md")
         and then Exists (Home (W) & "/.claude/x/keep.txt"),
         "what was listed and is not shipped goes; the rest is left");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_Skill_No_Longer_Shipped_Is_Removed_And_Others_Stay;

   procedure Codex_Gets_Hooks_And_The_Skills
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant World := Make_World;
      Hooks : constant String := Home (W) & "/.codex/hooks.json";
   begin
      Put
        (Hooks,
         "{""hooks"":{""SessionStart"":[{""hooks"":[{""type"":""command"","
         & """command"":""keep-me""}]}]}}");
      Assert (Configure (W, "codex") = 0, "it succeeds");
      Assert
        (Has (Read (Hooks), "keep-me")
         and then Has (Read (Hooks), Hook (W) & " staleness"),
         "hooks merged into the file");
      Assert (Exists (Hooks & ".bak"), "with a copy kept");
      Assert
        (Read (Home (W) & "/.codex/skills/alpha/SKILL.md") = "alpha"
         and then Read (Home (W) & "/.codex/skills/beta/SKILL.md") = "beta"
         and then not Exists (Home (W) & "/.codex/skills/gamma"),
         "the skills, and nothing from the harness's folder");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end Codex_Gets_Hooks_And_The_Skills;

   procedure OpenCode_Gets_A_Plugin_With_The_Hook_Path_And_The_Skills
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant World := Make_World;
      Folder : constant String := Home (W) & "/.config/opencode";
   begin
      Assert (Configure (W, "opencode") = 0, "it succeeds");
      Assert
        (Read (Folder & "/plugin/synapse.js") =
         "const HOOK_BIN = process.env.X || """ & Hook (W) & """" & LF,
         "the path is in the plugin as a string: "
         & Read (Folder & "/plugin/synapse.js"));
      Assert
        (Exists (Folder & "/skill/alpha/SKILL.md")
         and then not Exists (Folder & "/skill/gamma")
         and then not Exists (Folder & "/command"),
         "skills in skill/, and no command folder");
      Assert
        (Read (Folder & "/skill/.synapse-managed.json") =
         "[" & LF & "  ""alpha""," & LF & "  ""beta""" & LF & "]" & LF,
         "a manifest, so that one no longer shipped is removed");
      Assert
        (not Exists (Home (W) & "/.claude/skills")
         and then not Exists (Home (W) & "/.claude/settings.json"),
         "and no skills or settings for Claude");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end OpenCode_Gets_A_Plugin_With_The_Hook_Path_And_The_Skills;

   procedure Commands_A_Manifest_Names_Are_Removed_And_Others_Stay
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant World := Make_World;

      procedure Check (Harness, Commands : String) is
         Folder : constant String := Home (W) & Commands;
      begin
         Put (Folder & "/one.md", "installed");
         Put (Folder & "/mine.md", "the user's own");
         Put (Folder & "/nested/keep.md", "in a folder the manifest names");
         Put (Home (W) & "/outside.md", "outside the folder");
         Put
           (Folder & "/.synapse-managed.json",
            "[""one.md"",""absent.md"",""nested"",""" & Home (W)
            & "/outside.md""]");
         Assert (Configure (W, Harness) = 0, Harness & " is configured");
         Assert
           (not Exists (Folder & "/one.md")
            and then not Exists (Folder & "/.synapse-managed.json"),
            Harness & ": the named command and the manifest go");
         Assert
           (Read (Folder & "/mine.md") = "the user's own"
            and then Exists (Folder & "/nested/keep.md")
            and then Exists (Home (W) & "/outside.md"),
            Harness & ": an unnamed file, a folder and a path elsewhere stay");
         Put (Folder & "/one.md", "the user's own, later");
         Assert
           (Configure (W, Harness) = 0 and then Exists (Folder & "/one.md"),
            Harness & ": a folder with no manifest is left as it is");
      end Check;
   begin
      Check ("claude", "/.claude/commands");
      Check ("opencode", "/.config/opencode/command");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end Commands_A_Manifest_Names_Are_Removed_And_Others_Stay;

   procedure A_Conf_Is_Made_From_Its_Template_Once
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant World := Make_World;
      Said, Complained : Ada.Strings.Unbounded.Unbounded_String;
      Conf : constant String := Home (W) & "/.claude/synapse.conf";
   begin
      Assert (Configure (W, "claude", Said, Complained) = 0, "first");
      Assert
        (Read (Conf) = "SYNAPSE_VAULT_DIR=" & LF
         and then Has (Ada.Strings.Unbounded.To_String (Said), "wrote " & Conf),
         "a conf where the tiers say, with the template's text");
      Put (Conf, "SYNAPSE_VAULT_DIR=/mine" & LF);
      Assert (Configure (W, "claude", Said, Complained) = 0, "second");
      Assert
        (Read (Conf) = "SYNAPSE_VAULT_DIR=/mine" & LF
         and then not Has (Ada.Strings.Unbounded.To_String (Said), "wrote "),
         "one that is there is never replaced");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_Conf_Is_Made_From_Its_Template_Once;

   procedure What_Is_Missing_Is_Said_Before_Anything_Is_Written
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant World := Make_World;
      Said, Complained : Ada.Strings.Unbounded.Unbounded_String;
   begin
      Ada.Directories.Delete_File (Hook (W));
      Assert
        (Configure (W, "claude", Said, Complained) = 1
         and then Has
           (Ada.Strings.Unbounded.To_String (Complained), "synapse-hook"),
         "no hook program: " & Ada.Strings.Unbounded.To_String (Complained));
      Put (Hook (W), "");
      Ada.Directories.Delete_Tree (Content (W) & "/skills");
      Assert
        (Configure (W, "claude", Said, Complained) = 1
         and then Has
           (Ada.Strings.Unbounded.To_String (Complained),
            "SYNAPSE_CONTENT_ROOT"),
         "no content: " & Ada.Strings.Unbounded.To_String (Complained));
      Assert
        (not Exists (Home (W) & "/.claude"), "nothing was written");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end What_Is_Missing_Is_Said_Before_Anything_Is_Written;

   procedure A_Bad_Argument_Is_A_Usage_Error_And_Help_Is_Not
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant World := Make_World;
      Said, Complained : Ada.Strings.Unbounded.Unbounded_String;
   begin
      Assert (Configure (W, "cursor") = 2, "an unknown harness");
      Assert (Configure (W, "") = 2, "no harness");
      Assert (Configure (W, "--help", Said, Complained) = 0, "help");
      Assert
        (Has (Ada.Strings.Unbounded.To_String (Said), "usage: synapse configure"),
         "it prints the usage");
      Assert (not Exists (Home (W) & "/.claude"), "and writes nothing");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_Bad_Argument_Is_A_Usage_Error_And_Help_Is_Not;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Commands.Configure");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Claude_Gets_Skills_Hooks_And_The_Content_Root'Access,
         "Claude gets skills, hooks and the content root");
      Register_Routine
        (T,
         Hooks_Are_Merged_Into_What_Is_There_And_A_Rerun_Adds_Nothing'Access,
         "Hooks are merged into what is there and a rerun adds nothing");
      Register_Routine
        (T,
         The_Shipped_Hooks_Replace_Older_Ones_And_Keep_Their_Arguments'Access,
         "The shipped hooks replace older ones and keep their arguments");
      Register_Routine
        (T, A_Hook_Path_With_A_Space_Is_Quoted_And_Still_Recognised'Access,
         "A hook path with a space is quoted and still recognised");
      Register_Routine
        (T,
         Settings_That_Cannot_Be_Merged_Into_Stop_The_Run_Before_It_Writes'Access,
         "Settings that cannot be merged into stop the run before it writes");
      Register_Routine
        (T, A_Skill_No_Longer_Shipped_Is_Removed_And_Others_Stay'Access,
         "A skill no longer shipped is removed and others stay");
      Register_Routine
        (T, Commands_A_Manifest_Names_Are_Removed_And_Others_Stay'Access,
         "Commands a manifest names are removed and others stay");
      Register_Routine
        (T, Codex_Gets_Hooks_And_The_Skills'Access,
         "Codex gets hooks and the skills");
      Register_Routine
        (T, OpenCode_Gets_A_Plugin_With_The_Hook_Path_And_The_Skills'Access,
         "OpenCode gets a plugin with the hook path and the skills");
      Register_Routine
        (T, A_Conf_Is_Made_From_Its_Template_Once'Access,
         "A conf is made from its template once");
      Register_Routine
        (T, What_Is_Missing_Is_Said_Before_Anything_Is_Written'Access,
         "What is missing is said before anything is written");
      Register_Routine
        (T, A_Bad_Argument_Is_A_Usage_Error_And_Help_Is_Not'Access,
         "A bad argument is a usage error and help is not");
   end Register_Tests;

end Synapse.Commands.Configure.Tests;
