with Ada.Calendar;

with Synapse.Core.Optional_Text;
with Synapse.Core.Options;
with Synapse.Core.Text_Lists;

--  The part of the file system the program uses: which directories and files
--  there are, what is in a file, and the files that installing skills writes.
--  Passed in, never reached for, so finding definitions, and installing
--  skills, are tested without touching a disk.
--  Implementations are System_Files and, for tests, Fake_Files.

package Synapse.Pipeline.File_System is

   --  What the program reads and writes of a file system.
   type File_System is limited interface;

   --  A file's content, or nothing.
   subtype Maybe_Content is Synapse.Core.Optional_Text.Option;

   --  A point in time, or none.
   package Time_Options is new Synapse.Core.Options (Ada.Calendar.Time);

   --  Whether Path is a directory.
   function Is_Directory (F : File_System; Path : String) return Boolean
   is abstract;

   --  Whether Path is an ordinary file.
   function Is_File (F : File_System; Path : String) return Boolean
   is abstract;

   --  The names, not the paths, of the ordinary files directly in Directory
   --  whose names end in Extension, in alphabetical order. Empty when there
   --  is no such directory.
   function List
     (F : File_System; Directory, Extension : String)
      return Synapse.Core.Text_Lists.Vector
   is abstract;

   --  The whole content of the file at Path, or nothing when it is missing,
   --  cannot be read, or is larger than Max_File_Size.
   function Read (F : File_System; Path : String) return Maybe_Content
   is abstract;

   --  The whole content of the file at Path whatever its size, or nothing
   --  when it is missing or cannot be read.
   function Read_All (F : File_System; Path : String) return Maybe_Content
   is abstract;

   --  What the file at Path holds after its first Offset bytes, whatever its
   --  size: empty when it is no longer than Offset, nothing when it is
   --  missing or cannot be read. The first line of the answer may be cut
   --  short.
   function Read_From
     (F : File_System; Path : String; Offset : Natural) return Maybe_Content
   is abstract;

   --  The last Maximum bytes of the file at Path, all of it when it is
   --  shorter, or nothing when it is missing or cannot be read. Unlike Read,
   --  a file of any size has an end. The first line of the answer may be cut
   --  short.
   function Read_End
     (F : File_System; Path : String; Maximum : Positive) return Maybe_Content
   is abstract;

   --  The directory the program is running in.
   function Current_Directory (F : File_System) return String is abstract;

   --  The names, not the paths, of the directories directly in Directory, in
   --  alphabetical order. Empty when there is no such directory.
   function Subdirectories
     (F : File_System; Directory : String)
      return Synapse.Core.Text_Lists.Vector
   is abstract;

   --  The latest time at which Directory or a file or directory below it
   --  changed, to a second or so. A file that was deleted is a change of the
   --  directory it was in. `.git` is left out with everything in it, and a
   --  symbolic link to a directory is not followed. Nothing when there is no
   --  such directory or looking at all of it takes longer than Within.
   function Newest_Change
     (F : File_System; Directory : String; Within : Duration)
      return Time_Options.Option
   is abstract;

   --  Makes Text the whole content of the file at Path, making the
   --  directories above it. Done is False when it could not be done.
   procedure Write
     (F : in out File_System; Path, Text : String; Done : out Boolean)
   is abstract;

   --  Makes Destination a copy of the directory Source and everything in it,
   --  whatever was at Destination before being removed. Done is False when it
   --  could not be done.
   procedure Replace_Tree
     (F : in out File_System; Source, Destination : String;
      Done : out Boolean)
   is abstract;

   --  Removes the file or the directory with everything in it at Path, when
   --  there is one.
   procedure Remove_Tree (F : in out File_System; Path : String) is abstract;

   Max_File_Size : constant := 1024 * 1024;

   --  What Newest_Change is given when a person waits for the answer.
   Longest_Walk : constant Duration := 3.0;

end Synapse.Pipeline.File_System;
