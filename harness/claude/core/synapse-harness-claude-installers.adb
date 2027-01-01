with Ada.Directories;

with Synapse.Adapters.Installations;
with Synapse.Core.Decimal_Image;
with Synapse.Core.Harnesses;
with Synapse.Core.JSON;
with Synapse.Core.JSON_Indent;
with Synapse.Core.Text_Lists;

package body Synapse.Harness.Claude.Installers is

   package Image renames Synapse.Core.Decimal_Image;
   package JSON renames Synapse.Core.JSON;
   package Report renames Synapse.Core.Doctor;

   use type JSON.Kind;

   package Installations renames Synapse.Adapters.Installations;
   package Harnesses renames Synapse.Core.Harnesses;

   LF : constant Character := Character'Val (10);

   function Hooks_File (Home : String) return String is
     (Home & "/" & Harnesses.Hooks_File_Of (Harnesses.Claude));

   function Skills_Folder (Home : String) return String is
     (Home & "/" & Harnesses.Skills_Folder_Of (Harnesses.Claude));

   --  What ~/.claude/settings.json says once Synapse's hooks are merged into
   --  it and the content root is set in its env. Raises Failed when what is
   --  there cannot be merged into.
   function Settings_Text (From : Install_Source) return String is
      Settings   : constant String := Hooks_File (To_String (From.Home));
      With_Hooks : constant JSON.Value :=
        Installations.With_Hooks
          (Installations.Object_In (Settings, Installations.Empty_Object),
           Settings, To_String (From.Root) & "/harness/claude/hooks.json",
           To_String (From.Hook));
      Env_Entry  : JSON.Value := Installations.Empty_Object;
   begin
      if JSON.Has_Member (With_Hooks, "env") then
         Env_Entry := JSON.Member_Value (With_Hooks, "env");
         if JSON.Kind_Of (Env_Entry) = JSON.JSON_Null then
            Env_Entry := Installations.Empty_Object;
         elsif JSON.Kind_Of (Env_Entry) /= JSON.JSON_Object then
            raise Failed with
              Settings & " has an env entry that is not an object -- fix or "
              & "back it up manually before re-running";
         end if;
      end if;
      return
        Synapse.Core.JSON_Indent.Indented
          (Installations.With_Member
             (With_Hooks, "env",
              Installations.With_Member
                (Env_Entry, "SYNAPSE_CONTENT_ROOT",
                 JSON.Make_String (To_String (From.Root)))))
        & LF;
   end Settings_Text;

   overriding procedure Install
     (Item : Installer;
      From : Install_Source;
      To   : in out Synapse.Ports.Console.Console'Class)
   is
      Home     : constant String := To_String (From.Home);
      Settings : constant String := Hooks_File (Home);
      --  Made first, so that nothing is written when it cannot be.
      Text     : constant String := Settings_Text (From);
      Count    : constant String :=
        Installations.Install_Skills
          (To_String (From.Root) & "/skills", Skills_Folder (Home));
   begin
      Installations.Remove_Commands (Home & "/.claude/commands");
      To.Write_Out ("installed " & Count & " skills to ~/.claude" & LF);
      Installations.Backup_If_Exists (Settings);
      Installations.Write_Text (Settings, Text);
      To.Write_Out ("configured " & Settings & LF & LF);
      To.Write_Out
        ("No manual steps -- restart Claude Code so the new hooks/settings "
         & "take effect" & LF & "for the running session." & LF);
   end Install;

   overriding procedure Set_Up_Session
     (Item :     Installer;
      From :     Session_Source;
      Made : out Session_Setup)
   is
      Folder   : constant String := To_String (From.Folder);
      Overlay  : constant String :=
        Ada.Directories.Compose (Folder, "overlay");
      Settings : constant String :=
        Ada.Directories.Compose (Folder, "settings.json");
      Base     : constant JSON.Value :=
        Installations.With_Member
          (Installations.Empty_Object, "env",
           Installations.With_Member
             (Installations.Empty_Object, "SYNAPSE_CONTENT_ROOT",
              JSON.Make_String (To_String (From.Root))));
      Whole    : constant JSON.Value :=
        (if Length (From.Hook) = 0 then Base
         else Installations.With_Hooks
                (Base, Settings,
                 To_String (From.Root) & "/harness/claude/hooks.json",
                 To_String (From.Hook)));
   begin
      Installations.Empty_Folder (Overlay);
      declare
         Unused : constant Synapse.Core.Text_Lists.Vector :=
           Installations.Copy_Skills
             (To_String (From.Root) & "/skills",
              Ada.Directories.Compose
                (Ada.Directories.Compose (Overlay, ".claude"), "skills"));
      begin
         null;
      end;
      Installations.Write_Text
        (Settings, Synapse.Core.JSON_Indent.Indented (Whole) & LF);
      Made.Args.Append (To_Unbounded_String ("--add-dir"));
      Made.Args.Append (To_Unbounded_String (Overlay));
      Made.Args.Append (To_Unbounded_String ("--settings"));
      Made.Args.Append (To_Unbounded_String (Settings));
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

   --  The hooks, each of which is registered once for each event it answers:
   --  a hook wired twice fires twice, and the only symptom is duplicated
   --  context nobody attributes to the settings.
   type Hook is
     (Session_Start, Prompt_Context, Before_Command, After_Command, Staleness,
      Stop_Nudge, Session_End);

   function Name_Of (Item : Hook) return String is
     (case Item is
         when Session_Start  => "session-start",
         when Prompt_Context => "prompt-context",
         when Before_Command => "before-command",
         when After_Command  => "after-command",
         when Staleness      => "staleness",
         when Stop_Nudge     => "stop-nudge",
         when Session_End    => "session-end");

   --  How often a hook may be registered: `after-command` answers a command
   --  that worked and one that failed, which are two events.
   function Most (Item : Hook) return Positive is
     (if Item = After_Command then 2 else 1);

   --  Whether a hook has to be told its harness, without which the brain
   --  stays out of it.
   function Names_Harness (Item : Hook) return Boolean is
     (Item /= Staleness);

   --  What settings.json says of Synapse's hooks, which is only looked at
   --  when there is one. That Synapse is in the harness at all is the
   --  harness's own line; this is for a setup that is half there.
   overriding procedure Check_Hooks
     (Item       :        Installer;
      Home       :        String;
      Into       : in out Synapse.Core.Doctor.Check_Vectors.Vector;
      Unreadable :    out Unbounded_String)
   is
      Text : Unbounded_String;
      Have : Boolean;

      procedure Add (Name : String; State : Report.Status; Detail : String) is
      begin
         Into.Append
           (Report.Check'
              (Name   => To_Unbounded_String (Name), State => State,
               Detail => To_Unbounded_String (Detail),
               Value  => Null_Unbounded_String));
      end Add;
   begin
      Installations.Read_If_Readable
        (Hooks_File (Home), Text, Have, Unreadable);
      if not Have
        or else Installations.Occurrences
                  (To_String (Text), Installations.Hook_Name) = 0
      then
         return;
      end if;
      declare
         Whole      : constant String := To_String (Text);
         Missing    : Natural         := 0;
         Duplicated : Natural         := 0;
         Unnamed    : Natural         := 0;
      begin
         for Which in Hook loop
            declare
               Start : constant String :=
                 Installations.Hook_Name & " " & Name_Of (Which);
               N     : constant Natural :=
                 Installations.Occurrences (Whole, Start);
            begin
               if N = 0 then
                  Missing := Missing + 1;
               end if;
               if N > Most (Which) then
                  Duplicated := Duplicated + 1;
               end if;
               if Names_Harness (Which)
                 and then Installations.Occurrences
                            (Whole, Start & " --harness ") < N
               then
                  Unnamed := Unnamed + 1;
               end if;
            end;
         end loop;
         if Missing = 0 and then Duplicated = 0 then
            Add ("hooks", Report.Ok, "all seven registered");
         elsif Duplicated /= 0 then
            Add
              ("hooks", Report.Fail,
               Image.Image (Duplicated) &
               " registered more often than needed -- each fires that " &
               "many times; fix ~/.claude/settings.json or re-run " &
               "`synapse-setup configure claude`");
         else
            Add
              ("hooks", Report.Fail,
               Image.Image (Missing) &
               " of 7 not registered -- run `synapse-setup configure " &
               "claude`");
         end if;
         --  A wrapper still named would take precedence over the binary for
         --  that hook, and keep working.
         if Installations.Occurrences (Whole, "hooks/synapse-") > 0 then
            Add
              ("hook wiring", Report.Fail,
               "settings.json still names a hooks/*.sh wrapper -- fix " &
               "~/.claude/settings.json or re-run `synapse-setup " &
               "configure claude`");
         elsif Unnamed > 0 then
            Add
              ("hook wiring", Report.Warn,
               Image.Image (Unnamed) &
               " registered without --harness, so the brain stays out " &
               "of them -- run `synapse configure claude` again");
         end if;
      end;
   end Check_Hooks;

end Synapse.Harness.Claude.Installers;
