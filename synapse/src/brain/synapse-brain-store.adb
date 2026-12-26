with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Strings.Fixed;
with GNAT.OS_Lib;

with Synapse.Adapters.Atomic_File;
with Synapse.Adapters.Dir_Lock;
with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Naps;
with Synapse.Brain.Record_File;

package body Synapse.Brain.Store is

   use type Ada.Directories.File_Size;
   use type Experiences.Experience_Vectors.Vector;
   use type Entries.Entry_Kind;

   --  A nap takes seconds.
   Nap_Stale_After : constant Duration := 600.0;

   --  Changing the experiences or the intentions takes well under a second.
   Change_Stale_After : constant Duration := 60.0;
   Change_Tries       : constant := 10;

   --  So a writer that waits outlasts one that died.
   Personality_Stale_After : constant Duration := 60.0;
   Personality_Tries       : constant := 301;

   --  The most bytes of a report that another one is added to.
   Largest_Report : constant := 10 * 1_024 * 1_024;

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
   --  The files of the experiences and the intentions
   ---------------------------------------------------------------------------

   --  A file of one item a line, which is changed as a whole under its lock.
   --  Plural is what it holds, for a person.
   generic
      with package Vectors is new Ada.Containers.Vectors (<>);
      with function Path_Of (Root : String) return String;
      with function Lock_Of (Root : String) return String;
      with function To_Line (E : Vectors.Element_Type) return String;
      --  Appends what Line holds, or nothing when it holds none.
      with procedure Add_Line (Items : in out Vectors.Vector; Line : String);
      Plural : String;
   package Line_Files is

      --  Reads the file. A line that is none is skipped. Not Fine when there
      --  is a file that cannot be read: it must not be written then, because
      --  everything in it would be lost.
      procedure Read
        (Root : String; Items : out Vectors.Vector; Fine : out Boolean);

      --  Replaces the file. The caller holds the lock.
      procedure Write (Root : String; Items : Vectors.Vector);

      procedure Take_Lock
        (Root : String; Lock : in out Adapters.Dir_Lock.Lock);

      --  Reads the file, calls Change and writes it, all under the lock.
      --  Nothing is written when Change gives a reason.
      procedure Change
        (Root : String;
         Work : not null access procedure
           (Items : in out Vectors.Vector; Why : out Unbounded_String);
         Why  : out Unbounded_String);

   end Line_Files;

   package body Line_Files is

      procedure Read
        (Root : String; Items : out Vectors.Vector; Fine : out Boolean)
      is
         Path  : constant String := Path_Of (Root);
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
            Add_Line (Items, Text (First .. Stop - 1));
            First := Stop + 1;
         end loop;
      exception
         when others =>
            Items.Clear;
            Fine := False;
      end Read;

      procedure Write (Root : String; Items : Vectors.Vector) is
         Text : Unbounded_String;
      begin
         for E of Items loop
            Append (Text, To_Line (E) & LF);
         end loop;
         Adapters.Atomic_File.Write (Path_Of (Root), To_String (Text));
      end Write;

      procedure Take_Lock
        (Root : String; Lock : in out Adapters.Dir_Lock.Lock) is
      begin
         Adapters.Dir_Lock.Acquire_With_Retry
           (Lock_Of (Root), Change_Stale_After, Change_Tries, Lock);
      end Take_Lock;

      procedure Change
        (Root : String;
         Work : not null access procedure
           (Items : in out Vectors.Vector; Why : out Unbounded_String);
         Why  : out Unbounded_String)
      is
         Lock  : Adapters.Dir_Lock.Lock;
         Items : Vectors.Vector;
         Fine  : Boolean;
      begin
         Take_Lock (Root, Lock);
         if not Adapters.Dir_Lock.Held (Lock) then
            Why :=
              To_Unbounded_String
                (if Ada.Directories.Exists (Lock_Of (Root))
                 then "another program is writing the " & Plural
                      & ", try again"
                 else "the folder " & Folder (Root) & " cannot be written");
            return;
         end if;
         Read (Root, Items, Fine);
         if not Fine then
            Why := To_Unbounded_String (Path_Of (Root) & " cannot be read");
            return;
         end if;
         Work (Items, Why);
         if Why = "" then
            Write (Root, Items);
         end if;
      exception
         when others =>
            Why := To_Unbounded_String (Path_Of (Root) & " cannot be written");
      end Change;

   end Line_Files;

   procedure Add_Experience_Line
     (Items : in out Experiences.Experience_Vectors.Vector; Line : String)
   is
      E : constant Experiences.Maybe_Experience :=
        Experiences.From_Line (Line);
   begin
      if E.Found then
         Items.Append (E.Value);
      end if;
   end Add_Experience_Line;

   procedure Add_Intention_Line
     (Items : in out Intentions.Intention_Vectors.Vector; Line : String)
   is
      N : constant Intentions.Maybe_Intention := Intentions.From_Line (Line);
   begin
      if N.Found then
         Items.Append (N.Value);
      end if;
   end Add_Intention_Line;

   package Experience_File is new Line_Files
     (Vectors  => Experiences.Experience_Vectors,
      Path_Of  => Experience_Path,
      Lock_Of  => Experience_Lock,
      To_Line  => Experiences.To_Line,
      Add_Line => Add_Experience_Line,
      Plural   => "experiences");

   package Intention_File is new Line_Files
     (Vectors  => Intentions.Intention_Vectors,
      Path_Of  => Intention_Path,
      Lock_Of  => Intention_Lock,
      To_Line  => Intentions.To_Line,
      Add_Line => Add_Intention_Line,
      Plural   => "intentions");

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
      elsif Root = ""
        or else
          (not Ada.Directories.Exists (Record_Path (Root))
           and then not Ada.Directories.Exists (Intention_Path (Root)))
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
            Experience_File.Read (Root, Known, Fine);
            if Fine then
               Base.Set_Experiences (Result.Base, Known);
            end if;
         end;
      end if;
      declare
         Known : Intentions.Intention_Vectors.Vector;
         Fine  : Boolean;
      begin
         Intention_File.Read (Root, Known, Fine);
         if Fine then
            Base.Set_Intentions (Result.Base, Known);
         end if;
      end;
      Result.State := Ready;
      return Result;
   exception
      when others =>
         Nothing.State := Unreadable;
         return Nothing;
   end Open;

   --  Creates the folder of the brain. Another episode may do so at the same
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

   function Add_Report (Root, Date, Text : String) return Boolean is
      Path   : constant String := Report_Path (Root, Date);
      Before : Unbounded_String;
   begin
      if Root = "" then
         return False;
      end if;
      if Ada.Directories.Exists (Path) then
         --  Not with Bytes_Of: a report that cannot be read is not replaced.
         Before :=
           To_Unbounded_String
             (Adapters.File_Bytes.Read (Path, Largest_Report) & LF);
      end if;
      Adapters.Atomic_File.Write (Path, To_String (Before) & Text);
      return True;
   exception
      when others =>
         return False;
   end Add_Report;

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
         Experience_File.Take_Lock (Root, Lock);
         if Adapters.Dir_Lock.Held (Lock) then
            Experience_File.Read (Root, Before, Fine);
         end if;
      end if;
      if Fine then
         After := Experiences.Aged (Before, B.Acts, Now, Settings);
         Keep_Acts (B, After);
      end if;
      Adapters.Atomic_File.Write (Base_Path (Root), Base_Format.To_Bytes (B));
      if Fine and then After /= Before then
         begin
            Experience_File.Write (Root, After);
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
            Intakes : constant Entries.Entry_Vectors.Vector :=
              Naps.Intakes (B, From, Now);
            Added : Boolean with Unreferenced;
         begin
            Write_Aged (Root, B, Now, Settings);
            Added := Add (Root, Intakes);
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

   --  Sets the origin and the episode of E to those of Source, when that is
   --  one.
   procedure Set_Episode (E : in out Entries.Item; Source : String) is
   begin
      if Fragments.Is_Episode (Source) then
         Fragments.Take_Episode (Source, E.Origin, E.Episode);
      end if;
   end Set_Episode;

   --  The entry that says E was written as Id, by its episode or by a run in
   --  the background.
   function Written
     (E          : Experiences.Experience;
      Id         : Unbounded_String;
      By_Episode : Boolean) return Entries.Item
   is
      Result : Entries.Item :=
        (if By_Episode
         then (Kind => Entries.Remembered, others => <>)
         else (Kind => Entries.Stand_Written, others => <>));
   begin
      Result.At_Time := E.Changed;
      Result.Topic   := E.What.Topic;
      Result.Target  := Id;
      Set_Episode (Result, To_String (E.What.Source));
      return Result;
   end Written;

   procedure Remember
     (Root       : String;
      New_One    : Experiences.Experience;
      Replaces   : String;
      Settings   : Adapters.Brain_Settings.Settings;
      Id, Why    : out Unbounded_String;
      By_Episode : Boolean := True)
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
      Experience_File.Change (Root, Work_In'Access, Why);
      if Why /= "" then
         return;
      end if;
      if Add
           (Root,
            Entries.Entry_Vectors.To_Vector
              (Written (New_One, New_Id, By_Episode), 1))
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
         Experience_File.Change (Root, Find_And_Change'Access, Why);
      end if;
   end Change_One;

   procedure Forget (Root, Id, Now : String; Why : out Unbounded_String) is
      Gone : Entries.Item (Entries.Forgotten);

      procedure Delete
        (Items : in out Experiences.Experience_Vectors.Vector;
         Place : Positive) is
      begin
         Gone.Topic := Items (Place).What.Topic;
         Items.Delete (Place);
      end Delete;
   begin
      Change_One (Root, Id, Delete'Access, Why);
      if Why /= "" then
         return;
      end if;
      Gone.At_Time := To_Unbounded_String (Now);
      Gone.Target  := To_Unbounded_String (Id);
      if not Add (Root, Entries.Entry_Vectors.To_Vector (Gone, 1)) then
         Why :=
           To_Unbounded_String
             ("it was deleted, but " & Record_Path (Root)
              & " cannot be written");
      end if;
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

   ---------------------------------------------------------------------------
   --  Changing the intentions
   ---------------------------------------------------------------------------

   procedure Read_Intentions
     (Root  : String;
      Items : out Intentions.Intention_Vectors.Vector;
      Fine  : out Boolean) is
   begin
      Items.Clear;
      if Root = "" then
         Fine := True;
      else
         Intention_File.Read (Root, Items, Fine);
      end if;
   end Read_Intentions;

   procedure Remember_Intention
     (Root     : String;
      New_One  : Intentions.Intention;
      Settings : Adapters.Brain_Settings.Settings;
      Id, Why  : out Unbounded_String)
   is
      New_Id : Unbounded_String;

      procedure Work_In
        (Items  : in out Intentions.Intention_Vectors.Vector;
         Reason : out Unbounded_String) is
      begin
         Intentions.Remember (Items, New_One, Settings, New_Id, Reason);
      end Work_In;
   begin
      Id := Null_Unbounded_String;
      if not Has_Folder (Root) then
         Why := To_Unbounded_String ("there is no folder for the brain");
         return;
      end if;
      Intention_File.Change (Root, Work_In'Access, Why);
      if Why /= "" then
         return;
      end if;
      declare
         Made : Entries.Item (Entries.Intention_Made);
      begin
         Made.At_Time := New_One.Made;
         Made.Topic := New_One.What.Topic;
         Made.Target := New_Id;
         Set_Episode (Made, To_String (New_One.What.Source));
         if Add (Root, Entries.Entry_Vectors.To_Vector (Made, 1)) then
            Id := New_Id;
         else
            Why :=
              "it was written as " & New_Id & ", but "
              & Record_Path (Root) & " cannot be written";
         end if;
      end;
   end Remember_Intention;

   procedure Forget_Intention
     (Root, Id, Now : String;
      How           : Entries.Intention_End;
      Why           : out Unbounded_String;
      Experience    : String := "")
   is
      None  : constant Unbounded_String :=
        To_Unbounded_String ("there is no intention " & Id);
      Topic : Unbounded_String;

      procedure Delete
        (Items  : in out Intentions.Intention_Vectors.Vector;
         Reason : out Unbounded_String) is
      begin
         for I in 1 .. Items.Last_Index loop
            if Items (I).What.Id = Id then
               Topic := Items (I).What.Topic;
               Items.Delete (I);
               Reason := Null_Unbounded_String;
               return;
            end if;
         end loop;
         Reason := None;
      end Delete;
   begin
      if Root = "" or else not Ada.Directories.Exists (Folder (Root)) then
         Why := None;
         return;
      end if;
      Intention_File.Change (Root, Delete'Access, Why);
      if Why /= "" then
         return;
      end if;
      declare
         Gone : Entries.Item (How);
      begin
         Gone.At_Time := To_Unbounded_String (Now);
         Gone.Topic := Topic;
         Gone.Target := To_Unbounded_String (Id);
         if Gone.Kind = Entries.Intention_Done then
            Gone.Other := To_Unbounded_String (Experience);
         end if;
         if not Add (Root, Entries.Entry_Vectors.To_Vector (Gone, 1)) then
            Why :=
              To_Unbounded_String
                ("it was deleted, but " & Record_Path (Root)
                 & " cannot be written");
         end if;
      end;
   end Forget_Intention;

   procedure Take_Missed
     (Root, Topic, Today, Now : String;
      Taken                   : out Intentions.Intention_Vectors.Vector)
   is
      function Is_Gone (I : Intentions.Intention) return Boolean is
        (I.What.Topic = Topic and then Intentions.Is_Missed (I, Today));

      procedure Delete
        (Items  : in out Intentions.Intention_Vectors.Vector;
         Reason : out Unbounded_String) is
      begin
         for Place in reverse 1 .. Items.Last_Index loop
            if Is_Gone (Items (Place)) then
               Taken.Prepend (Items (Place));
               Items.Delete (Place);
            end if;
         end loop;
         --  With a reason the file is not written.
         Reason :=
           To_Unbounded_String
             (if Taken.Is_Empty then "none is missed" else "");
      end Delete;

      Known   : Intentions.Intention_Vectors.Vector;
      Entered : Entries.Entry_Vectors.Vector;
      Fine    : Boolean;
      Why     : Unbounded_String;
   begin
      Taken.Clear;
      --  Looked at first, so that the lock is taken only when there is one.
      Read_Intentions (Root, Known, Fine);
      if not (for some I of Known => Is_Gone (I)) then
         return;
      end if;
      Intention_File.Change (Root, Delete'Access, Why);
      if Why /= "" then
         Taken.Clear;
         return;
      end if;
      for I of Taken loop
         declare
            Gone : Entries.Item (Entries.Intention_Missed);
         begin
            Gone.At_Time := To_Unbounded_String (Now);
            Gone.Topic := I.What.Topic;
            Gone.Target := I.What.Id;
            Entered.Append (Gone);
         end;
      end loop;
      --  They are gone from the file whether the record takes it or not, so
      --  they are still handed out.
      declare
         Ignored : constant Boolean := Add (Root, Entered);
      begin
         null;
      end;
   end Take_Missed;

   ---------------------------------------------------------------------------
   --  The personality
   ---------------------------------------------------------------------------

   --  Reads the file of the personality: Text is all of it, and Changes what
   --  its lines say. A line that is no change is skipped. Not Fine when there
   --  is a file that cannot be read: it must not be written then.
   procedure Read_Personality
     (Root    : String;
      Text    : out Unbounded_String;
      Changes : out Personalities.Change_Vectors.Vector;
      Fine    : out Boolean)
   is
      Path  : constant String := Personality_Path (Root);
      Bytes : constant String := Bytes_Of (Path);
      First : Positive        := Bytes'First;
      Stop  : Natural;
   begin
      Text := To_Unbounded_String (Bytes);
      Changes.Clear;
      Fine :=
        Bytes /= ""
        or else not Ada.Directories.Exists (Path)
        or else Ada.Directories.Size (Path) = 0;
      while First <= Bytes'Last loop
         Stop := Ada.Strings.Fixed.Index (Bytes, LF, First);
         if Stop = 0 then
            Stop := Bytes'Last + 1;
         end if;
         declare
            C : constant Personalities.Maybe_Change :=
              Personalities.From_Line (Bytes (First .. Stop - 1));
         begin
            if C.Found then
               Changes.Append (C.Value);
            end if;
         end;
         First := Stop + 1;
      end loop;
   exception
      when others =>
         Text := Null_Unbounded_String;
         Changes.Clear;
         Fine := False;
   end Read_Personality;

   function Personality_Changes
     (Root : String) return Personalities.Change_Vectors.Vector
   is
      Text   : Unbounded_String;
      Result : Personalities.Change_Vectors.Vector;
      Fine   : Boolean;
   begin
      if Root /= "" and then Ada.Directories.Exists (Folder (Root)) then
         Read_Personality (Root, Text, Result, Fine);
      end if;
      return Result;
   end Personality_Changes;

   --  Reads the changes, calls Change and adds what it gives to the file, all
   --  under the lock. What is in the file stays as it is, byte for byte.
   --  Nothing is written when Change gives a reason or nothing to add.
   procedure Extend_Personality
     (Root   : String;
      Change : not null access procedure
        (Changes : in out Personalities.Change_Vectors.Vector;
         Added   : out Personalities.Change_Vectors.Vector;
         Why     : out Unbounded_String);
      Added  : out Personalities.Change_Vectors.Vector;
      Why    : out Unbounded_String)
   is
      Lock    : Adapters.Dir_Lock.Lock;
      Text    : Unbounded_String;
      Changes : Personalities.Change_Vectors.Vector;
      Fine    : Boolean;
   begin
      Added.Clear;
      Adapters.Dir_Lock.Acquire_With_Retry
        (Personality_Lock (Root), Personality_Stale_After, Personality_Tries,
         Lock);
      if not Adapters.Dir_Lock.Held (Lock) then
         Why :=
           To_Unbounded_String
             (if Ada.Directories.Exists (Personality_Lock (Root))
              then "another program is writing the personality, try again"
              else "the folder " & Folder (Root) & " cannot be written");
         return;
      end if;
      Read_Personality (Root, Text, Changes, Fine);
      if not Fine then
         Why :=
           To_Unbounded_String
             (Personality_Path (Root) & " cannot be read");
         return;
      end if;
      Change (Changes, Added, Why);
      if Why /= "" then
         Added.Clear;
      elsif not Added.Is_Empty then
         --  A line that was cut off must not swallow the next one.
         if Length (Text) > 0 and then Element (Text, Length (Text)) /= LF (1)
         then
            Append (Text, LF);
         end if;
         for C of Added loop
            Append (Text, Personalities.To_Line (C) & LF);
         end loop;
         Adapters.Atomic_File.Write
           (Personality_Path (Root), To_String (Text));
      end if;
   exception
      when others =>
         Added.Clear;
         Why :=
           To_Unbounded_String
             (Personality_Path (Root) & " cannot be written");
   end Extend_Personality;

   No_Personality : constant String := "there is no personality";

   procedure Seed_Personality
     (Root, Text, Now : String; Why : out Unbounded_String)
   is
      procedure Seed
        (Changes : in out Personalities.Change_Vectors.Vector;
         Added   : out Personalities.Change_Vectors.Vector;
         Reason  : out Unbounded_String) is
      begin
         Reason := To_Unbounded_String (Personalities.Why_No_Seed (Text));
         if Personalities.State_Of (Changes).Seed /= "" then
            Reason := To_Unbounded_String ("there is a personality already");
         end if;
         Added :=
           [Personalities.Change'
              (Kind    => Personalities.Seeded,
               At_Time => To_Unbounded_String (Now),
               Id      => To_Unbounded_String (Personalities.Id_For (Text)),
               Text    => To_Unbounded_String (Text),
               others  => <>)];
      end Seed;

      Added : Personalities.Change_Vectors.Vector;
   begin
      if Has_Folder (Root) then
         Extend_Personality (Root, Seed'Access, Added, Why);
      else
         Why := To_Unbounded_String ("there is no folder for the brain");
      end if;
   end Seed_Personality;

   procedure Notice_Traits
     (Root     : String;
      Seen     : Personalities.Sighting_Vectors.Vector;
      Now      : String;
      Settings : Adapters.Brain_Settings.Settings;
      Added    : out Personalities.Change_Vectors.Vector;
      Why      : out Unbounded_String)
   is
      procedure Work_In
        (Changes  : in out Personalities.Change_Vectors.Vector;
         New_Ones : out Personalities.Change_Vectors.Vector;
         Reason   : out Unbounded_String) is
      begin
         Reason :=
           To_Unbounded_String
             (if Personalities.State_Of (Changes).Seed = ""
              then No_Personality
              else "");
         Personalities.Notice
           (Changes, Seen, Now, Settings.Personality_Evict, New_Ones);
      end Work_In;
   begin
      if Root = "" or else not Ada.Directories.Exists (Folder (Root)) then
         Added.Clear;
         Why := To_Unbounded_String (No_Personality);
      else
         Extend_Personality (Root, Work_In'Access, Added, Why);
      end if;
   end Notice_Traits;

   procedure Reset_Personality
     (Root, To, Now : String; Why : out Unbounded_String)
   is
      procedure Go_Back
        (Changes : in out Personalities.Change_Vectors.Vector;
         Added   : out Personalities.Change_Vectors.Vector;
         Reason  : out Unbounded_String)
      is
         Back : constant Personalities.Change :=
           (Kind    => Personalities.Reset,
            At_Time => To_Unbounded_String (Now),
            To      => To_Unbounded_String (To),
            others  => <>);
      begin
         Added := [Back];
         if Personalities.State_Of (Changes).Seed = "" then
            Reason := To_Unbounded_String (No_Personality);
            return;
         end if;
         Changes.Append (Back);
         Reason :=
           To_Unbounded_String
             (if Personalities.State_Of (Changes).Seed = ""
              then "there was no personality yet on " & To
              else "");
      end Go_Back;

      Added : Personalities.Change_Vectors.Vector;
   begin
      if Root = "" or else not Ada.Directories.Exists (Folder (Root)) then
         Why := To_Unbounded_String (No_Personality);
      else
         Extend_Personality (Root, Go_Back'Access, Added, Why);
      end if;
   end Reset_Personality;

end Synapse.Brain.Store;
