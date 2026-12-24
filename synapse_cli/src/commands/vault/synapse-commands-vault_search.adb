with Ada.Directories;
with Ada.Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Conf_Files;
with Synapse.Adapters.View_Loader;
with Synapse.Commands.Cli_Args;
with Synapse.Commands.Context;
with Synapse.Commands.Vault_Support;
with Synapse.Commands.Vault_Usage;
with Synapse.Core.Float_Image;
with Synapse.Core.JSON;
with Synapse.Core.Language.Parser;
with Synapse.Core.Node_Query;
with Synapse.Core.Patterns;
with Synapse.Core.Text_Search;
with Synapse.Core.Vault_Query;
with Synapse.Core.Vault_Views;
with Synapse.Core.Words;
with Synapse.Ports.Search_Filtered;
with Synapse.Ports.Store;

package body Synapse.Commands.Vault_Search is

   use Ada.Strings.Unbounded;
   use type Synapse.Core.Vault_Views.Definition_Kind;
   use type Synapse.Core.JSON.Member_Array;

   package JSON renames Synapse.Core.JSON;
   package Parser renames Synapse.Core.Language.Parser;
   package Patterns renames Synapse.Core.Patterns;
   package Port renames Synapse.Ports.Store;
   package Support renames Synapse.Commands.Vault_Support;
   package View_Loader renames Synapse.Adapters.View_Loader;
   package Vault_Views renames Synapse.Core.Vault_Views;

   Prog : constant String    := "synapse-vault";
   LF   : constant Character := Character'Val (10);

   --  What messages about a rule begin with.
   Command : constant String := "vault-search: ";

   function Trimmed (Text : String) return String is
     (Ada.Strings.Fixed.Trim
        (Text, Ada.Strings.Maps.To_Set (" " & ASCII.HT),
         Ada.Strings.Maps.To_Set (" " & ASCII.HT)));

   function Key (Name : String) return Unbounded_String renames
     To_Unbounded_String;

   --  What a `vault-search` call asks for: the rows of a rule on standard
   --  input, of a view, or of a report, or the list of views or of reports.
   type Search_Mode is (Rule_Mode, View_Mode, Report_Mode, Views_Mode,
      Reports_Mode);

   function Kind_Word (Mode : Search_Mode) return String is
     (if Mode = Report_Mode then "report" else "view");

   --  `id<TAB>shipped|vault<TAB>description`.
   function Listed_Line (Id, Description : Unbounded_String;
      Shipped : Boolean) return String is
     (To_String (Id) & ASCII.HT & (if Shipped then "shipped" else "vault") &
      ASCII.HT & To_String (Description) & LF);

   function Listed_Members (Id, Description, File : Unbounded_String;
      Shipped : Boolean) return JSON.Member_Array is
     ([(Key ("id"), JSON.Make_String (To_String (Id))),
       (Key ("description"), JSON.Make_String (To_String (Description))),
       (Key ("shipped"), JSON.Make_Boolean (Shipped)),
       (Key ("file"), JSON.Make_String (To_String (File)))]);

   --  The views or the reports of Defs, as text or as
   --  `synapse-vault-search-definitions/v1`.
   function Listing
     (Defs : View_Loader.Loaded; Reports, As_JSON : Boolean) return String
   is
      Text  : Unbounded_String;
      Count : constant Natural :=
        (if Reports then Natural (Defs.Reports.Length)
         else Natural (Defs.Views.Length));
      Items : JSON.Value_Array (1 .. Count);
   begin
      if Reports then
         for I in Items'Range loop
            declare
               R        : Vault_Views.Report renames Defs.Reports (I);
               Sections : JSON.Value_Array (1 .. Natural (R.Sections.Length));
            begin
               Append (Text, Listed_Line (R.Id, R.Description, R.Shipped));
               for J in Sections'Range loop
                  declare
                     S : Vault_Views.Section renames R.Sections (J);
                  begin
                     Sections (J) := JSON.Make_Object
                       ([(Key ("id"), JSON.Make_String (To_String (S.Id))),
                         (Key ("title"),
                          JSON.Make_String (To_String (S.Title))),
                         (Key ("view"),
                          (if S.Uses_View
                           then JSON.Make_String (To_String (S.View_Name))
                           else JSON.Null_Value))]);
                  end;
               end loop;
               Items (I) := JSON.Make_Object
                 (Listed_Members (R.Id, R.Description, R.File, R.Shipped) &
                  JSON.Member'(Key ("sections"), JSON.Make_Array (Sections)));
            end;
         end loop;
      else
         for I in Items'Range loop
            declare
               V      : Vault_Views.View renames Defs.Views (I);
               Fields : JSON.Value_Array (1 .. Natural (V.Fields.Length));
            begin
               Append (Text, Listed_Line (V.Id, V.Description, V.Shipped));
               for J in Fields'Range loop
                  Fields (J) := JSON.Make_String (To_String (V.Fields (J)));
               end loop;
               Items (I) := JSON.Make_Object
                 (Listed_Members (V.Id, V.Description, V.File, V.Shipped) &
                  JSON.Member'(Key ("fields"), JSON.Make_Array (Fields)));
            end;
         end loop;
      end if;
      if not As_JSON then
         return To_String (Text);
      end if;
      return JSON.To_String
        (JSON.Make_Object
           ([(Key ("format"),
              JSON.Make_String ("synapse-vault-search-definitions/v1")),
             (Key (if Reports then "reports" else "views"),
              JSON.Make_Array (Items))]))
        & LF;
   end Listing;

   --  The problems of Defs that belong to the file of the view or report
   --  Id, `<folder>/<Id>.synapse`, each as `file:line:column: message`.
   function Problems_Of
     (Defs : View_Loader.Loaded; Id : String; Mode : Search_Mode) return String
   is
      Folder : constant String := Kind_Word (Mode) & "s";
      Text   : Unbounded_String;
   begin
      for P of Defs.Problems loop
         declare
            File : constant String := To_String (P.File);
         begin
            if Ada.Directories.Simple_Name (File) =
                 Id & View_Loader.Extension
              and then Ada.Directories.Simple_Name
                (Ada.Directories.Containing_Directory (File)) = Folder
            then
               Append (Text, Vault_Views.Source_Errors.Image (P) & LF);
            end if;
         end;
      end loop;
      return To_String (Text);
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         return To_String (Text);
   end Problems_Of;

   --  Puts the draft Text on standard input in the place of the view or
   --  report Id in Defs, resolved against Defs's views when it is a report.
   --  Ok is False when it does not read, is not a Mode with that id, or
   --  names a view that is not there; the reason is on standard error.
   procedure Take_Draft
     (Env  :        Environment; Text : String; Id : String;
      Mode :        Search_Mode; Defs : in out View_Loader.Loaded;
      Ok   :    out Boolean)
   is
      Read : constant Vault_Views.Read_Results.Result :=
        Vault_Views.Read (Text, "");
   begin
      Ok := False;
      if not Vault_Views.Read_Results.Is_Success (Read) then
         Complain
           (Env,
            Vault_Views.Source_Errors.Image
              (Vault_Views.Read_Results.Error (Read)) & LF);
         return;
      end if;
      declare
         Draft : Vault_Views.Definition :=
           Vault_Views.Read_Results.Value (Read);
         Is_Report : constant Boolean :=
           Draft.Kind = Vault_Views.Report_Definition;
         Draft_Id  : constant String :=
           (if Is_Report then To_String (Draft.The_Report.Id)
            else To_String (Draft.The_View.Id));
      begin
         if Is_Report /= (Mode = Report_Mode) then
            Complain
              (Env,
               Prog & ": stdin holds a " &
               (if Is_Report then "report" else "view") & ", not a " &
               Kind_Word (Mode) & LF);
            return;
         end if;
         if Draft_Id /= Id then
            Complain
              (Env,
               Prog & ": stdin defines '" & Draft_Id & "', not '" & Id & "'" &
               LF);
            return;
         end if;
         if Is_Report then
            declare
               Unknown : constant Vault_Views.Error_Options.Option :=
                 Vault_Views.Resolve (Draft.The_Report, Defs.Views);
            begin
               if Unknown.Found then
                  Complain
                    (Env,
                     Vault_Views.Source_Errors.Image (Unknown.Value) & LF);
                  return;
               end if;
            end;
            for I in 1 .. Natural (Defs.Reports.Length) loop
               if To_String (Defs.Reports (I).Id) = Id then
                  Defs.Reports.Delete (I);
                  exit;
               end if;
            end loop;
            Defs.Reports.Append (Draft.The_Report);
         else
            for I in 1 .. Natural (Defs.Views.Length) loop
               if To_String (Defs.Views (I).Id) = Id then
                  Defs.Views.Delete (I);
                  exit;
               end if;
            end loop;
            Defs.Views.Append (Draft.The_View);
         end if;
         Ok := True;
      end;
   end Take_Draft;

   --  Whether the first character of Text that is no blank or line break is
   --  `[`, which begins a list of patterns.
   function Begins_Patterns (Text : String) return Boolean is
      First : constant Natural :=
        Ada.Strings.Fixed.Index
          (Text,
           Ada.Strings.Maps.To_Set (" " & ASCII.HT & ASCII.CR & LF),
           Ada.Strings.Outside);
   begin
      return First > 0 and then Text (First) = '[';
   end Begins_Patterns;

   --  The rule Text, as Vault_Query.Query takes it. Ok is False when it does
   --  not read; the reason is on standard error.
   procedure Read_Rule
     (Env : Environment; Text : String; Rule : out JSON.Value;
      Ok  : out Boolean)
   is
      procedure Refuse (Error : Patterns.Source_Errors.Source_Error) is
      begin
         Complain
           (Env, Command & Patterns.Source_Errors.Image (Error) & LF);
      end Refuse;
   begin
      Rule := JSON.Null_Value;
      Ok   := False;
      if not Begins_Patterns (Text) then
         declare
            Parsed : constant JSON.Parse_Result := JSON.Parse (Text);
         begin
            if Parsed.Ok then
               Rule := Parsed.Item;
               Ok   := True;
            else
               Complain (Env, Prog & ": stdin is not valid JSON" & LF);
            end if;
            return;
         end;
      end if;
      declare
         Terms : constant Parser.Term_Results.Result :=
           Parser.Parse_Patterns (Text);
      begin
         if not Parser.Term_Results.Is_Success (Terms) then
            Refuse (Parser.Term_Results.Error (Terms));
            return;
         end if;
         declare
            Read : constant Patterns.Rule_Results.Result :=
              Patterns.Read
                (Parser.Term_Results.Value (Terms), Patterns.Note_Rule);
         begin
            if not Patterns.Rule_Results.Is_Success (Read) then
               Refuse (Patterns.Rule_Results.Error (Read));
               return;
            end if;
            Rule := Patterns.To_JSON (Patterns.Rule_Results.Value (Read));
            Ok   := True;
         end;
      end;
   end Read_Rule;

   function Run_Search
     (Env : Environment; Args : Lists.Vector) return Exit_Code
   is
      Fields     : Lists.Vector;
      Has_Fields : Boolean          := False;
      Format     : Unbounded_String := To_Unbounded_String ("text");
      Mode       : Search_Mode      := Rule_Mode;
      Id         : Unbounded_String;
      Has_Source : Boolean          := False;
      I          : Positive         := 1;
   begin
      while I <= Natural (Args.Length) loop
         declare
            Arg   : constant String := To_String (Args (I));
            Value : Unbounded_String;
            Found : Boolean;
         begin
            if Arg = "-h" or else Arg = "--help" then
               Complain (Env, Vault_Usage.Search);
               return 0;
            elsif Arg = "--fields" then
               if I = Natural (Args.Length) then
                  return Usage_Error (Env, Vault_Usage.Search);
               end if;
               I          := I + 1;
               Has_Fields := True;
               declare
                  Raw   : constant String := To_String (Args (I));
                  Start : Positive        := Raw'First;
               begin
                  for J in Raw'First .. Raw'Last + 1 loop
                     if J > Raw'Last or else Raw (J) = ',' then
                        declare
                           Field : constant String :=
                             Trimmed (Raw (Start .. J - 1));
                        begin
                           if Field'Length > 0 then
                              Fields.Append (To_Unbounded_String (Field));
                           end if;
                        end;
                        Start := J + 1;
                     end if;
                  end loop;
               end;
            elsif Arg = "--format" then
               Cli_Args.Take_Value (Args, I, Format, Found);
               if not Found or else To_String (Format) not in "text" | "json"
               then
                  return Usage_Error (Env, Vault_Usage.Search);
               end if;
            elsif (Arg = "--view" or else Arg = "--report")
              and then Mode = Rule_Mode
            then
               Cli_Args.Take_Value (Args, I, Id, Found);
               if not Found or else Length (Id) = 0 then
                  return Usage_Error (Env, Vault_Usage.Search);
               end if;
               Mode := (if Arg = "--view" then View_Mode else Report_Mode);
            elsif Arg = "--views" and then Mode = Rule_Mode then
               Mode := Views_Mode;
            elsif Arg = "--reports" and then Mode = Rule_Mode then
               Mode := Reports_Mode;
            elsif Arg = "--source" and then not Has_Source then
               Cli_Args.Take_Value (Args, I, Value, Found);
               if not Found or else To_String (Value) /= "-" then
                  return Usage_Error (Env, Vault_Usage.Search);
               end if;
               Has_Source := True;
            else
               return Usage_Error (Env, Vault_Usage.Search);
            end if;
         end;
         I := I + 1;
      end loop;

      if (Has_Fields and then Mode /= Rule_Mode)
        or else (Has_Source and then Mode not in View_Mode | Report_Mode)
      then
         return Usage_Error (Env, Vault_Usage.Search);
      end if;

      declare
         Vault   : Unbounded_String;
         Found   : Boolean;
         As_JSON : constant Boolean := Format = "json";
      begin
         Support.Find_Vault (Env, Prog, Vault, Found);
         if not Found then
            return 1;
         end if;

         if Mode = Rule_Mode then
            declare
               Rule  : JSON.Value;
               Stack : Support.Store_Resolve.Stack;
               Ok    : Boolean;
            begin
               Read_Rule (Env, Env.Console.Read_Stdin, Rule, Ok);
               if not Ok then
                  return 1;
               end if;
               Support.Open (Env, Prog, To_String (Vault), Stack, Ok);
               if not Ok then
                  return 1;
               end if;
               declare
                  Result : Vault_Views.Section_Result_Vectors.Vector;
                  Named  : Vault_Views.Text_Vectors.Vector;
               begin
                  for Field of Fields loop
                     Named.Append (Field);
                  end loop;
                  Result.Append
                    (Vault_Views.Section_Result'
                       (Id     => Key ("search"), Title => Key ("search"),
                        Fields => Named,
                        Rows   =>
                          Core.Vault_Query.Query
                            (Support.Store_Resolve.Store (Stack).all,
                             Rule, Fields)));
                  Say
                    (Env,
                     (if As_JSON then Vault_Views.To_JSON (Result) & LF
                      else Vault_Views.To_Text (Result, Titled => False)));
                  return 0;
               end;
            exception
               when Port.Store_Failure | Port.Unsafe_Node
                 | Port.Node_Not_Found =>
                  Complain (Env, Prog & ": query failed" & LF);
                  return 1;
               when Patterns.Too_Long =>
                  Complain (Env, Command & "the rule takes too long" & LF);
                  return 1;
            end;
         end if;

         declare
            Defs : View_Loader.Loaded :=
              View_Loader.Load (Env.Vars.all, To_String (Vault));
         begin
            if Mode in Views_Mode | Reports_Mode then
               Say (Env, Listing (Defs, Mode = Reports_Mode, As_JSON));
               return 0;
            end if;

            if Has_Source then
               declare
                  Ok : Boolean;
               begin
                  Take_Draft
                    (Env, Env.Console.Read_Stdin, To_String (Id), Mode, Defs,
                     Ok);
                  if not Ok then
                     return 1;
                  end if;
               end;
            end if;

            declare
               Want     : constant String := To_String (Id);
               Sections : Vault_Views.Section_Result_Vectors.Vector;
               Stack    : Support.Store_Resolve.Stack;
               Ok       : Boolean;
               Index    : Natural := 0;
            begin
               if Mode = View_Mode then
                  for J in 1 .. Natural (Defs.Views.Length) loop
                     if To_String (Defs.Views (J).Id) = Want then
                        Index := J;
                     end if;
                  end loop;
               else
                  for J in 1 .. Natural (Defs.Reports.Length) loop
                     if To_String (Defs.Reports (J).Id) = Want then
                        Index := J;
                     end if;
                  end loop;
               end if;
               if Index = 0 then
                  declare
                     Problems : constant String :=
                       Problems_Of (Defs, Want, Mode);
                  begin
                     Complain
                       (Env,
                        (if Problems'Length > 0 then Problems
                         else Prog & ": no " & Kind_Word (Mode) & " '" &
                           Want & "'" & LF));
                     return 1;
                  end;
               end if;
               Support.Open (Env, Prog, To_String (Vault), Stack, Ok);
               if not Ok then
                  return 1;
               end if;
               if Mode = View_Mode then
                  Sections.Append
                    (Vault_Views.Run
                       (Support.Store_Resolve.Store (Stack).all,
                        Defs.Views (Index)));
               else
                  Sections :=
                    Vault_Views.Run
                      (Support.Store_Resolve.Store (Stack).all,
                       Defs.Reports (Index));
               end if;
               Say
                 (Env,
                  (if As_JSON then Vault_Views.To_JSON (Sections) & LF
                   else Vault_Views.To_Text
                       (Sections, Titled => Mode = Report_Mode)));
               return 0;
            exception
               when Port.Store_Failure | Port.Unsafe_Node
                 | Port.Node_Not_Found =>
                  Complain (Env, Prog & ": query failed" & LF);
                  return 1;
               when Error : Patterns.Too_Long =>
                  Complain
                    (Env,
                     Command & Ada.Exceptions.Exception_Message (Error) & LF);
                  return 1;
            end;
         end;
      end;
   end Run_Search;

   --  The rule `--namespace` stands for: only paths under that graph's
   --  folder, and-ed with the filter on standard input when there is one.
   --  Empty when Namespace could not be written into a JSON string as it is.
   function Namespace_Filter
     (Namespace : String; User : String; Has_User : Boolean) return String
   is
   begin
      for C of Namespace loop
         if C = '"' or else C = '\' or else C < ' ' then
            return "";
         end if;
      end loop;
      declare
         Own : constant String :=
           "{""glob"": [""synapse/" & Namespace &
           "/*"", {""var"": ""path""}]}";
      begin
         return
           (if Has_User then "{""and"": [" & Own & ", " & User & "]}"
            else Own);
      end;
   end Namespace_Filter;

   --  How many leading arguments are the query: every word up to the first
   --  flag, so an unquoted phrase is the same query as a quoted one.
   function Query_Word_Count (Args : Lists.Vector) return Natural is
      Count : Natural := 0;
   begin
      for Arg of Args loop
         exit when Cli_Args.Is_Flag (To_String (Arg));
         Count := Count + 1;
      end loop;
      return Count;
   end Query_Word_Count;

   function Joined_Words (Args : Lists.Vector; Count : Natural) return String
   is
      Text : Unbounded_String;
   begin
      for I in 1 .. Count loop
         if I > 1 then
            Append (Text, ' ');
         end if;
         Append (Text, Args (I));
      end loop;
      return To_String (Text);
   end Joined_Words;

   function Run_Search_Text
     (Env : Environment; Args : Lists.Vector) return Exit_Code
   is
      Want_Filter : Boolean  := False;
      Has_Space   : Boolean  := False;
      Namespace   : Unbounded_String;
      Count       : constant Natural := Query_Word_Count (Args);
      I           : Positive := Positive'Max (1, Count + 1);
   begin
      if Args.Is_Empty then
         return Usage_Error (Env, Vault_Usage.Search_Text);
      end if;
      if Cli_Args.Is_Help (To_String (Args (1))) then
         Complain (Env, Vault_Usage.Search_Text);
         return 0;
      end if;
      if Count = 0 then
         return Usage_Error (Env, Vault_Usage.Search_Text);
      end if;
      declare
         Query : constant String := Joined_Words (Args, Count);
      begin
         while I <= Natural (Args.Length) loop
            declare
               Arg : constant String := To_String (Args (I));
            begin
               if Arg = "--path-filter" and then not Want_Filter then
                  Want_Filter := True;
               elsif Arg = "--namespace" and then not Has_Space then
                  if I = Natural (Args.Length) then
                     return Usage_Error (Env, Vault_Usage.Search_Text);
                  end if;
                  I         := I + 1;
                  Namespace := Args (I);
                  Has_Space := True;
               else
                  return Usage_Error (Env, Vault_Usage.Search_Text);
               end if;
            end;
            I := I + 1;
         end loop;

         declare
            Vault : Unbounded_String;
            Found : Boolean;
         begin
            Support.Find_Vault (Env, Prog, Vault, Found);
            if not Found then
               return 1;
            end if;

            if Has_Space
              and then Namespace_Filter (To_String (Namespace), "", False) = ""
            then
               Complain
                 (Env,
                  Prog & ": --namespace expects <repo>@<branch>, got '" &
                  To_String (Namespace) & "'" & LF);
               return 2;
            end if;

            if Has_Space then
               declare
                  Ctx : constant Context.Maybe_Context :=
                    Context.Resolve_Explicit
                      (Env, Prog, To_String (Namespace));
               begin
                  if not Ctx.Found
                    or else not Context.Verify_Namespace (Env, Ctx.Value, Prog)
                  then
                     return 1;
                  end if;
               end;
            end if;

            declare
               User_Text   : constant String  :=
                 (if Want_Filter then Env.Console.Read_Stdin else "");
               Filter_Text : constant String  :=
                 (if Has_Space then
                    Namespace_Filter
                      (To_String (Namespace), User_Text, Want_Filter)
                  else User_Text);
               Needs_Rule  : constant Boolean := Has_Space or else Want_Filter;
            begin
               declare
                  Parsed : constant JSON.Parse_Result :=
                    (if Needs_Rule then JSON.Parse (Filter_Text)
                     else (Ok => True, Item => JSON.Null_Value));
                  Stack  : Support.Store_Resolve.Stack;
                  Ok     : Boolean;
               begin
                  if not Parsed.Ok then
                     Complain (Env, Prog & ": stdin is not valid JSON" & LF);
                     return 1;
                  end if;
                  Support.Open (Env, Prog, To_String (Vault), Stack, Ok);
                  if not Ok then
                     return 1;
                  end if;
                  declare
                     Filter   :
                       constant Synapse.Ports.Search_Filtered.Path_Filter :=
                       (if Needs_Rule then
                          (Found => True, Value => Parsed.Item)
                        else Synapse.Ports.Search_Filtered.No_Filter);
                     Hits     : constant Port.Hit_Vectors.Vector :=
                       Support.Store_Resolve.Search_Filtered
                         (Stack, Query, Filter);
                     Words    : constant Lists.Vector :=
                       Core.Words.Query_Terms
                         (Query,
                          Adapters.Conf_Files.Load_Stopwords (Env.Vars.all));
                     Literal  : Lists.Vector;
                     Out_Text : Unbounded_String;
                     Shown    : Natural := 0;
                  begin
                     Literal.Append (To_Unbounded_String (Query));
                     for Hit of Hits loop
                        exit when Shown = Row_Cap;
                        Shown := Shown + 1;
                        Append
                          (Out_Text,
                           To_String (Hit.Node) & ASCII.HT &
                           Core.Float_Image.Shortest (Hit.Score) & ASCII.HT);
                        declare
                           Text : constant Port.Maybe_Text :=
                             Support.Store_Resolve.Store (Stack).Read
                               (To_String (Hit.Node));
                        begin
                           if Text.Found then
                              declare
                                 Whole      : constant String   :=
                                   To_String (Text.Value);
                                 Prose      : constant String   :=
                                   Core.Node_Query.Body_After_Frontmatter
                                     (Whole);
                                 Before     : constant String   :=
                                   Whole
                                     (Whole'First ..
                                          Whole'Last - Prose'Length);
                                 First_Line : constant Positive :=
                                   1 +
                                   Ada.Strings.Fixed.Count (Before, "" & LF);
                              begin
                                 Append
                                   (Out_Text,
                                    Core.Text_Search.Image
                                      (Core.Text_Search.Match_Ranges
                                         (Prose, First_Line,
                                           (if Words.Is_Empty then Literal
                                           else Words))));
                              end;
                           end if;
                        end;
                        Append (Out_Text, LF);
                     end loop;
                     Say (Env, To_String (Out_Text));
                     return 0;
                  end;
               exception
                  when Port.Store_Failure | Port.Unsafe_Node
                    | Port.Node_Not_Found =>
                     Complain (Env, Prog & ": search failed" & LF);
                     return 1;
               end;
            end;
         end;
      end;
   end Run_Search_Text;

end Synapse.Commands.Vault_Search;
