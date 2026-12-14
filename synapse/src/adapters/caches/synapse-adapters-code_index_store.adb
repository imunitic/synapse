with Ada.Directories;
with Ada.Exceptions;

with Synapse.Adapters.Atomic_File;
with Synapse.Adapters.File_Bytes;

package body Synapse.Adapters.Code_Index_Store is

   --  Far above any real index: a few hundred bytes a cluster.
   Read_Limit : constant Natural := 64 * 1024 * 1024;

   function Path (Work_Dir : String) return String is
     (Work_Dir & "/_code_index.json");

   function Refresh_Lock (Work_Dir : String) return String is
     (Work_Dir & "/_code_index.lock");

   function Describe_Lock (Work_Dir : String) return String is
     (Work_Dir & "/_code_index.describe.lock");

   function Read (Work_Dir : String) return Read_Outcome is
      File : constant String := Path (Work_Dir);
   begin
      if not Ada.Directories.Exists (File) then
         return (Index => Maybe_Indexes.None, Why => Null_Unbounded_String);
      end if;
      declare
         Text   : constant String := File_Bytes.Read (File, Read_Limit);
         Parsed : constant Core.Code_Index.Index_Results.Result :=
           Core.Code_Index.From_JSON (Text);
      begin
         if Core.Code_Index.Index_Results.Is_Success (Parsed) then
            return
              (Index =>
                 Maybe_Indexes.Of_Value
                   (Core.Code_Index.Index_Results.Value (Parsed)),
               Why   => Null_Unbounded_String);
         end if;
         return
           (Index => Maybe_Indexes.None,
            Why   =>
              "not a code index: "
              & Core.Code_Index.Index_Results.Error (Parsed));
      end;
   exception
      when E : others =>
         return
           (Index => Maybe_Indexes.None,
            Why   =>
              To_Unbounded_String
                ("cannot be read: " & Ada.Exceptions.Exception_Message (E)));
   end Read;

   procedure Write (Work_Dir : String; Index : Core.Code_Index.Index) is
   begin
      Atomic_File.Write (Path (Work_Dir), Core.Code_Index.To_JSON (Index));
   end Write;

end Synapse.Adapters.Code_Index_Store;
