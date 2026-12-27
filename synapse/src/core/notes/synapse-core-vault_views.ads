with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Results;
with Synapse.Core.Language.Parser;
with Synapse.Core.Language.Source_Errors;
with Synapse.Core.Vault_Query;
with Synapse.Ports.Store;

--  The vault language: views and reports, written in the language of
--  `.synapse` files.
--
--  A view is a saved question about the vault: a rule over the members
--  `vault-search` reads, the fields each row shows, and how the rows are
--  sorted and cut. The rule is a list of patterns, or a JSON object, a
--  JsonLogic rule:
--
--    View Ready_Without_Task [Description => "...",
--       Where  => [ [:note, folder, "designs"], [:note, "status", "Ready"] ],
--       Sort   => "frontmatter.updated", Order => Descending, Limit => 20,
--       Fields => ["frontmatter.title"]];
--
--  A report is a named set of sections. A section names a view, or writes
--  its rule inline with the attributes of a view, but not both:
--
--    Report Status [Description => "..."] {
--       Not_Compiled [View => Ready_Without_Task, Title => "Not compiled"];
--       Questions    [Where => [...], Fields => ["frontmatter.title"]];
--    }
--
--  Read parses one text and checks every attribute; Resolve binds the
--  sections of a report to the views they name; Run runs a view or a report
--  over a store, and To_JSON and To_Text write what it gives. Nothing here
--  knows what a design note or a task note is.

package Synapse.Core.Vault_Views is

   --  The errors Read and Resolve report.
   package Source_Errors renames Synapse.Core.Language.Source_Errors;

   --  A list of field paths.
   package Text_Vectors renames Synapse.Core.Language.Parser.Text_Vectors;

   --  The order rows are sorted in.
   type Sort_Order is (Ascending, Descending);

   --  One view, or the rule of one report section.
   type View is record
      Id, Description, File : Ada.Strings.Unbounded.Unbounded_String;
      --  Whether it comes with Synapse rather than from the vault.
      Shipped : Boolean := False;
      --  The rule as Vault_Query.Query takes it: patterns as the array
      --  Patterns.To_JSON writes, or a JsonLogic object.
      Where   : Synapse.Core.JSON.Value;
      Fields  : Text_Vectors.Vector;
      --  A field path such as `frontmatter.updated`; empty: the store's
      --  order.
      Sort    : Ada.Strings.Unbounded.Unbounded_String;
      Order   : Sort_Order := Ascending;
      --  0: no limit.
      Limit   : Natural := 0;
   end record;

   --  A list of views.
   package View_Vectors is new Ada.Containers.Vectors (Positive, View);

   --  One section of a report. With Uses_View, View_Name names a view, and
   --  View_Line and View_Column say where that name was written; Resolve
   --  copies the view into Inline. Without it, Inline holds the section's
   --  own rule.
   type Section is record
      Id, Title, View_Name : Ada.Strings.Unbounded.Unbounded_String;
      View_Line   : Positive := 1;
      View_Column : Positive := 1;
      Inline      : View;
      Uses_View   : Boolean := False;
   end record;

   --  The sections of a report, in order.
   package Section_Vectors is new Ada.Containers.Vectors (Positive, Section);

   --  A named set of sections.
   type Report is record
      Id, Description, File : Ada.Strings.Unbounded.Unbounded_String;
      Shipped  : Boolean := False;
      Sections : Section_Vectors.Vector;
   end record;

   --  A list of reports.
   package Report_Vectors is new Ada.Containers.Vectors (Positive, Report);

   --  What a file can define.
   type Definition_Kind is (View_Definition, Report_Definition);

   --  A view or a report.
   type Definition (Kind : Definition_Kind := View_Definition) is record
      case Kind is
         when View_Definition =>
            The_View : View;

         when Report_Definition =>
            The_Report : Report;
      end case;
   end record;

   --  A definition, or the first error.
   package Read_Results is new Synapse.Core.Results
     (Definition, Source_Errors.Source_Error);

   --  A source error or none.
   package Error_Options renames Source_Errors.Error_Options;

   --  The grammar of the vault language: `View` without a body, `Report`
   --  with a body of items called "section", no chains, `View` and `Report`
   --  reserved.
   function Vault_Grammar return Synapse.Core.Language.Parser.Grammar;

   --  The view or report in Source, checked, or the first thing wrong with
   --  it and where. File is recorded in the definition and in the error; it
   --  may be empty.
   function Read (Source : String; File : String) return Read_Results.Result
   with Pre => Source'Last < Positive'Last;

   --  Binds every section of Item that names a view to the view of that id
   --  in Views, or gives the first section whose view is not there, at the
   --  view's name.
   function Resolve
     (Item : in out Report; Views : View_Vectors.Vector)
      return Error_Options.Option;

   --  What one view, or one section of a report, gives: the rows that match
   --  its rule, sorted and cut, each with one value for each of Fields.
   type Section_Result is record
      Id, Title : Ada.Strings.Unbounded.Unbounded_String;
      Fields    : Text_Vectors.Vector;
      Rows      : Synapse.Core.Vault_Query.Row_Vectors.Vector;
   end record;

   --  The results of a report's sections.
   package Section_Result_Vectors is new Ada.Containers.Vectors
     (Positive, Section_Result);

   --  The notes of Source that match Item's rule, as Vault_Query.Query gives
   --  them, with its Fields. With a Sort, the rows are sorted by that
   --  field's value in Item's Order: numbers by value, then strings by their
   --  bytes; a value that is missing, null or anything else comes last in
   --  either order, and rows that tie keep the store's order. Then they are
   --  cut to Limit. The result's id is the view's, its title the id with `_`
   --  read as a space.
   --
   --  Patterns.Too_Long is raised with the message "the view 'X' takes too
   --  long" when the rule's patterns take too long on a note.
   function Run
     (Source : in out Synapse.Ports.Store.Store'Class; Item : View)
      return Section_Result;

   --  One result for each section of Item, in order, each with the
   --  section's id and title. Item must be resolved: a section that names a
   --  view runs the view Resolve copied into it. Patterns.Too_Long names that
   --  view, or the section when the rule is its own.
   function Run
     (Source : in out Synapse.Ports.Store.Store'Class; Item : Report)
      return Section_Result_Vectors.Vector;

   --  `{"format":"synapse-vault-search/v1","sections":[{"id","title",
   --  "rows":[{"path","fields":{...}}]}]}`, compact, with each row's fields
   --  keyed by their path.
   function To_JSON (Sections : Section_Result_Vectors.Vector) return String;

   --  One line for each row, `path<TAB>value<TAB>...`, or the bare path when
   --  there are no fields; a string value bare, any other as compact JSON.
   --  Untitled, the rows of every section follow each other, exactly as
   --  `vault-search` prints a rule's rows. Titled, each section's title comes
   --  on its own line above its rows, and an empty line separates sections.
   function To_Text
     (Sections : Section_Result_Vectors.Vector; Titled : Boolean)
      return String;

end Synapse.Core.Vault_Views;
