--  Synapse in OpenCode: the plugin and the skills in ~/.config/opencode.

with Ada.Strings.Unbounded;

with Synapse.Core.Doctor;
with Synapse.Ports.Console;
with Synapse.Ports.Installer;

package Synapse.Harness.Opencode.Installers is

   use Ada.Strings.Unbounded;
   use Synapse.Ports.Installer;

   type Installer is new Synapse.Ports.Installer.Installer with null record;

   overriding procedure Install
     (Item : Installer;
      From : Install_Source;
      To   : in out Synapse.Ports.Console.Console'Class);

   --  A configuration folder of the session's own with the skills and the
   --  plugin, named by OPENCODE_CONFIG_DIR.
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

end Synapse.Harness.Opencode.Installers;
