with Ada.Directories;
with Ada.Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with GNAT.OS_Lib;
with Synapse.Adapters.Link_File;
with AUnit.Assertions;

with Synapse.Adapters.Fake_Console;
with Synapse.Adapters.File_Bytes;
with Synapse.Core.Doctor;
with Synapse.Ports.Installer;
with Synapse.Test_Scratch;

package body Synapse.Harness.Codex.Installers.Tests is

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

   procedure Installing_Merges_The_Hooks_And_Copies_The_Skills
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W    : constant Scratch := Make;
      From : constant Port.Install_Source := Source (W);
      Home : constant String := To_String (From.Home);
      File : constant String := Home & "/.codex/hooks.json";
      Original : constant String :=
        "{""hooks"":{""Stop"":[{""hooks"":[{""type"":""command"","
        & """command"":""keep-me""}]}]}}";
   begin
      Put
        (Path (W, "content/harness/codex/hooks.json"),
         "{""hooks"":{""Stop"":[{""hooks"":[{""type"":""command"","
         & """command"":""synapse-hook stop-nudge""}]}]}}");
      Put (File, Original);
      declare
         Said : constant String := Installed_Saying (From);
      begin
         Assert (Has (Said, "configured " & File & LF), Said);
      end;
      Assert
        (Has (Read (File), "keep-me")
         and then Has (Read (File), Hook & " stop-nudge"),
         Read (File));
      Assert (Read (File & ".bak") = Original, "a copy is kept");
      Assert
        (Read (Home & "/.codex/skills/alpha/SKILL.md") = "alpha", "a skill");
      Assert (Is_Installed (Home), "and it is seen there");
      Assert (Checks (Home) = "", "no checks of a half-done setup");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end Installing_Merges_The_Hooks_And_Copies_The_Skills;

   procedure A_Hooks_File_That_Cannot_Be_Merged_Into_Is_Left
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W    : constant Scratch := Make;
      From : constant Port.Install_Source := Source (W);
      Home : constant String := To_String (From.Home);
      File : constant String := Home & "/.codex/hooks.json";
   begin
      Put (File, "[1]");
      Assert (Has (Failure_Of (From), "is not a JSON object"), "it says so");
      Assert
        (Read (File) = "[1]" and then not Exists (File & ".bak")
         and then not Exists (Home & "/.codex/skills"),
         "nothing is written");
      Assert (not Is_Installed (Home), "and Synapse is not in it");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_Hooks_File_That_Cannot_Be_Merged_Into_Is_Left;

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
      File : constant String := Home & "/.codex/hooks.json";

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

   procedure A_Session_Gets_A_Home_Of_Its_Own
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W    : constant Scratch := Make;
      Auth : constant String := Path (W, "home/.codex/auth.json");
   begin
      Put (Path (W, "content/skills/alpha/SKILL.md"), "alpha");
      Put
        (Path (W, "content/harness/codex/hooks.json"),
         "{""hooks"":{""Stop"":[{""hooks"":[{""type"":""command"","
         & """command"":""synapse-hook stop-nudge""}]}]}}");
      Put (Auth, "token");
      Put (Path (W, "home/.codex/config.toml"), "model = ""m""");
      declare
         Made : constant Port.Session_Setup :=
           Session_Made (W, "/my tools/synapse-hook");
      begin
         Assert
           (Made.Args.Is_Empty and then Natural (Made.Env.Length) = 1
            and then To_String (Made.Env (1).Name) = "CODEX_HOME"
            and then To_String (Made.Env (1).Value) = Session_Folder (W),
            "the home is named");
         Assert
           (To_String (Made.Note)
            = "Codex asks you to trust the hooks the first time.",
            To_String (Made.Note));
      end;
      if GNAT.OS_Lib.Directory_Separator = '/' then
         Assert
           (GNAT.OS_Lib.Is_Symbolic_Link (In_Session (W, "auth.json")),
            "the login is linked");
      end if;
      Assert (Read (In_Session (W, "auth.json")) = "token", "the login");
      Assert
        (Read (In_Session (W, "config.toml")) = "model = ""m""" & LF,
         Read (In_Session (W, "config.toml")));
      Assert
        (Read (In_Session (W, "skills/alpha/SKILL.md")) = "alpha", "a skill");
      Assert
        (Has
           (Read (In_Session (W, "hooks.json")),
            "\""/my tools/synapse-hook\"" stop-nudge"),
         Read (In_Session (W, "hooks.json")));
      Assert
        (not Exists (Path (W, "home/.codex/hooks.json")),
         "the user's own home is not written");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end A_Session_Gets_A_Home_Of_Its_Own;

   procedure The_Trust_Given_To_The_Hooks_Is_Kept
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant Scratch := Make;
   begin
      Put (Path (W, "content/skills/alpha/SKILL.md"), "alpha");
      Put
        (Path (W, "content/harness/codex/hooks.json"),
         "{""hooks"":{""Stop"":[{""hooks"":[{""type"":""command"","
         & """command"":""synapse-hook stop-nudge""}]}]}}");
      Ada.Directories.Create_Path (Path (W, "session/harness"));
      declare
         Hooks   : constant String :=
           Ada.Directories.Compose (Session_Folder (W), "hooks.json");
         Trusted : constant String :=
           "[hooks.state.""" & Hooks & ":stop:0:0""]" & LF
           & "trusted_hash = ""sha256:abc""" & LF;
         Other   : constant String :=
           "[hooks.state.""/elsewhere/hooks.json:stop:0:0""]" & LF
           & "trusted_hash = ""no""" & LF;
      begin
         Put
           (In_Session (W, "config.toml"),
            "old = 1" & LF & Other & Trusted & "[tui]" & LF & "x = 2" & LF);
         Put (Path (W, "home/.codex/config.toml"), "model = ""new""" & LF);
         for Again in 1 .. 2 loop
            declare
               Unused : constant Port.Session_Setup :=
                 Session_Made (W, "/opt/synapse-hook");
            begin
               Assert
                 (Read (In_Session (W, "config.toml"))
                  = "model = ""new""" & LF & LF & Trusted,
                  Read (In_Session (W, "config.toml")));
            end;
         end loop;
      end;
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end The_Trust_Given_To_The_Hooks_Is_Kept;

   procedure Emptying_A_Folder_Follows_No_Link
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W : constant Scratch := Make;
   begin
      Put (Path (W, "content/skills/alpha/SKILL.md"), "alpha");
      Put (Path (W, "outside/keep.md"), "keep");
      Put (In_Session (W, "hooks.json"), "old");
      Ada.Directories.Create_Path (In_Session (W, "skills"));
      if GNAT.OS_Lib.Directory_Separator = '/' then
         Synapse.Adapters.Link_File.Link
           (Ada.Directories.Full_Name (Path (W, "outside")),
            In_Session (W, "skills/linked"));
         Synapse.Adapters.Link_File.Link
           (Path (W, "nowhere"), In_Session (W, "auth.json"));
      end if;
      declare
         Made : constant Port.Session_Setup := Session_Made (W, "");
      begin
         Assert (Length (Made.Note) = 0, "nothing to trust");
      end;
      Assert (Read (Path (W, "outside/keep.md")) = "keep", "left alone");
      Assert
        (not Exists (In_Session (W, "skills/linked")), "the link is gone");
      Assert
        (not GNAT.OS_Lib.Is_Symbolic_Link (In_Session (W, "auth.json")),
         "a link to a login that has gone is removed");
      Assert
        (not Exists (In_Session (W, "hooks.json")),
         "no hooks without the program");
      Remove (W);
   exception
      when others =>
         Remove (W);
         raise;
   end Emptying_A_Folder_Follows_No_Link;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Codex.Installers");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Installing_Merges_The_Hooks_And_Copies_The_Skills'Access,
         "Installing Merges The Hooks And Copies The Skills");
      Register_Routine
        (T, A_Hooks_File_That_Cannot_Be_Merged_Into_Is_Left'Access,
         "A Hooks File That Cannot Be Merged Into Is Left");
      Register_Routine
        (T, The_Hook_Program_Is_Read_From_The_Hooks_File'Access,
         "The Hook Program Is Read From The Hooks File");
      Register_Routine
        (T, A_Session_Gets_A_Home_Of_Its_Own'Access,
         "A session gets a home of its own");
      Register_Routine
        (T, The_Trust_Given_To_The_Hooks_Is_Kept'Access,
         "The trust given to the hooks is kept");
      Register_Routine
        (T, Emptying_A_Folder_Follows_No_Link'Access,
         "Emptying a folder follows no link");
   end Register_Tests;

end Synapse.Harness.Codex.Installers.Tests;
