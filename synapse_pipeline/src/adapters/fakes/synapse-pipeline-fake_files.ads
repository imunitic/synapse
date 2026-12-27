with Ada.Calendar;
with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Strings.Unbounded;

with Synapse.Core.Text_Lists;
with Synapse.Pipeline.File_System;

--  Files held in memory, for tests. A directory exists when a file is in it or
--  it was added; there is no tree to walk beyond the paths given.

package Synapse.Pipeline.Fake_Files is

   --  File contents by path.
   package Contents is new Ada.Containers.Indefinite_Ordered_Maps
     (String, String);

   --  A set of paths.
   package Names is new Ada.Containers.Indefinite_Ordered_Sets (String);

   --  The time of the latest change, by directory.
   package Changes is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Ada.Calendar.Time, "=" => Ada.Calendar."=");

   --  The in-memory file system.
   type Fake_Files is limited new File_System.File_System with record
      Files       : Contents.Map;
      Directories : Names.Set;

      --  Paths that exist but cannot be read.
      Unreadable  : Names.Set;

      --  Paths whose end can be read but not the whole file.
      Unreadable_Whole : Names.Set;

      --  Paths that Write cannot write.
      Unwritable  : Names.Set;

      --  What Newest_Change says about each directory; nothing about one
      --  that is not there.
      Changed     : Changes.Map;

      --  What Current_Directory says.
      Here        : Ada.Strings.Unbounded.Unbounded_String :=
        Ada.Strings.Unbounded.To_Unbounded_String ("/work");
   end record;

   --  Adds a file, and the directories above it.
   procedure Add_File (F : in out Fake_Files; Path, Content : String);

   --  Adds a directory.
   procedure Add_Directory (F : in out Fake_Files; Path : String);

   --  Whether Path is a directory that exists.
   overriding
   function Is_Directory (F : Fake_Files; Path : String) return Boolean;

   --  Whether Path is a file that was added.
   overriding
   function Is_File (F : Fake_Files; Path : String) return Boolean;

   --  The names of the files in Directory ending in Extension.
   overriding
   function List
     (F : Fake_Files; Directory, Extension : String)
      return Synapse.Core.Text_Lists.Vector;

   --  The directory set in Here.
   overriding
   function Current_Directory (F : Fake_Files) return String;

   --  The content of the file at Path, or nothing when it is missing or
   --  unreadable.
   overriding
   function Read
     (F : Fake_Files; Path : String) return File_System.Maybe_Content;

   --  The content of the file at Path, or nothing when it is missing or
   --  unreadable.
   overriding
   function Read_All
     (F : Fake_Files; Path : String) return File_System.Maybe_Content;

   --  The content of the file at Path after its first Offset bytes.
   overriding
   function Read_From
     (F : Fake_Files; Path : String; Offset : Natural)
      return File_System.Maybe_Content;

   --  The last Maximum bytes of the file at Path.
   overriding
   function Read_End
     (F : Fake_Files; Path : String; Maximum : Positive)
      return File_System.Maybe_Content;

   --  The names of the directories in Directory.
   overriding
   function Subdirectories
     (F : Fake_Files; Directory : String)
      return Synapse.Core.Text_Lists.Vector;

   --  What Changed says about Directory.
   overriding
   function Newest_Change
     (F : Fake_Files; Directory : String; Within : Duration)
      return File_System.Time_Options.Option;

   --  Stores Text at Path, unless Path is unwritable.
   overriding
   procedure Write
     (F : in out Fake_Files; Path, Text : String; Done : out Boolean);

   --  Replaces the tree at Destination with a copy of the one at Source.
   overriding
   procedure Replace_Tree
     (F : in out Fake_Files; Source, Destination : String;
      Done : out Boolean);

   --  Removes the file or tree at Path.
   overriding
   procedure Remove_Tree (F : in out Fake_Files; Path : String);

end Synapse.Pipeline.Fake_Files;
