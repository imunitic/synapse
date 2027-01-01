with Ada.Directories;

with Synapse.Adapters.Installations;
with Synapse.Adapters.Link_File;
with Synapse.Core.Harnesses;
with Synapse.Core.JSON_Indent;
with Synapse.Core.Text_Lists;

package body Synapse.Harness.Codex.Installers is

   package Installations renames Synapse.Adapters.Installations;
   package Harnesses renames Synapse.Core.Harnesses;

   LF : constant Character := Character'Val (10);

   function Hooks_File (Home : String) return String is
     (Home & "/" & Harnesses.Hooks_File_Of (Harnesses.Codex));

   function Skills_Folder (Home : String) return String is
     (Home & "/" & Harnesses.Skills_Folder_Of (Harnesses.Codex));

   overriding procedure Install
     (Item : Installer;
      From : Install_Source;
      To   : in out Synapse.Ports.Console.Console'Class)
   is
      Home       : constant String := To_String (From.Home);
      Registered : constant String := Hooks_File (Home);
      Folder     : constant String := Skills_Folder (Home);
      --  Made first, so that nothing is written when it cannot be.
      Text       : constant String :=
        Synapse.Core.JSON_Indent.Indented
          (Installations.With_Hooks
             (Installations.Object_In
                (Registered, Installations.Empty_Object),
              Registered,
              To_String (From.Root) & "/harness/codex/hooks.json",
              To_String (From.Hook)))
        & LF;
   begin
      Installations.Backup_If_Exists (Registered);
      Installations.Write_Text (Registered, Text);
      To.Write_Out ("configured " & Registered & LF);
      declare
         Count : constant String :=
           Installations.Install_Skills
             (To_String (From.Root) & "/skills", Folder);
      begin
         To.Write_Out ("installed " & Count & " skills to " & Folder & LF);
      end;
      To.Write_Out
        (LF & "No manual steps -- the next real `codex` session will prompt "
         & "to trust the" & LF & "hooks this just wrote, approve it "
         & "interactively." & LF);
   end Install;

   --  The tables of Config that say which hooks of Hooks_File are trusted.
   function Trust_Of (Config, Hooks_File : String) return String is
      Table  : constant String := "[hooks.state.""";
      Wanted : constant String := Table & Hooks_File & ":";
      Kept   : Unbounded_String;
      Inside : Boolean := False;
      Start  : Positive := Config'First;

      function Starts (Line, Prefix : String) return Boolean is
        (Line'Length >= Prefix'Length
         and then Line (Line'First .. Line'First + Prefix'Length - 1)
                  = Prefix);
   begin
      for I in Config'Range loop
         if Config (I) = LF or else I = Config'Last then
            declare
               Line : constant String := Config (Start .. I);
            begin
               if Starts (Line, "[") then
                  Inside := Starts (Line, Wanted);
               end if;
               if Inside then
                  Append (Kept, Line);
               end if;
            end;
            Start := I + 1;
         end if;
      end loop;
      return To_String (Kept);
   end Trust_Of;

   --  The text of the file at Path, "" when there is none to read.
   function Text_If_Any (Path : String) return String is
      Text       : Unbounded_String;
      Unreadable : Unbounded_String;
      Have       : Boolean;
   begin
      Installations.Read_If_Readable (Path, Text, Have, Unreadable);
      return To_String (Text);
   end Text_If_Any;

   overriding procedure Set_Up_Session
     (Item :     Installer;
      From :     Session_Source;
      Made : out Session_Setup)
   is
      Folder : constant String := To_String (From.Folder);
      Real   : constant String :=
        Ada.Directories.Compose (To_String (From.Home), ".codex");
      Auth   : constant String :=
        Ada.Directories.Compose (Folder, "auth.json");
      Config : constant String :=
        Ada.Directories.Compose (Folder, "config.toml");
      Hooks  : constant String :=
        Ada.Directories.Compose (Folder, "hooks.json");
      Skills : constant String :=
        Ada.Directories.Compose (Folder, "skills");
      Users  : constant String :=
        Text_If_Any (Ada.Directories.Compose (Real, "config.toml"));
      Kept   : constant String := Trust_Of (Text_If_Any (Config), Hooks);
   begin
      Installations.Remove_Tree (Auth);
      if Installations.Is_File (Ada.Directories.Compose (Real, "auth.json"))
      then
         Synapse.Adapters.Link_File.Link
           (Ada.Directories.Compose (Real, "auth.json"), Auth);
      end if;
      Installations.Write_Text
        (Config,
         Users
         & (if Users = "" or else Users (Users'Last) = LF then ""
            else [1 => LF])
         & (if Kept = "" then "" else LF & Kept));

      Installations.Empty_Folder (Skills);
      declare
         Unused : constant Synapse.Core.Text_Lists.Vector :=
           Installations.Copy_Skills
             (To_String (From.Root) & "/skills", Skills);
      begin
         null;
      end;
      if Length (From.Hook) = 0 then
         Installations.Remove_Tree (Hooks);
      else
         Installations.Write_Text
           (Hooks,
            Synapse.Core.JSON_Indent.Indented
              (Installations.With_Hooks
                 (Installations.Empty_Object, Hooks,
                  To_String (From.Root) & "/harness/codex/hooks.json",
                  To_String (From.Hook)))
            & LF);
         Made.Note :=
           To_Unbounded_String
             ("Codex asks you to trust the hooks the first time.");
      end if;
      Made.Env.Append
        (Setting'
           (Name  => To_Unbounded_String ("CODEX_HOME"),
            Value => To_Unbounded_String (Folder)));
   end Set_Up_Session;

   overriding procedure Inspect
     (Item       :     Installer;
      Home       :     String;
      Installed  : out Boolean;
      Unreadable : out Unbounded_String) is
   begin
      Installations.Inspect_Hooks_File
        (Hooks_File (Home), Installed, Unreadable);
   end Inspect;

   overriding procedure Find_Hook_Program
     (Item       :     Installer;
      Home       :     String;
      Program    : out Unbounded_String;
      Unreadable : out Unbounded_String) is
   begin
      Installations.Find_Hook_In_Hooks_File
        (Hooks_File (Home), Program, Unreadable);
   end Find_Hook_Program;

   overriding procedure Check_Hooks
     (Item       :        Installer;
      Home       :        String;
      Into       : in out Synapse.Core.Doctor.Check_Vectors.Vector;
      Unreadable :    out Unbounded_String) is
   begin
      Unreadable := Null_Unbounded_String;
   end Check_Hooks;

end Synapse.Harness.Codex.Installers;
