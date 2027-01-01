with Ada.Directories;
with Ada.Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Adapters.Fake_Console;
with Synapse.Adapters.File_Bytes;
with Synapse.Core.Doctor;
with Synapse.Ports.Installer;
with Synapse.Test_Scratch;

package body Synapse.Harness.Claude.Installers.Tests is

   use AUnit.Assertions;
   use Synapse.Test_Scratch;

   package Port renames Synapse.Ports.Installer;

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

   Hook : constant String := "/opt/synapse-hook";

   --  A home and the content that is installed into it.
   function Source (W : Scratch) return Port.Install_Source is
   begin
      Put (Path (W, "content/skills/alpha/SKILL.md"), "alpha");
      return
        (Home => To_Unbounded_String (Path (W, "home")),
         Root => To_Unbounded_String (Path (W, "content")),
         Hook => To_Unbounded_String (Hook));
   end Source;

   --  What installing From says.
   function Installed_Saying (From : Port.Install_Source) return String is
      Item    : constant Installer := (null record);
      Console : Synapse.Adapters.Fake_Console.Fake;
   begin
      Item.Install (From, Console);
      return Synapse.Adapters.Fake_Console.Out_Text (Console);
   end Installed_Saying;

   --  The sentence installing From fails with, or "" when it does not.
   function Failure_Of (From : Port.Install_Source) return String is
   begin
      declare
         Unused : constant String := Installed_Saying (From);
      begin
         return "";
      end;
   exception
      when Problem : Port.Failed =>
         return Ada.Exceptions.Exception_Message (Problem);
   end Failure_Of;

   --  Whether Synapse is said to be installed under Home.
   function Is_Installed (Home : String) return Boolean is
      Item       : constant Installer := (null record);
      Installed  : Boolean;
      Unreadable : Unbounded_String;
   begin
      Item.Inspect (Home, Installed, Unreadable);
      Assert (Length (Unreadable) = 0, "readable");
      return Installed;
   end Is_Installed;

   --  The checks of the hook setup under Home, one a line.
   function Checks (Home : String) return String is
      Item       : constant Installer := (null record);
      Into       : Synapse.Core.Doctor.Check_Vectors.Vector;
      Unreadable : Unbounded_String;
      Result     : Unbounded_String;
   begin
      Item.Check_Hooks (Home, Into, Unreadable);
      for Check of Into loop
         Append
           (Result,
            Synapse.Core.Doctor.Label (Check.State) & " "
            & To_String (Check.Name) & ": " & To_String (Check.Detail) & LF);
      end loop;
      return To_String (Result);
   end Checks;

   procedure Installing_Writes_Skills_And_Settings
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W    : constant Scratch := Make;
      From : constant Port.Install_Source := Source (W);
      Home : constant String := To_String (From.Home);
      File : constant String := Home & "/.claude/settings.json";
   begin
      Put
        (Path (W, "content/harness/claude/hooks.json"),
         "{""hooks"":{""Stop"":[{""hooks"":[{""type"":""command"","
         & """command"":""synapse-hook stop-nudge""}]}]}}");
      declare
         Said : constant String := Installed_Saying (From);
      begin
         Assert (Has (Said, "installed 1 skills to ~/.claude" & LF), Said);
      end;
      Assert
        (Read (Home & "/.claude/skills/alpha/SKILL.md") = "alpha", "a skill");
      Assert
        (Has (Read (File), Hook & " stop-nudge")
         and then Has (Read (File), "SYNAPSE_CONTENT_ROOT"),
         Read (File));
      Assert (Is_Installed (Home), "and it is seen there");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end Installing_Writes_Skills_And_Settings;

   procedure Settings_That_Cannot_Be_Merged_Into_Are_Left
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W    : constant Scratch := Make;
      From : constant Port.Install_Source := Source (W);
      Home : constant String := To_String (From.Home);
      File : constant String := Home & "/.claude/settings.json";
   begin
      Put (File, "{ not json");
      Assert (Has (Failure_Of (From), "has invalid JSON"), "it says so");
      Assert
        (Read (File) = "{ not json"
         and then not Exists (Home & "/.claude/skills"),
         "nothing is written");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end Settings_That_Cannot_Be_Merged_Into_Are_Left;

   procedure A_Hooks_File_Decides_Whether_It_Is_Installed
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W    : constant Scratch := Make;
      From : constant Port.Install_Source := Source (W);
      Home : constant String := To_String (From.Home);
      File : constant String := Home & "/.claude/settings.json";
      Item       : constant Installer := (null record);
      Installed  : Boolean;
      Unreadable : Unbounded_String;
   begin
      Assert (not Is_Installed (Home), "no file");
      Put (File, "{}");
      Assert (not Is_Installed (Home), "a file without the hook program");
      Ada.Directories.Delete_File (File);
      Ada.Directories.Create_Path (File);
      Item.Inspect (Home, Installed, Unreadable);
      Assert
        (not Installed and then To_String (Unreadable) = File,
         "what cannot be read is named: " & To_String (Unreadable));
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_Hooks_File_Decides_Whether_It_Is_Installed;

   procedure A_Half_Done_Hook_Setup_Is_Said
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W    : constant Scratch := Make;
      From : constant Port.Install_Source := Source (W);
      Home : constant String := To_String (From.Home);
      File : constant String := Home & "/.claude/settings.json";

      function Registered (Name : String) return String is
        ("synapse-hook " & Name & " --harness claude ");

      All_Seven : constant String :=
        Registered ("session-start") & Registered ("prompt-context")
        & Registered ("before-command") & Registered ("after-command")
        & Registered ("after-command") & "synapse-hook staleness "
        & Registered ("stop-nudge") & Registered ("session-end");
   begin
      Put (File, "{}");
      Assert (Checks (Home) = "", "nothing to say without Synapse");
      Put (File, All_Seven);
      Assert
        (Checks (Home) = "ok hooks: all seven registered" & LF,
         Checks (Home));
      Put (File, Registered ("session-start"));
      Assert (Has (Checks (Home), "6 of 7 not registered"), Checks (Home));
      Put (File, All_Seven & Registered ("session-start"));
      Assert
        (Has (Checks (Home), "1 registered more often than needed"),
         Checks (Home));
      Put (File, All_Seven & "hooks/synapse-x.sh");
      Assert
        (Has (Checks (Home), "still names a hooks/*.sh wrapper"),
         Checks (Home));
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_Half_Done_Hook_Setup_Is_Said;

   --  The hook program the configuration under Home names.
   function Hook_Named (Home : String) return String is
      Item       : constant Installer := (null record);
      Program    : Unbounded_String;
      Unreadable : Unbounded_String;
   begin
      Item.Find_Hook_Program (Home, Program, Unreadable);
      Assert (Length (Unreadable) = 0, "readable");
      return To_String (Program);
   end Hook_Named;

   procedure The_Hook_Program_Is_Read_From_The_Hooks_File
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W    : constant Scratch := Make;
      Home : constant String := Path (W, "home");
      File : constant String := Home & "/.claude/settings.json";

      --  A hooks file whose Stop event runs each command in turn. Each is
      --  the inside of a JSON string.
      function Running (First, Second : String) return String is
        ("{""hooks"":{""Other"":3,""Stop"":[{""hooks"":["
         & "{""command"":""" & First & """},"
         & "{""command"":""" & Second & """}]}]}}");

      Item       : constant Installer := (null record);
      Program    : Unbounded_String;
      Unreadable : Unbounded_String;
   begin
      Assert (Hook_Named (Home) = "", "no file");
      Put (File, Running ("tidy --all", "/opt/synapse-hook stop-nudge"));
      Assert (Hook_Named (Home) = "/opt/synapse-hook", Hook_Named (Home));
      Put (File, Running ("synapse-hook stop-nudge", "/opt/synapse-hook x"));
      Assert (Hook_Named (Home) = "synapse-hook", "the first one");
      Put
        (File,
         Running ("\""/my tools/\\$x/synapse-hook\"" stop-nudge", "tidy"));
      Assert
        (Hook_Named (Home) = "/my tools/$x/synapse-hook", Hook_Named (Home));
      Put (File, Running ("C:/s/synapse-hook.exe staleness", "tidy"));
      Assert (Hook_Named (Home) = "C:/s/synapse-hook.exe", Hook_Named (Home));
      Put (File, Running ("/opt/synapse-hooks x", "tidy synapse-hook"));
      Assert (Hook_Named (Home) = "", "another program");
      Put (File, "{ synapse-hook");
      Assert (Hook_Named (Home) = "", "a damaged file names none");
      Ada.Directories.Delete_File (File);
      Ada.Directories.Create_Path (File);
      Item.Find_Hook_Program (Home, Program, Unreadable);
      Assert
        (Length (Program) = 0 and then To_String (Unreadable) = File,
         "what cannot be read is named: " & To_String (Unreadable));
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end The_Hook_Program_Is_Read_From_The_Hooks_File;

   function Session_Folder (W : Scratch) return String is
     (Ada.Directories.Full_Name (Path (W, "session/harness")));

   --  What a session of the harness takes, made in "session/harness" of W.
   function Session_Made
     (W : Scratch; Hook_Program : String) return Port.Session_Setup
   is
      Item : constant Installer := (null record);
      Made : Port.Session_Setup;
   begin
      Ada.Directories.Create_Path (Path (W, "session/harness"));
      Item.Set_Up_Session
        ((Home   => To_Unbounded_String (Path (W, "home")),
          Root   => To_Unbounded_String (Path (W, "content")),
          Hook   => To_Unbounded_String (Hook_Program),
          Folder => To_Unbounded_String (Session_Folder (W))),
         Made);
      return Made;
   end Session_Made;

   procedure A_Session_Gets_An_Overlay_And_A_Settings_File
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant Scratch := Make;
   begin
      Put (Path (W, "content/skills/alpha/SKILL.md"), "alpha");
      Put (Path (W, "content/skills/alpha/references/r.md"), "more");
      Put (Path (W, "content/skills/beta/SKILL.md"), "beta");
      Put
        (Path (W, "content/harness/claude/hooks.json"),
         "{""hooks"":{""Stop"":[{""hooks"":[{""type"":""command"","
         & """command"":""synapse-hook stop-nudge""}]}]}}");
      Ada.Directories.Create_Path (Path (W, "session/harness"));
      declare
         Made     : constant Port.Session_Setup :=
           Session_Made (W, "/my tools/synapse-hook");
         Overlay  : constant String := To_String (Made.Args (2));
         Settings : constant String := To_String (Made.Args (4));
      begin
         Assert
           (Natural (Made.Args.Length) = 4
            and then To_String (Made.Args (1)) = "--add-dir"
            and then To_String (Made.Args (3)) = "--settings",
            "the arguments");
         Assert (Made.Env.Is_Empty and then Length (Made.Note) = 0, "no more");
         Assert
           (Read (Overlay & "/.claude/skills/alpha/SKILL.md") = "alpha"
            and then Read (Overlay & "/.claude/skills/alpha/references/r.md")
                     = "more",
            "the skills whole");
         Assert
           (Has (Read (Settings), "SYNAPSE_CONTENT_ROOT")
            and then Has
              (Read (Settings),
               "\""/my tools/synapse-hook\"" stop-nudge"),
            "the hook path is one word: " & Read (Settings));
         Ada.Directories.Delete_Tree (Path (W, "content/skills/beta"));
         declare
            Unused : constant Port.Session_Setup := Session_Made (W, "");
         begin
            Assert
              (not Exists (Overlay & "/.claude/skills/beta"),
               "a skill that has gone leaves nothing");
            Assert
              (not Has (Read (Settings), "hooks"),
               "no hooks without the program: " & Read (Settings));
         end;
      end;
      Assert (not Exists (Path (W, "home")), "the home is not written");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_Session_Gets_An_Overlay_And_A_Settings_File;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Claude.Installers");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Installing_Writes_Skills_And_Settings'Access,
         "Installing Writes Skills And Settings");
      Register_Routine
        (T, Settings_That_Cannot_Be_Merged_Into_Are_Left'Access,
         "Settings That Cannot Be Merged Into Are Left");
      Register_Routine
        (T, A_Hooks_File_Decides_Whether_It_Is_Installed'Access,
         "A Hooks File Decides Whether It Is Installed");
      Register_Routine
        (T, A_Half_Done_Hook_Setup_Is_Said'Access,
         "A Half Done Hook Setup Is Said");
      Register_Routine
        (T, The_Hook_Program_Is_Read_From_The_Hooks_File'Access,
         "The Hook Program Is Read From The Hooks File");
      Register_Routine
        (T, A_Session_Gets_An_Overlay_And_A_Settings_File'Access,
         "A session gets an overlay and a settings file");
   end Register_Tests;

end Synapse.Harness.Claude.Installers.Tests;
