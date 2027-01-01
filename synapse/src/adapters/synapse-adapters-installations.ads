--  What the installers of the harnesses are made of: copying skills, and
--  merging Synapse's hooks into a file that holds more than its own. What
--  cannot be merged into raises Synapse.Ports.Installer.Failed.

with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Text_Lists;

package Synapse.Adapters.Installations is

   use Ada.Strings.Unbounded;

   Hook_Name : constant String := "synapse-hook";

   function Is_File (Path : String) return Boolean;
   function Is_Directory (Path : String) return Boolean;

   function Read_Text (Path : String) return String;

   --  Makes the folders above Path that are not there.
   procedure Write_Text (Path, Text : String);

   --  Keeps a copy of the file at Path beside it as `.bak`.
   procedure Backup_If_Exists (Path : String);

   --  The text of the file at Path. Unreadable is Path when the file is there
   --  and could not be read, else "".
   procedure Read_If_Readable
     (Path       :     String;
      Text       : out Unbounded_String;
      Found      : out Boolean;
      Unreadable : out Unbounded_String);

   --  How often Needle is in Text, counted without overlaps.
   function Occurrences (Text, Needle : String) return Natural;

   --  Whether the file at Path names the hook program.
   procedure Inspect_Hooks_File
     (Path       :     String;
      Installed  : out Boolean;
      Unreadable : out Unbounded_String);

   --  The hook program of the hooks file at Path: the first word, without its
   --  quoting, of the first command that starts with it, else "".
   procedure Find_Hook_In_Hooks_File
     (Path       :     String;
      Program    : out Unbounded_String;
      Unreadable : out Unbounded_String);

   --  Copies every skill of From into Folder, removes those an earlier run
   --  wrote that From no longer has, records the names in the folder's
   --  manifest, and returns how many there are, as text.
   function Install_Skills (From, Folder : String) return String;

   --  The names of the skills of From.
   function Copy_Skills
     (From, Folder : String) return Synapse.Core.Text_Lists.Vector;

   --  Removes what an earlier run wrote into Folder and Current no longer
   --  has, and records Current.
   procedure Prune
     (Folder : String; Current : Synapse.Core.Text_Lists.Vector);

   --  Removes the files that the manifest of the command folder Folder names,
   --  and the manifest. Everything else stays, and a folder with no manifest
   --  is not touched.
   procedure Remove_Commands (Folder : String);

   --  A path as the first word of a shell command: as it is when nothing in it
   --  needs quoting, else in double quotes with `\`, `"`, `$` and the backtick
   --  escaped.
   function Shell_Word (Path : String) return String;

   --  Removes what is at Path, with everything in it, when there is anything. A
   --  symbolic link is removed itself and never followed.
   procedure Remove_Tree (Path : String);

   --  Leaves an empty folder at Path: Remove_Tree and then the folder again.
   procedure Empty_Folder (Path : String);

   function Empty_Object return Synapse.Core.JSON.Value;

   --  Object with the member Key set to Item, in its place when it has one
   --  and after the others when not.
   function With_Member
     (Object : Synapse.Core.JSON.Value; Key : String;
      Item   : Synapse.Core.JSON.Value) return Synapse.Core.JSON.Value;

   --  The JSON in the file at Path, which must be an object; Default when
   --  there is no file.
   function Object_In
     (Path : String; Default : Synapse.Core.JSON.Value)
      return Synapse.Core.JSON.Value;

   --  Settings, which is the object in the file at Path, with the hooks of
   --  the template at Template in its "hooks" member: those an earlier run
   --  wrote are replaced, the rest are left, and Hook, the hook program's
   --  path, is where the template has the bare name.
   function With_Hooks
     (Settings : Synapse.Core.JSON.Value; Path, Template, Hook : String)
      return Synapse.Core.JSON.Value;

end Synapse.Adapters.Installations;
