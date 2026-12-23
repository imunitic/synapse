with Ada.Directories;

with Synapse.Adapters.Atomic_File;
with Synapse.Adapters.Dir_Lock;
with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Naps;
with Synapse.Brain.Record_File;

package body Synapse.Brain.Store is

   use type Ada.Directories.File_Size;

   --  A nap takes seconds.
   Nap_Stale_After : constant Duration := 600.0;

   --  On Windows a file cannot be opened at the moment it is replaced.
   Read_Tries : constant := 5;
   Read_Pause : constant Duration := 0.02;

   --  The bytes of the base, "" when they cannot be read.
   function Base_Bytes (Root : String) return String is
   begin
      for Attempt in 1 .. Read_Tries loop
         begin
            return
              Adapters.File_Bytes.Read (Base_Path (Root), Natural'Last);
         exception
            when others =>
               if Attempt < Read_Tries then
                  delay Read_Pause;
               end if;
         end;
      end loop;
      return "";
   end Base_Bytes;

   function Has_Base (Root : String) return Boolean is
     (Root /= "" and then Ada.Directories.Exists (Base_Path (Root)));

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
      if not Has_Base (Root) then
         return (Found => False);
      end if;
      return Base_Format.From_Bytes (Base_Bytes (Root));
   exception
      when others =>
         return (Found => False);
   end Current_Base;

   function Open
     (Root : String; Settings : Adapters.Brain_Settings.Settings)
      return Opened
   is
      Nothing : Opened;
      Result  : Opened;
      Items   : Entries.Entry_Vectors.Vector;
   begin
      if Has_Base (Root) then
         declare
            Found : constant Base_Format.Maybe_Base := Current_Base (Root);
         begin
            if not Found.Found then
               Nothing.State := Unreadable;
               return Nothing;
            end if;
            Result.Base := Found.Value;
         end;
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
         Adapters.Atomic_File.Write
           (Base_Path (Root),
            Base_Format.To_Bytes
              (Naps.Napped
                 (Old, Items, Next, From, Now, Anew, Stopwords, Settings)));
      end;
      return Done;
   exception
      when others =>
         return Failed;
   end Run_Nap;

end Synapse.Brain.Store;
