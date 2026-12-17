with Ada.Directories;
with Ada.Streams.Stream_IO;

with GNAT.OS_Lib;

with Synapse.Pipeline.File_Replacement;
with Synapse.Pipeline.Private_Access;

package body Synapse.Pipeline.Disk_Registry is

   package Dirs renames Ada.Directories;
   package Streams renames Ada.Streams.Stream_IO;

   use Ada.Strings.Unbounded;
   use type Dirs.File_Kind;

   LF : constant Character := Character'Val (10);

   Summary_Name : constant String := "execution.json";
   Events_Name  : constant String := "events.jsonl";
   Name_Name    : constant String := "name";
   Waiting_Name : constant String := "waiting.json";
   Reply_Name   : constant String := "reply.json";
   Pause_Name   : constant String := "pause.json";
   Lock_Name    : constant String := "run.lock";
   Description_Name : constant String := "description.json";
   Definitions  : constant String := "definitions";
   Transcripts  : constant String := "transcripts";
   Patches      : constant String := "patches";
   Outputs      : constant String := "outputs";

   --  The most a summary or an event history is read back as.
   Largest_Read : constant := 16 * 1024 * 1024;

   --  A file can be larger than the stack, so it is read in pieces of at most
   --  this many bytes and collected on the heap.
   subtype Piece_Length is Natural range 0 .. 65_536;

   overriding
   procedure Open (R : in out Disk_Registry; Work_Directory : String) is
   begin
      R.Root := To_Unbounded_String (Work_Directory & "/pipelines");
   end Open;

   --  A name that stays inside the directory it is given in.
   function Is_Plain (Name : String) return Boolean is
     (Name'Length > 0 and then Name (Name'First) /= '.'
      and then (for all C of Name => C not in '/' | '\' | ':'));

   function Directory_Of (R : Disk_Registry; Id : String) return String is
     (To_String (R.Root) & "/" & Id);

   function Is_Directory (Path : String) return Boolean is
   begin
      return Dirs.Exists (Path) and then Dirs.Kind (Path) = Dirs.Directory;
   exception
      when others =>
         return False;
   end Is_Directory;

   function Is_File (Path : String) return Boolean is
   begin
      return Dirs.Exists (Path) and then Dirs.Kind (Path) = Dirs.Ordinary_File;
   exception
      when others =>
         return False;
   end Is_File;

   --  Writes Content beside Path and renames it over Path, so a reader sees
   --  the old file or the new one.
   function Write_Whole (Path, Content : String) return Boolean is
      Temporary : constant String := Path & ".tmp";
      File      : Streams.File_Type;
      Renamed   : Boolean;
   begin
      Streams.Create (File, Streams.Out_File, Temporary);
      String'Write (Streams.Stream (File), Content);
      Streams.Close (File);
      File_Replacement.Replace (Temporary, Path, Renamed);
      if not Renamed then
         Dirs.Delete_File (Temporary);
      end if;
      return Renamed;
   exception
      when others =>
         if Streams.Is_Open (File) then
            Streams.Close (File);
         end if;
         begin
            if Is_File (Temporary) then
               Dirs.Delete_File (Temporary);
            end if;
         exception
            when others =>
               null;
         end;
         return False;
   end Write_Whole;

   function Read_Text (Path : String) return Registry_Store.Maybe_Content is
      File : Streams.File_Type;
   begin
      if not Is_File (Path) then
         return (Found => False);
      end if;
      Streams.Open (File, Streams.In_File, Path);
      declare
         Size : constant Natural := Natural (Streams.Size (File));
      begin
         if Size > Largest_Read then
            Streams.Close (File);
            return (Found => False);
         end if;
         declare
            Text : Unbounded_String;
         begin
            while Length (Text) < Size loop
               declare
                  Count : constant Piece_Length :=
                    Natural'Min (Size - Length (Text), Piece_Length'Last);
                  Piece : String (1 .. Count);
               begin
                  String'Read (Streams.Stream (File), Piece);
                  Append (Text, Piece);
               end;
            end loop;
            Streams.Close (File);
            return (Found => True, Value => Text);
         end;
      end;
   exception
      when others =>
         if Streams.Is_Open (File) then
            Streams.Close (File);
         end if;
         return (Found => False);
   end Read_Text;

   --  The names of what is directly in Directory, of the Kind given.
   function Names_In
     (Directory : String; Kind : Dirs.File_Kind)
      return Synapse.Core.Text_Lists.Vector
   is
      Names  : Synapse.Core.Text_Lists.Sets.Set;
      Result : Synapse.Core.Text_Lists.Vector;
      Search : Dirs.Search_Type;
      Item   : Dirs.Directory_Entry_Type;
      Filter : Dirs.Filter_Type := [others => False];
   begin
      if not Is_Directory (Directory) then
         return Result;
      end if;
      Filter (Kind) := True;
      Dirs.Start_Search (Search, Directory, "", Filter);
      while Dirs.More_Entries (Search) loop
         Dirs.Get_Next_Entry (Search, Item);
         declare
            Name : constant String := Dirs.Simple_Name (Item);
         begin
            if Name /= "." and then Name /= ".." then
               Names.Include (Name);
            end if;
         end;
      end loop;
      Dirs.End_Search (Search);
      for Name of Names loop
         Result.Append (To_Unbounded_String (Name));
      end loop;
      return Result;
   exception
      when others =>
         return Result;
   end Names_In;

   overriding
   function Create
     (R : in out Disk_Registry; Id : String)
      return Registry_Store.Create_Result
   is
      Dir : constant String := Directory_Of (R, Id);
   begin
      if not Is_Plain (Id) then
         return Registry_Store.Failed;
      end if;
      Dirs.Create_Path (To_String (R.Root));
      Private_Access.Directory (To_String (R.Root));
      Dirs.Create_Directory (Dir);
      Private_Access.Directory (Dir);
      return Registry_Store.Created;
   exception
      when others =>
         return (if Dirs.Exists (Dir) then Registry_Store.Already_Exists
              else Registry_Store.Failed);
   end Create;

   --  How often a lock is tried, and the time between two tries: a second in
   --  all.
   Hold_Tries : constant := 21;
   Hold_Pause : constant Duration := 0.050;

   procedure Let_Go (L : in out Held_Locks; Id : String) is
      Place : Lock_Maps.Cursor := L.Items.Find (Id);
      Item  : File_Locks.Lock;
   begin
      if Lock_Maps.Has_Element (Place) then
         Item := Lock_Maps.Element (Place);
         File_Locks.Let_Go (Item);
         L.Items.Delete (Place);
      end if;
   end Let_Go;

   overriding
   procedure Finalize (L : in out Held_Locks) is
   begin
      while not L.Items.Is_Empty loop
         Let_Go (L, L.Items.First_Key);
      end loop;
   end Finalize;

   overriding
   function Hold
     (R : in out Disk_Registry; Id : String)
      return Registry_Store.Hold_Result
   is
      Dir    : constant String := Directory_Of (R, Id);
      Item   : File_Locks.Lock;
      Result : File_Locks.Take_Result;
   begin
      if not Is_Plain (Id) or else not Is_Directory (Dir) then
         return Registry_Store.Failed;
      elsif R.Locks.Items.Contains (Id) then
         return Registry_Store.Held;
      end if;
      for Try in 1 .. Hold_Tries loop
         File_Locks.Take (Dir & "/" & Lock_Name, Item, Result);
         case Result is
            when File_Locks.Locked =>
               R.Locks.Items.Insert (Id, Item);
               return Registry_Store.Held;

            when File_Locks.Failed =>
               return Registry_Store.Failed;

            when File_Locks.In_Use =>
               if Try < Hold_Tries then
                  delay Hold_Pause;
               end if;
         end case;
      end loop;
      return Registry_Store.Taken;
   end Hold;

   overriding
   function Replace_Summary
     (R : in out Disk_Registry; Id, Content : String) return Boolean
   is
      Dir : constant String := Directory_Of (R, Id);
   begin
      return Is_Plain (Id) and then Is_Directory (Dir)
        and then Write_Whole (Dir & "/" & Summary_Name, Content);
   end Replace_Summary;

   overriding
   function Append_Event
     (R : in out Disk_Registry; Id, Line : String) return Boolean
   is
      Dir  : constant String := Directory_Of (R, Id);
      Path : constant String := Dir & "/" & Events_Name;
      File : Streams.File_Type;
   begin
      if not Is_Plain (Id) or else not Is_Directory (Dir) then
         return False;
      end if;
      if Is_File (Path) then
         Streams.Open (File, Streams.Append_File, Path);
      else
         Streams.Create (File, Streams.Out_File, Path);
      end if;
      String'Write (Streams.Stream (File), Line & LF);
      Streams.Close (File);
      return True;
   exception
      when others =>
         if Streams.Is_Open (File) then
            Streams.Close (File);
         end if;
         return False;
   end Append_Event;

   overriding
   function Write_Transcript
     (R : in out Disk_Registry; Id, Name, Content : String) return Boolean
   is
      Dir : constant String := Directory_Of (R, Id);
   begin
      if not Is_Plain (Id) or else not Is_Plain (Name)
        or else not Is_Directory (Dir)
      then
         return False;
      end if;
      if not Is_Directory (Dir & "/" & Transcripts) then
         Dirs.Create_Directory (Dir & "/" & Transcripts);
      end if;
      return Write_Whole (Dir & "/" & Transcripts & "/" & Name, Content);
   exception
      when others =>
         return False;
   end Write_Transcript;

   overriding
   function Append_Transcript
     (R : in out Disk_Registry; Id, Name, Content : String) return Boolean
   is
      Dir  : constant String := Directory_Of (R, Id);
      Path : constant String := Dir & "/" & Transcripts & "/" & Name;
      File : Streams.File_Type;
   begin
      if not Is_Plain (Id) or else not Is_Plain (Name)
        or else not Is_Directory (Dir)
      then
         return False;
      end if;
      if not Is_Directory (Dir & "/" & Transcripts) then
         Dirs.Create_Directory (Dir & "/" & Transcripts);
      end if;
      if Is_File (Path) then
         Streams.Open (File, Streams.Append_File, Path);
      else
         Streams.Create (File, Streams.Out_File, Path);
      end if;
      String'Write (Streams.Stream (File), Content);
      Streams.Close (File);
      return True;
   exception
      when others =>
         if Streams.Is_Open (File) then
            Streams.Close (File);
         end if;
         return False;
   end Append_Transcript;

   overriding
   function Write_Patch
     (R : in out Disk_Registry; Id, Name, Content : String) return Boolean
   is
      Dir : constant String := Directory_Of (R, Id);
   begin
      if not Is_Plain (Id) or else not Is_Plain (Name)
        or else not Is_Directory (Dir)
      then
         return False;
      end if;
      if not Is_Directory (Dir & "/" & Patches) then
         Dirs.Create_Directory (Dir & "/" & Patches);
      end if;
      return Write_Whole (Dir & "/" & Patches & "/" & Name, Content);
   exception
      when others =>
         return False;
   end Write_Patch;

   overriding
   function Write_Output
     (R : in out Disk_Registry; Id, Name, Content : String) return Boolean
   is
      Dir : constant String := Directory_Of (R, Id);
   begin
      if not Is_Plain (Id) or else not Is_Plain (Name)
        or else not Is_Directory (Dir)
      then
         return False;
      end if;
      if not Is_Directory (Dir & "/" & Outputs) then
         Dirs.Create_Directory (Dir & "/" & Outputs);
      end if;
      return Write_Whole (Dir & "/" & Outputs & "/" & Name, Content);
   exception
      when others =>
         return False;
   end Write_Output;

   overriding
   function Write_Description
     (R : in out Disk_Registry; Id, Content : String) return Boolean
   is
      Dir : constant String := Directory_Of (R, Id);
   begin
      return Is_Plain (Id) and then Is_Directory (Dir)
        and then Write_Whole (Dir & "/" & Description_Name, Content);
   end Write_Description;

   overriding
   function Write_Definition
     (R : in out Disk_Registry; Id, Path, Content : String) return Boolean
   is
      Dir   : constant String := Directory_Of (R, Id);
      Base  : constant String := Dir & "/" & Definitions;
      Slash : Natural := 0;
   begin
      if not Is_Plain (Id) or else not Registry_Store.Is_Plain_Path (Path)
        or else not Is_Directory (Dir)
      then
         return False;
      end if;
      for I in reverse Path'Range loop
         if Path (I) = '/' then
            Slash := I;
            exit;
         end if;
      end loop;
      Dirs.Create_Path
        (if Slash = 0 then Base
         else Base & "/" & Path (Path'First .. Slash - 1));
      return Write_Whole (Base & "/" & Path, Content);
   exception
      when others =>
         return False;
   end Write_Definition;

   overriding
   function Replace_Name
     (R : in out Disk_Registry; Id, Content : String) return Boolean
   is
      Dir  : constant String := Directory_Of (R, Id);
      Path : constant String := Dir & "/" & Name_Name;
   begin
      if not Is_Plain (Id) or else not Is_Directory (Dir) then
         return False;
      elsif Content'Length > 0 then
         return Write_Whole (Path, Content);
      end if;
      if Dirs.Exists (Path) then
         Dirs.Delete_File (Path);
      end if;
      return not Dirs.Exists (Path);
   exception
      when others =>
         return False;
   end Replace_Name;

   --  Replaces the file called Name in the directory of Id with Content,
   --  whole.
   function Replace_File
     (R : Disk_Registry; Id, Name, Content : String) return Boolean
   is
      Dir : constant String := Directory_Of (R, Id);
   begin
      return Is_Plain (Id) and then Is_Directory (Dir)
        and then Write_Whole (Dir & "/" & Name, Content);
   end Replace_File;

   --  Deletes the file called Name in the directory of Id. True when it is
   --  gone, which includes when it was never there.
   function Remove_File (R : Disk_Registry; Id, Name : String) return Boolean
   is
      Path : constant String := Directory_Of (R, Id) & "/" & Name;
   begin
      if not Is_Plain (Id) then
         return False;
      end if;
      if Dirs.Exists (Path) then
         Dirs.Delete_File (Path);
      end if;
      return not Dirs.Exists (Path);
   exception
      when others =>
         return False;
   end Remove_File;

   overriding
   function Replace_Waiting
     (R : in out Disk_Registry; Id, Content : String) return Boolean is
     (Replace_File (R, Id, Waiting_Name, Content));

   overriding
   function Remove_Waiting
     (R : in out Disk_Registry; Id : String) return Boolean is
     (Remove_File (R, Id, Waiting_Name));

   overriding
   function Replace_Reply
     (R : in out Disk_Registry; Id, Content : String) return Boolean is
     (Replace_File (R, Id, Reply_Name, Content));

   --  Writes Content as the file called Name in the directory of Id, only
   --  when there is none: the file is created exclusively, so of two writers
   --  at once only one gets True. A reader may see it part written, which a
   --  reply reader takes as no reply yet.
   function Create_File
     (R : Disk_Registry; Id, Name, Content : String) return Boolean
   is
      use type GNAT.OS_Lib.File_Descriptor;
      Dir     : constant String := Directory_Of (R, Id);
      Path    : constant String := Dir & "/" & Name;
      File    : GNAT.OS_Lib.File_Descriptor;
      Written : Integer;
      Closed  : Boolean;
      Ignored : Boolean;
   begin
      if not (Is_Plain (Id) and then Is_Directory (Dir)) then
         return False;
      end if;
      File := GNAT.OS_Lib.Create_New_File (Path, GNAT.OS_Lib.Binary);
      if File = GNAT.OS_Lib.Invalid_FD then
         return False;
      end if;
      Written := GNAT.OS_Lib.Write (File, Content'Address, Content'Length);
      GNAT.OS_Lib.Close (File, Closed);
      if Written /= Content'Length or else not Closed then
         GNAT.OS_Lib.Delete_File (Path, Ignored);
         return False;
      end if;
      return True;
   end Create_File;

   overriding
   function Create_Reply
     (R : in out Disk_Registry; Id, Content : String) return Boolean is
     (Create_File (R, Id, Reply_Name, Content));

   overriding
   function Remove_Reply
     (R : in out Disk_Registry; Id : String) return Boolean is
     (Remove_File (R, Id, Reply_Name));

   overriding
   function Replace_Pause
     (R : in out Disk_Registry; Id, Content : String) return Boolean is
     (Replace_File (R, Id, Pause_Name, Content));

   overriding
   function Remove_Pause
     (R : in out Disk_Registry; Id : String) return Boolean is
     (Remove_File (R, Id, Pause_Name));

   --  Deletes Path and, when it is a directory, everything in it. Unlike
   --  Ada.Directories.Delete_Tree it deletes a file of any kind: the socket
   --  of a run whose program was killed is left behind in its directory. A
   --  symbolic link is deleted, not followed.
   procedure Delete_All (Path : String) is
      Done : Boolean;
   begin
      if GNAT.OS_Lib.Is_Symbolic_Link (Path)
        or else not GNAT.OS_Lib.Is_Directory (Path)
      then
         GNAT.OS_Lib.Delete_File (Path, Done);
         return;
      end if;
      declare
         Search : Dirs.Search_Type;
         Item   : Dirs.Directory_Entry_Type;
         Names  : Synapse.Core.Text_Lists.Vector;
      begin
         --  Every name first, then the deleting, so the search never sees a
         --  directory that changes under it.
         Dirs.Start_Search (Search, Path, "");
         while Dirs.More_Entries (Search) loop
            Dirs.Get_Next_Entry (Search, Item);
            declare
               Name : constant String := Dirs.Simple_Name (Item);
            begin
               if Name /= "." and then Name /= ".." then
                  Names.Append (To_Unbounded_String (Name));
               end if;
            end;
         end loop;
         Dirs.End_Search (Search);
         for Name of Names loop
            Delete_All (Path & "/" & To_String (Name));
         end loop;
      end;
      Dirs.Delete_Directory (Path);
   end Delete_All;

   overriding
   function Remove (R : in out Disk_Registry; Id : String) return Boolean is
      Dir : constant String := Directory_Of (R, Id);
   begin
      if not Is_Plain (Id) then
         return False;
      end if;
      --  Windows does not delete a file that is open.
      Let_Go (R.Locks, Id);
      if Dirs.Exists (Dir) then
         Delete_All (Dir);
      end if;
      return not Dirs.Exists (Dir);
   exception
      when others =>
         return False;
   end Remove;

   overriding
   function Ids (R : Disk_Registry) return Synapse.Core.Text_Lists.Vector is
   begin
      return Names_In (To_String (R.Root), Dirs.Directory);
   end Ids;

   overriding
   function Is_Held
     (R : Disk_Registry; Id : String) return Registry_Store.Holder is
     (if not Is_Plain (Id) then Registry_Store.Unknown
      else
        (case File_Locks.State_Of (Directory_Of (R, Id) & "/" & Lock_Name) is
            when File_Locks.Locked  => Registry_Store.Yes,
            when File_Locks.Free    => Registry_Store.No,
            when File_Locks.Unknown => Registry_Store.Unknown));

   overriding
   function Read_Summary
     (R : Disk_Registry; Id : String) return Registry_Store.Maybe_Content is
   begin
      if not Is_Plain (Id) then
         return (Found => False);
      end if;
      return Read_Text (Directory_Of (R, Id) & "/" & Summary_Name);
   end Read_Summary;

   overriding
   function Read_Name
     (R : Disk_Registry; Id : String) return Registry_Store.Maybe_Content is
   begin
      if not Is_Plain (Id) then
         return (Found => False);
      end if;
      return Read_Text (Directory_Of (R, Id) & "/" & Name_Name);
   end Read_Name;

   overriding
   function Read_Waiting
     (R : Disk_Registry; Id : String) return Registry_Store.Maybe_Content is
   begin
      if not Is_Plain (Id) then
         return (Found => False);
      end if;
      return Read_Text (Directory_Of (R, Id) & "/" & Waiting_Name);
   end Read_Waiting;

   overriding
   function Read_Reply
     (R : Disk_Registry; Id : String) return Registry_Store.Maybe_Content is
   begin
      if not Is_Plain (Id) then
         return (Found => False);
      end if;
      return Read_Text (Directory_Of (R, Id) & "/" & Reply_Name);
   end Read_Reply;

   overriding
   function Read_Pause
     (R : Disk_Registry; Id : String) return Registry_Store.Maybe_Content is
   begin
      if not Is_Plain (Id) then
         return (Found => False);
      end if;
      return Read_Text (Directory_Of (R, Id) & "/" & Pause_Name);
   end Read_Pause;

   overriding
   function Read_Events
     (R : Disk_Registry; Id : String) return Registry_Store.Maybe_Content is
   begin
      if not Is_Plain (Id) then
         return (Found => False);
      end if;
      return Read_Text (Directory_Of (R, Id) & "/" & Events_Name);
   end Read_Events;

   overriding
   function Read_Patch
     (R : Disk_Registry; Id, Name : String)
      return Registry_Store.Maybe_Content
   is
   begin
      if not Is_Plain (Id) or else not Is_Plain (Name) then
         return (Found => False);
      end if;
      return Read_Text (Directory_Of (R, Id) & "/" & Patches & "/" & Name);
   end Read_Patch;

   overriding
   function Read_Output
     (R : Disk_Registry; Id, Name : String)
      return Registry_Store.Maybe_Content
   is
   begin
      if not Is_Plain (Id) or else not Is_Plain (Name) then
         return (Found => False);
      end if;
      return Read_Text (Directory_Of (R, Id) & "/" & Outputs & "/" & Name);
   end Read_Output;

   overriding
   function Patch_Names
     (R : Disk_Registry; Id : String) return Synapse.Core.Text_Lists.Vector
   is
      Result : Synapse.Core.Text_Lists.Vector;
   begin
      if not Is_Plain (Id) then
         return Result;
      end if;
      for Name of Names_In
        (Directory_Of (R, Id) & "/" & Patches, Dirs.Ordinary_File)
      loop
         declare
            Text : constant String := To_String (Name);
         begin
            if Text'Length < 4
              or else Text (Text'Last - 3 .. Text'Last) /= ".tmp"
            then
               Result.Append (Name);
            end if;
         end;
      end loop;
      return Result;
   end Patch_Names;

   overriding
   function Read_Description
     (R : Disk_Registry; Id : String) return Registry_Store.Maybe_Content is
   begin
      if not Is_Plain (Id) then
         return (Found => False);
      end if;
      return Read_Text (Directory_Of (R, Id) & "/" & Description_Name);
   end Read_Description;

   overriding
   function Read_Definition
     (R : Disk_Registry; Id, Path : String) return Registry_Store.Maybe_Content
   is
   begin
      if not Is_Plain (Id) or else not Registry_Store.Is_Plain_Path (Path) then
         return (Found => False);
      end if;
      return Read_Text (Directory_Of (R, Id) & "/" & Definitions & "/" & Path);
   end Read_Definition;

   overriding
   function Transcript_Path
     (R : Disk_Registry; Id, Name : String) return String is
   begin
      return Directory_Of (R, Id) & "/" & Transcripts & "/" & Name;
   end Transcript_Path;

   overriding
   function Output_Path
     (R : Disk_Registry; Id, Name : String) return String is
   begin
      return Directory_Of (R, Id) & "/" & Outputs & "/" & Name;
   end Output_Path;

   overriding
   function Transcript_Names
     (R : Disk_Registry; Id : String) return Synapse.Core.Text_Lists.Vector
   is
      Result : Synapse.Core.Text_Lists.Vector;
   begin
      if not Is_Plain (Id) then
         return Result;
      end if;
      for Name of Names_In
        (Directory_Of (R, Id) & "/" & Transcripts, Dirs.Ordinary_File)
      loop
         declare
            Text : constant String := To_String (Name);
         begin
            if Text'Length < 4
              or else Text (Text'Last - 3 .. Text'Last) /= ".tmp"
            then
               Result.Append (Name);
            end if;
         end;
      end loop;
      return Result;
   end Transcript_Names;

   overriding
   function Last_Write
     (R : Disk_Registry; Id : String)
      return Registry_Store.Time_Options.Option
   is
      Path : constant String := Directory_Of (R, Id) & "/" & Summary_Name;
   begin
      if Is_Plain (Id) and then Is_File (Path) then
         return Registry_Store.Time_Options.Of_Value
           (Dirs.Modification_Time (Path));
      end if;
      return Registry_Store.Time_Options.None;
   exception
      when others =>
         return Registry_Store.Time_Options.None;
   end Last_Write;

end Synapse.Pipeline.Disk_Registry;
