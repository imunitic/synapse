with Ada.Directories;
with Ada.Strings.Fixed;

with Synapse.Adapters.Installations;
with Synapse.Core.Harnesses;
with Synapse.Core.JSON;
with Synapse.Core.Text_Lists;

package body Synapse.Harness.Opencode.Installers is

   package JSON renames Synapse.Core.JSON;

   use type JSON.Kind;

   package Installations renames Synapse.Adapters.Installations;
   package Harnesses renames Synapse.Core.Harnesses;

   LF : constant Character := Character'Val (10);

   --  What the shipped plugin holds where the hook program's path goes.
   Placeholder : constant String := """__SYNAPSE_HOOK_BIN__""";

   function Hooks_File (Home : String) return String is
     (Home & "/" & Harnesses.Hooks_File_Of (Harnesses.Opencode));

   function Skills_Folder (Home : String) return String is
     (Home & "/" & Harnesses.Skills_Folder_Of (Harnesses.Opencode));

   --  The shipped plugin with Hook as the program it runs.
   function Plugin_Text (Root, Hook : String) return String is
      Template : constant String :=
        Root & "/harness/opencode/plugin/synapse.js";
   begin
      if not Installations.Is_File (Template) then
         raise Failed with Template & " is missing";
      end if;
      declare
         Text  : constant String := Installations.Read_Text (Template);
         Place : constant Natural :=
           Ada.Strings.Fixed.Index (Text, Placeholder);
      begin
         if Place = 0 then
            raise Failed with Template & " has no " & Placeholder;
         end if;
         return
           Text (Text'First .. Place - 1)
           & JSON.To_String (JSON.Make_String (Hook))
           & Text (Place + Placeholder'Length .. Text'Last);
      end;
   end Plugin_Text;

   overriding procedure Install
     (Item : Installer;
      From : Install_Source;
      To   : in out Synapse.Ports.Console.Console'Class)
   is
      Home   : constant String := To_String (From.Home);
      Plugin : constant String := Hooks_File (Home);
   begin
      Installations.Write_Text
        (Plugin,
         Plugin_Text (To_String (From.Root), To_String (From.Hook)));
      To.Write_Out ("installed " & Plugin & LF);

      declare
         Count : constant String :=
           Installations.Install_Skills
             (To_String (From.Root) & "/skills", Skills_Folder (Home));
      begin
         Installations.Remove_Commands (Home & "/.config/opencode/command");
         To.Write_Out
           ("installed " & Count & " skills to ~/.config/opencode" & LF);
      end;
      To.Write_Out
        (LF & "No manual steps -- the plugin resolves its synapse-hook binary "
         & "from the shared" & LF & "install location ("
         & To_String (From.Hook) & ") automatically." & LF);
   end Install;

   overriding procedure Set_Up_Session
     (Item :     Installer;
      From :     Session_Source;
      Made : out Session_Setup)
   is
      Folder : constant String := To_String (From.Folder);
      Skills : constant String :=
        Ada.Directories.Compose (Folder, "skill");
      Plugin : constant String :=
        Ada.Directories.Compose (Folder, "plugin");
   begin
      Installations.Empty_Folder (Skills);
      Installations.Empty_Folder (Plugin);
      --  A command here would stand beside the skill of the same name.
      Installations.Remove_Tree
        (Ada.Directories.Compose (Folder, "command"));
      declare
         Unused : constant Synapse.Core.Text_Lists.Vector :=
           Installations.Copy_Skills
             (To_String (From.Root) & "/skills", Skills);
      begin
         null;
      end;
      if Length (From.Hook) > 0 then
         Installations.Write_Text
           (Ada.Directories.Compose (Plugin, "synapse.js"),
            Plugin_Text (To_String (From.Root), To_String (From.Hook)));
      end if;
      Made.Env.Append
        (Setting'
           (Name  => To_Unbounded_String ("OPENCODE_CONFIG_DIR"),
            Value => To_Unbounded_String (Folder)));
   end Set_Up_Session;

   --  The plugin file is Synapse's own, so its being there is enough.
   overriding procedure Inspect
     (Item       :     Installer;
      Home       :     String;
      Installed  : out Boolean;
      Unreadable : out Unbounded_String) is
   begin
      Unreadable := Null_Unbounded_String;
      Installed := Ada.Directories.Exists (Hooks_File (Home));
   end Inspect;

   --  The string literal that follows `SYNAPSE_HOOK_BIN ||` in Text, quotes
   --  included, else "".
   function Default_Hook_Literal (Text : String) return String is
      Name : constant String := "SYNAPSE_HOOK_BIN";
      From : Positive        := Text'First;
      I    : Natural;

      procedure Skip_Space is
      begin
         while I <= Text'Last
           and then Text (I) in ' ' | ASCII.HT | ASCII.CR | ASCII.LF
         loop
            I := I + 1;
         end loop;
      end Skip_Space;
   begin
      loop
         I := Ada.Strings.Fixed.Index (Text, Name, From);
         if I = 0 then
            return "";
         end if;
         From := I + Name'Length;
         I := From;
         Skip_Space;
         if I < Text'Last and then Text (I .. I + 1) = "||" then
            I := I + 2;
            Skip_Space;
            if I <= Text'Last and then Text (I) = '"' then
               declare
                  Last : Positive := I + 1;
               begin
                  while Last <= Text'Last and then Text (Last) /= '"' loop
                     Last := Last + (if Text (Last) = '\' then 2 else 1);
                  end loop;
                  if Last <= Text'Last then
                     return Text (I .. Last);
                  end if;
               end;
            end if;
         end if;
         exit when From > Text'Last;
      end loop;
      return "";
   end Default_Hook_Literal;

   overriding procedure Find_Hook_Program
     (Item       :     Installer;
      Home       :     String;
      Program    : out Unbounded_String;
      Unreadable : out Unbounded_String)
   is
      Text : Unbounded_String;
      Have : Boolean;
   begin
      Program := Null_Unbounded_String;
      Installations.Read_If_Readable
        (Hooks_File (Home), Text, Have, Unreadable);
      if not Have then
         return;
      end if;
      declare
         Literal : constant String :=
           Default_Hook_Literal (To_String (Text));
      begin
         if Literal = "" or else Literal = Placeholder then
            return;
         end if;
         declare
            Parsed : constant JSON.Parse_Result := JSON.Parse (Literal);
         begin
            if Parsed.Ok and then JSON.Kind_Of (Parsed.Item) = JSON.JSON_String
            then
               Program := To_Unbounded_String (JSON.As_String (Parsed.Item));
            end if;
         end;
      end;
   end Find_Hook_Program;

   overriding procedure Check_Hooks
     (Item       :        Installer;
      Home       :        String;
      Into       : in out Synapse.Core.Doctor.Check_Vectors.Vector;
      Unreadable :    out Unbounded_String) is
   begin
      Unreadable := Null_Unbounded_String;
   end Check_Hooks;

end Synapse.Harness.Opencode.Installers;
