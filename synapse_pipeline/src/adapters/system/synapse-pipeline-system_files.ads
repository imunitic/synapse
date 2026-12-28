with Synapse.Core.Text_Lists;
with Synapse.Pipeline.File_System;

--  The file system of the machine the program runs on.

package Synapse.Pipeline.System_Files is

   --  The disk of the machine.
   type System_Files is limited new File_System.File_System with null record;

   --  Whether Path is a directory.
   overriding
   function Is_Directory (F : System_Files; Path : String) return Boolean;

   --  Whether Path is an ordinary file.
   overriding
   function Is_File (F : System_Files; Path : String) return Boolean;

   --  The names of the files in Directory ending in Extension.
   overriding
   function List
     (F : System_Files; Directory, Extension : String)
      return Synapse.Core.Text_Lists.Vector;

   --  The directory the program runs in.
   overriding
   function Current_Directory (F : System_Files) return String;

   --  Reads the file at Path, up to Max_File_Size.
   overriding
   function Read
     (F : System_Files; Path : String) return File_System.Maybe_Content;

   --  Reads the file at Path whatever its size.
   overriding
   function Read_All
     (F : System_Files; Path : String) return File_System.Maybe_Content;

   --  Reads the file at Path after its first Offset bytes.
   overriding
   function Read_From
     (F : System_Files; Path : String; Offset : Natural)
      return File_System.Maybe_Content;

   --  Reads the last Maximum bytes of the file at Path.
   overriding
   function Read_End
     (F : System_Files; Path : String; Maximum : Positive)
      return File_System.Maybe_Content;

   --  The names of the directories in Directory.
   overriding
   function Subdirectories
     (F : System_Files; Directory : String)
      return Synapse.Core.Text_Lists.Vector;

   --  The latest change under Directory, within the time given.
   overriding
   function Newest_Change
     (F : System_Files; Directory : String; Within : Duration)
      return File_System.Time_Options.Option;

   --  Writes Text to the file at Path, making its directories.
   overriding
   procedure Write
     (F : in out System_Files; Path, Text : String; Done : out Boolean);

   --  Replaces Destination with a copy of the tree Source.
   overriding
   procedure Replace_Tree
     (F : in out System_Files; Source, Destination : String;
      Done : out Boolean);

   --  Removes the file or tree at Path.
   overriding
   procedure Remove_Tree (F : in out System_Files; Path : String);

end Synapse.Pipeline.System_Files;
