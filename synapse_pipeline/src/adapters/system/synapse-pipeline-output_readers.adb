with Ada.Streams;

package body Synapse.Pipeline.Output_Readers is

   use Ada.Strings.Unbounded;

   package IO renames Ada.Streams.Stream_IO;

   use type Ada.Streams.Stream_Element_Offset;
   use type IO.Count;

   --  How much is read from the file at once.
   Block_Size : constant := 16 * 1024;

   function Reading (Path : String; Skipped : Natural) return Output_Reader is
     (Path => To_Unbounded_String (Path), Done => IO.Count (Skipped));

   --  Takes what the file holds past R.Done, up to the size it has now.
   procedure Take_New
     (R : in out Output_Reader; Written : in out Unbounded_String)
   is
      File : IO.File_Type;
   begin
      --  Shared: the program is writing to it.
      IO.Open
        (File, IO.In_File, To_String (R.Path), Form => "shared=yes");
      declare
         Size  : constant IO.Count := IO.Size (File);
         Block : Ada.Streams.Stream_Element_Array (1 .. Block_Size);
         Last  : Ada.Streams.Stream_Element_Offset;
      begin
         if Size > R.Done then
            IO.Set_Index (File, R.Done + 1);
         end if;
         while R.Done < Size loop
            IO.Read
              (File,
               Block
                 (1 .. Ada.Streams.Stream_Element_Offset
                         (IO.Count'Min (Block_Size, Size - R.Done))),
               Last);
            exit when Last < 1;
            declare
               Text : String (1 .. Natural (Last));
            begin
               for I in Text'Range loop
                  Text (I) :=
                    Character'Val
                      (Block (Ada.Streams.Stream_Element_Offset (I)));
               end loop;
               Append (Written, Text);
            end;
            R.Done := R.Done + IO.Count (Last);
         end loop;
      end;
      IO.Close (File);
   exception
      when others =>
         if IO.Is_Open (File) then
            IO.Close (File);
         end if;
   end Take_New;

   procedure Show
     (R        : in out Output_Reader;
      Watcher  : in out Session_Process.Watcher'Class;
      Pid      : Natural;
      Said     : out Session_Process.Verdict;
      Only_New : Boolean := False)
   is
      Written : Unbounded_String;
   begin
      Said := Session_Process.Go_On;
      Take_New (R, Written);
      if Only_New and then Length (Written) = 0 then
         return;
      end if;
      Said := Watcher.Look (Pid, To_String (Written));
   exception
      when others =>
         Said := Session_Process.Go_On;
   end Show;

end Synapse.Pipeline.Output_Readers;
