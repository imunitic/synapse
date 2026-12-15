with Ada.Directories;
with Ada.Exceptions;

with Synapse.Adapters.Atomic_File;
with Synapse.Adapters.File_Bytes;
with Synapse.Core.Decimal_Image;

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

   LF : constant Character := Character'Val (10);

   function Stamp_Path (Work_Dir : String) return String is
     (Work_Dir & "/_code_index.head");

   procedure Write
     (Work_Dir : String; Index : Core.Code_Index.Index; Built : String) is
   begin
      Atomic_File.Write (Path (Work_Dir), Core.Code_Index.To_JSON (Index));
      Atomic_File.Write
        (Stamp_Path (Work_Dir),
         To_String (Index.Branch) & LF & To_String (Index.Head) & LF
         & To_String (Index.Root) & LF & Built & LF
         & Core.Decimal_Image.Image (Integer (Index.Clusters.Length)) & LF
         & Core.Decimal_Image.Image (Integer (Index.Areas.Length)) & LF);
   end Write;

   Stamp_Lines : constant := 6;

   --  The value of a line of decimal digits; -1 when it is empty, holds
   --  anything else or is too long to be a count.
   function Count (Line : String) return Integer is
   begin
      if Line'Length = 0 or else Line'Length > 9 then
         return -1;
      end if;
      for C of Line loop
         if C not in '0' .. '9' then
            return -1;
         end if;
      end loop;
      return Integer'Value (Line);
   end Count;

   function Read_Stamp (Work_Dir : String) return Stamp is
      File : constant String := Stamp_Path (Work_Dir);
   begin
      if not Ada.Directories.Exists (File) then
         return (others => <>);
      end if;
      declare
         Text  : constant String := File_Bytes.Read (File, 4_096);
         --  Ends (K) is the position of the line feed that ends line K.
         Ends  : array (1 .. Stamp_Lines) of Natural := [others => 0];
         Lines : Natural := 0;
      begin
         for I in Text'Range loop
            if Text (I) = LF then
               if Lines = Stamp_Lines then
                  return (others => <>);
               end if;
               Lines := Lines + 1;
               Ends (Lines) := I;
            end if;
         end loop;
         if Lines /= Stamp_Lines or else Ends (Stamp_Lines) /= Text'Last then
            return (others => <>);
         end if;
         declare
            function Line (K : Positive) return String is
              (Text ((if K = 1 then Text'First else Ends (K - 1) + 1)
                     .. Ends (K) - 1));
            Clusters : constant Integer := Count (Line (5));
            Areas    : constant Integer := Count (Line (6));
         begin
            if Clusters < 0 or else Areas < 0 then
               return (others => <>);
            end if;
            return
              (Found    => True,
               Branch   => To_Unbounded_String (Line (1)),
               Head     => To_Unbounded_String (Line (2)),
               Root     => To_Unbounded_String (Line (3)),
               Built    => To_Unbounded_String (Line (4)),
               Clusters => Clusters,
               Areas    => Areas);
         end;
      end;
   exception
      when others =>
         return (others => <>);
   end Read_Stamp;

end Synapse.Adapters.Code_Index_Store;
