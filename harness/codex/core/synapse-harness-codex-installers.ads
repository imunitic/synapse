--  Synapse in Codex: the hooks in ~/.codex/hooks.json and the skills in
--  ~/.codex/skills.

with Ada.Strings.Unbounded;

with Synapse.Core.Doctor;
with Synapse.Ports.Console;
with Synapse.Ports.Installer;

package Synapse.Harness.Codex.Installers is

   use Ada.Strings.Unbounded;
   use Synapse.Ports.Installer;

   type Installer is new Synapse.Ports.Installer.Installer with null record;

   overriding procedure Install
     (Item : Installer;
      From : Install_Source;
      To   : in out Synapse.Ports.Console.Console'Class);

   --  A home of the session's own, named by CODEX_HOME: the login linked
   --  (copied on Windows), the user's config.toml with the trust already given
   --  to this home's hooks, the skills and the hooks.
   overriding procedure Set_Up_Session
     (Item :     Installer;
      From :     Session_Source;
      Made : out Session_Setup);

   overriding procedure Inspect
     (Item       :     Installer;
      Home       :     String;
      Installed  : out Boolean;
      Unreadable : out Unbounded_String);

   overriding procedure Find_Hook_Program
     (Item       :     Installer;
      Home       :     String;
      Program    : out Unbounded_String;
      Unreadable : out Unbounded_String);

   overriding procedure Check_Hooks
     (Item       :        Installer;
      Home       :        String;
      Into       : in out Synapse.Core.Doctor.Check_Vectors.Vector;
      Unreadable :    out Unbounded_String);

end Synapse.Harness.Codex.Installers;
