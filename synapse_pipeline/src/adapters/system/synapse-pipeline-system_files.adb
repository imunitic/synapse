with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded;

package body Synapse.Pipeline.System_Files is

   package Dirs renames Ada.Directories;

   use type Dirs.File_Kind;

   overriding
   function Is_Directory (F : System_Files; Path : String) return Boolean is
      pragma Unreferenced (F);
   begin
      return Path /= "" and then Dirs.Exists (Path)
        and then Dirs.Kind (Path) = Dirs.Directory;
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         return False;
   end Is_Directory;

   overriding
   function Is_File (F : System_Files; Path : String) return Boolean is
      pragma Unreferenced (F);
   begin
      return Path /= "" and then Dirs.Exists (Path)
        and then Dirs.Kind (Path) = Dirs.Ordinary_File;
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         return False;
   end Is_File;

   overriding
   function List
     (F : System_Files; Directory, Extension : String)
      return Synapse.Core.Text_Lists.Vector
   is
      Names  : Synapse.Core.Text_Lists.Sets.Set;
      Result : Synapse.Core.Text_Lists.Vector;
      Search : Dirs.Search_Type;
      Item   : Dirs.Directory_Entry_Type;
   begin
      if not Is_Directory (F, Directory) then
         return Result;
      end if;
      Dirs.Start_Search
        (Search, Directory, "", [Dirs.Ordinary_File => True, others => False]);
      while Dirs.More_Entries (Search) loop
         Dirs.Get_Next_Entry (Search, Item);
         declare
            Name : constant String := Dirs.Simple_Name (Item);
         begin
            if Name'Length >= Extension'Length
              and then Name (Name'Last - Extension'Length + 1 .. Name'Last) =
                       Extension
            then
               Names.Include (Name);
            end if;
         end;
      end loop;
      Dirs.End_Search (Search);
      for Name of Names loop
         Result.Append (Ada.Strings.Unbounded.To_Unbounded_String (Name));
      end loop;
      return Result;
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         return Result;
   end List;

   overriding
   function Current_Directory (F : System_Files) return String is
      pragma Unreferenced (F);
   begin
      return Dirs.Current_Directory;
   end Current_Directory;

   overriding
   function Read
     (F : System_Files; Path : String) return File_System.Maybe_Content
   is
      File : Ada.Streams.Stream_IO.File_Type;
   begin
      if not Is_File (F, Path) then
         return (Found => False);
      end if;
      Ada.Streams.Stream_IO.Open
        (File, Ada.Streams.Stream_IO.In_File, Path);
      declare
         Size : constant Natural :=
           Natural (Ada.Streams.Stream_IO.Size (File));
      begin
         if Size > File_System.Max_File_Size then
            Ada.Streams.Stream_IO.Close (File);
            return (Found => False);
         end if;
         declare
            Text : String (1 .. Size);
         begin
            String'Read (Ada.Streams.Stream_IO.Stream (File), Text);
            Ada.Streams.Stream_IO.Close (File);
            return (Found => True, Value =>
                      Ada.Strings.Unbounded.To_Unbounded_String (Text));
         end;
      end;
   exception
      when others =>
         if Ada.Streams.Stream_IO.Is_Open (File) then
            Ada.Streams.Stream_IO.Close (File);
         end if;
         return (Found => False);
   end Read;

   overriding
   function Read_All
     (F : System_Files; Path : String) return File_System.Maybe_Content is
     (Read_From (F, Path, 0));

   overriding
   function Read_From
     (F : System_Files; Path : String; Offset : Natural)
      return File_System.Maybe_Content
   is
      File : Ada.Streams.Stream_IO.File_Type;
   begin
      if not Is_File (F, Path) then
         return (Found => False);
      end if;
      Ada.Streams.Stream_IO.Open
        (File, Ada.Streams.Stream_IO.In_File, Path);
      declare
         use type Ada.Streams.Stream_IO.Count;
         Chunk_Size : constant := 65_536;
         Size       : constant Ada.Streams.Stream_IO.Count :=
           Ada.Streams.Stream_IO.Size (File);
         Skipped    : constant Ada.Streams.Stream_IO.Count :=
           Ada.Streams.Stream_IO.Count (Offset);
         Remaining  : Ada.Streams.Stream_IO.Count :=
           (if Size > Skipped then Size - Skipped else 0);
         Result     : Ada.Strings.Unbounded.Unbounded_String;
      begin
         if Remaining > 0 then
            Ada.Streams.Stream_IO.Set_Index (File, Skipped + 1);
         end if;
         while Remaining > 0 loop
            declare
               Length : constant Natural :=
                 Natural'Min (Chunk_Size, Natural (Remaining));
               Text   : String (1 .. Length);
            begin
               String'Read (Ada.Streams.Stream_IO.Stream (File), Text);
               Ada.Strings.Unbounded.Append (Result, Text);
               Remaining := Remaining - Ada.Streams.Stream_IO.Count (Length);
            end;
         end loop;
         Ada.Streams.Stream_IO.Close (File);
         return (Found => True, Value => Result);
      end;
   exception
      when others =>
         if Ada.Streams.Stream_IO.Is_Open (File) then
            Ada.Streams.Stream_IO.Close (File);
         end if;
         return (Found => False);
   end Read_From;

   overriding
   function Read_End
     (F : System_Files; Path : String; Maximum : Positive)
      return File_System.Maybe_Content
   is
      File : Ada.Streams.Stream_IO.File_Type;
   begin
      if not Is_File (F, Path) then
         return (Found => False);
      end if;
      Ada.Streams.Stream_IO.Open
        (File, Ada.Streams.Stream_IO.In_File, Path);
      declare
         Size  : constant Natural :=
           Natural (Ada.Streams.Stream_IO.Size (File));
         Count : constant Natural := Natural'Min (Size, Maximum);
         Text  : String (1 .. Count);
      begin
         Ada.Streams.Stream_IO.Set_Index
           (File, Ada.Streams.Stream_IO.Positive_Count (Size - Count + 1));
         String'Read (Ada.Streams.Stream_IO.Stream (File), Text);
         Ada.Streams.Stream_IO.Close (File);
         return (Found => True, Value =>
                   Ada.Strings.Unbounded.To_Unbounded_String (Text));
      end;
   exception
      when others =>
         if Ada.Streams.Stream_IO.Is_Open (File) then
            Ada.Streams.Stream_IO.Close (File);
         end if;
         return (Found => False);
   end Read_End;

   overriding
   function Subdirectories
     (F : System_Files; Directory : String)
      return Synapse.Core.Text_Lists.Vector
   is
      Names  : Synapse.Core.Text_Lists.Sets.Set;
      Result : Synapse.Core.Text_Lists.Vector;
      Search : Dirs.Search_Type;
      Item   : Dirs.Directory_Entry_Type;
   begin
      if not Is_Directory (F, Directory) then
         return Result;
      end if;
      Dirs.Start_Search
        (Search, Directory, "", [Dirs.Directory => True, others => False]);
      while Dirs.More_Entries (Search) loop
         Dirs.Get_Next_Entry (Search, Item);
         declare
            Name : constant String := Dirs.Simple_Name (Item);
         begin
            if Name not in "." | ".." then
               Names.Include (Name);
            end if;
         end;
      end loop;
      Dirs.End_Search (Search);
      for Name of Names loop
         Result.Append (Ada.Strings.Unbounded.To_Unbounded_String (Name));
      end loop;
      return Result;
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         return Result;
   end Subdirectories;

   overriding
   procedure Write
     (F : in out System_Files; Path, Text : String; Done : out Boolean)
   is
      pragma Unreferenced (F);
      File : Ada.Streams.Stream_IO.File_Type;
   begin
      Done := False;
      Dirs.Create_Path (Dirs.Containing_Directory (Path));
      Ada.Streams.Stream_IO.Create
        (File, Ada.Streams.Stream_IO.Out_File, Path);
      String'Write (Ada.Streams.Stream_IO.Stream (File), Text);
      Ada.Streams.Stream_IO.Close (File);
      Done := True;
   exception
      when others =>
         if Ada.Streams.Stream_IO.Is_Open (File) then
            Ada.Streams.Stream_IO.Close (File);
         end if;
         Done := False;
   end Write;

   overriding
   procedure Remove_Tree (F : in out System_Files; Path : String) is
   begin
      if Path = "" or else not Dirs.Exists (Path) then
         return;
      end if;
      if Is_Directory (F, Path) then
         Dirs.Delete_Tree (Path);
      else
         Dirs.Delete_File (Path);
      end if;
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         null;
   end Remove_Tree;

   --  Copies what is in the directory From into the directory To, which
   --  exists, one entry at a time, and the directories among them whole.
   procedure Copy_Into (F : in out System_Files; From, To : String) is
      Search : Dirs.Search_Type;
      Item   : Dirs.Directory_Entry_Type;
      Names  : Synapse.Core.Text_Lists.Sets.Set;
   begin
      Dirs.Start_Search
        (Search, From, "",
         [Dirs.Ordinary_File | Dirs.Directory => True, others => False]);
      while Dirs.More_Entries (Search) loop
         Dirs.Get_Next_Entry (Search, Item);
         if Dirs.Simple_Name (Item) not in "." | ".." then
            Names.Include (Dirs.Simple_Name (Item));
         end if;
      end loop;
      Dirs.End_Search (Search);
      for Name of Names loop
         declare
            Source : constant String := Dirs.Compose (From, Name);
            Target : constant String := Dirs.Compose (To, Name);
         begin
            if Is_Directory (F, Source) then
               Dirs.Create_Directory (Target);
               Copy_Into (F, Source, Target);
            else
               Dirs.Copy_File (Source, Target);
            end if;
         end;
      end loop;
   end Copy_Into;

   overriding
   procedure Replace_Tree
     (F : in out System_Files; Source, Destination : String;
      Done : out Boolean) is
   begin
      Done := False;
      if not Is_Directory (F, Source) or else Destination = "" then
         return;
      end if;
      Remove_Tree (F, Destination);
      Dirs.Create_Path (Destination);
      Copy_Into (F, Source, Destination);
      Done := True;
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error
         | Ada.Directories.Status_Error =>
         Done := False;
   end Replace_Tree;

end Synapse.Pipeline.System_Files;
