with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Note_Model;
with Synapse.Pipeline.Commands.Check;
with Synapse.Pipeline.Commands.Loading;
with Synapse.Pipeline.Commands.Requirements;
with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Definitions;
with Synapse.Pipeline.Exports;
with Synapse.Pipeline.Imports;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Search_Paths;
with Synapse.Pipeline.Syntax;

package body Synapse.Pipeline.Commands.Import is

   use Ada.Strings.Unbounded;

   use type Imports.State;

   package JSON renames Synapse.Core.JSON;

   LF : constant Character := Character'Val (10);

   Format : constant String := "synapse-pipeline-import/v1";

   Usage : constant String :=
     Commands.Usage.Synopsis (Commands.Usage.Import_Help);

   --  What the arguments ask for.
   type Request is record
      Source  : Unbounded_String;
      Dry_Run : Boolean := False;
      As_JSON : Boolean := False;
      Replace : Lists.Set;
   end record;

   --  Ok is False when Args are not what the synopsis says.
   procedure Read_Arguments
     (Args : Lists.Vector; Asked : out Request; Ok : out Boolean)
   is
      Has_Source : Boolean := False;
      I          : Positive := Args.First_Index;

      function Is_Option (Arg : String) return Boolean is
        (Arg'Length >= 2
         and then Arg (Arg'First .. Arg'First + 1) = "--");

      --  Whether a value follows the argument at I.
      function Value_Follows return Boolean is
        (I < Args.Last_Index
         and then not Is_Option (To_String (Args (I + 1))));
   begin
      Asked := (others => <>);
      Ok := False;
      while I <= Args.Last_Index loop
         declare
            Arg : constant String := To_String (Args (I));
         begin
            if Arg = "--replace" then
               if not Value_Follows then
                  return;
               end if;
               while Value_Follows loop
                  I := I + 1;
                  Asked.Replace.Include (To_String (Args (I)));
               end loop;
            elsif Arg = "--dry-run" and then not Asked.Dry_Run then
               Asked.Dry_Run := True;
            elsif Arg = "--json" and then not Asked.As_JSON then
               Asked.As_JSON := True;
            elsif Has_Source
              or else (Arg /= "-"
                       and then Arg'Length > 0
                       and then Arg (Arg'First) = '-')
            then
               return;
            else
               Asked.Source := Args (I);
               Has_Source := True;
            end if;
         end;
         I := I + 1;
      end loop;
      Ok := Has_Source;
   end Read_Arguments;

   function State_Word (State : Imports.State) return String is
     (case State is
        when Imports.New_Here  => "new",
        when Imports.Same      => "same",
        when Imports.Different => "different");

   --  A definition as a person is told about it: its kind and its name.
   function Title (Item : Imports.Planned) return String is
     (Syntax.Kind_Word (Item.Definition.Kind) & " "
      & To_String (Item.Definition.Name));

   function Is_Chosen
     (Item : Imports.Planned; Replace : Lists.Set) return Boolean
   is (Replace.Contains (To_String (Item.Definition.Name)));

   --  What the import would do, one definition a line, then the warnings.
   function Preview
     (Plan : Imports.Planned_Vectors.Vector; Warnings : Lists.Vector)
      return String
   is
      Result : Unbounded_String;
   begin
      for Item of Plan loop
         Append
           (Result,
            State_Word (Item.State) & " " & Title (Item) & "  " & Item.File
            & LF);
      end loop;
      for Warning of Warnings loop
         Append (Result, "warning: " & Warning & LF);
      end loop;
      return To_String (Result);
   end Preview;

   function Member (Key : String; Item : JSON.Value) return JSON.Member is
     (Key => To_Unbounded_String (Key), Item => Item);

   --  Text as a JSON string. A file here may hold bytes that are not UTF-8,
   --  which become U+FFFD.
   function Text_JSON (Text : Unbounded_String) return JSON.Value is
     (JSON.Make_String (Synapse.Core.Note_Model.Lossy (To_String (Text))));

   function Planned_JSON
     (Item : Imports.Planned; Written : Boolean) return JSON.Value
   is
     (JSON.Make_Object
        ([Member ("kind",
                  JSON.Make_String (Syntax.Kind_Word (Item.Definition.Kind))),
          Member ("name", Text_JSON (Item.Definition.Name)),
          Member ("state", JSON.Make_String (State_Word (Item.State))),
          Member ("file", Text_JSON (Item.File)),
          Member ("text", Text_JSON (Item.Definition.Text)),
          Member ("here",
                  (if Item.State = Imports.New_Here then JSON.Null_Value
                   else Text_JSON (Item.Here))),
          Member ("written", JSON.Make_Boolean (Written))]));

   --  The document of `--json`. Check_Passed only counts when Imported.
   function Document
     (Item         : Exports.Export;
      Plan         : Imports.Planned_Vectors.Vector;
      Warnings     : Lists.Vector;
      Dry_Run      : Boolean;
      Imported     : Boolean;
      Check_Passed : Boolean) return String
   is
     (JSON.To_String
        (JSON.Make_Object
           ([Member ("format", JSON.Make_String (Format)),
             Member ("pipeline", Text_JSON (Item.Pipeline)),
             Member ("exported_by", Text_JSON (Item.Exported_By)),
             Member ("dry_run", JSON.Make_Boolean (Dry_Run)),
             Member ("imported", JSON.Make_Boolean (Imported)),
             Member ("definitions",
                     JSON.Make_Array
                       ([for P of Plan =>
                           Planned_JSON
                             (P,
                              Written =>
                                Imported and then P.State /= Imports.Same)])),
             Member ("warnings",
                     JSON.Make_Array ([for W of Warnings => Text_JSON (W)])),
             Member ("check_passed",
                     (if Imported then JSON.Make_Boolean (Check_Passed)
                      else JSON.Null_Value))]))
      & LF);

   --  Reports each definition that is different here and not chosen to be
   --  replaced. Found says whether there is one.
   procedure Report_Differences
     (Env     : Environment;
      Plan    : Imports.Planned_Vectors.Vector;
      Replace : Lists.Set;
      Found   : out Boolean) is
   begin
      Found := False;
      for Item of Plan loop
         if Item.State = Imports.Different
           and then not Is_Chosen (Item, Replace)
         then
            Found := True;
            Complain
              (Env,
               "error: " & Title (Item)
               & " is different here; nothing was imported (replace it with "
               & "--replace " & To_String (Item.Definition.Name) & ")" & LF);
         end if;
      end loop;
   end Report_Differences;

   --  Writes what is new or different, the last of the export first, so that
   --  the pipeline is written when all it needs is there. Ok is False once a
   --  file that cannot be written, and what was written before it, has been
   --  reported.
   procedure Write_Definitions
     (Env  : Environment;
      Plan : Imports.Planned_Vectors.Vector;
      Ok   : out Boolean)
   is
      Written : Unbounded_String;
   begin
      Ok := True;
      for Item of reverse Plan loop
         if Item.State /= Imports.Same then
            Env.Files.Write
              (To_String (Item.File), To_String (Item.Definition.Text), Ok);
            if not Ok then
               Complain
                 (Env,
                  "error: cannot write " & To_String (Item.File) & "; "
                  & (if Length (Written) = 0 then "nothing was written"
                     else "already written: " & To_String (Written))
                  & LF);
               return;
            end if;
            Append
              (Written,
               (if Length (Written) = 0 then "" else ", ") & Title (Item));
         end if;
      end loop;
   end Write_Definitions;

   --  Compares Item, an export that was read, with what is here and imports
   --  it as Asked.
   function Import_Export
     (Env : Environment; Asked : Request; Item : Exports.Export)
      return Exit_Code
   is
      function Refused (Reason : String) return Exit_Code is
      begin
         Complain (Env, "error: " & Reason & LF);
         return 1;
      end Refused;

      Made : constant Imports.Plan_Results.Result :=
        Imports.Make_Plan
          (Env.Files.all,
           Definitions.Load
             (Env.Files.all, Search_Paths.Definition_Roots (Env.Vars.all))
             .Definitions,
           Search_Paths.Config_Directory (Env.Vars.all), Item);
   begin
      for Name of Asked.Replace loop
         if not (for some D of Item.Definitions => To_String (D.Name) = Name)
         then
            return
              Refused
                ("--replace names '" & Name & "', which the export does not "
                 & "hold");
         end if;
      end loop;
      if not Imports.Plan_Results.Is_Success (Made) then
         return Refused (To_String (Imports.Plan_Results.Error (Made)));
      end if;

      declare
         Plan     : constant Imports.Planned_Vectors.Vector :=
           Imports.Plan_Results.Value (Made);
         Warnings : constant Lists.Vector := Requirements.Warnings (Env, Item);

         --  Writes the document when it was asked for.
         procedure Answer (Imported, Check_Passed : Boolean) is
         begin
            if Asked.As_JSON then
               Say
                 (Env,
                  Document
                    (Item, Plan, Warnings, Asked.Dry_Run, Imported,
                     Check_Passed));
            end if;
         end Answer;

         Stopped : Boolean;
         Ok      : Boolean;
      begin
         if not Asked.As_JSON then
            Say (Env, Preview (Plan, Warnings));
         end if;
         if Asked.Dry_Run then
            Answer (Imported => False, Check_Passed => False);
            return 0;
         end if;

         Report_Differences (Env, Plan, Asked.Replace, Stopped);
         if Stopped then
            Answer (Imported => False, Check_Passed => False);
            return 1;
         end if;

         Write_Definitions (Env, Plan, Ok);
         if not Ok then
            return 1;
         end if;

         if not Asked.As_JSON then
            return Check.Run (Env, Lists.Vectors.To_Vector (Item.Pipeline, 1));
         end if;
         declare
            Pipeline : Resolved.Pipeline;
            File     : Unbounded_String;
         begin
            Loading.Load
              (Env, To_String (Item.Pipeline), Ok, Pipeline, File,
               Advise => True);
         end;
         Answer (Imported => True, Check_Passed => Ok);
         return (if Ok then 0 else 1);
      end;
   end Import_Export;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Asked : Request;
      Ok    : Boolean;
      Text  : Unbounded_String;
   begin
      Read_Arguments (Args, Asked, Ok);
      if not Ok then
         return Usage_Error (Env, Usage);
      end if;

      if Asked.Source = "-" then
         Text := To_Unbounded_String (Env.Console.Read_Stdin);
      else
         declare
            Found : constant Synapse.Pipeline.File_System.Maybe_Content :=
              Env.Files.Read_All (To_String (Asked.Source));
         begin
            if not Found.Found then
               Complain
                 (Env, "error: cannot read " & To_String (Asked.Source) & LF);
               return 1;
            end if;
            Text := Found.Value;
         end;
      end if;

      declare
         Read : constant Exports.Export_Results.Result :=
           Exports.Parse (To_String (Text));
      begin
         if not Exports.Export_Results.Is_Success (Read) then
            Complain
              (Env,
               "error: " & To_String (Exports.Export_Results.Error (Read))
               & LF);
            return 1;
         end if;
         return
           Import_Export (Env, Asked, Exports.Export_Results.Value (Read));
      end;
   end Run;

end Synapse.Pipeline.Commands.Import;
