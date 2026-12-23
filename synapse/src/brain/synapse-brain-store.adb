with Ada.Directories;
with Ada.Strings.Fixed;
with GNAT.OS_Lib;

with Synapse.Adapters.Atomic_File;
with Synapse.Adapters.Dir_Lock;
with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Fragments;
with Synapse.Brain.Naps;
with Synapse.Brain.Record_File;

package body Synapse.Brain.Store is

   use type Ada.Directories.File_Size;
   use type Experiences.Experience_Vectors.Vector;

   --  A nap takes seconds.
   Nap_Stale_After : constant Duration := 600.0;

   --  Changing the experiences takes well under a second.
   Experience_Stale_After : constant Duration := 60.0;
   Experience_Tries       : constant := 10;

   LF : constant String := [1 => Character'Val (10)];

   --  On Windows a file cannot be opened at the moment it is replaced, and
   --  may even seem not to be there.
   Read_Tries : constant := 10;
   Read_Pause : constant Duration := 0.02;
   On_Windows : constant Boolean := GNAT.OS_Lib.Directory_Separator = '\';

   function Has_Base (Root : String) return Boolean is
     (Root /= "" and then Ada.Directories.Exists (Base_Path (Root)));

   --  The bytes of the file at Path, "" when there is none or it cannot be
   --  read. A missing one is not there. Only on Windows it has to be missing
   --  twice in a row: elsewhere a file is never gone while it is replaced, and
   --  every hook would wait for a file that was never written.
   function Bytes_Of (Path : String) return String is
      Missing : Boolean := False;
   begin
      for Attempt in 1 .. Read_Tries loop
         begin
            return Adapters.File_Bytes.Read (Path, Natural'Last);
         exception
            when others =>
               exit when (Missing or else not On_Windows)
                 and then not Ada.Directories.Exists (Path);
               Missing := not Ada.Directories.Exists (Path);
               if Attempt < Read_Tries then
                  delay Read_Pause;
               end if;
         end;
      end loop;
      return "";
   end Bytes_Of;

   function Record_Size (Root : String) return Ada.Directories.File_Size is
     (if Ada.Directories.Exists (Record_Path (Root))
      then Ada.Directories.Size (Record_Path (Root))
      else 0);

   --  Where the part of the record begins that B does not know. A record
   --  shorter than what B has worked in is another one: the old was deleted.
   --  B keeps what it knows, and all of the new one is news.
   function First_New (Root : String; B : Base.Base) return Natural is
     (if Record_Size (Root) < Ada.Directories.File_Size (B.Offset) then 0
      else B.Offset);

   function Current_Base (Root : String) return Base_Format.Maybe_Base is
   begin
      if Root = "" or else not Ada.Directories.Exists (Folder (Root)) then
         return (Found => False);
      end if;
      return Base_Format.From_Bytes (Bytes_Of (Base_Path (Root)));
   exception
      when others =>
         return (Found => False);
   end Current_Base;

   ---------------------------------------------------------------------------
   --  The file of the experiences
   ---------------------------------------------------------------------------

   --  Reads the experiences. A line that is none is skipped. Not Fine when
   --  there is a file that cannot be read: it must not be written then,
   --  because everything in it would be lost.
   procedure Read_Experiences
     (Root  : String;
      Items : out Experiences.Experience_Vectors.Vector;
      Fine  : out Boolean)
   is
      Path  : constant String := Experience_Path (Root);
      Text  : constant String := Bytes_Of (Path);
      First : Positive        := Text'First;
      Stop  : Natural;
   begin
      Items.Clear;
      Fine :=
        Text /= ""
        or else not Ada.Directories.Exists (Path)
        or else Ada.Directories.Size (Path) = 0;
      while First <= Text'Last loop
         Stop := Ada.Strings.Fixed.Index (Text, LF, First);
         if Stop = 0 then
            Stop := Text'Last + 1;
         end if;
         declare
            E : constant Experiences.Maybe_Experience :=
              Experiences.From_Line (Text (First .. Stop - 1));
         begin
            if E.Found then
               Items.Append (E.Value);
            end if;
         end;
         First := Stop + 1;
      end loop;
   exception
      when others =>
         Items.Clear;
         Fine := False;
   end Read_Experiences;

   --  Replaces the file. The caller holds the lock.
   procedure Write_Experiences
     (Root : String; Items : Experiences.Experience_Vectors.Vector)
   is
      Text : Unbounded_String;
   begin
      for E of Items loop
         Append (Text, Experiences.To_Line (E) & LF);
      end loop;
      Adapters.Atomic_File.Write (Experience_Path (Root), To_String (Text));
   end Write_Experiences;

   procedure Lock_Experiences
     (Root : String; Lock : in out Adapters.Dir_Lock.Lock) is
   begin
      Adapters.Dir_Lock.Acquire_With_Retry
        (Experience_Lock (Root), Experience_Stale_After, Experience_Tries,
         Lock);
   end Lock_Experiences;

   ---------------------------------------------------------------------------

   function Open
     (Root : String; Settings : Adapters.Brain_Settings.Settings)
      return Opened
   is
      Nothing : Opened;
      Result  : Opened;
      Items   : Entries.Entry_Vectors.Vector;
      Found   : constant Base_Format.Maybe_Base := Current_Base (Root);
   begin
      --  Whether there is a base is asked only after it could not be read:
      --  while it is replaced the answer may be no.
      if Found.Found then
         Result.Base := Found.Value;
      elsif Has_Base (Root) then
         Nothing.State := Unreadable;
         return Nothing;
      elsif Root = "" or else not Ada.Directories.Exists (Record_Path (Root))
      then
         return Nothing;
      end if;
      Record_File.Read_From
        (Record_Path (Root), First_New (Root, Result.Base), Items,
         Result.Next);
      for E of Items loop
         Base.Apply (Result.Base, E, Result.Base.Ordinal + 1, Settings);
      end loop;
      if Settings.Experience then
         declare
            Known : Experiences.Experience_Vectors.Vector;
            Fine  : Boolean;
         begin
            Read_Experiences (Root, Known, Fine);
            if Fine then
               Base.Set_Experiences (Result.Base, Known);
            end if;
         end;
      end if;
      Result.State := Ready;
      return Result;
   exception
      when others =>
         Nothing.State := Unreadable;
         return Nothing;
   end Open;

   --  Creates the folder of the brain. Another session may do so at the same
   --  moment, so only what is there afterwards counts.
   function Has_Folder (Root : String) return Boolean is
   begin
      if Root = "" then
         return False;
      end if;
      begin
         Ada.Directories.Create_Path (Folder (Root));
      exception
         when others =>
            null;
      end;
      return Ada.Directories.Exists (Folder (Root));
   end Has_Folder;

   function Add
     (Root : String; Items : Entries.Entry_Vectors.Vector) return Boolean is
   begin
      return
        Items.Is_Empty
        or else
          (Has_Folder (Root)
           and then Record_File.Append (Record_Path (Root), Items));
   exception
      when others =>
         return False;
   end Add;

   function Nap_Due (Root : String; Known : Opened) return Boolean is
   begin
      return
        (case Known.State is
            when No_Brain   => False,
            when Unreadable => True,
            when Ready      =>
              Record_Size (Root)
              - Ada.Directories.File_Size (First_New (Root, Known.Base))
              > Most_Waiting);
   exception
      when others =>
         return False;
   end Nap_Due;

   --  Drops the uses of experiences that are not in Items.
   procedure Keep_Acts
     (B : in out Base.Base; Items : Experiences.Experience_Vectors.Vector)
   is
      Kept : Experiences.Act_Maps.Map;
   begin
      for E of Items loop
         declare
            Id : constant String := To_String (E.What.Id);
         begin
            if B.Acts.Contains (Id) then
               Kept.Include (Id, B.Acts (Id));
            end if;
         end;
      end loop;
      B.Acts := Kept;
   end Keep_Acts;

   --  Writes B as the base, after the experiences have grown old.
   procedure Write_Aged
     (Root     : String;
      B        : in out Base.Base;
      Now      : String;
      Settings : Adapters.Brain_Settings.Settings)
   is
      Lock          : Adapters.Dir_Lock.Lock;
      Before, After : Experiences.Experience_Vectors.Vector;
      Fine          : Boolean := False;
   begin
      if Settings.Experience then
         Lock_Experiences (Root, Lock);
         if Adapters.Dir_Lock.Held (Lock) then
            Read_Experiences (Root, Before, Fine);
         end if;
      end if;
      if Fine then
         After := Experiences.Aged (Before, B.Acts, Now, Settings);
         Keep_Acts (B, After);
      end if;
      Adapters.Atomic_File.Write (Base_Path (Root), Base_Format.To_Bytes (B));
      if Fine and then After /= Before then
         begin
            Write_Experiences (Root, After);
         exception
            when others =>
               --  The base is written, and the next nap tries again.
               null;
         end;
      end if;
   end Write_Aged;

   function Run_Nap
     (Root      : String;
      From      : in out Source.Source'Class;
      Now       : String;
      Rebuild   : Boolean;
      Stopwords : Core.Text_Lists.Set;
      Settings  : Adapters.Brain_Settings.Settings) return Nap_Result
   is
      Lock : Adapters.Dir_Lock.Lock;
   begin
      if not Has_Folder (Root) then
         return Failed;
      end if;
      Adapters.Dir_Lock.Try_Acquire (Nap_Lock (Root), Nap_Stale_After, Lock);
      if not Adapters.Dir_Lock.Held (Lock) then
         --  Without a lock there it is the folder that cannot be written.
         return
           (if Ada.Directories.Exists (Nap_Lock (Root)) then Held
            else Failed);
      end if;
      declare
         Found : constant Base_Format.Maybe_Base := Current_Base (Root);
         Anew  : constant Boolean := Rebuild or else not Found.Found;
         Old   : Base.Base;
         Items : Entries.Entry_Vectors.Vector;
         Next  : Natural;
      begin
         if not Anew then
            Old := Found.Value;
         end if;
         Record_File.Read_From
           (Record_Path (Root), First_New (Root, Old), Items, Next);
         declare
            B : Base.Base :=
              Naps.Napped
                (Old, Items, Next, From, Now, Anew, Stopwords, Settings);
         begin
            Write_Aged (Root, B, Now, Settings);
         end;
      end;
      return Done;
   exception
      when others =>
         return Failed;
   end Run_Nap;

   ---------------------------------------------------------------------------
   --  Changing the experiences
   ---------------------------------------------------------------------------

   --  Reads the experiences, calls Change and writes them, all under the
   --  lock. Nothing is written when Change gives a reason.
   procedure Change_Experiences
     (Root   : String;
      Change : not null access procedure
        (Items : in out Experiences.Experience_Vectors.Vector;
         Why   : out Unbounded_String);
      Why    : out Unbounded_String)
   is
      Lock  : Adapters.Dir_Lock.Lock;
      Items : Experiences.Experience_Vectors.Vector;
      Fine  : Boolean;
   begin
      Lock_Experiences (Root, Lock);
      if not Adapters.Dir_Lock.Held (Lock) then
         Why :=
           To_Unbounded_String
             (if Ada.Directories.Exists (Experience_Lock (Root))
              then "another program is writing the experiences, try again"
              else "the folder " & Folder (Root) & " cannot be written");
         return;
      end if;
      Read_Experiences (Root, Items, Fine);
      if not Fine then
         Why :=
           To_Unbounded_String
             (Experience_Path (Root) & " cannot be read");
         return;
      end if;
      Change (Items, Why);
      if Why = "" then
         Write_Experiences (Root, Items);
      end if;
   exception
      when others =>
         Why :=
           To_Unbounded_String
             (Experience_Path (Root) & " cannot be written");
   end Change_Experiences;

   --  The entry that says E was written as Id.
   function Remembered
     (E : Experiences.Experience; Id : Unbounded_String) return Entries.Item
   is
      Source : constant String := To_String (E.What.Source);
      Result : Entries.Item (Entries.Remembered);
   begin
      Result.At_Time := E.Changed;
      Result.Topic   := E.What.Topic;
      Result.Target  := Id;
      if Fragments.Is_Session (Source) then
         Fragments.Take_Session (Source, Result.Origin, Result.Session);
      end if;
      return Result;
   end Remembered;

   procedure Remember
     (Root     : String;
      New_One  : Experiences.Experience;
      Replaces : String;
      Settings : Adapters.Brain_Settings.Settings;
      Id, Why  : out Unbounded_String)
   is
      New_Id : Unbounded_String;

      procedure Work_In
        (Items  : in out Experiences.Experience_Vectors.Vector;
         Reason : out Unbounded_String) is
      begin
         Experiences.Remember
           (Items, New_One, Replaces, Settings, New_Id, Reason);
      end Work_In;
   begin
      Id := Null_Unbounded_String;
      if not Has_Folder (Root) then
         Why := To_Unbounded_String ("there is no folder for the brain");
         return;
      end if;
      Change_Experiences (Root, Work_In'Access, Why);
      if Why /= "" then
         return;
      end if;
      if Add
          (Root,
           Entries.Entry_Vectors.To_Vector (Remembered (New_One, New_Id), 1))
      then
         Id := New_Id;
      else
         Why :=
           "it was written as " & New_Id & ", but "
           & Record_Path (Root) & " cannot be written";
      end if;
   end Remember;

   --  Calls Change with the experiences and the position of Id. Why says so
   --  when there is no such experience.
   procedure Change_One
     (Root, Id : String;
      Change   : not null access procedure
        (Items : in out Experiences.Experience_Vectors.Vector;
         Place : Positive);
      Why      : out Unbounded_String)
   is
      None : constant Unbounded_String :=
        To_Unbounded_String ("there is no experience " & Id);

      procedure Find_And_Change
        (Items  : in out Experiences.Experience_Vectors.Vector;
         Reason : out Unbounded_String) is
      begin
         for I in 1 .. Items.Last_Index loop
            if Items (I).What.Id = Id then
               Change (Items, I);
               Reason := Null_Unbounded_String;
               return;
            end if;
         end loop;
         Reason := None;
      end Find_And_Change;
   begin
      if Root = "" or else not Ada.Directories.Exists (Folder (Root)) then
         Why := None;
      else
         Change_Experiences (Root, Find_And_Change'Access, Why);
      end if;
   end Change_One;

   procedure Forget (Root, Id : String; Why : out Unbounded_String) is
      procedure Delete
        (Items : in out Experiences.Experience_Vectors.Vector;
         Place : Positive) is
      begin
         Items.Delete (Place);
      end Delete;
   begin
      Change_One (Root, Id, Delete'Access, Why);
   end Forget;

   procedure Unmark (Root, Id, Now : String; Why : out Unbounded_String) is
      procedure Take_Mark
        (Items : in out Experiences.Experience_Vectors.Vector;
         Place : Positive)
      is
         Found : Boolean;
      begin
         Experiences.Unmark
           (Items, To_String (Items (Place).What.Id), Now, Found);
         pragma Assert (Found);
      end Take_Mark;
   begin
      Change_One (Root, Id, Take_Mark'Access, Why);
   end Unmark;

   procedure Mark (Root, Id, Now : String; Why : out Unbounded_String) is
      procedure Set_Mark
        (Items : in out Experiences.Experience_Vectors.Vector;
         Place : Positive) is
      begin
         Items (Place).Marked := To_Unbounded_String (Now);
      end Set_Mark;
   begin
      Change_One (Root, Id, Set_Mark'Access, Why);
   end Mark;

end Synapse.Brain.Store;
