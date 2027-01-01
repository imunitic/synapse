with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.IO_Exceptions;
with Ada.Strings.Fixed;

with GNAT.Directory_Operations;
with GNAT.OS_Lib;

with Synapse.Adapters.File_Bytes;
with Synapse.Core.Decimal_Image;
with Synapse.Core.JSON_Indent;
with Synapse.Ports.Installer;

package body Synapse.Adapters.Installations is

   use type Synapse.Core.JSON.Kind;
   use type Ada.Directories.File_Kind;

   package File_Bytes renames Synapse.Adapters.File_Bytes;
   package JSON renames Synapse.Core.JSON;
   package Lists renames Synapse.Core.Text_Lists;

   Failed : exception renames Synapse.Ports.Installer.Failed;

   LF : constant Character := Character'Val (10);

   Largest_File : constant := 1_024 * 1_024;

   --  A hooks file that is only looked at may hold more than one that is
   --  merged into.
   Largest_Inspected_File : constant := 64 * 1_024 * 1_024;

   Manifest : constant String := ".synapse-managed.json";

   On_Windows : constant Boolean := GNAT.OS_Lib.Directory_Separator = '\';

   function Is_Separator (C : Character) return Boolean is (C in '/' | '\');

   function Has_Separator (Path : String) return Boolean is
     (for some C of Path => Is_Separator (C));

   function Is_Directory (Path : String) return Boolean is
     (Ada.Directories.Exists (Path)
      and then Ada.Directories.Kind (Path) = Ada.Directories.Directory);

   function Is_File (Path : String) return Boolean is
     (Ada.Directories.Exists (Path)
      and then Ada.Directories.Kind (Path) = Ada.Directories.Ordinary_File);

   --  Whether a name from a manifest is one entry of the folder it is kept
   --  in, so that a manifest cannot point anywhere else.
   function Is_Plain_Name (Name : String) return Boolean is
     (Name /= "" and then Name /= "." and then Name /= ".."
      and then not Has_Separator (Name));

   -------------------------------------------------------------------------
   --  Files
   -------------------------------------------------------------------------

   function Read_Text (Path : String) return String is
     (File_Bytes.Read (Path, Largest_File));

   procedure Write_Text (Path, Text : String) is
   begin
      Ada.Directories.Create_Path
        (Ada.Directories.Containing_Directory (Path));
      File_Bytes.Write (Path, Text);
   end Write_Text;

   procedure Backup_If_Exists (Path : String) is
   begin
      if Is_File (Path) then
         File_Bytes.Write (Path & ".bak", Read_Text (Path));
      end if;
   end Backup_If_Exists;

   procedure Read_If_Readable
     (Path       :     String;
      Text       : out Unbounded_String;
      Found      : out Boolean;
      Unreadable : out Unbounded_String) is
   begin
      Unreadable := Null_Unbounded_String;
      Text := To_Unbounded_String
        (File_Bytes.Read (Path, Largest_Inspected_File));
      Found := True;
   exception
      when Ada.IO_Exceptions.Name_Error | Ada.IO_Exceptions.Use_Error
        | Ada.IO_Exceptions.Data_Error | Ada.IO_Exceptions.End_Error
        | Ada.IO_Exceptions.Device_Error | File_Bytes.Too_Large =>
         Text := Null_Unbounded_String;
         Found := False;
         if Ada.Directories.Exists (Path) then
            Unreadable := To_Unbounded_String (Path);
         end if;
   end Read_If_Readable;

   function Occurrences (Text, Needle : String) return Natural is
      Found : Natural  := 0;
      Pos   : Positive := Text'First;
   begin
      while Pos + Needle'Length - 1 <= Text'Last loop
         if Text (Pos .. Pos + Needle'Length - 1) = Needle then
            Found := Found + 1;
            Pos   := Pos + Needle'Length;
         else
            Pos := Pos + 1;
         end if;
      end loop;
      return Found;
   end Occurrences;

   procedure Inspect_Hooks_File
     (Path       :     String;
      Installed  : out Boolean;
      Unreadable : out Unbounded_String)
   is
      Text : Unbounded_String;
      Have : Boolean;
   begin
      Read_If_Readable (Path, Text, Have, Unreadable);
      Installed :=
        Have and then Occurrences (To_String (Text), Hook_Name) > 0;
   end Inspect_Hooks_File;

   function Is_Hook_Program (Program : String) return Boolean is
      Start : Positive := Program'First;
      Last  : Natural  := Program'Last;
   begin
      for I in Program'Range loop
         if Is_Separator (Program (I)) then
            Start := I + 1;
         end if;
      end loop;
      if Last - Start + 1 > 4 and then Program (Last - 3 .. Last) = ".exe"
      then
         Last := Last - 4;
      end if;
      return Program (Start .. Last) = Hook_Name;
   end Is_Hook_Program;

   --  The first word of a shell command, without the quoting of Shell_Word.
   function First_Word (Command : String) return String is
      Result : Unbounded_String;
      I      : Positive := Command'First;
   begin
      if Command = "" or else Command (Command'First) /= '"' then
         for Last in Command'Range loop
            if Command (Last) = ' ' then
               return Command (Command'First .. Last - 1);
            end if;
         end loop;
         return Command;
      end if;
      I := I + 1;
      while I <= Command'Last and then Command (I) /= '"' loop
         if Command (I) = '\' and then I < Command'Last
           and then Command (I + 1) in '\' | '"' | '$' | '`'
         then
            I := I + 1;
         end if;
         Append (Result, Command (I));
         I := I + 1;
      end loop;
      return To_String (Result);
   end First_Word;

   --  The member Key of V when V is an object that has one, else null.
   function Member_Of (V : JSON.Value; Key : String) return JSON.Value is
     (if JSON.Kind_Of (V) = JSON.JSON_Object and then JSON.Has_Member (V, Key)
      then JSON.Member_Value (V, Key)
      else JSON.Null_Value);

   --  The hook program of the first command of an event's groups that runs
   --  it, else "".
   function Hook_Of_Groups (Groups : JSON.Value) return String is
   begin
      if JSON.Kind_Of (Groups) /= JSON.JSON_Array then
         return "";
      end if;
      for I in 1 .. JSON.Length (Groups) loop
         declare
            Hooks : constant JSON.Value :=
              Member_Of (JSON.Element (Groups, I), "hooks");
         begin
            if JSON.Kind_Of (Hooks) = JSON.JSON_Array then
               for J in 1 .. JSON.Length (Hooks) loop
                  declare
                     Command : constant JSON.Value :=
                       Member_Of (JSON.Element (Hooks, J), "command");
                  begin
                     if JSON.Kind_Of (Command) = JSON.JSON_String then
                        declare
                           Word : constant String :=
                             First_Word (JSON.As_String (Command));
                        begin
                           if Is_Hook_Program (Word) then
                              return Word;
                           end if;
                        end;
                     end if;
                  end;
               end loop;
            end if;
         end;
      end loop;
      return "";
   end Hook_Of_Groups;

   procedure Find_Hook_In_Hooks_File
     (Path       :     String;
      Program    : out Unbounded_String;
      Unreadable : out Unbounded_String)
   is
      Text : Unbounded_String;
      Have : Boolean;
   begin
      Program := Null_Unbounded_String;
      Read_If_Readable (Path, Text, Have, Unreadable);
      if not Have then
         return;
      end if;
      declare
         Parsed : constant JSON.Parse_Result := JSON.Parse (To_String (Text));
         Events : JSON.Value;
      begin
         if not Parsed.Ok then
            return;
         end if;
         Events := Member_Of (Parsed.Item, "hooks");
         if JSON.Kind_Of (Events) /= JSON.JSON_Object then
            return;
         end if;
         for I in 1 .. JSON.Length (Events) loop
            Program :=
              To_Unbounded_String
                (Hook_Of_Groups (JSON.Member_At (Events, I)));
            exit when Length (Program) > 0;
         end loop;
      end;
   end Find_Hook_In_Hooks_File;

   --  The names of the directories, or of the files, directly in Directory,
   --  sorted.
   function Entries
     (Directory : String; Wanted : Ada.Directories.File_Kind)
      return Lists.Vector
   is
      Names  : Synapse.Core.Text_Lists.Sets.Set;
      Result : Lists.Vector;
      Search : Ada.Directories.Search_Type;
      Item   : Ada.Directories.Directory_Entry_Type;
   begin
      if not Is_Directory (Directory) then
         return Result;
      end if;
      Ada.Directories.Start_Search
        (Search, Directory, "",
         [Ada.Directories.Directory => Wanted = Ada.Directories.Directory,
          Ada.Directories.Ordinary_File =>
            Wanted = Ada.Directories.Ordinary_File,
          others => False]);
      while Ada.Directories.More_Entries (Search) loop
         Ada.Directories.Get_Next_Entry (Search, Item);
         declare
            Name : constant String := Ada.Directories.Simple_Name (Item);
         begin
            if Name not in "." | ".." then
               Names.Include (Name);
            end if;
         end;
      end loop;
      Ada.Directories.End_Search (Search);
      for Name of Names loop
         Result.Append (To_Unbounded_String (Name));
      end loop;
      return Result;
   end Entries;

   --  Copies the directory From into the directory To over what is there:
   --  every file replaced, nothing else removed.
   procedure Copy_Over (From, To : String) is
   begin
      Ada.Directories.Create_Path (To);
      for Name of Entries (From, Ada.Directories.Directory) loop
         Copy_Over
           (From & "/" & To_String (Name), To & "/" & To_String (Name));
      end loop;
      for Name of Entries (From, Ada.Directories.Ordinary_File) loop
         Ada.Directories.Copy_File
           (From & "/" & To_String (Name), To & "/" & To_String (Name),
            "mode=overwrite");
      end loop;
   end Copy_Over;

   procedure Remove (Path : String) is
   begin
      if not Ada.Directories.Exists (Path) then
         return;
      end if;
      if Is_Directory (Path) then
         Ada.Directories.Delete_Tree (Path);
      else
         Ada.Directories.Delete_File (Path);
      end if;
   end Remove;

   procedure Remove_Tree (Path : String) is
      package Listing renames GNAT.Directory_Operations;

      Done : Boolean := True;
   begin
      if GNAT.OS_Lib.Is_Symbolic_Link (Path)
        or else GNAT.OS_Lib.Is_Regular_File (Path)
      then
         GNAT.OS_Lib.Delete_File (Path, Done);
      elsif GNAT.OS_Lib.Is_Directory (Path) then
         declare
            Open  : Listing.Dir_Type;
            Name  : String (1 .. 4096);
            Last  : Natural;
            Names : Lists.Vector;
         begin
            Listing.Open (Open, Path);
            loop
               Listing.Read (Open, Name, Last);
               exit when Last = 0;
               if Name (1 .. Last) not in "." | ".." then
                  Names.Append (To_Unbounded_String (Name (1 .. Last)));
               end if;
            end loop;
            Listing.Close (Open);
            for Entry_Name of Names loop
               Remove_Tree (Path & "/" & To_String (Entry_Name));
            end loop;
         end;
         Ada.Directories.Delete_Directory (Path);
      end if;
      if not Done then
         raise Failed with Path & " could not be removed";
      end if;
   end Remove_Tree;

   procedure Empty_Folder (Path : String) is
   begin
      Remove_Tree (Path);
      Ada.Directories.Create_Path (Path);
   end Empty_Folder;

   -------------------------------------------------------------------------
   --  Manifests: what an earlier run wrote into a folder
   -------------------------------------------------------------------------

   function Listed (Folder : String) return Lists.Vector is
      Result : Lists.Vector;
      Path   : constant String := Folder & "/" & Manifest;
   begin
      if not Is_File (Path) then
         return Result;
      end if;
      declare
         Parsed : constant JSON.Parse_Result := JSON.Parse (Read_Text (Path));
      begin
         if Parsed.Ok and then JSON.Kind_Of (Parsed.Item) = JSON.JSON_Array
         then
            for I in 1 .. JSON.Length (Parsed.Item) loop
               declare
                  Item : constant JSON.Value := JSON.Element (Parsed.Item, I);
               begin
                  if JSON.Kind_Of (Item) = JSON.JSON_String
                    and then Is_Plain_Name (JSON.As_String (Item))
                  then
                     Result.Append
                       (To_Unbounded_String (JSON.As_String (Item)));
                  end if;
               end;
            end loop;
         end if;
      end;
      return Result;
   end Listed;

   --  Removes what an earlier run wrote into Folder and Current no longer
   --  has, and records Current.
   procedure Prune (Folder : String; Current : Lists.Vector) is
      Items : JSON.Value_Array (1 .. Natural (Current.Length));
   begin
      for Old of Listed (Folder) loop
         if not Current.Contains (Old) then
            Remove (Folder & "/" & To_String (Old));
         end if;
      end loop;
      for I in Items'Range loop
         Items (I) := JSON.Make_String (To_String (Current (I)));
      end loop;
      Write_Text
        (Folder & "/" & Manifest,
         Synapse.Core.JSON_Indent.Indented (JSON.Make_Array (Items)) & LF);
   end Prune;

   --  Copies every skill of From, with what is in its folder, into Folder, and
   --  returns their names.
   function Copy_Skills (From, Folder : String) return Lists.Vector is
      Names : constant Lists.Vector :=
        Entries (From, Ada.Directories.Directory);
   begin
      for Name of Names loop
         Copy_Over
           (From & "/" & To_String (Name), Folder & "/" & To_String (Name));
      end loop;
      return Names;
   end Copy_Skills;

   --  Removes the files that the manifest of the command folder Folder names,
   --  and the manifest. Everything else stays, and a folder with no manifest
   --  is not touched.
   procedure Remove_Commands (Folder : String) is
   begin
      if not Is_File (Folder & "/" & Manifest) then
         return;
      end if;
      for Name of Listed (Folder) loop
         if Is_File (Folder & "/" & To_String (Name)) then
            Ada.Directories.Delete_File (Folder & "/" & To_String (Name));
         end if;
      end loop;
      Ada.Directories.Delete_File (Folder & "/" & Manifest);
   end Remove_Commands;

   function Install_Skills (From, Folder : String) return String is
      Names : constant Lists.Vector := Copy_Skills (From, Folder);
   begin
      Prune (Folder, Names);
      return Synapse.Core.Decimal_Image.Image (Natural (Names.Length));
   end Install_Skills;

   package Member_Vectors is new Ada.Containers.Vectors
     (Positive, JSON.Member, "=" => JSON."=");

   package Value_Vectors is new Ada.Containers.Vectors
     (Positive, JSON.Value, "=" => JSON."=");

   function Empty_Object return JSON.Value is
      None : constant JSON.Member_Array (1 .. 0) := [];
   begin
      return JSON.Make_Object (None);
   end Empty_Object;

   function Members_Of (Object : JSON.Value) return Member_Vectors.Vector is
      Result : Member_Vectors.Vector;
   begin
      for I in 1 .. JSON.Length (Object) loop
         Result.Append
           (JSON.Member'
              (Key  => To_Unbounded_String (JSON.Member_Key (Object, I)),
               Item => JSON.Member_At (Object, I)));
      end loop;
      return Result;
   end Members_Of;

   --  Object with the member Key set to Item, in its place when it has one
   --  and after the others when not.
   function With_Member
     (Object : JSON.Value; Key : String; Item : JSON.Value) return JSON.Value
   is
      All_Of : Member_Vectors.Vector := Members_Of (Object);
   begin
      All_Of.Append
        (JSON.Member'(Key => To_Unbounded_String (Key), Item => Item));
      declare
         Members : JSON.Member_Array (1 .. Natural (All_Of.Length));
      begin
         for I in Members'Range loop
            Members (I) := All_Of (I);
         end loop;
         return JSON.Make_Object (Members);
      end;
   end With_Member;

   function As_Array (Items : Value_Vectors.Vector) return JSON.Value is
      Result : JSON.Value_Array (1 .. Natural (Items.Length));
   begin
      for I in Result'Range loop
         Result (I) := Items (I);
      end loop;
      return JSON.Make_Array (Result);
   end As_Array;

   --  The JSON in the file at Path, which must be an object; Default when
   --  there is no file.
   function Object_In (Path : String; Default : JSON.Value) return JSON.Value
   is
   begin
      if not Is_File (Path) then
         return Default;
      end if;
      declare
         Parsed : constant JSON.Parse_Result := JSON.Parse (Read_Text (Path));
      begin
         if not Parsed.Ok then
            raise Failed with
              Path & " has invalid JSON -- fix or back it up manually "
              & "before re-running";
         elsif JSON.Kind_Of (Parsed.Item) /= JSON.JSON_Object then
            raise Failed with
              Path & " is not a JSON object -- fix or back it up manually "
              & "before re-running";
         end if;
         return Parsed.Item;
      end;
   end Object_In;

   --  Whether a shell would split or read something in a path: a space, a
   --  quote, an escape or any of the characters it gives a meaning to. A `~`
   --  is only read at the start of a word, and a path is absolute, so a short
   --  Windows name such as `RUNNER~1` is left as it is.
   function Needs_Quoting (Path : String) return Boolean is
   begin
      for C of Path loop
         if C in ' ' | ASCII.HT | ''' | '"' | '\' | '$' | '`' | '&' | ';'
                | '|' | '<' | '>' | '(' | ')' | '*' | '?' | '[' | ']' | '{'
                | '}' | '!' | '#' | '^' | '%'
         then
            return True;
         end if;
      end loop;
      return False;
   end Needs_Quoting;

   function Shell_Word (Path : String) return String is
      Result : Unbounded_String;
   begin
      if not Needs_Quoting (Path) then
         return Path;
      end if;
      Append (Result, '"');
      for C of Path loop
         if C in '\' | '"' | '$' | '`' then
            Append (Result, '\');
         end if;
         Append (Result, C);
      end loop;
      Append (Result, '"');
      return To_String (Result);
   end Shell_Word;

   --  The hook template with the hook program's path where the bare name is.
   function Rendered (V : JSON.Value; Hook : String) return JSON.Value is
      Prefix : constant String := Hook_Name & " ";
   begin
      case JSON.Kind_Of (V) is
         when JSON.JSON_Array =>
            declare
               Items : Value_Vectors.Vector;
            begin
               for I in 1 .. JSON.Length (V) loop
                  Items.Append (Rendered (JSON.Element (V, I), Hook));
               end loop;
               return As_Array (Items);
            end;

         when JSON.JSON_Object =>
            declare
               Result : JSON.Value := Empty_Object;
            begin
               for I in 1 .. JSON.Length (V) loop
                  declare
                     Key  : constant String := JSON.Member_Key (V, I);
                     Item : constant JSON.Value := JSON.Member_At (V, I);
                  begin
                     if Key = "command"
                       and then JSON.Kind_Of (Item) = JSON.JSON_String
                       and then Ada.Strings.Fixed.Head
                                  (JSON.As_String (Item), Prefix'Length) =
                                Prefix
                     then
                        Result :=
                          With_Member
                            (Result, Key,
                             JSON.Make_String
                               (Shell_Word (Hook)
                                & JSON.As_String (Item)
                                    (JSON.As_String (Item)'First
                                     + Hook_Name'Length ..
                                     JSON.As_String (Item)'Last)));
                     else
                        Result :=
                          With_Member (Result, Key, Rendered (Item, Hook));
                     end if;
                  end;
               end loop;
               return Result;
            end;

         when others =>
            return V;
      end case;
   end Rendered;

   --  Whether a hook command starts the hook program, wherever it is kept:
   --  its first word's file name is the program's, so that a copy installed
   --  at another path is still recognised as Synapse's own.
   function Is_Our_Command (Command : String) return Boolean is
      Quoted     : constant Boolean :=
        Command'Length > 0 and then Command (Command'First) = '"';
      Word_Start : constant Natural :=
        (if Quoted then Command'First + 1 else Command'First);
      Word_End   : Natural := Command'Last;
      Name_At    : Natural := Word_Start;
      Scan       : Natural := Word_Start;
   begin
      --  A quoted word ends at the first quote that is not escaped, any other
      --  at the first space.
      while Scan <= Command'Last loop
         if Quoted and then Command (Scan) = '\' then
            Scan := Scan + 2;
         elsif (Quoted and then Command (Scan) = '"')
           or else (not Quoted and then Command (Scan) = ' ')
         then
            Word_End := Scan - 1;
            exit;
         else
            Scan := Scan + 1;
         end if;
      end loop;
      for I in Word_Start .. Word_End loop
         if Is_Separator (Command (I)) then
            Name_At := I + 1;
         end if;
      end loop;
      declare
         Name : constant String := Command (Name_At .. Word_End);
      begin
         return Name = Hook_Name
           or else (On_Windows and then Name = Hook_Name & ".exe");
      end;
   end Is_Our_Command;

   --  A group of hooks, all of which start the hook program: what an earlier
   --  run wrote.
   function Is_Our_Group (Group : JSON.Value) return Boolean is
   begin
      if JSON.Kind_Of (Group) /= JSON.JSON_Object
        or else not JSON.Has_Member (Group, "hooks")
        or else JSON.Kind_Of (JSON.Member_Value (Group, "hooks")) /=
                JSON.JSON_Array
      then
         return False;
      end if;
      declare
         Hooks : constant JSON.Value := JSON.Member_Value (Group, "hooks");
      begin
         for I in 1 .. JSON.Length (Hooks) loop
            declare
               Hook : constant JSON.Value := JSON.Element (Hooks, I);
            begin
               if JSON.Kind_Of (Hook) /= JSON.JSON_Object
                 or else not JSON.Has_Member (Hook, "command")
                 or else JSON.Kind_Of (JSON.Member_Value (Hook, "command")) /=
                         JSON.JSON_String
                 or else not Is_Our_Command
                               (JSON.As_String
                                  (JSON.Member_Value (Hook, "command")))
               then
                  return False;
               end if;
            end;
         end loop;
      end;
      return True;
   end Is_Our_Group;

   --  The hooks Existing has, with those of an earlier run replaced by
   --  Fresh's and the rest left as they are.
   function Merged (Existing, Fresh : JSON.Value) return JSON.Value is
      Result : JSON.Value := Existing;
   begin
      for I in 1 .. JSON.Length (Fresh) loop
         declare
            Event  : constant String := JSON.Member_Key (Fresh, I);
            Groups : Value_Vectors.Vector;
            Added  : constant JSON.Value := JSON.Member_At (Fresh, I);
         begin
            if JSON.Has_Member (Result, Event) then
               declare
                  Before : constant JSON.Value :=
                    JSON.Member_Value (Result, Event);
               begin
                  if JSON.Kind_Of (Before) /= JSON.JSON_Array then
                     raise Failed with
                       "the hooks of " & Event & " are not a list -- fix or "
                       & "back it up manually before re-running";
                  end if;
                  for J in 1 .. JSON.Length (Before) loop
                     if not Is_Our_Group (JSON.Element (Before, J)) then
                        Groups.Append (JSON.Element (Before, J));
                     end if;
                  end loop;
               end;
            end if;
            for J in 1 .. JSON.Length (Added) loop
               Groups.Append (JSON.Element (Added, J));
            end loop;
            Result := With_Member (Result, Event, As_Array (Groups));
         end;
      end loop;
      return Result;
   end Merged;

   --  The hooks of Settings' "hooks" member, which is an object when there is
   --  one.
   function Hooks_Of
     (Settings : JSON.Value; Path : String) return JSON.Value is
   begin
      if not JSON.Has_Member (Settings, "hooks")
        or else JSON.Kind_Of (JSON.Member_Value (Settings, "hooks")) =
                JSON.JSON_Null
      then
         return Empty_Object;
      elsif JSON.Kind_Of (JSON.Member_Value (Settings, "hooks")) /=
            JSON.JSON_Object
      then
         raise Failed with
           Path & " has a hooks entry that is not an object -- fix or back "
           & "it up manually before re-running";
      end if;
      return JSON.Member_Value (Settings, "hooks");
   end Hooks_Of;

   function Parsed_Template (Path : String) return JSON.Value is
      Parsed : constant JSON.Parse_Result := JSON.Parse (Read_Text (Path));
   begin
      if not Parsed.Ok or else JSON.Kind_Of (Parsed.Item) /= JSON.JSON_Object
        or else not JSON.Has_Member (Parsed.Item, "hooks")
      then
         raise Failed with Path & " is not a hooks template";
      end if;
      return JSON.Member_Value (Parsed.Item, "hooks");
   end Parsed_Template;

   function With_Hooks
     (Settings : Synapse.Core.JSON.Value; Path, Template, Hook : String)
      return Synapse.Core.JSON.Value
   is
      Fresh : constant JSON.Value :=
        Rendered (Parsed_Template (Template), Hook);
   begin
      return
        With_Member
          (Settings, "hooks", Merged (Hooks_Of (Settings, Path), Fresh));
   end With_Hooks;

end Synapse.Adapters.Installations;
