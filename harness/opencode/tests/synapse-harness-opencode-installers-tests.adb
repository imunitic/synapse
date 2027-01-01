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

package body Synapse.Harness.Opencode.Installers.Tests is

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

   procedure Installing_Writes_The_Plugin_With_The_Hook_Path
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W    : constant Scratch := Make;
      From : constant Port.Install_Source := Source (W);
      Home : constant String := To_String (From.Home);
      Plugin : constant String := Home & "/.config/opencode/plugin/synapse.js";
   begin
      Assert (not Is_Installed (Home), "no plugin yet");
      Put
        (Path (W, "content/harness/opencode/plugin/synapse.js"),
         "const HOOK_BIN = ""__SYNAPSE_HOOK_BIN__""");
      declare
         Said : constant String := Installed_Saying (From);
      begin
         Assert (Has (Said, "installed " & Plugin & LF), Said);
      end;
      Assert
        (Read (Plugin) = "const HOOK_BIN = """ & Hook & """", Read (Plugin));
      Assert
        (Read (Home & "/.config/opencode/skill/alpha/SKILL.md") = "alpha",
         "a skill");
      Assert (Is_Installed (Home), "and it is seen there");
      Assert (Checks (Home) = "", "no checks of a half-done setup");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end Installing_Writes_The_Plugin_With_The_Hook_Path;

   procedure A_Plugin_Template_That_Is_Not_One_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W    : constant Scratch := Make;
      From : constant Port.Install_Source := Source (W);
      Home : constant String := To_String (From.Home);
   begin
      Assert (Has (Failure_Of (From), "is missing"), "no template");
      Put (Path (W, "content/harness/opencode/plugin/synapse.js"), "x");
      Assert (Has (Failure_Of (From), "has no "), "no placeholder");
      Assert (not Exists (Home), "nothing is written");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_Plugin_Template_That_Is_Not_One_Is_Refused;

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

   procedure The_Hook_Program_Is_Read_From_The_Plugin
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W      : constant Scratch := Make;
      Home   : constant String := Path (W, "home");
      Plugin : constant String := Home & "/.config/opencode/plugin/synapse.js";

      function With_Default (Literal : String) return String is
        ("// `SYNAPSE_HOOK_BIN` overrides it." & LF
         & "const HOOK_BIN = process.env.SYNAPSE_HOOK_BIN || " & Literal & LF);
   begin
      Assert (Hook_Named (Home) = "", "no plugin");
      Put (Plugin, With_Default ("""C:\\my \""tools\""\\synapse-hook"""));
      Assert
        (Hook_Named (Home) = "C:\my ""tools""\synapse-hook",
         Hook_Named (Home));
      Put (Plugin, With_Default ("""__SYNAPSE_HOOK_BIN__"""));
      Assert (Hook_Named (Home) = "", "never filled in");
      Put (Plugin, With_Default ("""unfinished"));
      Assert (Hook_Named (Home) = "", "a damaged plugin names none");
      Put (Plugin, "SYNAPSE_HOOK_BIN");
      Assert (Hook_Named (Home) = "", "nor does one without a default");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end The_Hook_Program_Is_Read_From_The_Plugin;

   function Session_Folder (W : Scratch) return String is
     (Ada.Directories.Full_Name (Path (W, "session/harness")));

   function In_Session (W : Scratch; Name : String) return String is
     (Session_Folder (W) & "/" & Name);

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

   procedure A_Session_Gets_A_Configuration_Folder
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant Scratch := Make;
   begin
      Put (Path (W, "content/skills/alpha/SKILL.md"), "alpha");
      Put
        (Path (W, "content/harness/opencode/plugin/synapse.js"),
         "const bin = ""__SYNAPSE_HOOK_BIN__""" & LF);
      Put (In_Session (W, "command/note.md"), "note");
      declare
         Made : constant Port.Session_Setup :=
           Session_Made (W, "C:/my tools/synapse-hook.exe");
      begin
         Assert
           (Made.Args.Is_Empty and then Length (Made.Note) = 0
            and then Natural (Made.Env.Length) = 1
            and then To_String (Made.Env (1).Name) = "OPENCODE_CONFIG_DIR"
            and then To_String (Made.Env (1).Value) = Session_Folder (W),
            "the folder is named");
      end;
      Assert
        (Read (In_Session (W, "skill/alpha/SKILL.md")) = "alpha", "a skill");
      Assert
        (Read (In_Session (W, "plugin/synapse.js"))
         = "const bin = ""C:/my tools/synapse-hook.exe""" & LF,
         Read (In_Session (W, "plugin/synapse.js")));
      Assert (not Exists (In_Session (W, "command")), "no command folder");
      declare
         Unused : constant Port.Session_Setup := Session_Made (W, "");
      begin
         Assert
           (not Exists (In_Session (W, "plugin/synapse.js")),
            "no plugin without the program");
      end;
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_Session_Gets_A_Configuration_Folder;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Opencode.Installers");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Installing_Writes_The_Plugin_With_The_Hook_Path'Access,
         "Installing Writes The Plugin With The Hook Path");
      Register_Routine
        (T, A_Plugin_Template_That_Is_Not_One_Is_Refused'Access,
         "A Plugin Template That Is Not One Is Refused");
      Register_Routine
        (T, The_Hook_Program_Is_Read_From_The_Plugin'Access,
         "The Hook Program Is Read From The Plugin");
      Register_Routine
        (T, A_Session_Gets_A_Configuration_Folder'Access,
         "A session gets a configuration folder");
   end Register_Tests;

end Synapse.Harness.Opencode.Installers.Tests;
