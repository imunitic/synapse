with Ada.Directories;
with Ada.Strings.Fixed;

with GNAT.OS_Lib;

with AUnit.Assertions;

with Synapse.Adapters.File_Bytes;
with Synapse.Core.Harnesses;
with Synapse.Core.JSON;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;

package body Synapse.Commands.Harness.Tests is

   use AUnit.Assertions;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;

   package Harnesses renames Synapse.Core.Harnesses;
   package JSON renames Synapse.Core.JSON;

   use type JSON.Kind;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   On_Windows : constant Boolean := GNAT.OS_Lib.Directory_Separator = '\';

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   procedure Put (File, Text : String) is
   begin
      Ada.Directories.Create_Path
        (Ada.Directories.Containing_Directory (File));
      Synapse.Adapters.File_Bytes.Write (File, Text);
   end Put;

   --  Where Install_Program puts the program.
   function Program_File (W : Scratch; Name : String) return String is
     (Path (W, "bin/" & Name & (if On_Windows then ".cmd" else "")));

   procedure Install_Program (W : Scratch; Name : String) is
   begin
      Put (Program_File (W, Name), "#!/bin/sh" & LF);
      GNAT.OS_Lib.Set_Executable (Program_File (W, Name));
   end Install_Program;

   function Hooks_File
     (W : Scratch; Kind : Harnesses.Harness_Kind) return String is
     (Path (W, "home/" & Harnesses.Hooks_File_Of (Kind)));

   --  Writes the configuration of Kind the way an install leaves it.
   procedure Install_Synapse
     (W : Scratch; Kind : Harnesses.Harness_Kind)
   is
   begin
      Put
        (Hooks_File (W, Kind),
         (case Kind is
             when Harnesses.Claude | Harnesses.Codex =>
               "{""hooks"":{""Stop"":[{""hooks"":[{""command"":"
               & """/opt/synapse-hook stop-nudge""}]}]}}",
             when Harnesses.Opencode =>
               "const HOOK_BIN = process.env.SYNAPSE_HOOK_BIN || "
               & """/opt/synapse-hook"""));
   end Install_Synapse;

   procedure Prepare (F : in out Fixture; W : Scratch) is
   begin
      F.Vars.Set ("HOME", Path (W, "home"));
      F.Vars.Set ("PATH", Path (W, "bin"));
   end Prepare;

   --  The entry of Kind in the JSON printed, which is in enumeration order.
   function Listed
     (F : Fixture; Kind : Harnesses.Harness_Kind) return JSON.Value
   is
      Parsed : constant JSON.Parse_Result := JSON.Parse (F.Console.Out_Text);
   begin
      Assert (Parsed.Ok, "it is JSON: " & F.Console.Out_Text);
      return
        JSON.Element
          (JSON.Member_Value (Parsed.Item, "harnesses"),
           Harnesses.Harness_Kind'Pos (Kind) + 1);
   end Listed;

   --  The member Name of Item as text, "null" when it is null.
   function Field (Item : JSON.Value; Name : String) return String is
      Value : constant JSON.Value := JSON.Member_Value (Item, Name);
   begin
      return
        (case JSON.Kind_Of (Value) is
            when JSON.JSON_String  => JSON.As_String (Value),
            when JSON.JSON_Boolean =>
              (if JSON.As_Boolean (Value) then "true" else "false"),
            when JSON.JSON_Null    => "null",
            when others            => "other");
   end Field;

   procedure Each_Harness_Is_Listed_With_What_It_Has
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant Scratch := Make;
   begin
      for Kind in Harnesses.Harness_Kind loop
         Install_Program (W, Harnesses.Program_Of (Kind));
         Install_Synapse (W, Kind);
      end loop;
      declare
         F : aliased Fixture;
      begin
         Prepare (F, W);
         Assert (Run (Env (F), Args ("list", "--json")) = 0, "success");
         Assert
           (Has (F.Console.Out_Text, """format"":""synapse-harnesses/v1"""),
            F.Console.Out_Text);
         for Kind in Harnesses.Harness_Kind loop
            declare
               Item : constant JSON.Value := Listed (F, Kind);
               Name : constant String := Harnesses.Name_Of (Kind);
            begin
               Assert (Field (Item, "name") = Name, Name);
               Assert
                 (Field (Item, "label") = Harnesses.Label_Of (Kind), Name);
               Assert
                 (Field (Item, "program") = Harnesses.Program_Of (Kind), Name);
               Assert
                 (Field (Item, "path")
                  = Program_File (W, Harnesses.Program_Of (Kind)),
                  Field (Item, "path"));
               Assert (Field (Item, "installed") = "true", Name);
               Assert (Field (Item, "hook") = "/opt/synapse-hook", Name);
            end;
         end loop;
         Assert (F.Console.Err_Text = "", F.Console.Err_Text);
      end;
      declare
         F : aliased Fixture;
      begin
         Prepare (F, W);
         Assert (Run (Env (F), Args ("list")) = 0, "plain");
         Assert
           (Has
              (F.Console.Out_Text,
               "Codex (codex)" & LF & "  program: "
               & Program_File (W, "codex") & LF
               & "  Synapse: installed, hooks run /opt/synapse-hook" & LF),
            F.Console.Out_Text);
      end;
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end Each_Harness_Is_Listed_With_What_It_Has;

   procedure A_Harness_That_Is_Not_There_Has_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant Scratch := Make;
      F : aliased Fixture;
      G : aliased Fixture;
   begin
      Prepare (F, W);
      Assert (Run (Env (F), Args ("list", "--json")) = 0, "success");
      for Kind in Harnesses.Harness_Kind loop
         Assert (Field (Listed (F, Kind), "path") = "null", "no program");
         Assert
           (Field (Listed (F, Kind), "installed") = "false", "no Synapse");
         Assert (Field (Listed (F, Kind), "hook") = "null", "no hook");
      end loop;
      Prepare (G, W);
      Assert (Run (Env (G), Args ("list")) = 0, "plain");
      Assert
        (Has
           (G.Console.Out_Text,
            "Claude Code (claude)" & LF & "  program: not on PATH" & LF
            & "  Synapse: not installed" & LF),
         G.Console.Out_Text);
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_Harness_That_Is_Not_There_Has_Nothing;

   procedure A_Damaged_Configuration_Names_No_Hook
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant Scratch := Make;
      F : aliased Fixture;
      G : aliased Fixture;
   begin
      Put (Hooks_File (W, Harnesses.Claude), "{ synapse-hook");
      Put (Hooks_File (W, Harnesses.Codex), "{ synapse-hook");
      Put (Hooks_File (W, Harnesses.Opencode), "// nothing");
      Prepare (F, W);
      Assert (Run (Env (F), Args ("list", "--json")) = 0, "success");
      for Kind in Harnesses.Harness_Kind loop
         Assert (Field (Listed (F, Kind), "installed") = "true", "there");
         Assert (Field (Listed (F, Kind), "hook") = "null", "no hook");
      end loop;
      Prepare (G, W);
      Assert (Run (Env (G), Args ("list")) = 0, "plain");
      Assert
        (Has (G.Console.Out_Text, "installed, but no hook program is named"),
         G.Console.Out_Text);
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_Damaged_Configuration_Names_No_Hook;

   procedure A_File_That_Cannot_Be_Read_Is_Named_Once
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W    : constant Scratch := Make;
      F    : aliased Fixture;
      File : constant String := Hooks_File (W, Harnesses.Codex);
   begin
      Ada.Directories.Create_Path (File);
      Prepare (F, W);
      Assert (Run (Env (F), Args ("list", "--json")) = 0, "still listed");
      Assert
        (F.Console.Err_Text
         = "synapse-harness: could not read " & File & LF,
         F.Console.Err_Text);
      Assert
        (Field (Listed (F, Harnesses.Codex), "installed") = "false",
         "not seen");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_File_That_Cannot_Be_Read_Is_Named_Once;

   procedure Anything_Else_Is_A_Usage_Error (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
      G : aliased Fixture;
   begin
      Assert (Run (Env (F), Args) = 2, "no verb");
      Assert (Run (Env (F), Args ("show")) = 2, "unknown verb");
      Assert (Run (Env (F), Args ("list", "--yaml")) = 2, "unknown flag");
      Assert (Run (Env (F), Args ("--help")) = 0, "help");
      Assert (Has (F.Console.Err_Text, "harness list [--json]"), "the usage");
      Assert (Run (Env (G), Args ("list")) = 1, "no home directory");
      Assert (G.Console.Out_Text = "", "nothing is claimed");
   end Anything_Else_Is_A_Usage_Error;

   --  The content a session is made from, under W.
   procedure Put_Content (W : Scratch) is
   begin
      Put (Path (W, "content/skills/alpha/SKILL.md"), "alpha");
      for Kind in Harnesses.Claude .. Harnesses.Codex loop
         Put
           (Path
              (W,
               "content/harness/" & Harnesses.Program_Of (Kind)
               & "/hooks.json"),
            "{""hooks"":{""Stop"":[{""hooks"":[{""type"":""command"","
            & """command"":""synapse-hook stop-nudge""}]}]}}");
      end loop;
      Put
        (Path (W, "content/harness/opencode/plugin/synapse.js"),
         "const bin = ""__SYNAPSE_HOOK_BIN__""");
   end Put_Content;

   function Parsed (F : Fixture) return JSON.Value is
      Result : constant JSON.Parse_Result := JSON.Parse (F.Console.Out_Text);
   begin
      Assert (Result.Ok, "it is JSON: " & F.Console.Out_Text);
      return Result.Item;
   end Parsed;

   function Is_Loaded (Answer : JSON.Value) return Boolean is
     (JSON.As_Boolean (JSON.Member_Value (Answer, "loaded")));

   function Args_Of (Answer : JSON.Value) return Natural is
     (JSON.Length (JSON.Member_Value (Answer, "args")));

   function Env_Of (Answer : JSON.Value) return JSON.Value is
     (JSON.Member_Value (Answer, "env"));

   function Slashed (Text : String) return String is
   begin
      return Result : String := Text do
         for C of Result loop
            if C = '\' then
               C := '/';
            end if;
         end loop;
      end return;
   end Slashed;

   procedure A_Session_Loads_Synapse_Into_Each_Harness
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant Scratch := Make;
   begin
      Put_Content (W);
      Install_Program (W, "synapse-hook");
      for Kind in Harnesses.Harness_Kind loop
         declare
            F    : aliased Fixture;
            Name : constant String := Harnesses.Program_Of (Kind);
            Root : constant String :=
              Ada.Directories.Full_Name (Path (W, "content"));
         begin
            Prepare (F, W);
            F.Vars.Set ("SYNAPSE_CONTENT_ROOT", Path (W, "content"));
            Assert
              (Run
                 (Env (F),
                  Args
                    ("session", Name, "--json", "--dir", Path (W, "data")))
               = 0,
               F.Console.Err_Text);
            declare
               Answer : constant JSON.Value := Parsed (F);
            begin
               Assert
                 (Field (Answer, "format") = "synapse-harness-session/v1",
                  Name);
               Assert (Field (Answer, "command") = Name, Name);
               Assert (Is_Loaded (Answer), Name);
               Assert
                 (Field (Env_Of (Answer), "SYNAPSE_CONTENT_ROOT") = Root,
                  F.Console.Out_Text);
               Assert
                 (Args_Of (Answer)
                  = (case Kind is
                        when Harnesses.Claude => 4, when others => 0),
                  F.Console.Out_Text);
               Assert
                 (Field (Answer, "note")
                  = (case Kind is
                        when Harnesses.Codex =>
                          "Codex asks you to trust the hooks the first time.",
                        when others => ""),
                  Field (Answer, "note"));
            end;
         end;
         Assert
           (Ada.Directories.Exists
              (Path (W, "data/" & Harnesses.Program_Of (Kind))),
            "a folder for each");
      end loop;
      Assert
        (Has
           (Synapse.Adapters.File_Bytes.Read
              (Path (W, "data/codex/hooks.json"), 10_000),
            Slashed
              (Ada.Directories.Full_Name (Program_File (W, "synapse-hook")))
            & " stop-nudge"),
         "the hooks run the program on PATH");
      Assert
        (not Ada.Directories.Exists (Path (W, "home")),
         "nothing of the home is written");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_Session_Loads_Synapse_Into_Each_Harness;

   procedure A_Harness_With_Synapse_Installed_Is_Left_As_It_Is
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant Scratch := Make;
   begin
      Put_Content (W);
      for Kind in Harnesses.Harness_Kind loop
         Install_Synapse (W, Kind);
         declare
            F : aliased Fixture;
         begin
            Prepare (F, W);
            F.Vars.Set ("SYNAPSE_CONTENT_ROOT", Path (W, "content"));
            Assert
              (Run
                 (Env (F),
                  Args
                    ("session", Harnesses.Name_Of (Kind), "--dir",
                     Path (W, "data"), "--json"))
               = 0,
               F.Console.Err_Text);
            declare
               Answer : constant JSON.Value := Parsed (F);
            begin
               Assert
                 (not Is_Loaded (Answer) and then Args_Of (Answer) = 0
                  and then JSON.Length (Env_Of (Answer)) = 0
                  and then Field (Answer, "note") = "",
                  F.Console.Out_Text);
            end;
         end;
      end loop;
      Assert
        (not Ada.Directories.Exists (Path (W, "data")), "nothing is made");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_Harness_With_Synapse_Installed_Is_Left_As_It_Is;

   procedure What_Is_Missing_Is_Said (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : constant Scratch := Make;
      F : aliased Fixture;
      G : aliased Fixture;
      H : aliased Fixture;
   begin
      Prepare (F, W);
      Assert
        (Run
           (Env (F),
            Args ("session", "codex", "--dir", Path (W, "data"), "--json"))
         = 0,
         "no content");
      Assert (not Is_Loaded (Parsed (F)), "nothing loaded");
      Assert
        (Field (Parsed (F), "note")
         = "The Synapse content was not found, so this is Codex as it is.",
         F.Console.Out_Text);
      Assert
        (not Ada.Directories.Exists (Path (W, "data")), "nothing is made");

      Put_Content (W);
      Prepare (G, W);
      G.Vars.Set ("SYNAPSE_CONTENT_ROOT", Path (W, "content"));
      Assert
        (Run
           (Env (G),
            Args ("session", "codex", "--dir", Path (W, "data"), "--json"))
         = 0,
         "no hook program");
      Assert (Is_Loaded (Parsed (G)), "the skills are loaded");
      Assert
        (Field (Parsed (G), "note")
         = "Its hooks are not loaded: synapse-hook was not found.",
         G.Console.Out_Text);

      --  The folder above the program's own holds the content, and the hook
      --  program is beside it.
      Put
        (Path (W, "content/bin/synapse-hook"
               & GNAT.OS_Lib.Get_Executable_Suffix.all),
         "x");
      Prepare (H, W);
      declare
         Own : Synapse.Commands.Environment := Env (H);
      begin
         Own.Argv0 :=
           Ada.Strings.Unbounded.To_Unbounded_String
             (Path (W, "content/bin/synapse"));
         Assert
           (Run (Own, Args ("session", "claude", "--dir", Path (W, "data")))
            = 0,
            H.Console.Err_Text);
      end;
      Assert
        (Has (H.Console.Out_Text, " claude --add-dir ")
         and then Has (H.Console.Out_Text, "SYNAPSE_CONTENT_ROOT=")
         and then not Has (H.Console.Out_Text, "not loaded"),
         H.Console.Out_Text);
      Assert
        (Has
           (Synapse.Adapters.File_Bytes.Read
              (Path (W, "data/claude/settings.json"), 10_000),
            "content/bin/synapse-hook"),
         "the hook beside the program");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end What_Is_Missing_Is_Said;

   procedure A_Session_That_Cannot_Be_Made_Fails
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant Scratch := Make;
      F : aliased Fixture;
      G : aliased Fixture;
   begin
      Put_Content (W);
      Put (Path (W, "content/harness/opencode/plugin/synapse.js"), "no place");
      Install_Program (W, "synapse-hook");
      Prepare (F, W);
      F.Vars.Set ("SYNAPSE_CONTENT_ROOT", Path (W, "content"));
      Assert
        (Run (Env (F), Args ("session", "opencode", "--dir", Path (W, "data")))
         = 1,
         "a plugin with no place for the hook");
      Assert
        (F.Console.Out_Text = ""
         and then Has (F.Console.Err_Text, "synapse-harness: "),
         F.Console.Err_Text);
      Assert (Run (Env (G), Args ("session")) = 2, "no harness");
      Assert (Run (Env (G), Args ("session", "claude")) = 2, "no folder");
      Assert
        (Run (Env (G), Args ("session", "claude", "--dir")) = 2, "no value");
      Assert
        (Run (Env (G), Args ("session", "vim", "--dir", "x")) = 2,
         "unknown harness");
      Assert
        (Run (Env (G), Args ("session", "claude", "--dir", "x", "--y")) = 2,
         "unknown flag");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_Session_That_Cannot_Be_Made_Fails;

   procedure A_Session_Never_Goes_Into_A_Configuration
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W     : constant Scratch := Make;
      Mine  : constant String :=
        Path (W, "home/.config/opencode/plugin/mine.js");
      Other : constant String := Path (W, "xdg/opencode/skill/mine/SKILL.md");

      procedure Refused (Name, Folder : String; XDG : String := "") is
         F : aliased Fixture;
      begin
         Prepare (F, W);
         F.Vars.Set ("SYNAPSE_CONTENT_ROOT", Path (W, "content"));
         if XDG /= "" then
            F.Vars.Set ("XDG_CONFIG_HOME", XDG);
         end if;
         Assert
           (Run (Env (F), Args ("session", Name, "--dir", Folder)) = 1,
            Name & " in " & Folder);
         Assert
           (F.Console.Out_Text = ""
            and then Has
              (F.Console.Err_Text, "is in the configuration of a harness"),
            F.Console.Err_Text);
      end Refused;
   begin
      Put_Content (W);
      Put (Mine, "mine");
      Put (Other, "mine");
      Refused ("opencode", Path (W, "home/.config"));
      Refused ("opencode", Path (W, "home/.config/"));
      Refused ("claude", Path (W, "home/.claude"));
      Refused ("codex", Path (W, "home/.codex/sessions"));
      Refused ("opencode", Path (W, "xdg"), XDG => Path (W, "xdg"));
      Assert (Ada.Directories.Exists (Mine), "the plugin is kept");
      Assert (Ada.Directories.Exists (Other), "the skill is kept");
      Assert
        (not Ada.Directories.Exists (Path (W, "home/.claude")),
         "nothing is made");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_Session_Never_Goes_Into_A_Configuration;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Commands.Harness");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Each_Harness_Is_Listed_With_What_It_Has'Access,
         "Each harness is listed with what it has");
      Register_Routine
        (T, A_Harness_That_Is_Not_There_Has_Nothing'Access,
         "A harness that is not there has nothing");
      Register_Routine
        (T, A_Damaged_Configuration_Names_No_Hook'Access,
         "A damaged configuration names no hook");
      Register_Routine
        (T, A_File_That_Cannot_Be_Read_Is_Named_Once'Access,
         "A file that cannot be read is named once");
      Register_Routine
        (T, Anything_Else_Is_A_Usage_Error'Access,
         "Anything else is a usage error");
      Register_Routine
        (T, A_Session_Loads_Synapse_Into_Each_Harness'Access,
         "A session loads Synapse into each harness");
      Register_Routine
        (T, A_Harness_With_Synapse_Installed_Is_Left_As_It_Is'Access,
         "A harness with Synapse installed is left as it is");
      Register_Routine
        (T, What_Is_Missing_Is_Said'Access,
         "What is missing is said");
      Register_Routine
        (T, A_Session_That_Cannot_Be_Made_Fails'Access,
         "A session that cannot be made fails");
      Register_Routine
        (T, A_Session_Never_Goes_Into_A_Configuration'Access,
         "A session never goes into a configuration");
   end Register_Tests;

end Synapse.Commands.Harness.Tests;
