with AUnit.Assertions;

with Ada.Directories;
with Ada.Strings.Unbounded;

with Synapse.Adapters.File_Bytes;
with Synapse.Test_Scratch;

package body Synapse.Brain.Record_File.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Test_Scratch;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  One entry for each target given.
   function Uses (First : String; Second : String := "")
     return Entries.Entry_Vectors.Vector
   is
      Result : Entries.Entry_Vectors.Vector;
      E      : Entries.Item (Entries.Used);
   begin
      E.Target := To_Unbounded_String (First);
      Result.Append (E);
      if Second /= "" then
         E.Target := To_Unbounded_String (Second);
         Result.Append (E);
      end if;
      return Result;
   end Uses;

   --  The targets of Items, each followed by a space.
   function Targets (Items : Entries.Entry_Vectors.Vector) return String is
      Result : Unbounded_String;
   begin
      for E of Items loop
         Append (Result, E.Target & " ");
      end loop;
      return To_String (Result);
   end Targets;

   procedure Check_Read
     (File     : String;
      Offset   : Natural;
      Expected : String;
      Next     : out Natural)
   is
      Items : Entries.Entry_Vectors.Vector;
   begin
      Read_From (File, Offset, Items, Next);
      Assert
        (Targets (Items) = Expected,
         "from" & Offset'Image & " got: " & Targets (Items));
   end Check_Read;

   procedure Append_And_Read_From_An_Offset (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      File : constant String  := Path (Dir, "record.jsonl");
      Next : Natural;
      Rest : Natural;
   begin
      Assert (Append (File, Uses ("a", "b")), "the first batch");
      Check_Read (File, 0, "a b ", Next);
      Assert
        (Next = Natural (Ada.Directories.Size (File)), "read to the end");
      Assert (Append (File, Uses ("c")), "the second batch");
      Check_Read (File, Next, "c ", Rest);
      Check_Read (File, 0, "a b c ", Next);
      Assert (Next = Rest, "the same end from both offsets");
      Check_Read (File, Next, "", Rest);
      Assert (Next = Rest, "nothing new");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Append_And_Read_From_An_Offset;

   procedure A_Cut_Off_Line_Is_All_That_Is_Lost
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      File  : constant String  := Path (Dir, "record.jsonl");
      Whole : constant String  :=
        LF & Entries.To_Line (Uses ("a").First_Element) & LF;
      Next  : Natural;
   begin
      Adapters.File_Bytes.Write (File, Whole & "{""kind"":""used"",""ta");
      Check_Read (File, 0, "a ", Next);
      Assert (Next = Whole'Length, "the cut-off line is not passed");
      Assert (Append (File, Uses ("b", "c")), "a new batch");
      Check_Read (File, Next, "b c ", Next);
      Check_Read (File, 0, "a b c ", Next);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Cut_Off_Line_Is_All_That_Is_Lost;

   procedure A_Line_That_Is_No_Entry_Is_Skipped
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      File : constant String  := Path (Dir, "record.jsonl");
      Next : Natural;
   begin
      Adapters.File_Bytes.Write
        (File, "{""kind"":""dreamt""}" & LF & "no json" & LF);
      Assert (Append (File, Uses ("a")), "a batch");
      Check_Read (File, 0, "a ", Next);
      Assert
        (Next = Natural (Ada.Directories.Size (File)), "read to the end");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Line_That_Is_No_Entry_Is_Skipped;

   procedure Nothing_To_Append_Or_Read (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      File : constant String  := Path (Dir, "record.jsonl");
      Next : Natural;
   begin
      Assert (Append (File, Entries.Entry_Vectors.Empty_Vector), "no items");
      Assert (not Ada.Directories.Exists (File), "no file for no items");
      Check_Read (File, 0, "", Next);
      Assert (Next = 0, "a missing file");
      Assert (Append (File, Uses ("a")), "a batch");
      Check_Read (File, 5_000, "", Next);
      Assert (Next = 5_000, "an offset past the end");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Nothing_To_Append_Or_Read;

   procedure A_Path_That_Cannot_Be_Written (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
   begin
      Assert
        (not Append (Path (Dir, "missing/record.jsonl"), Uses ("a")),
         "no folder");
      Assert (not Append (Path (Dir), Uses ("a")), "a folder itself");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Path_That_Cannot_Be_Written;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Record_File");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Append_And_Read_From_An_Offset'Access,
         "Append and read from an offset");
      Register_Routine
        (T, A_Cut_Off_Line_Is_All_That_Is_Lost'Access,
         "A cut off line is all that is lost");
      Register_Routine
        (T, A_Line_That_Is_No_Entry_Is_Skipped'Access,
         "A line that is no entry is skipped");
      Register_Routine
        (T, Nothing_To_Append_Or_Read'Access, "Nothing to append or read");
      Register_Routine
        (T, A_Path_That_Cannot_Be_Written'Access,
         "A path that cannot be written");
   end Register_Tests;

end Synapse.Brain.Record_File.Tests;
