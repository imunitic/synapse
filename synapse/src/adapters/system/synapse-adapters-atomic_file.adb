with Ada.Directories;
with Ada.Streams.Stream_IO;

with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.Replace_File;

package body Synapse.Adapters.Atomic_File is

   --  The directory part of Path, or "" when it has none.
   function Directory_Of (Path : String) return String is
   begin
      return Ada.Directories.Containing_Directory (Path);
   exception
      when others =>
         return "";
   end Directory_Of;

   procedure Write (Path, Bytes : String) is
      Tmp : constant String := Path & ".tmp";
      Dir : constant String := Directory_Of (Path);
   begin
      if Dir /= "" then
         Ada.Directories.Create_Path (Dir);
      end if;
      begin
         File_Bytes.Write (Tmp, Bytes);
         Replace_File.Replace (Tmp, Path);
      exception
         when others =>
            if Ada.Directories.Exists (Tmp) then
               Ada.Directories.Delete_File (Tmp);
            end if;
            raise;
      end;
   end Write;

   procedure Write_Pieces
     (Path    : String;
      Produce : not null access procedure
        (Put : not null access procedure (Bytes : String)))
   is
      use Ada.Streams.Stream_IO;

      Tmp        : constant String := Path & ".tmp";
      Dir        : constant String := Directory_Of (Path);
      Block_Size : constant := 1_024 * 1_024;
      Block      : String (1 .. Block_Size);
      Used       : Natural := 0;
      F          : File_Type;

      procedure Flush is
      begin
         if Used > 0 then
            String'Write (Stream (F), Block (1 .. Used));
            Used := 0;
         end if;
      end Flush;

      procedure Put (Bytes : String) is
      begin
         if Used + Bytes'Length > Block_Size then
            Flush;
         end if;
         if Bytes'Length > Block_Size then
            String'Write (Stream (F), Bytes);
         else
            Block (Used + 1 .. Used + Bytes'Length) := Bytes;
            Used := Used + Bytes'Length;
         end if;
      end Put;
   begin
      if Dir /= "" then
         Ada.Directories.Create_Path (Dir);
      end if;
      begin
         Create (F, Out_File, Tmp);
         Produce (Put'Access);
         Flush;
         Close (F);
         Replace_File.Replace (Tmp, Path);
      exception
         when others =>
            if Is_Open (F) then
               Close (F);
            end if;
            if Ada.Directories.Exists (Tmp) then
               Ada.Directories.Delete_File (Tmp);
            end if;
            raise;
      end;
   end Write_Pieces;

end Synapse.Adapters.Atomic_File;
