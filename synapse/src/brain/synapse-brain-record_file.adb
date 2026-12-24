with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with GNAT.OS_Lib;

with Synapse.Adapters.Dir_Lock;

package body Synapse.Brain.Record_File is

   package OS renames GNAT.OS_Lib;

   use type OS.File_Descriptor;

   LF : constant String := [1 => Character'Val (10)];

   On_Windows : constant Boolean := OS.Directory_Separator = '\';

   --  A batch is written in well under a second.
   Lock_Stale_After : constant Duration := 10.0;
   Lock_Tries       : constant := 10;

   --  Appends Content with one write. Whether all of it was written.
   function Write_Once (Path, Content : String) return Boolean is
      File    : constant OS.File_Descriptor :=
        OS.Open_Append (Path, OS.Binary);
      Written : Integer;
      Closed  : Boolean;
   begin
      if File = OS.Invalid_FD then
         return False;
      end if;
      Written := OS.Write (File, Content'Address, Content'Length);
      OS.Close (File, Closed);
      return Closed and then Written = Content'Length;
   end Write_Once;

   function Append
     (Path : String; Items : Entries.Entry_Vectors.Vector) return Boolean
   is
      use Ada.Strings.Unbounded;
      Batch : Unbounded_String := To_Unbounded_String (LF);
      Lock  : Adapters.Dir_Lock.Lock;
   begin
      if Items.Is_Empty then
         return True;
      end if;
      for E of Items loop
         Append (Batch, Entries.To_Line (E) & LF);
      end loop;
      if On_Windows then
         Adapters.Dir_Lock.Acquire_With_Retry
           (Ada.Directories.Containing_Directory (Path) & "/record.lock",
            Lock_Stale_After, Lock_Tries, Lock);
         if not Adapters.Dir_Lock.Held (Lock) then
            return False;
         end if;
      end if;
      return Write_Once (Path, To_String (Batch));
   exception
      when others =>
         return False;
   end Append;

   --  The bytes of the file from Offset on; empty when there are none or the
   --  file cannot be read.
   function Tail (Path : String; Offset : Natural) return String is
      File : constant OS.File_Descriptor := OS.Open_Read (Path, OS.Binary);
      Last : Natural := 0;
      Got  : Integer;
   begin
      if File = OS.Invalid_FD then
         return "";
      end if;
      --  Built in place: a long record would not fit the stack.
      return Result : String
        (1 .. Integer
                (Long_Integer'Max
                   (OS.File_Length (File) - Long_Integer (Offset), 0)))
      do
         OS.Lseek (File, Long_Integer (Offset), OS.Seek_Set);
         while Last < Result'Last loop
            Got :=
              OS.Read
                (File, Result (Last + 1)'Address, Result'Last - Last);
            exit when Got <= 0;
            Last := Last + Got;
         end loop;
         OS.Close (File);
         --  What could not be read is a line without its end.
         Result (Last + 1 .. Result'Last) := [others => ' '];
      end return;
   end Tail;

   procedure Read_From
     (Path   : String;
      Offset : Natural;
      Items  : out Entries.Entry_Vectors.Vector;
      Next   : out Natural)
   is
      Text  : constant String := Tail (Path, Offset);
      First : Positive := Text'First;
      Stop  : Natural;
   begin
      Items.Clear;
      while First <= Text'Last loop
         Stop := Ada.Strings.Fixed.Index (Text, LF, First);
         exit when Stop = 0;
         if Stop > First then
            declare
               E : constant Entries.Maybe_Item :=
                 Entries.From_Line (Text (First .. Stop - 1));
            begin
               if E.Found then
                  Items.Append (E.Value);
               end if;
            end;
         end if;
         First := Stop + 1;
      end loop;
      Next := Offset + (First - Text'First);
   end Read_From;

end Synapse.Brain.Record_File;
