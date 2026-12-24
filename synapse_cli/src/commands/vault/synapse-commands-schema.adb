with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Directories;
with Ada.IO_Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.Schema_Loader;
with Synapse.Commands.Cli_Args;
with Synapse.Commands.Vault_Support;
with Synapse.Core.Decimal_Image;
with Synapse.Core.JSON;
with Synapse.Core.Language;
with Synapse.Core.Language.Source_Errors;
with Synapse.Core.Language.Terms;
with Synapse.Core.Note_Check;
with Synapse.Core.Note_Operators;
with Synapse.Core.Note_Schema;
with Synapse.Core.Schema_Language;
with Synapse.Core.Schema_Summary;
with Synapse.Ports.Store;

package body Synapse.Commands.Schema is

   use Ada.Strings.Unbounded;

   package Loader renames Synapse.Adapters.Schema_Loader;
   package Support renames Synapse.Commands.Vault_Support;
   package JSON renames Synapse.Core.JSON;
   package Language renames Synapse.Core.Language;
   package Source_Errors renames Synapse.Core.Language.Source_Errors;
   package Schema_Language renames Synapse.Core.Schema_Language;
   package Read_Results renames Schema_Language.Read_Results;
   package Note_Schema renames Synapse.Core.Note_Schema;
   package Port renames Synapse.Ports.Store;

   use type Loader.Schema_Source;
   use type Schema_Language.Kind;

   Prog : constant String    := "synapse schema";
   LF   : constant Character := Character'Val (10);
   HT   : constant Character := ASCII.HT;

   Largest_Schema : constant := 1_024 * 1_024;

   Usage_Text : constant String :=
     "usage: synapse schema list [--json]" & LF &
     "       synapse schema show <id> [--json]" & LF &
     "       synapse schema check <file>|- [--json]" & LF &
     "       synapse schema new <kind> [--json]" & LF & "" & LF &
     "  list   every schema: id, vault or package, and the notes that " &
     "declare it" & LF &
     "  show   a schema's text and what it says in words" & LF &
     "  check  the problems of one schema or override text, from a file " &
     "or stdin" & LF &
     "  new    a starting schema at .synapse/schema/<kind>/v1.synapse in " &
     "the vault" & LF;

   function Key (Name : String) return Unbounded_String renames
     To_Unbounded_String;

   function Image (N : Natural) return String renames
     Core.Decimal_Image.Image;

   function Text_Or_Null (Text : String) return JSON.Value is
     (if Text = "" then JSON.Null_Value else JSON.Make_String (Text));

   function Source_Word (Source : Loader.Schema_Source) return String is
     (if Source = Loader.From_Vault then "vault" else "package");

   --  A schema loaded and checked: its document, or what keeps it from use.
   type Loaded is record
      Ok      : Boolean := False;
      Doc     : JSON.Value;
      Problem : Unbounded_String;
   end record;

   --  The schema Id as a note of the vault at Vault would be checked against
   --  it: Load_Schema, then Validate_Schema.
   function Load (Env : Environment; Vault, Id : String) return Loaded is
      Got : constant Loader.Load_Result :=
        Loader.Load_Schema (Env.Vars.all, Vault, Id);
   begin
      if not Loader.Load_Results.Is_Success (Got) then
         return
           (Ok => False, Doc => JSON.Null_Value,
            Problem => Loader.Load_Results.Error (Got));
      end if;
      declare
         Valid : constant Note_Schema.Check_Result :=
           Note_Schema.Validate_Schema
             (Loader.Load_Results.Value (Got), Id,
              Synapse.Core.Note_Operators.Operators);
      begin
         if not Note_Schema.Check_Results.Is_Success (Valid) then
            return
              (Ok => False, Doc => JSON.Null_Value,
               Problem => Note_Schema.Check_Results.Error (Valid));
         end if;
      end;
      return
        (Ok => True, Doc => Loader.Load_Results.Value (Got), Problem => <>);
   end Load;

   --  The positional arguments of a subcommand and whether `--json` was
   --  among them. Bad is set for help or anything else that is not one.
   type Parsed is record
      Positional : Lists.Vector;
      As_JSON    : Boolean := False;
      Help       : Boolean := False;
   end record;

   function Parse (Args : Lists.Vector) return Parsed is
      Result : Parsed;
   begin
      for I in 2 .. Natural (Args.Length) loop
         declare
            Arg : constant String := To_String (Args (I));
         begin
            if Cli_Args.Is_Help (Arg) then
               Result.Help := True;
            elsif Arg = "--json" and then not Result.As_JSON then
               Result.As_JSON := True;
            else
               Result.Positional.Append (Args (I));
            end if;
         end;
      end loop;
      return Result;
   end Parse;

   package Count_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Natural);

   --  How many notes of the vault at Vault declare each schema id. Ok is
   --  False when the vault cannot be opened or listed; the reason is on
   --  standard error.
   procedure Count_Notes
     (Env    :     Environment; Vault : String; Counts : out Count_Maps.Map;
      Ok     : out Boolean)
   is
      Stack : Support.Store_Resolve.Stack;
   begin
      Counts.Clear;
      Support.Open (Env, Prog, Vault, Stack, Ok);
      if not Ok then
         return;
      end if;
      declare
         Store : constant not null access Port.Store'Class :=
           Support.Store_Resolve.Store (Stack);
      begin
         for Name of Store.List loop
            declare
               Got : constant Port.Maybe_Text := Store.Read (To_String (Name));
            begin
               if Got.Found then
                  declare
                     Declares : constant Core.Note_Check.Maybe_Text :=
                       Core.Note_Check.Schema_Id (To_String (Got.Value));
                  begin
                     if Declares.Found then
                        declare
                           Id : constant String := To_String (Declares.Value);
                        begin
                           if Counts.Contains (Id) then
                              Counts.Replace (Id, Counts (Id) + 1);
                           else
                              Counts.Insert (Id, 1);
                           end if;
                        end;
                     end if;
                  end;
               end if;
            exception
               when Port.Store_Failure | Port.Unsafe_Node
                 | Port.Node_Not_Found =>
                  null;
            end;
         end loop;
      end;
   exception
      when Port.Store_Failure | Port.Unsafe_Node | Port.Node_Not_Found =>
         Complain (Env, Prog & ": list failed" & LF);
         Ok := False;
   end Count_Notes;

   function Run_List
     (Env : Environment; Vault : String; As_JSON : Boolean) return Exit_Code
   is
      Listed : constant Loader.Listed_Vectors.Vector :=
        Loader.List_Schemas (Env.Vars.all, Vault);
      Counts : Count_Maps.Map;
      Ok     : Boolean;
      Items  : JSON.Value_Array (1 .. Natural (Listed.Length));
      Text   : Unbounded_String;
   begin
      Count_Notes (Env, Vault, Counts, Ok);
      if not Ok then
         return 1;
      end if;
      for I in Items'Range loop
         declare
            Item  : Loader.Listed_Schema renames Listed (I);
            Id    : constant String := To_String (Item.Id);
            Notes : constant Natural :=
              (if Counts.Contains (Id) then Counts (Id) else 0);
            --  A shipped schema that a reserved vault file shadows is
            --  loaded as the package has it.
            Shadowed : constant Boolean :=
              Item.Source = Loader.From_Package
              and then Loader.Locate (Env.Vars.all, Vault, Id).Source =
                Loader.From_Vault;
            Got : constant Loaded :=
              Load (Env, (if Shadowed then "" else Vault), Id);
            Summary : constant JSON.Value :=
              (if Got.Ok then Core.Schema_Summary.Summary_JSON (Got.Doc)
               else JSON.Null_Value);
         begin
            Items (I) := JSON.Make_Object
              ([(Key ("id"), JSON.Make_String (Id)),
                (Key ("source"), JSON.Make_String (Source_Word (Item.Source))),
                (Key ("path"), JSON.Make_String (To_String (Item.Path))),
                (Key ("notes"), JSON.Make_Integer (Long_Long_Integer (Notes))),
                (Key ("reserved"), JSON.Make_Boolean (Item.Reserved)),
                (Key ("overridden"),
                 JSON.Make_Boolean
                   (Item.Source = Loader.From_Package
                    and then Ada.Directories.Exists
                      (Loader.Override_Path (Vault, Id)))),
                (Key ("id_field"),
                 (if Got.Ok then JSON.Member_Value (Summary, "id_field")
                  else JSON.Null_Value)),
                (Key ("status"),
                 (if Got.Ok then JSON.Member_Value (Summary, "status")
                  else JSON.Null_Value)),
                (Key ("problem"), Text_Or_Null (To_String (Got.Problem)))]);
            Append
              (Text,
               Id & HT & Source_Word (Item.Source) & HT & Image (Notes) &
               (if Got.Ok then "" else HT & To_String (Got.Problem)) & LF);
         end;
      end loop;
      if As_JSON then
         Say
           (Env,
            JSON.To_String
              (JSON.Make_Object
                 ([(Key ("schemas"), JSON.Make_Array (Items))])) & LF);
      else
         Say (Env, To_String (Text));
      end if;
      return 0;
   end Run_List;

   --  An attribute's value as the text has it: a name or number as is, a
   --  string in quotes with JSON escapes, a rule as its source, patterns on
   --  one line.
   function Written (Item : Language.Value) return String is
     (case Item.Kind is
        when Language.Name_Value    => To_String (Item.Name),
        when Language.String_Value  =>
          JSON.To_String (JSON.Make_String (To_String (Item.Text))),
        when Language.Integer_Value =>
          Ada.Strings.Fixed.Trim
            (Long_Long_Integer'Image (Item.Number), Ada.Strings.Left),
        when Language.JSON_Value    => To_String (Item.Source),
        when Language.Pattern_Value => Language.Terms.Image (Item.Terms));

   --  The parts the override text Text changes, each with its kind, name
   --  and the attributes it gives, as written; none when Text is not an
   --  override that reads.
   function Override_Parts (Text, Path : String) return JSON.Value is
      Read : constant Read_Results.Result := Schema_Language.Read (Text, Path);
   begin
      if not Read_Results.Is_Success (Read)
        or else Schema_Language.Kind_Of (Read_Results.Value (Read)) /=
          Schema_Language.Override_Kind
      then
         return JSON.Make_Array ([]);
      end if;
      declare
         Def   : constant Language.Definition := Read_Results.Value (Read);
         Parts : JSON.Value_Array (1 .. Natural (Def.Items.Length));
      begin
         for I in Parts'Range loop
            declare
               Part  : Language.Item renames Def.Items (I);
               Attrs : JSON.Value_Array
                 (1 .. Natural (Part.Attributes.Length));
            begin
               for J in Attrs'Range loop
                  declare
                     Given : Language.Attribute renames Part.Attributes (J);
                  begin
                     Attrs (J) := JSON.Make_Object
                       ([(Key ("name"),
                          JSON.Make_String (To_String (Given.Name.Name))),
                         (Key ("value"),
                          JSON.Make_String (Written (Given.Item)))]);
                  end;
               end loop;
               Parts (I) := JSON.Make_Object
                 ([(Key ("kind"),
                    JSON.Make_String (To_String (Part.Kind.Name))),
                   (Key ("name"),
                    JSON.Make_String (To_String (Part.Name.Name))),
                   (Key ("attributes"), JSON.Make_Array (Attrs))]);
            end;
         end loop;
         return JSON.Make_Array (Parts);
      end;
   end Override_Parts;

   function Run_Show
     (Env : Environment; Vault, Id : String; As_JSON : Boolean)
      return Exit_Code
   is
      Where : constant Loader.Location :=
        Loader.Locate (Env.Vars.all, Vault, Id);
      Over_Path : constant String := Loader.Override_Path (Vault, Id);
   begin
      if not Where.Found then
         Complain (Env, Prog & ": no schema " & Id & LF);
         return 1;
      end if;
      declare
         Path : constant String := To_String (Where.Path);
         Text : constant String :=
           Adapters.File_Bytes.Read (Path, Largest_Schema);
         Got  : constant Loaded := Load (Env, Vault, Id);
         --  Only a shipped schema takes the vault's override.
         Has_Override : constant Boolean :=
           Where.Source = Loader.From_Package
           and then Ada.Directories.Exists (Over_Path);
         Over_Text : constant String :=
           (if Has_Override then
              Adapters.File_Bytes.Read (Over_Path, Largest_Schema)
            else "");

         function Ends_Line (Text : String) return String is
           (if Text'Length > 0 and then Text (Text'Last) /= LF then [LF]
            else "");
      begin
         if As_JSON then
            Say
              (Env,
               JSON.To_String
                 (JSON.Make_Object
                    ([(Key ("id"), JSON.Make_String (Id)),
                      (Key ("source"),
                       JSON.Make_String (Source_Word (Where.Source))),
                      (Key ("path"), JSON.Make_String (Path)),
                      (Key ("text"), JSON.Make_String (Text)),
                      (Key ("override"),
                       (if Has_Override then
                          JSON.Make_Object
                            ([(Key ("path"), JSON.Make_String (Over_Path)),
                              (Key ("text"), JSON.Make_String (Over_Text)),
                              (Key ("parts"),
                               Override_Parts (Over_Text, Over_Path))])
                        else JSON.Null_Value)),
                      (Key ("summary"),
                       (if Got.Ok then
                          Core.Schema_Summary.Summary_JSON (Got.Doc)
                        else JSON.Null_Value)),
                      (Key ("skeleton"),
                       (if Got.Ok then
                          JSON.Make_String
                            (Core.Schema_Summary.Skeleton (Got.Doc))
                        else JSON.Null_Value)),
                      (Key ("problem"),
                       Text_Or_Null (To_String (Got.Problem)))])) & LF);
         else
            Say
              (Env,
               Text & Ends_Line (Text) & LF &
               (if Has_Override then
                  "-- overridden by " & Over_Path & LF & Over_Text &
                  Ends_Line (Over_Text) & LF
                else "") &
               (if Got.Ok then Core.Schema_Summary.Summary_Text (Got.Doc)
                else ""));
         end if;
         if not Got.Ok then
            Complain (Env, Prog & ": " & To_String (Got.Problem) & LF);
            return 1;
         end if;
         return 0;
      end;
   exception
      when Ada.IO_Exceptions.Name_Error | Ada.IO_Exceptions.Use_Error
         | Ada.IO_Exceptions.Device_Error | Adapters.File_Bytes.Too_Large =>
         Complain
           (Env,
            Prog & ": cannot read " & To_String (Where.Path) & " or " &
            Over_Path & LF);
         return 1;
   end Run_Show;

   package Problem_Vectors renames Loader.Problem_Vectors;

   --  The id a path under `.synapse/{Folder}/` gives, or empty for any
   --  other path.
   function Id_From_Path (File, Folder : String) return String is
      Marker    : constant String := ".synapse/" & Folder & "/";
      Extension : constant String := ".synapse";
      At_Marker : constant Natural :=
        Ada.Strings.Fixed.Index (File, Marker, Going => Ada.Strings.Backward);
   begin
      if At_Marker = 0
        or else (At_Marker > File'First and then File (At_Marker - 1) /= '/')
        or else File'Length < Extension'Length
        or else File (File'Last - Extension'Length + 1 .. File'Last) /=
          Extension
      then
         return "";
      end if;
      return
        File (At_Marker + Marker'Length .. File'Last - Extension'Length);
   end Id_From_Path;

   --  Whether File and Other name the same file.
   function Same_File (File, Other : String) return Boolean is
   begin
      return Ada.Directories.Full_Name (File) =
        Ada.Directories.Full_Name (Other);
   exception
      when Ada.IO_Exceptions.Name_Error | Ada.IO_Exceptions.Use_Error =>
         return False;
   end Same_File;

   --  The problems of the schema or override text Source, read from File
   --  (empty for standard input). A file under `.synapse/schema/` must hold
   --  a Schema and one under `.synapse/schema-overrides/` an Override, each
   --  with the id its path gives. An override is applied to the shipped
   --  schema of its id, and the result must pass Validate_Schema.
   function Problems_Of
     (Env : Environment; Source, File : String) return Problem_Vectors.Vector
   is
      Problems : Problem_Vectors.Vector;
      Read     : constant Read_Results.Result :=
        Schema_Language.Read (Source, File);

      procedure Problem (Message : String; At_Ref : Language.Reference) is
      begin
         Problems.Append
           (Source_Errors.With_File
              (Source_Errors.Make (Message, At_Ref.Line, At_Ref.Column),
               File));
      end Problem;
      --  Problem, for a message Validate_Schema gives the whole document.
      procedure Document_Problem (Valid : Note_Schema.Check_Result) is
      begin
         if not Note_Schema.Check_Results.Is_Success (Valid) then
            Problems.Append
              (Source_Errors.With_File
                 (Source_Errors.Make
                    (To_String (Note_Schema.Check_Results.Error (Valid)),
                     1, 1),
                  File));
         end if;
      end Document_Problem;

      --  The problems of the override Def: its path, then the shipped
      --  schema of its id with Def applied, as Load_Schema reads it.
      procedure Override_Problems (Def : Language.Definition) is
         Id      : constant String := Schema_Language.Id_Of (Def);
         By_Path : constant String :=
           (if File = "" then "" else Id_From_Path (File, "schema-overrides"));
      begin
         if By_Path /= "" and then By_Path /= Id then
            Problem
              ("the schema in this file is " & Id & ", but its path says " &
               By_Path,
               Def.Name);
         end if;
         declare
            Applied : constant Read_Results.Result :=
              Loader.Apply_Override (Env.Vars.all, Def);
         begin
            if not Read_Results.Is_Success (Applied) then
               declare
                  Error : constant Source_Errors.Source_Error :=
                    Read_Results.Error (Applied);
               begin
                  Problems.Append
                    (if Length (Error.File) = 0 then
                       Source_Errors.With_File (Error, File)
                     else Error);
               end;
               return;
            end if;
            Document_Problem
              (Note_Schema.Validate_Schema
                 (Schema_Language.To_JSON (Read_Results.Value (Applied)), Id,
                  Synapse.Core.Note_Operators.Operators));
         end;
      end Override_Problems;
   begin
      if not Read_Results.Is_Success (Read) then
         Problems.Append (Read_Results.Error (Read));
         return Problems;
      end if;
      declare
         Def : constant Language.Definition := Read_Results.Value (Read);
         Is_Override : constant Boolean :=
           Schema_Language.Kind_Of (Def) = Schema_Language.Override_Kind;
         In_Schemas   : constant Boolean :=
           File /= "" and then Id_From_Path (File, "schema") /= "";
         In_Overrides : constant Boolean :=
           File /= "" and then Id_From_Path (File, "schema-overrides") /= "";
      begin
         if Is_Override and then In_Schemas then
            Problem ("expected a Schema, found an Override", Def.Keyword);
            return Problems;
         elsif not Is_Override and then In_Overrides then
            Problem ("expected an Override, found a Schema", Def.Keyword);
            return Problems;
         elsif Is_Override then
            Override_Problems (Def);
            return Problems;
         end if;
         declare
            Id      : constant String := Schema_Language.Id_Of (Def);
            By_Path : constant String :=
              (if File = "" then "" else Id_From_Path (File, "schema"));
            Shipped : constant Loader.Location :=
              Loader.Locate (Env.Vars.all, "", Id);
            Valid   : constant Note_Schema.Check_Result :=
              Note_Schema.Validate_Schema
                (Schema_Language.To_JSON (Def), Id,
                 Synapse.Core.Note_Operators.Operators);
         begin
            if By_Path /= "" and then By_Path /= Id then
               Problem
                 ("the schema in this file is " & Id &
                  ", but its path says " & By_Path,
                  Def.Name);
            end if;
            if Shipped.Found
              and then
              (File = ""
               or else not Same_File (File, To_String (Shipped.Path)))
            then
               Problem
                 (Id & " is a shipped schema; copy it under a kind name " &
                  "of your own",
                  Def.Name);
            end if;
            Document_Problem (Valid);
         end;
      end;
      return Problems;
   end Problems_Of;

   function Run_Check
     (Env : Environment; File : String; As_JSON : Boolean) return Exit_Code
   is
      From_Stdin : constant Boolean := File = "-";
      Source     : Unbounded_String;
   begin
      if From_Stdin then
         Source := To_Unbounded_String (Env.Console.Read_Stdin);
      else
         begin
            Source :=
              To_Unbounded_String
                (Adapters.File_Bytes.Read (File, Largest_Schema));
         exception
            when Ada.IO_Exceptions.Name_Error | Ada.IO_Exceptions.Use_Error
               | Ada.IO_Exceptions.Device_Error
               | Adapters.File_Bytes.Too_Large =>
               Complain (Env, Prog & ": cannot read " & File & LF);
               return 1;
         end;
      end if;
      declare
         Problems : constant Problem_Vectors.Vector :=
           Problems_Of
             (Env, To_String (Source), (if From_Stdin then "" else File));
         Items    : JSON.Value_Array (1 .. Natural (Problems.Length));
         Text     : Unbounded_String;
      begin
         for I in Items'Range loop
            declare
               P : Source_Errors.Source_Error renames Problems (I);
            begin
               Items (I) := JSON.Make_Object
                 ([(Key ("file"), JSON.Make_String (To_String (P.File))),
                   (Key ("line"),
                    JSON.Make_Integer (Long_Long_Integer (P.Line))),
                   (Key ("column"),
                    JSON.Make_Integer (Long_Long_Integer (P.Column))),
                   (Key ("message"),
                    JSON.Make_String (To_String (P.Message)))]);
               Append (Text, Source_Errors.Image (P) & LF);
            end;
         end loop;
         if As_JSON then
            Say
              (Env,
               JSON.To_String
                 (JSON.Make_Object
                    ([(Key ("problems"), JSON.Make_Array (Items))])) & LF);
         else
            Say
              (Env,
               (if Problems.Is_Empty then "no problems" & LF
                else To_String (Text)));
         end if;
         return (if Problems.Is_Empty then 0 else 1);
      end;
   end Run_Check;

   --  Lower case letters and digits in words joined by single `-`, starting
   --  with a letter: a kind that makes a valid schema name.
   function Is_Kind (Kind : String) return Boolean is
     (Kind'Length > 0
      and then Kind (Kind'First) in 'a' .. 'z'
      and then Kind (Kind'Last) /= '-'
      and then (for all C of Kind => C in 'a' .. 'z' | '0' .. '9' | '-')
      and then Ada.Strings.Fixed.Index (Kind, "--") = 0);

   --  The schema name of a kind: `meeting-note` is `Meeting_Note`.
   function Name_Of (Kind : String) return String is
      Name  : String  := Kind;
      Start : Boolean := True;
   begin
      for C of Name loop
         if C = '-' then
            C     := '_';
            Start := True;
         elsif Start then
            if C in 'a' .. 'z' then
               C := Character'Val (Character'Pos (C) - 32);
            end if;
            Start := False;
         end if;
      end loop;
      return Name;
   end Name_Of;

   --  The text `new` writes for Kind.
   function Starting_Schema (Kind : String) return String is
     ("-- The schema of a " & Kind & ": what a note of this kind holds." & LF &
      "-- Check it with `synapse schema check` after each change." & LF &
      "Schema " & Name_Of (Kind) & " [Version => 1," & LF &
      "   Description => ""A " & Kind & "; say what it is for.""] {" & LF &
      "   -- Every note of this kind names its schema." & LF &
      "   Field schema [Type => String, Required => True, Const => """ &
      Kind & "/v1""];" & LF &
      "   -- The note's title, which is also its file name." & LF &
      "   Field title  [Type => String, Required => True, Min_Length => 1];" &
      LF & LF &
      "   -- The one `# ` heading of the note says its title." & LF &
      "   Heading Title [Equals => ""frontmatter.title""];" & LF &
      "   -- A `## Notes` section; rename it and add the sections you need."
      & LF &
      "   Section Notes;" & LF &
      "}" & LF);

   function Run_New
     (Env : Environment; Vault, Kind : String; As_JSON : Boolean)
      return Exit_Code
   is
      Id   : constant String := Kind & "/v1";
      Path : constant String :=
        Vault & "/.synapse/schema/" & Kind & "/v1.synapse";
   begin
      if not Is_Kind (Kind) then
         Complain
           (Env,
            Prog & ": a kind is lower case letters and digits in words " &
            "joined by -, starting with a letter, such as meeting-note" & LF);
         return 1;
      end if;
      if Loader.Locate (Env.Vars.all, "", Id).Found then
         Complain
           (Env,
            Prog & ": " & Id & " is a shipped schema; copy it under a kind " &
            "name of your own" & LF);
         return 1;
      end if;
      if Ada.Directories.Exists (Path) then
         Complain (Env, Prog & ": " & Path & " is there already" & LF);
         return 1;
      end if;
      begin
         Ada.Directories.Create_Path
           (Ada.Directories.Containing_Directory (Path));
         Adapters.File_Bytes.Write (Path, Starting_Schema (Kind));
      exception
         when Ada.IO_Exceptions.Name_Error | Ada.IO_Exceptions.Use_Error
            | Ada.IO_Exceptions.Device_Error =>
            Complain (Env, Prog & ": cannot write " & Path & LF);
            return 1;
      end;
      if As_JSON then
         Say
           (Env,
            JSON.To_String
              (JSON.Make_Object
                 ([(Key ("id"), JSON.Make_String (Id)),
                   (Key ("path"), JSON.Make_String (Path))])) & LF);
      else
         Say (Env, Path & LF);
      end if;
      return 0;
   end Run_New;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
   begin
      if Args.Is_Empty then
         return Usage_Error (Env, Usage_Text);
      end if;
      declare
         Sub    : constant String := To_String (Args (1));
         Given  : constant Parsed := Parse (Args);
         Count  : constant Natural := Natural (Given.Positional.Length);
         Wanted : constant Natural :=
           (if Sub = "list" then 0
            elsif Sub in "show" | "check" | "new" then 1
            else Natural'Last);
      begin
         if Cli_Args.Is_Help (Sub) or else Given.Help then
            Complain (Env, Usage_Text);
            return 0;
         elsif Count /= Wanted then
            return Usage_Error (Env, Usage_Text);
         elsif Sub = "check" then
            return
              Run_Check
                (Env, To_String (Given.Positional (1)), Given.As_JSON);
         end if;
         declare
            Vault : Unbounded_String;
            Found : Boolean;
         begin
            Support.Find_Vault (Env, Prog, Vault, Found);
            if not Found then
               return 1;
            end if;
            if Sub = "list" then
               return Run_List (Env, To_String (Vault), Given.As_JSON);
            elsif Sub = "show" then
               return
                 Run_Show
                   (Env, To_String (Vault), To_String (Given.Positional (1)),
                    Given.As_JSON);
            else
               return
                 Run_New
                   (Env, To_String (Vault), To_String (Given.Positional (1)),
                    Given.As_JSON);
            end if;
         end;
      end;
   end Run;

end Synapse.Commands.Schema;
