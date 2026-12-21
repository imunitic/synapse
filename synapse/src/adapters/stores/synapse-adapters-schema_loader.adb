with Ada.Directories;
with Ada.IO_Exceptions;
with Ada.Text_IO;

with Synapse.Adapters.Conf_Files;
with Synapse.Adapters.File_Bytes;
with Synapse.Core.Note_Operators;
with Synapse.Core.Note_Schema;
with Synapse.Core.Text_Lists;

package body Synapse.Adapters.Schema_Loader is

   use Ada.Strings.Unbounded;

   package Language renames Synapse.Core.Language;
   package Schema_Language renames Synapse.Core.Schema_Language;
   package Source_Errors renames Synapse.Core.Language.Source_Errors;
   package Read_Results renames Schema_Language.Read_Results;
   package Note_Schema renames Synapse.Core.Note_Schema;
   package Note_Operators renames Synapse.Core.Note_Operators;

   Largest_Schema     : constant := 1_024 * 1_024;
   Largest_Vocabulary : constant := 4 * 1_024 * 1_024;

   function Failed (Name : String) return Load_Result is
     (Load_Results.Failure (To_Unbounded_String (Name)));

   function Failed (Error : Source_Errors.Source_Error) return Load_Result is
     (Failed (Source_Errors.Image (Error)));

   function Kind_Word (K : Schema_Language.Kind) return String is
     (case K is
        when Schema_Language.Schema_Kind   => "a Schema",
        when Schema_Language.Override_Kind => "an Override");

   --  The definition in the file at Path, which must be of kind Want and
   --  have the id Id; anything wrong is the error, with Path as its file. A
   --  missing or too large file raises as File_Bytes.Read does.
   function Read_Checked
     (Path : String; Want : Schema_Language.Kind; Id : String)
      return Read_Results.Result
   is
      Read : constant Read_Results.Result :=
        Schema_Language.Read (File_Bytes.Read (Path, Largest_Schema), Path);

      function Wrong
        (Message : String; At_Ref : Language.Reference)
         return Read_Results.Result is
        (Read_Results.Failure
           (Source_Errors.With_File
              (Source_Errors.Make (Message, At_Ref.Line, At_Ref.Column),
               Path)));
   begin
      if not Read_Results.Is_Success (Read) then
         return Read;
      end if;
      declare
         Def : constant Language.Definition := Read_Results.Value (Read);
      begin
         if Schema_Language.Kind_Of (Def) /= Want then
            return
              Wrong
                ("expected " & Kind_Word (Want) & ", found "
                 & Kind_Word (Schema_Language.Kind_Of (Def)),
                 Def.Keyword);
         end if;
         if Schema_Language.Id_Of (Def) /= Id then
            return
              Wrong
                ("the schema in this file is " & Schema_Language.Id_Of (Def)
                 & ", but its path says " & Id,
                 Def.Name);
         end if;
         return Read;
      end;
   end Read_Checked;

   function Override_Path (Vault, Schema_Id : String) return String is
     (Vault & "/.synapse/schema-overrides/" & Schema_Id & ".synapse");

   function No_Shipped_Message (Schema_Id : String) return String is
     ("no shipped schema " & Schema_Id & " for this override");

   function Vault_Schema_Path (Vault, Schema_Id : String) return String is
     (Vault & "/.synapse/schema/" & Schema_Id & ".synapse");

   function Package_Path (Root, Schema_Id : String) return String is
     (Root & "/schema/" & Schema_Id & ".synapse");

   --  The content root, or empty when there is none.
   function Content_Root (V : Variables) return String is
      Root : constant Synapse.Ports.Variables.Maybe_Value :=
        V.Get ("SYNAPSE_CONTENT_ROOT");
   begin
      return (if Root.Found then To_String (Root.Value) else "");
   end Content_Root;

   --  Whether the package has a schema Schema_Id; never without a root.
   function Is_Shipped (Root, Schema_Id : String) return Boolean is
     (Root'Length > 0
      and then Ada.Directories.Exists (Package_Path (Root, Schema_Id)));

   --  The reserved-id error for the vault file at Path: at the name of the
   --  definition in it, or at line 1, column 1 when it cannot be read.
   function Reserved_Error
     (Path, Schema_Id : String) return Source_Errors.Source_Error
   is
      Line, Column : Positive := 1;
   begin
      begin
         declare
            Read : constant Read_Results.Result :=
              Schema_Language.Read
                (File_Bytes.Read (Path, Largest_Schema), Path);
         begin
            if Read_Results.Is_Success (Read) then
               Line   := Read_Results.Value (Read).Name.Line;
               Column := Read_Results.Value (Read).Name.Column;
            end if;
         end;
      exception
         when Ada.IO_Exceptions.Name_Error | Ada.IO_Exceptions.Use_Error
            | Ada.IO_Exceptions.Device_Error | File_Bytes.Too_Large =>
            null;
      end;
      return
        Source_Errors.With_File
          (Source_Errors.Make
             (Schema_Id & " is a shipped schema; copy it under a kind name "
              & "of your own",
              Line, Column),
           Path);
   end Reserved_Error;

   function Locate (V : Variables; Vault, Schema_Id : String) return Location
   is
      Root : constant String := Content_Root (V);
   begin
      if not Is_Safe_Schema_Id (Schema_Id) then
         return (Found => False, Source => From_Package, Path => <>);
      end if;
      if Vault'Length > 0
        and then Ada.Directories.Exists (Vault_Schema_Path (Vault, Schema_Id))
      then
         return
           (Found  => True,
            Source => From_Vault,
            Path   =>
              To_Unbounded_String (Vault_Schema_Path (Vault, Schema_Id)));
      end if;
      if Root'Length = 0 then
         return (Found => False, Source => From_Package, Path => <>);
      end if;
      return
        (Found  => Ada.Directories.Exists (Package_Path (Root, Schema_Id)),
         Source => From_Package,
         Path   => To_Unbounded_String (Package_Path (Root, Schema_Id)));
   end Locate;

   function Load_Schema
     (V : Variables; Vault : String; Schema_Id : String) return Load_Result
   is
      Root  : constant String   := Content_Root (V);
      Where : constant Location := Locate (V, Vault, Schema_Id);
      Path  : constant String   := To_String (Where.Path);
   begin
      if Where.Found and then Where.Source = From_Vault then
         if Is_Shipped (Root, Schema_Id) then
            return Failed (Reserved_Error (Path, Schema_Id));
         end if;
         declare
            Own : constant Read_Results.Result :=
              Read_Checked (Path, Schema_Language.Schema_Kind, Schema_Id);
         begin
            if not Read_Results.Is_Success (Own) then
               return Failed (Read_Results.Error (Own));
            end if;
            return
              Load_Results.Success
                (Schema_Language.To_JSON (Read_Results.Value (Own)));
         end;
      end if;

      if Root'Length = 0 then
         return Failed ("ContentRootMissing");
      end if;
      if not Where.Found then
         return Failed ("FileNotFound");
      end if;

      declare
         Base : constant Read_Results.Result :=
           Read_Checked (Path, Schema_Language.Schema_Kind, Schema_Id);
         Patch_Path : constant String := Override_Path (Vault, Schema_Id);
      begin
         if not Read_Results.Is_Success (Base) then
            return Failed (Read_Results.Error (Base));
         end if;
         if Vault'Length = 0 or else not Ada.Directories.Exists (Patch_Path)
         then
            return
              Load_Results.Success
                (Schema_Language.To_JSON (Read_Results.Value (Base)));
         end if;

         declare
            Patch : constant Read_Results.Result :=
              Read_Checked
                (Patch_Path, Schema_Language.Override_Kind, Schema_Id);
         begin
            if not Read_Results.Is_Success (Patch) then
               return Failed (Read_Results.Error (Patch));
            end if;

            declare
               Applied : constant Read_Results.Result :=
                 Schema_Language.Apply
                   (Read_Results.Value (Base), Read_Results.Value (Patch));
            begin
               if not Read_Results.Is_Success (Applied) then
                  return
                    Failed
                      (Source_Errors.With_File
                         (Read_Results.Error (Applied), Patch_Path));
               end if;
               return
                 Load_Results.Success
                   (Schema_Language.To_JSON (Read_Results.Value (Applied)));
            end;
         end;
      end;
   exception
      when Ada.IO_Exceptions.Name_Error | Ada.IO_Exceptions.Use_Error =>
         return Failed ("FileNotFound");
      when File_Bytes.Too_Large                                       =>
         return Failed ("StreamTooLong");
   end Load_Schema;

   function Apply_Override
     (V : Variables; Override : Synapse.Core.Language.Definition)
      return Synapse.Core.Schema_Language.Read_Results.Result
   is
      Root : constant String := Content_Root (V);
      Id   : constant String := Schema_Language.Id_Of (Override);
   begin
      if not Is_Safe_Schema_Id (Id) or else not Is_Shipped (Root, Id) then
         return
           Read_Results.Failure
             (Source_Errors.Make
                (No_Shipped_Message (Id), Override.Name.Line,
                 Override.Name.Column));
      end if;
      declare
         Path : constant String := Package_Path (Root, Id);
         Base : Read_Results.Result;
      begin
         begin
            Base := Read_Checked (Path, Schema_Language.Schema_Kind, Id);
         exception
            when Ada.IO_Exceptions.Name_Error | Ada.IO_Exceptions.Use_Error
               | Ada.IO_Exceptions.Device_Error | File_Bytes.Too_Large =>
               return
                 Read_Results.Failure
                   (Source_Errors.With_File
                      (Source_Errors.Make
                         ("cannot be read: it is missing, unreadable or "
                          & "larger than"
                          & Natural'Image (Largest_Schema / 1_024) & " KiB",
                          1, 1),
                       Path));
         end;
         if not Read_Results.Is_Success (Base) then
            return Base;
         end if;
         return Schema_Language.Apply (Read_Results.Value (Base), Override);
      end;
   end Apply_Override;

   package Sorting is new Core.Text_Lists.Vectors.Generic_Sorting;

   --  The simple names of the entries of Directory of kind Of_Kind, sorted,
   --  without dot entries; none when Directory is not there.
   function Names_In
     (Directory : String; Of_Kind : Ada.Directories.File_Kind)
      return Core.Text_Lists.Vector
   is
      use Ada.Directories;
      Names  : Core.Text_Lists.Vector;
      Search : Search_Type;
      Item   : Directory_Entry_Type;
      Filter : Filter_Type := [others => False];
   begin
      if not Exists (Directory)
        or else Kind (Directory) /= Ada.Directories.Directory
      then
         return Names;
      end if;
      Filter (Of_Kind) := True;
      Start_Search (Search, Directory, "", Filter);
      while More_Entries (Search) loop
         Get_Next_Entry (Search, Item);
         declare
            Simple : constant String := Simple_Name (Item);
         begin
            if Simple (Simple'First) /= '.' then
               Names.Append (To_Unbounded_String (Simple));
            end if;
         end;
      end loop;
      End_Search (Search);
      Sorting.Sort (Names);
      return Names;
   end Names_In;

   --  The ids of the `{kind}/v{n}.synapse` files under Directory, sorted.
   function Ids_In (Directory : String) return Core.Text_Lists.Vector is
      Extension : constant String := ".synapse";
      Ids       : Core.Text_Lists.Vector;
   begin
      for Kind_Name of Names_In (Directory, Ada.Directories.Directory) loop
         for Name of Names_In
           (Directory & "/" & To_String (Kind_Name),
            Ada.Directories.Ordinary_File)
         loop
            declare
               Simple : constant String := To_String (Name);
            begin
               if Simple'Length > Extension'Length + 1
                 and then Simple (Simple'First) = 'v'
                 and then Simple (Simple'Last - Extension'Length + 1
                                  .. Simple'Last) = Extension
               then
                  Ids.Append
                    (Kind_Name & "/"
                     & Simple (Simple'First
                               .. Simple'Last - Extension'Length));
               end if;
            end;
         end loop;
      end loop;
      return Ids;
   end Ids_In;

   function Check_Files
     (V : Variables; Vault : String) return Problem_Vectors.Vector
   is
      Root     : constant Synapse.Ports.Variables.Maybe_Value :=
        V.Get ("SYNAPSE_CONTENT_ROOT");
      Has_Root : constant Boolean :=
        Root.Found and then Length (Root.Value) > 0;
      Root_Text : constant String := Content_Root (V);
      Problems : Problem_Vectors.Vector;

      function Shipped_Path (Id : String) return String is
        (To_String (Root.Value) & "/schema/" & Id & ".synapse");

      procedure Problem
        (Path, Message : String; Line, Column : Positive := 1) is
      begin
         Problems.Append
           (Source_Errors.With_File
              (Source_Errors.Make (Message, Line, Column), Path));
      end Problem;

      --  The definition at Path, checked by Read_Checked; Ok is False, with
      --  a problem added, when it is not usable.
      procedure Read_One
        (Path : String; Want : Schema_Language.Kind; Id : String;
         Def  : out Read_Results.Result; Ok : out Boolean) is
      begin
         Def := Read_Checked (Path, Want, Id);
         Ok  := Read_Results.Is_Success (Def);
         if not Ok then
            Problems.Append (Read_Results.Error (Def));
         end if;
      exception
         when Ada.IO_Exceptions.Name_Error | Ada.IO_Exceptions.Use_Error
            | Ada.IO_Exceptions.Device_Error | File_Bytes.Too_Large =>
            Problem
              (Path,
               "cannot be read: it is missing, unreadable or larger than"
               & Natural'Image (Largest_Schema / 1_024) & " KiB");
            Ok := False;
      end Read_One;

      --  Validate_Schema over the document of Def, a problem at line 1,
      --  column 1 of Path when it fails.
      procedure Validate (Path, Id : String; Def : Language.Definition) is
         Valid : constant Note_Schema.Check_Result :=
           Note_Schema.Validate_Schema
             (Schema_Language.To_JSON (Def), Id, Note_Operators.Operators);
      begin
         if not Note_Schema.Check_Results.Is_Success (Valid) then
            Problem
              (Path, To_String (Note_Schema.Check_Results.Error (Valid)));
         end if;
      end Validate;
   begin
      if Has_Root then
         for Id of Ids_In (To_String (Root.Value) & "/schema") loop
            declare
               Path : constant String := Shipped_Path (To_String (Id));
               Def  : Read_Results.Result;
               Ok   : Boolean;
            begin
               Read_One
                 (Path, Schema_Language.Schema_Kind, To_String (Id), Def, Ok);
               if Ok then
                  Validate (Path, To_String (Id), Read_Results.Value (Def));
               end if;
            end;
         end loop;
      end if;

      if Vault'Length = 0 then
         return Problems;
      end if;
      for Id of Ids_In (Vault & "/.synapse/schema") loop
         declare
            Path : constant String :=
              Vault_Schema_Path (Vault, To_String (Id));
            Def  : Read_Results.Result;
            Ok   : Boolean;
         begin
            if Has_Root and then Is_Shipped (Root_Text, To_String (Id)) then
               Problems.Append (Reserved_Error (Path, To_String (Id)));
            else
               Read_One
                 (Path, Schema_Language.Schema_Kind, To_String (Id), Def, Ok);
               if Ok then
                  Validate (Path, To_String (Id), Read_Results.Value (Def));
               end if;
            end if;
         end;
      end loop;
      for Id of Ids_In (Vault & "/.synapse/schema-overrides") loop
         declare
            Path : constant String := Override_Path (Vault, To_String (Id));
            Over : Read_Results.Result;
            Ok   : Boolean;
         begin
            Read_One
              (Path, Schema_Language.Override_Kind, To_String (Id), Over, Ok);
            if Ok and then Has_Root then
               if not Ada.Directories.Exists (Shipped_Path (To_String (Id)))
               then
                  Problem
                    (Path, No_Shipped_Message (To_String (Id)),
                     Read_Results.Value (Over).Name.Line,
                     Read_Results.Value (Over).Name.Column);
               else
                  declare
                     Base : constant Read_Results.Result :=
                       Read_Checked
                         (Shipped_Path (To_String (Id)),
                          Schema_Language.Schema_Kind, To_String (Id));
                  begin
                     --  A broken shipped schema is the shipped file's
                     --  problem, already reported above.
                     if Read_Results.Is_Success (Base) then
                        declare
                           Applied : constant Read_Results.Result :=
                             Schema_Language.Apply
                               (Read_Results.Value (Base),
                                Read_Results.Value (Over));
                        begin
                           if Read_Results.Is_Success (Applied) then
                              Validate
                                (Path, To_String (Id),
                                 Read_Results.Value (Applied));
                           else
                              Problems.Append
                                (Source_Errors.With_File
                                   (Read_Results.Error (Applied), Path));
                           end if;
                        end;
                     end if;
                  exception
                     when Ada.IO_Exceptions.Name_Error
                        | Ada.IO_Exceptions.Use_Error
                        | Ada.IO_Exceptions.Device_Error
                        | File_Bytes.Too_Large =>
                        null;
                  end;
               end if;
            end if;
         end;
      end loop;
      return Problems;
   end Check_Files;

   function List_Schemas
     (V : Variables; Vault : String) return Listed_Vectors.Vector
   is
      Root   : constant String := Content_Root (V);
      Listed : Listed_Vectors.Vector;

      function Before (Left, Right : Listed_Schema) return Boolean is
        (Left.Id < Right.Id
         or else (Left.Id = Right.Id and then Left.Source < Right.Source));

      package Listed_Sorting is new Listed_Vectors.Generic_Sorting (Before);
   begin
      if Vault'Length > 0 then
         for Id of Ids_In (Vault & "/.synapse/schema") loop
            Listed.Append
              (Listed_Schema'
                 (Id       => Id,
                  Path     =>
                    To_Unbounded_String
                      (Vault_Schema_Path (Vault, To_String (Id))),
                  Source   => From_Vault,
                  Reserved => Is_Shipped (Root, To_String (Id))));
         end loop;
      end if;
      if Root'Length > 0 then
         for Id of Ids_In (Root & "/schema") loop
            Listed.Append
              (Listed_Schema'
                 (Id       => Id,
                  Path     =>
                    To_Unbounded_String (Package_Path (Root, To_String (Id))),
                  Source   => From_Package,
                  Reserved => False));
         end loop;
      end if;
      Listed_Sorting.Sort (Listed);
      return Listed;
   end List_Schemas;

   function Load_Vocabulary (V : Variables; Name : String) return Maybe_Text is
      Found : constant Conf_Files.Maybe_Path :=
        Conf_Files.Resolve_Conf_Path (V, Name);
   begin
      if not Found.Found then
         return (Found => False);
      end if;
      return
        (Found => True,
         Value =>
           To_Unbounded_String
             (File_Bytes.Read (To_String (Found.Value), Largest_Vocabulary)));
   exception
      when others =>
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "synapse: unreadable vocabulary conf: " & To_String (Found.Value));
         return (Found => False);
   end Load_Vocabulary;

   function Is_Safe_Schema_Id (Id : String) return Boolean is
      Segments : Natural := 0;
      Start    : Natural := Id'First;
   begin
      if Id'Length = 0 or else Id (Id'First) = '/'
        or else (for some C of Id => C = '\')
      then
         return False;
      end if;
      for I in Id'First .. Id'Last + 1 loop
         if I > Id'Last or else Id (I) = '/' then
            declare
               Segment : constant String := Id (Start .. I - 1);
            begin
               if Segment'Length = 0 or else Segment = "."
                 or else Segment = ".."
                 or else not
                 (for all C of Segment =>
                    C in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '_')
               then
                  return False;
               end if;
            end;
            Segments := Segments + 1;
            Start    := I + 1;
         end if;
      end loop;
      return Segments >= 2;
   end Is_Safe_Schema_Id;

end Synapse.Adapters.Schema_Loader;
