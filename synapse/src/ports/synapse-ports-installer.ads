--  How Synapse is put into a harness, and how it is seen there.

with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Doctor;
with Synapse.Core.Text_Lists;
with Synapse.Ports.Console;

package Synapse.Ports.Installer is

   use Ada.Strings.Unbounded;

   --  Raised with the sentence that says what went wrong.
   Failed : exception;

   type Install_Source is record
      --  The home directory that is installed into.
      Home : Unbounded_String;

      --  The folder that holds what is installed: `skills/`, `harness/`.
      Root : Unbounded_String;

      --  The hook program, with `/` between its parts.
      Hook : Unbounded_String;
   end record;

   type Session_Source is record
      --  The home directory whose own configuration of the harness the
      --  session takes over.
      Home : Unbounded_String;

      --  As in Install_Source.
      Root : Unbounded_String;

      --  As in Install_Source, or "" when there is no hook program, and the
      --  session then has no hooks.
      Hook : Unbounded_String;

      --  The folder, which is there, that holds what is made for this
      --  harness. Only folders inside it are emptied.
      Folder : Unbounded_String;
   end record;

   type Setting is record
      Name  : Unbounded_String;
      Value : Unbounded_String;
   end record;

   package Setting_Vectors is new Ada.Containers.Vectors (Positive, Setting);

   --  What starting the harness takes, besides its program.
   type Session_Setup is record
      Args : Synapse.Core.Text_Lists.Vector;
      Env  : Setting_Vectors.Vector;

      --  What is said to the person about this harness, or "".
      Note : Unbounded_String;
   end record;

   --  One harness's way of being set up.
   type Installer is interface;

   --  Writes the skills and the hooks into the harness's folders and says on
   --  To what it did. Raises Failed when what is there cannot be merged into
   --  or what is shipped is missing.
   procedure Install
     (Item : Installer;
      From : Install_Source;
      To   : in out Synapse.Ports.Console.Console'Class) is abstract;

   --  Makes in From.Folder what a session needs to have Synapse without it
   --  being installed: nothing under From.Home is written. Raises Failed when
   --  what is shipped is missing or what is there cannot be replaced.
   procedure Set_Up_Session
     (Item :     Installer;
      From :     Session_Source;
      Made : out Session_Setup) is abstract;

   --  Whether Synapse is installed under Home. Unreadable is the file that is
   --  there and could not be read, else "".
   procedure Inspect
     (Item       :     Installer;
      Home       :     String;
      Installed  : out Boolean;
      Unreadable : out Unbounded_String) is abstract;

   --  The hook program the configuration under Home names, or "" when it
   --  names none or cannot be understood. Unreadable is as for Inspect.
   procedure Find_Hook_Program
     (Item       :     Installer;
      Home       :     String;
      Program    : out Unbounded_String;
      Unreadable : out Unbounded_String) is abstract;

   --  Appends to Into what is wrong or right with the hook setup under Home,
   --  beyond whether there is one: nothing when Synapse is not installed.
   --  Unreadable is as for Inspect.
   procedure Check_Hooks
     (Item       :        Installer;
      Home       :        String;
      Into       : in out Synapse.Core.Doctor.Check_Vectors.Vector;
      Unreadable :    out Unbounded_String) is abstract;

end Synapse.Ports.Installer;
