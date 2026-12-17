with Ada.Calendar;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with GNAT.OS_Lib;

with Synapse.Pipeline.Definitions;
with Synapse.Pipeline.Namespaces;
with Synapse.Pipeline.Search_Paths;
with Synapse.Test_Scratch;

package body Synapse.Pipeline.System_Files.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   --  Exactly the bytes of Content: Text_IO would add a line terminator.
   procedure Write (Path, Content : String) is
      File : Ada.Streams.Stream_IO.File_Type;
   begin
      Ada.Streams.Stream_IO.Create
        (File, Ada.Streams.Stream_IO.Out_File, Path);
      String'Write (Ada.Streams.Stream_IO.Stream (File), Content);
      Ada.Streams.Stream_IO.Close (File);
   end Write;

   procedure Files_Are_Listed_And_Read (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : constant Synapse.Test_Scratch.Scratch := Synapse.Test_Scratch.Make;
      F : System_Files;
      Dir : constant String := Synapse.Test_Scratch.Path (S, "defs");
   begin
      Ada.Directories.Create_Directory (Dir);
      Ada.Directories.Create_Directory (Dir & "/sub");
      Write (Dir & "/B.synapse", "Agent B [];");
      Write (Dir & "/A.synapse", "Agent A [];");
      Write (Dir & "/notes.md", "text");
      Write (Dir & "/sub/C.synapse", "Agent C [];");

      Assert
        (F.Is_Directory (Dir)
         and then not F.Is_Directory (Dir & "/A.synapse"),
         "a directory");
      Assert (F.Is_File (Dir & "/A.synapse") and then not F.Is_File (Dir),
              "a file");
      Assert (not F.Is_File (Dir & "/none") and then not F.Is_Directory (""),
              "nothing there");
      declare
         Names : constant Synapse.Core.Text_Lists.Vector :=
           F.List (Dir, ".synapse");
      begin
         Assert
           (Natural (Names.Length) = 2
            and then To_String (Names (1)) = "A.synapse"
            and then To_String (Names (2)) = "B.synapse",
            "the two definition files, sorted, none from the subdirectory");
      end;
      Assert (F.List (Dir & "/none", ".synapse").Is_Empty, "no directory");
      Assert
        (F.Read (Dir & "/A.synapse").Found
         and then To_String (F.Read (Dir & "/A.synapse").Value) =
                  "Agent A [];",
         "its content");
      Assert (not F.Read (Dir & "/none").Found, "a missing file");
      Assert (not F.Read (Dir).Found, "a directory is not content");
      Synapse.Test_Scratch.Remove (S);
   end Files_Are_Listed_And_Read;

   procedure A_Tree_Is_Written_Copied_And_Removed (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S : constant Synapse.Test_Scratch.Scratch := Synapse.Test_Scratch.Make;
      F : System_Files;
      Dir  : constant String := Synapse.Test_Scratch.Path (S, "skills");
      Dest : constant String := Synapse.Test_Scratch.Path (S, "out/skills/a");
      Done : Boolean;
   begin
      Ada.Directories.Create_Directory (Dir);
      Ada.Directories.Create_Directory (Dir & "/a");
      Ada.Directories.Create_Directory (Dir & "/a/deep");
      Ada.Directories.Create_Directory (Dir & "/b");
      Write (Dir & "/a/SKILL.md", "alpha");
      Write (Dir & "/a/deep/more.md", "deeper");
      Write (Dir & "/loose.md", "not a skill");

      declare
         Names : constant Synapse.Core.Text_Lists.Vector :=
           F.Subdirectories (Dir);
      begin
         Assert
           (Natural (Names.Length) = 2
            and then To_String (Names (1)) = "a"
            and then To_String (Names (2)) = "b",
            "the directories, sorted, without the files or . and ..");
      end;
      Assert (F.Subdirectories (Dir & "/none").Is_Empty, "no directory");

      F.Replace_Tree (Dir & "/a", Dest, Done);
      Assert (Done, "the copy was made, with the directories above it");
      Assert
        (To_String (F.Read (Dest & "/SKILL.md").Value) = "alpha"
         and then To_String (F.Read (Dest & "/deep/more.md").Value) =
                  "deeper",
         "with every file, in the folders it was in");

      Write (Dest & "/left-over.md", "old");
      F.Replace_Tree (Dir & "/a", Dest, Done);
      Assert
        (Done and then not F.Is_File (Dest & "/left-over.md"),
         "a second copy replaces the first whole");

      F.Replace_Tree (Dir & "/none", Dest, Done);
      Assert
        (not Done and then F.Is_File (Dest & "/SKILL.md"),
         "a source that is not there is a failure that changes nothing");

      F.Write (Dest & "/manifest.json", "[]", Done);
      Assert
        (Done and then To_String (F.Read (Dest & "/manifest.json").Value) =
                       "[]",
         "a file is written");
      F.Write (Synapse.Test_Scratch.Path (S, "new/dir/x.txt"), "x", Done);
      Assert (Done, "with the directories above it");
      F.Write (Dir & "/loose.md/under.txt", "x", Done);
      Assert (not Done, "but not under a file");

      F.Remove_Tree (Dest);
      Assert (not F.Is_Directory (Dest), "a directory goes with what is in it");
      F.Remove_Tree (Dir & "/loose.md");
      Assert (not F.Is_File (Dir & "/loose.md"), "so does a file");
      F.Remove_Tree (Dir & "/none");
      Synapse.Test_Scratch.Remove (S);
   end A_Tree_Is_Written_Copied_And_Removed;

   procedure A_File_Over_The_Limit_Is_Not_Read (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : constant Synapse.Test_Scratch.Scratch := Synapse.Test_Scratch.Make;
      F : System_Files;
      Big : constant String := Synapse.Test_Scratch.Path (S, "big.synapse");
   begin
      Write (Big, [1 .. File_System.Max_File_Size + 1 => 'x']);
      Assert (not F.Read (Big).Found, "one byte over the limit");
      Write (Big, [1 .. File_System.Max_File_Size => 'x']);
      Assert (F.Read (Big).Found, "exactly the limit");
      Synapse.Test_Scratch.Remove (S);
   end A_File_Over_The_Limit_Is_Not_Read;

   procedure The_End_Of_A_File_Of_Any_Size_Is_Read
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S    : constant Synapse.Test_Scratch.Scratch :=
        Synapse.Test_Scratch.Make;
      F    : System_Files;
      Path : constant String := Synapse.Test_Scratch.Path (S, "big.jsonl");
      Size : constant Natural := File_System.Max_File_Size + 100;
   begin
      Write (Path, [1 .. Size - 4 => 'x'] & "end" & Character'Val (10));
      Assert (not F.Read (Path).Found, "the whole file is over the limit");
      Assert
        (F.Read_End (Path, 4).Found
         and then To_String (F.Read_End (Path, 4).Value) =
                  "end" & Character'Val (10),
         "its last bytes are read all the same");
      Assert
        (To_String (F.Read_End (Path, Size * 2).Value)'Length = Size,
         "asking for more than there is gives all of it");
      Assert
        (not F.Read_End (Synapse.Test_Scratch.Path (S, "none"), 4).Found,
         "a file that is not there has no end");
      Synapse.Test_Scratch.Remove (S);
   end The_End_Of_A_File_Of_Any_Size_Is_Read;

   procedure A_File_Is_Read_From_An_Offset (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S    : constant Synapse.Test_Scratch.Scratch :=
        Synapse.Test_Scratch.Make;
      F    : System_Files;
      Path : constant String := Synapse.Test_Scratch.Path (S, "big.jsonl");
      Size : constant Natural := File_System.Max_File_Size + 100;
   begin
      Write (Path, [1 .. Size - 4 => 'x'] & "end" & Character'Val (10));
      Assert
        (F.Read_From (Path, Size - 4).Found
         and then To_String (F.Read_From (Path, Size - 4).Value) =
                  "end" & Character'Val (10),
         "what is past the offset is read, whatever the file's size");
      Assert
        (To_String (F.Read_From (Path, 0).Value)'Length = Size,
         "from 0 it is the whole file");
      Assert
        (F.Read_From (Path, Size).Found
         and then To_String (F.Read_From (Path, Size).Value) = ""
         and then To_String (F.Read_From (Path, Size * 2).Value) = "",
         "at or past the end there is nothing more");
      Assert
        (not F.Read_From (Synapse.Test_Scratch.Path (S, "none"), 0).Found,
         "a file that is not there is not read");
      Synapse.Test_Scratch.Remove (S);
   end A_File_Is_Read_From_An_Offset;

   procedure A_File_Of_Any_Size_Is_Read_Whole
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S    : constant Synapse.Test_Scratch.Scratch :=
        Synapse.Test_Scratch.Make;
      F    : System_Files;
      Path : constant String := Synapse.Test_Scratch.Path (S, "whole.jsonl");
      Text : constant String :=
        "first" & Character'Val (10)
        & [1 .. File_System.Max_File_Size + 100 => 'x']
        & "end" & Character'Val (10);
   begin
      Write (Path, Text);
      Assert (not F.Read (Path).Found, "Read refuses the file");
      Assert
        (F.Read_All (Path).Found
         and then To_String (F.Read_All (Path).Value) = Text,
         "Read_All returns it byte for byte");
      Assert
        (not F.Read_All (Synapse.Test_Scratch.Path (S, "none")).Found,
         "a file that is not there is not found");
      Synapse.Test_Scratch.Remove (S);
   end A_File_Of_Any_Size_Is_Read_Whole;

   procedure A_File_Far_Larger_Than_The_Stack_Is_Read_Whole
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S     : constant Synapse.Test_Scratch.Scratch :=
        Synapse.Test_Scratch.Make;
      F     : System_Files;
      Path  : constant String :=
        Synapse.Test_Scratch.Path (S, "huge.jsonl");
      Block : constant String := [1 .. 1_048_576 => 'x'];
      Count : constant := 64;
      File  : Ada.Streams.Stream_IO.File_Type;
   begin
      Ada.Streams.Stream_IO.Create
        (File, Ada.Streams.Stream_IO.Out_File, Path);
      String'Write (Ada.Streams.Stream_IO.Stream (File), "head");
      for I in 1 .. Count loop
         String'Write (Ada.Streams.Stream_IO.Stream (File), Block);
      end loop;
      String'Write (Ada.Streams.Stream_IO.Stream (File), "tail");
      Ada.Streams.Stream_IO.Close (File);
      declare
         Result : constant File_System.Maybe_Content := F.Read_All (Path);
      begin
         Assert (Result.Found, "a 64 MiB file is found");
         Assert
           (Length (Result.Value) = Count * Block'Length + 8,
            "every byte is returned");
         Assert
           (Slice (Result.Value, 1, 4) = "head"
            and then Slice
              (Result.Value, Length (Result.Value) - 3,
               Length (Result.Value)) = "tail",
            "the start and the end are intact");
      end;
      Synapse.Test_Scratch.Remove (S);
   end A_File_Far_Larger_Than_The_Stack_Is_Read_Whole;

   procedure Definitions_Load_From_A_Real_Directory
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S     : constant Synapse.Test_Scratch.Scratch :=
        Synapse.Test_Scratch.Make;
      F     : System_Files;
      Dir   : constant String := Synapse.Test_Scratch.Path (S, "defs");
      Roots : Search_Paths.Root_Vectors.Vector;
   begin
      Ada.Directories.Create_Directory (Dir);
      Write (Dir & "/Reviewer.synapse", "Agent Reviewer [Prompt => ""x""];");
      Write
        (Dir & "/Develop.synapse",
         "Pipeline Develop { A [Agent => Reviewer]; }");
      Roots.Append
        (Search_Paths.Root'(Path => To_Unbounded_String (Dir),
                            Required => True));
      declare
         R : constant Definitions.Load_Report := Definitions.Load (F, Roots);
      begin
         Assert (R.Problems.Is_Empty, "loads without a problem");
         Assert
           (Namespaces.Count (R.Definitions) = 2, "two definitions");
      end;
      Synapse.Test_Scratch.Remove (S);
   end Definitions_Load_From_A_Real_Directory;

   --  Has the file at Path changed at the beginning of Year.
   procedure Change_In (Path : String; Year : GNAT.OS_Lib.Year_Type) is
   begin
      GNAT.OS_Lib.Set_File_Last_Modify_Time_Stamp
        (Path, GNAT.OS_Lib.GM_Time_Of (Year, 1, 2, 12, 0, 0));
   end Change_In;

   procedure The_Newest_Change_In_A_Tree (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use type Ada.Calendar.Time;
      S   : constant Synapse.Test_Scratch.Scratch :=
        Synapse.Test_Scratch.Make;
      F   : System_Files;
      Dir : constant String := Synapse.Test_Scratch.Path (S, "tree");

      function Newest return Ada.Calendar.Time is
         Got : constant File_System.Time_Options.Option :=
           F.Newest_Change (Dir, 30.0);
      begin
         Assert (Got.Found, "the tree was looked at");
         return Got.Value;
      end Newest;

      Before : Ada.Calendar.Time;
   begin
      Ada.Directories.Create_Path (Dir & "/a/deep");
      Ada.Directories.Create_Path (Dir & "/.git/objects");
      Write (Dir & "/old.txt", "old");
      Change_In (Dir & "/old.txt", 2001);
      Write (Dir & "/a/deep/file.txt", "old");
      Change_In (Dir & "/a/deep/file.txt", 2001);
      Write (Dir & "/.git/objects/one", "git");
      Change_In (Dir & "/.git/objects/one", 2037);
      Before := Newest;
      Assert
        (abs (Ada.Calendar.Clock - Before) < 60.0,
         "the folders are from now, and .git does not count");

      delay 1.1;
      Ada.Directories.Delete_File (Dir & "/a/deep/file.txt");
      Assert (Newest > Before, "a deleted file is a change of its folder");

      Write (Dir & "/a/deep/new.txt", "new");
      Change_In (Dir & "/a/deep/new.txt", 2036);
      Assert
        (Ada.Calendar.Year (Newest) = 2036, "a file far down is found");
      Synapse.Test_Scratch.Remove (S);
   end The_Newest_Change_In_A_Tree;

   procedure No_Newest_Change_Without_Time_Or_Folder
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S   : constant Synapse.Test_Scratch.Scratch :=
        Synapse.Test_Scratch.Make;
      F   : System_Files;
      Dir : constant String := Synapse.Test_Scratch.Path (S, "tree");
   begin
      Ada.Directories.Create_Directory (Dir);
      Write (Dir & "/file.txt", "text");
      Assert
        (not F.Newest_Change (Dir, 0.0).Found,
         "nothing when the time is over");
      Assert
        (not F.Newest_Change (Dir & "/none", 30.0).Found
         and then not F.Newest_Change (Dir & "/file.txt", 30.0).Found
         and then not F.Newest_Change ("", 30.0).Found,
         "nothing for what is no folder");
      Synapse.Test_Scratch.Remove (S);
   end No_Newest_Change_Without_Time_Or_Folder;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.System_Files");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Files_Are_Listed_And_Read'Access, "Files are listed and read");
      Register_Routine
        (T, A_Tree_Is_Written_Copied_And_Removed'Access,
         "A tree is written, copied and removed");
      Register_Routine
        (T, A_File_Over_The_Limit_Is_Not_Read'Access,
         "A file over the limit is not read");
      Register_Routine
        (T, The_End_Of_A_File_Of_Any_Size_Is_Read'Access,
         "The end of a file of any size is read");
      Register_Routine
        (T, A_File_Is_Read_From_An_Offset'Access,
         "A file is read from an offset");
      Register_Routine
        (T, A_File_Of_Any_Size_Is_Read_Whole'Access,
         "A file of any size is read whole");
      Register_Routine
        (T, A_File_Far_Larger_Than_The_Stack_Is_Read_Whole'Access,
         "A file far larger than the stack is read whole");
      Register_Routine
        (T, Definitions_Load_From_A_Real_Directory'Access,
         "Definitions load from a real directory");
      Register_Routine
        (T, The_Newest_Change_In_A_Tree'Access,
         "The newest change in a tree");
      Register_Routine
        (T, No_Newest_Change_Without_Time_Or_Folder'Access,
         "No newest change without time or a folder");
   end Register_Tests;

end Synapse.Pipeline.System_Files.Tests;
