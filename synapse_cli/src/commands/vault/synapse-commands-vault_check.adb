with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Schema_Loader;
with Synapse.Adapters.View_Loader;
with Synapse.Commands.Cli_Args;
with Synapse.Commands.Vault_Support;
with Synapse.Commands.Vault_Usage;
with Synapse.Core.JSON;
with Synapse.Core.JSON_Logic;
with Synapse.Core.Note_Check;
with Synapse.Core.Note_Model;
with Synapse.Core.Note_Operators;
with Synapse.Core.Note_Schema;
with Synapse.Core.Schema_Rules;
with Synapse.Core.Vault_Views;
with Synapse.Ports.Store;
with Synapse.Core.Decimal_Image;

package body Synapse.Commands.Vault_Check is

   use Ada.Strings.Unbounded;

   package Port renames Synapse.Ports.Store;
   package Loader renames Synapse.Adapters.Schema_Loader;
   package Support renames Synapse.Commands.Vault_Support;

   Prog : constant String    := "synapse-vault";
   LF   : constant Character := Character'Val (10);
   HT   : constant Character := ASCII.HT;

   package JSON renames Synapse.Core.JSON;
   package View_Loader renames Synapse.Adapters.View_Loader;
   package Vault_Views renames Synapse.Core.Vault_Views;

   use type Synapse.Core.Vault_Views.Definition_Kind;
   use type Synapse.Adapters.Schema_Loader.Schema_Source;

   --  One note and what is said about it: a violation or a lint. A
   --  violation also names the schema the note was checked against and
   --  where it came from: "vault", "package", or empty when it was not found.
   type Row is record
      Name, Message  : Unbounded_String;
      Schema, Source : Unbounded_String;
   end record;
   package Row_Vectors is new Ada.Containers.Vectors (Positive, Row);

   --  One view or report that loaded: its file (empty for a draft on
   --  standard input), its id, and "view" or "report".
   type Checked_Definition is record
      File, Id, Kind : Unbounded_String;
   end record;
   package Definition_Vectors is new Ada.Containers.Vectors
     (Positive, Checked_Definition);

   --  Everything one `vault-check` call found.
   type Outcome is record
      Notes, Declared, Conformant, Legacy : Natural := 0;
      Violations, Lint                    : Row_Vectors.Vector;
      Lint_Notes                          : Natural := 0;
      Definitions                         : Definition_Vectors.Vector;
      Problems                            : View_Loader.Problem_Vectors.Vector;
      --  The view and report files looked at (those that loaded and those
      --  with a problem) and the schema and override files with a problem,
      --  each once.
      Files                               : Natural := 0;
   end record;

   function Key (Name : String) return Unbounded_String renames
     To_Unbounded_String;

   function Image (N : Natural) return String renames
     Core.Decimal_Image.Image;

   --  Checks every note of the vault at Vault into Result. Ok is False when
   --  the vault cannot be opened or listed; the reason is on standard error.
   procedure Check_Notes
     (Env    :        Environment; Vault : String; Result : in out Outcome;
      Ok     :    out Boolean)
   is
      Stack : Support.Store_Resolve.Stack;
   begin
      Support.Open (Env, Prog, Vault, Stack, Ok);
      if not Ok then
         return;
      end if;

      declare
         Store : constant not null access Port.Store'Class :=
           Support.Store_Resolve.Store (Stack);
         Names : constant Lists.Vector                     := Store.List;

         --  Each vocabulary file is read once however many notes need it.
         Cache : Core.Note_Model.Vocabulary_Vectors.Vector;

         --  The schema id and source of the note being checked, for its
         --  violation.
         Current_Schema, Current_Source : Unbounded_String;

         procedure Violation (Name, Message : String) is
         begin
            Result.Violations.Append
              (Row'
                 (Name   => Key (Name), Message => Key (Message),
                  Schema => Current_Schema, Source => Current_Source));
         end Violation;

         procedure Lint (Name, Message : String) is
         begin
            Result.Lint.Append
              (Row'
                 (Name   => Key (Name), Message => Key (Message),
                  others => <>));
         end Lint;

         function Cached (Stem : String) return Boolean is
         begin
            for Item of Cache loop
               if To_String (Item.Stem) = Stem then
                  return True;
               end if;
            end loop;
            return False;
         end Cached;

         procedure Check (Name : String; Text : String) is
            Declares : constant Core.Note_Check.Maybe_Text :=
              Core.Note_Check.Schema_Id (Text);
         begin
            if not Declares.Found then
               Result.Legacy := Result.Legacy + 1;
               return;
            end if;
            Result.Declared := Result.Declared + 1;
            declare
               Id     : constant String := To_String (Declares.Value);
               Where  : constant Loader.Location :=
                 Loader.Locate (Env.Vars.all, Vault, Id);
               Loaded : constant Loader.Load_Result :=
                 Loader.Load_Schema (Env.Vars.all, Vault, Id);
            begin
               Current_Schema := Key (Id);
               Current_Source :=
                 (if not Where.Found then Null_Unbounded_String
                  elsif Where.Source = Loader.From_Vault then Key ("vault")
                  else Key ("package"));
               if not Adapters.Schema_Loader.Load_Results.Is_Success (Loaded)
               then
                  Violation
                    (Name,
                     To_String
                       (Adapters.Schema_Loader.Load_Results.Error (Loaded)));
                  return;
               end if;
               declare
                  Valid : constant Core.Note_Schema.Check_Result :=
                    Core.Note_Schema.Validate_Schema
                      (Adapters.Schema_Loader.Load_Results.Value (Loaded), Id,
                       Core.Note_Operators.Operators);
               begin
                  if not Core.Note_Schema.Check_Results.Is_Success (Valid) then
                     Violation
                       (Name,
                        To_String
                          (Core.Note_Schema.Check_Results.Error (Valid)));
                     return;
                  end if;
               end;

               declare
                  Ctx : Core.Note_Model.Context;
               begin
                  Ctx.Mode         := Core.Note_Model.Update;
                  Ctx.Has_Existing := True;
                  Ctx.Existing     := To_Unbounded_String (Text);
                  for Stem of Core.Schema_Rules.Needed_Vocabulary_Stems
                    (Adapters.Schema_Loader.Load_Results.Value (Loaded))
                  loop
                     if not Cached (To_String (Stem)) then
                        declare
                           File : constant Loader.Maybe_Text :=
                             Loader.Load_Vocabulary
                               (Env.Vars.all, To_String (Stem) & ".conf");
                        begin
                           if File.Found then
                              Cache.Append
                                (Core.Note_Model.Vocabulary_Source'
                                   (Stem => Stem, Content => File.Value));
                           end if;
                        end;
                     end if;
                     for Item of Cache loop
                        if Item.Stem = Stem then
                           Ctx.Vocabularies.Append (Item);
                        end if;
                     end loop;
                  end loop;

                  --  A rule called with the wrong arguments (a stale override
                  --  of a schema) is one note's violation, not the end of the
                  --  sweep.
                  begin
                     declare
                        Checked : constant Core.Note_Schema.Check_Result :=
                          Core.Note_Check.Validate_Note
                            (Adapters.Schema_Loader.Load_Results.Value
                               (Loaded),
                             Text, Name, Ctx);
                     begin
                        if not Core.Note_Schema.Check_Results.Is_Success
                            (Checked)
                        then
                           Violation
                             (Name,
                              To_String
                                (Core.Note_Schema.Check_Results.Error
                                   (Checked)));
                           return;
                        end if;
                     end;
                  exception
                     when E : Core.JSON_Logic.Invalid_Arguments
                       | Core.JSON_Logic.Unknown_Operator
                       | Core.JSON_Logic.Pattern_Too_Complex =>
                        Violation (Name, Core.Note_Check.Fault_Name (E));
                        return;
                  end;
                  Result.Conformant := Result.Conformant + 1;

                  --  Advice only: never counted as a violation, never in the
                  --  exit code.
                  begin
                     declare
                        Findings :
                          constant Core.Note_Check.Finding_Vectors.Vector :=
                          Core.Note_Check.Lint_Note
                            (Adapters.Schema_Loader.Load_Results.Value
                               (Loaded),
                             Text, Name);
                     begin
                        if not Findings.Is_Empty then
                           Result.Lint_Notes := Result.Lint_Notes + 1;
                        end if;
                        for Finding of Findings loop
                           Lint (Name, To_String (Finding.Message));
                        end loop;
                     end;
                  exception
                     when E : Core.JSON_Logic.Invalid_Arguments
                       | Core.JSON_Logic.Unknown_Operator
                       | Core.JSON_Logic.Pattern_Too_Complex =>
                        Lint (Name, Core.Note_Check.Fault_Name (E));
                        Result.Lint_Notes := Result.Lint_Notes + 1;
                  end;
               end;
            end;
         end Check;
      begin
         for Name of Names loop
            declare
               Got : constant Port.Maybe_Text := Store.Read (To_String (Name));
            begin
               if Got.Found then
                  Check (To_String (Name), To_String (Got.Value));
               end if;
            exception
               when Port.Store_Failure | Port.Unsafe_Node
                 | Port.Node_Not_Found =>
                  null;
            end;
         end loop;

         Result.Notes := Natural (Names.Length);
      end;
   exception
      when Port.Store_Failure | Port.Unsafe_Node | Port.Node_Not_Found =>
         Complain (Env, Prog & ": list failed" & LF);
         Ok := False;
   end Check_Notes;

   --  Counts File into Result.Files unless it is already among Seen, then
   --  adds it there.
   procedure Count_File
     (Result : in out Outcome; Seen : in out Row_Vectors.Vector; File : String)
   is
   begin
      for Item of Seen loop
         if To_String (Item.Name) = File then
            return;
         end if;
      end loop;
      Seen.Append (Row'(Name => Key (File), others => <>));
      Result.Files := Result.Files + 1;
   end Count_File;

   --  The views and reports of the vault at Vault and the shipped ones, and
   --  the problems of the schema and override files, into Result.
   procedure Check_Definitions
     (Env : Environment; Vault : String; Result : in out Outcome)
   is
      Defs : constant View_Loader.Loaded :=
        View_Loader.Load (Env.Vars.all, Vault);
      Seen : Row_Vectors.Vector;
   begin
      for V of Defs.Views loop
         Result.Definitions.Append (Checked_Definition'(V.File, V.Id, Key ("view")));
         Count_File (Result, Seen, To_String (V.File));
      end loop;
      for R of Defs.Reports loop
         Result.Definitions.Append (Checked_Definition'(R.File, R.Id, Key ("report")));
         Count_File (Result, Seen, To_String (R.File));
      end loop;
      for P of Defs.Problems loop
         Result.Problems.Append (P);
         Count_File (Result, Seen, To_String (P.File));
      end loop;
      for P of Loader.Check_Files (Env.Vars.all, Vault) loop
         Result.Problems.Append (P);
         Count_File (Result, Seen, To_String (P.File));
      end loop;
   end Check_Definitions;

   --  The one view or report Text, a draft with no file, into Result; a
   --  report is resolved against the views of the vault at Vault and the
   --  shipped ones.
   procedure Check_Draft
     (Env : Environment; Vault, Text : String; Result : in out Outcome)
   is
      Read : constant Vault_Views.Read_Results.Result :=
        Vault_Views.Read (Text, "");
   begin
      Result.Files := 1;
      if not Vault_Views.Read_Results.Is_Success (Read) then
         Result.Problems.Append (Vault_Views.Read_Results.Error (Read));
         return;
      end if;
      declare
         Draft : Vault_Views.Definition :=
           Vault_Views.Read_Results.Value (Read);
      begin
         if Draft.Kind = Vault_Views.View_Definition then
            Result.Definitions.Append
              (Checked_Definition'
                 (Null_Unbounded_String, Draft.The_View.Id, Key ("view")));
            return;
         end if;
         declare
            Unknown : constant Vault_Views.Error_Options.Option :=
              Vault_Views.Resolve
                (Draft.The_Report,
                 View_Loader.Load (Env.Vars.all, Vault).Views);
         begin
            if Unknown.Found then
               Result.Problems.Append (Unknown.Value);
            else
               Result.Definitions.Append
                 (Checked_Definition'
                    (Null_Unbounded_String, Draft.The_Report.Id,
                     Key ("report")));
            end if;
         end;
      end;
   end Check_Draft;

   --  Each row as `{name, message}`; With_Schema adds `schema` and
   --  `schema_source`, null when the schema was not found.
   function Rows_JSON
     (Rows : Row_Vectors.Vector; With_Schema : Boolean) return JSON.Value
   is
      Items : JSON.Value_Array (1 .. Natural (Rows.Length));
   begin
      for I in Items'Range loop
         declare
            R : Row renames Rows (I);
         begin
            if With_Schema then
               Items (I) := JSON.Make_Object
                 ([(Key ("name"), JSON.Make_String (To_String (R.Name))),
                   (Key ("message"), JSON.Make_String (To_String (R.Message))),
                   (Key ("schema"), JSON.Make_String (To_String (R.Schema))),
                   (Key ("schema_source"),
                    (if Length (R.Source) = 0 then JSON.Null_Value
                     else JSON.Make_String (To_String (R.Source))))]);
            else
               Items (I) := JSON.Make_Object
                 ([(Key ("name"), JSON.Make_String (To_String (R.Name))),
                   (Key ("message"),
                    JSON.Make_String (To_String (R.Message)))]);
            end if;
         end;
      end loop;
      return JSON.Make_Array (Items);
   end Rows_JSON;

   --  `synapse-vault-check/v1`.
   function To_JSON (Result : Outcome) return String is
      Defs     : JSON.Value_Array (1 .. Natural (Result.Definitions.Length));
      Problems : JSON.Value_Array (1 .. Natural (Result.Problems.Length));
   begin
      for I in Defs'Range loop
         declare
            D : Checked_Definition renames Result.Definitions (I);
         begin
            Defs (I) := JSON.Make_Object
              ([(Key ("file"), JSON.Make_String (To_String (D.File))),
                (Key ("id"), JSON.Make_String (To_String (D.Id))),
                (Key ("kind"), JSON.Make_String (To_String (D.Kind)))]);
         end;
      end loop;
      for I in Problems'Range loop
         declare
            P : Vault_Views.Source_Errors.Source_Error renames
              Result.Problems (I);
         begin
            Problems (I) := JSON.Make_Object
              ([(Key ("file"), JSON.Make_String (To_String (P.File))),
                (Key ("line"), JSON.Make_Integer (Long_Long_Integer (P.Line))),
                (Key ("column"),
                 JSON.Make_Integer (Long_Long_Integer (P.Column))),
                (Key ("message"), JSON.Make_String (To_String (P.Message)))]);
         end;
      end loop;
      return JSON.To_String
        (JSON.Make_Object
           ([(Key ("format"), JSON.Make_String ("synapse-vault-check/v1")),
             (Key ("notes"),
              JSON.Make_Object
                ([(Key ("checked"),
                   JSON.Make_Integer (Long_Long_Integer (Result.Notes))),
                  (Key ("conformant"),
                   JSON.Make_Integer (Long_Long_Integer (Result.Conformant))),
                  (Key ("violations"),
                   JSON.Make_Integer
                     (Long_Long_Integer (Result.Violations.Length))),
                  (Key ("legacy"),
                   JSON.Make_Integer (Long_Long_Integer (Result.Legacy)))])),
             (Key ("violations"),
              Rows_JSON (Result.Violations, With_Schema => True)),
             (Key ("definitions"), JSON.Make_Array (Defs)),
             (Key ("problems"), JSON.Make_Array (Problems)),
             (Key ("lint"), Rows_JSON (Result.Lint, With_Schema => False))]))
        & LF;
   end To_JSON;

   --  The violations, the problems, the summary line and the lint section.
   --  The summary names the notes when they were checked, and the view and
   --  report files when there were any.
   function To_Text (Result : Outcome; Notes_Checked : Boolean) return String
   is
      Text  : Unbounded_String;
      Parts : Unbounded_String;
   begin
      for R of Result.Violations loop
         Append
           (Text,
            R.Name & HT & R.Schema & " (" &
            (if Length (R.Source) = 0 then To_Unbounded_String ("missing")
             else R.Source) &
            ")" & HT & R.Message & LF);
      end loop;
      for P of Result.Problems loop
         Append (Text, Vault_Views.Source_Errors.Image (P) & LF);
      end loop;
      if Notes_Checked then
         Append
           (Parts,
            Image (Result.Notes) & " notes: " & Image (Result.Declared) &
            " schema-declaring (" & Image (Result.Conformant) &
            " conformant, " & Image (Natural (Result.Violations.Length)) &
            " violations), " & Image (Result.Legacy) & " legacy");
      end if;
      if Result.Files > 0 then
         if Length (Parts) > 0 then
            Append (Parts, ", ");
         end if;
         Append
           (Parts,
            Image (Result.Files) & " view and report files (" &
            Image (Natural (Result.Problems.Length)) & " problems)");
      end if;
      if Length (Parts) > 0 then
         Append (Text, Parts & LF);
      end if;
      if not Result.Lint.Is_Empty then
         Append
           (Text,
            LF & "Lint (advisory, " & Image (Natural (Result.Lint.Length)) &
            " finding(s) across " & Image (Result.Lint_Notes) &
            " note(s)):" & LF);
         for R of Result.Lint loop
            Append (Text, R.Name & HT & R.Message & LF);
         end loop;
      end if;
      return To_String (Text);
   end To_Text;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Format     : Unbounded_String := To_Unbounded_String ("text");
      Has_Source : Boolean          := False;
      I          : Positive         := 1;
   begin
      while I <= Natural (Args.Length) loop
         declare
            Arg   : constant String := To_String (Args (I));
            Value : Unbounded_String;
            Found : Boolean;
         begin
            if Cli_Args.Is_Help (Arg) then
               Complain (Env, Vault_Usage.Check);
               return 0;
            elsif Arg = "--format" then
               Cli_Args.Take_Value (Args, I, Format, Found);
               if not Found or else To_String (Format) not in "text" | "json"
               then
                  return Usage_Error (Env, Vault_Usage.Check);
               end if;
            elsif Arg = "--source" and then not Has_Source then
               Cli_Args.Take_Value (Args, I, Value, Found);
               if not Found or else To_String (Value) /= "-" then
                  return Usage_Error (Env, Vault_Usage.Check);
               end if;
               Has_Source := True;
            else
               return Usage_Error (Env, Vault_Usage.Check);
            end if;
         end;
         I := I + 1;
      end loop;

      declare
         Vault  : Unbounded_String;
         Found  : Boolean;
         Result : Outcome;
         Ok     : Boolean;
      begin
         Support.Find_Vault (Env, Prog, Vault, Found);
         if not Found then
            return 1;
         end if;
         if Has_Source then
            Check_Draft
              (Env, To_String (Vault), Env.Console.Read_Stdin, Result);
         else
            Check_Notes (Env, To_String (Vault), Result, Ok);
            if not Ok then
               return 1;
            end if;
            Check_Definitions (Env, To_String (Vault), Result);
         end if;
         Say
           (Env,
            (if Format = "json" then To_JSON (Result)
             else To_Text (Result, Notes_Checked => not Has_Source)));
         return
           (if Result.Violations.Is_Empty and then Result.Problems.Is_Empty
            then 0 else 1);
      end;
   end Run;

end Synapse.Commands.Vault_Check;
