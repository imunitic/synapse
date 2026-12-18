with Ada.Directories;
with Ada.IO_Exceptions;
with Ada.Strings.Unbounded;

with Synapse.Adapters.File_Bytes;
with Synapse.Core.Text_Lists;

package body Synapse.Adapters.View_Loader is

   use Ada.Strings.Unbounded;
   use type Vault_Views.Definition_Kind;

   package Source_Errors renames Vault_Views.Source_Errors;

   Largest_File : constant := 1_024 * 1_024;

   --  The folder of each kind, under the vault's `.synapse/` and under the
   --  content root.
   function Folder (Kind : Vault_Views.Definition_Kind) return String is
     (case Kind is
         when Vault_Views.View_Definition   => "views",
         when Vault_Views.Report_Definition => "reports");

   function Noun (Kind : Vault_Views.Definition_Kind) return String is
     (case Kind is
         when Vault_Views.View_Definition   => "view",
         when Vault_Views.Report_Definition => "report");

   function Join (Directory, Name : String) return String is
     (if Directory'Length > 0 and then Directory (Directory'Last) = '/'
      then Directory & Name
      else Directory & "/" & Name);

   --  One `.synapse` file of one source. Usable only when it read, parsed,
   --  checked and is the only file of its source with that id.
   type Found_File is record
      Kind   : Vault_Views.Definition_Kind;
      Stem   : Unbounded_String;
      Path   : Unbounded_String;
      Usable : Boolean := False;
      Item   : Vault_Views.Definition;
   end record;

   package Found_Vectors is new Ada.Containers.Vectors
     (Positive, Found_File);

   package Sorting is new Core.Text_Lists.Vectors.Generic_Sorting;

   --  The names of the `.synapse` files directly in Directory, sorted; none
   --  when it is not there.
   function Names_In (Directory : String) return Core.Text_Lists.Vector is
      use Ada.Directories;
      Names  : Core.Text_Lists.Vector;
      Search : Search_Type;
      Item   : Directory_Entry_Type;
   begin
      if not Exists (Directory)
        or else Ada.Directories.Kind (Directory) /= Ada.Directories.Directory
      then
         return Names;
      end if;
      Start_Search
        (Search, Directory, "",
         [Ordinary_File => True, others => False]);
      while More_Entries (Search) loop
         Get_Next_Entry (Search, Item);
         declare
            Simple : constant String := Simple_Name (Item);
         begin
            if Simple'Length > Extension'Length
              and then Simple (Simple'First) /= '.'
              and then Simple (Simple'Last - Extension'Length + 1
                               .. Simple'Last) = Extension
            then
               Names.Append (To_Unbounded_String (Simple));
            end if;
         end;
      end loop;
      End_Search (Search);
      Sorting.Sort (Names);
      return Names;
   end Names_In;

   function Load
     (Vars : in out Synapse.Ports.Variables.Variables'Class; Vault : String)
      return Loaded
   is
      Result : Loaded;

      function Error_In
        (File, Message : String; Line, Column : Positive := 1)
         return Source_Errors.Source_Error
      is
        (Source_Errors.With_File
           (Source_Errors.Make (Message, Line, Column), File));

      --  Reads one file of the folder of Kind into Into, usable or not.
      procedure Read_File
        (Kind : Vault_Views.Definition_Kind;
         Path, Name : String;
         Into : in out Found_Vectors.Vector)
      is
         Stem  : constant String :=
           Name (Name'First .. Name'Last - Extension'Length);
         Found : Found_File :=
           (Kind   => Kind,
            Stem   => To_Unbounded_String (Stem),
            Path   => To_Unbounded_String (Path),
            Usable => False,
            Item   => <>);
      begin
         declare
            Source : constant String := File_Bytes.Read (Path, Largest_File);
            Read   : constant Vault_Views.Read_Results.Result :=
              Vault_Views.Read (Source, Path);
         begin
            if not Vault_Views.Read_Results.Is_Success (Read) then
               Result.Problems.Append
                 (Vault_Views.Read_Results.Error (Read));
            else
               declare
                  Item     : constant Vault_Views.Definition :=
                    Vault_Views.Read_Results.Value (Read);
                  Declared : constant String :=
                    (case Item.Kind is
                        when Vault_Views.View_Definition   =>
                          To_String (Item.The_View.Id),
                        when Vault_Views.Report_Definition =>
                          To_String (Item.The_Report.Id));
               begin
                  if Item.Kind /= Kind then
                     Result.Problems.Append
                       (Error_In
                          (Path,
                           "'" & Declared & "' is a " & Noun (Item.Kind)
                           & ", so it belongs in " & Folder (Item.Kind)
                           & "/, not in " & Folder (Kind) & "/"));
                  elsif Declared /= Stem then
                     Result.Problems.Append
                       (Error_In
                          (Path,
                           "the file name must be the name it declares: '"
                           & Stem & "' declares '" & Declared & "'"));
                  else
                     Found.Item   := Item;
                     Found.Usable := True;
                  end if;
               end;
            end if;
         end;
         Into.Append (Found);
      exception
         when Ada.IO_Exceptions.Name_Error | Ada.IO_Exceptions.Use_Error
            | Ada.IO_Exceptions.Device_Error | File_Bytes.Too_Large =>
            Result.Problems.Append
              (Error_In
                 (Path,
                  "cannot be read: it is missing, unreadable or larger than"
                  & Natural'Image (Largest_File / 1_024) & " KiB"));
            Into.Append (Found);
      end Read_File;

      --  Every file of one source, `<Root>/views/` and `<Root>/reports/`,
      --  with two files of one id made unusable.
      function Read_Source (Root : String) return Found_Vectors.Vector is
         Files : Found_Vectors.Vector;
      begin
         for Kind in Vault_Views.Definition_Kind loop
            declare
               Directory : constant String := Join (Root, Folder (Kind));
            begin
               for Name of Names_In (Directory) loop
                  Read_File
                    (Kind, Join (Directory, To_String (Name)),
                     To_String (Name), Files);
               end loop;
            end;
         end loop;
         for I in Files.First_Index .. Files.Last_Index loop
            for J in Files.First_Index .. Files.Last_Index loop
               if I /= J and then Files (I).Stem = Files (J).Stem then
                  Result.Problems.Append
                    (Error_In
                       (To_String (Files (I).Path),
                        "'" & To_String (Files (I).Stem)
                        & "' is defined in both "
                        & To_String (Files (I).Path) & " and "
                        & To_String (Files (J).Path)
                        & ", so neither can be used"));
               end if;
            end loop;
         end loop;
         for I in Files.First_Index .. Files.Last_Index loop
            for J in Files.First_Index .. Files.Last_Index loop
               if I /= J and then Files (I).Stem = Files (J).Stem then
                  Files (I).Usable := False;
               end if;
            end loop;
         end loop;
         return Files;
      end Read_Source;

      Ours : constant Found_Vectors.Vector :=
        Read_Source (Join (Vault, ".synapse"));

      --  Whether the vault has a file, usable or not, of this kind and stem.
      function In_Vault
        (Kind : Vault_Views.Definition_Kind; Stem : Unbounded_String)
         return Boolean
      is (for some F of Ours => F.Kind = Kind and then F.Stem = Stem);

      procedure Take (F : Found_File; Shipped : Boolean) is
      begin
         if not F.Usable then
            return;
         end if;
         case F.Item.Kind is
            when Vault_Views.View_Definition =>
               declare
                  Item : Vault_Views.View := F.Item.The_View;
               begin
                  Item.Shipped := Shipped;
                  Result.Views.Append (Item);
               end;
            when Vault_Views.Report_Definition =>
               declare
                  Item : Vault_Views.Report := F.Item.The_Report;
               begin
                  Item.Shipped := Shipped;
                  Result.Reports.Append (Item);
               end;
         end case;
      end Take;

      Root : constant Synapse.Ports.Variables.Maybe_Value :=
        Vars.Get ("SYNAPSE_CONTENT_ROOT");
   begin
      for F of Ours loop
         Take (F, Shipped => False);
      end loop;
      if Root.Found and then Length (Root.Value) > 0 then
         for F of Read_Source (To_String (Root.Value)) loop
            if not In_Vault (F.Kind, F.Stem) then
               Take (F, Shipped => True);
            end if;
         end loop;
      end if;

      declare
         Resolved : Vault_Views.Report_Vectors.Vector;
      begin
         for Item of Result.Reports loop
            declare
               One     : Vault_Views.Report := Item;
               Missing : constant Vault_Views.Error_Options.Option :=
                 Vault_Views.Resolve (One, Result.Views);
            begin
               if Missing.Found then
                  Result.Problems.Append (Missing.Value);
               else
                  Resolved.Append (One);
               end if;
            end;
         end loop;
         Result.Reports := Resolved;
      end;
      return Result;
   end Load;

end Synapse.Adapters.View_Loader;
