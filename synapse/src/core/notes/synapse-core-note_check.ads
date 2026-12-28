with Ada.Containers.Vectors;
with Ada.Exceptions;
with Ada.Strings.Unbounded;

with Synapse.Core.Optional_Text;
with Synapse.Core.JSON;
with Synapse.Core.Note_Model;
with Synapse.Core.Note_Schema;

--  A note checked against a schema that Note_Schema.Validate_Schema has
--  accepted. A schema that has not been validated may raise.
--
--  Rules are evaluated with the operators of Note_Operators; an exception of
--  JSON_Logic (an operator given too few arguments, say) is not caught.

package Synapse.Core.Note_Check is

   --  The JSON values schemas are given as.
   package JSON renames Synapse.Core.JSON;

   --  The first problem a write would be refused for, or valid. Fields are
   --  checked in the schema's order, then the body, then the `checks:` rules
   --  in order. A failing rule gives its `message:`, or `rule failed: ` and
   --  the rule as JSON, cut to 512 bytes.
   --
   --  An entry whose `when` is not truthy over the note data is skipped.
   --  An entry with `for_each` runs once per item of the list at that path
   --  (a value that is not an array has no items), against the item's
   --  members plus `note`, the note data. An item whose `where` is not
   --  truthy is skipped; the first item the rule fails gives
   --  `Path:line: message`, `line` from the item, or `Path: message` for an
   --  item without one.
   --
   --  An entry with `fails_when` fails for every way its patterns fit the
   --  note data, and with `on: create` it runs only when the data's
   --  `is_create` is true. Each different message is one line of the
   --  problem: `Path:line: message` with the line of the section or block
   --  reached last, or the message alone without one. Without a `message:`
   --  it is `rule failed: ` and the patterns as they are written, cut the
   --  same way. Patterns that take too long give `the check 'X' takes too
   --  long`. The note's blocks and sections are built only when
   --  Schema_Rules.Needs_Blocks says the schema reads them.
   function Validate_Note
     (Schema : JSON.Value;
      Note   : String;
      Path   : String;
      Ctx    : Note_Model.Context) return Note_Schema.Check_Result;

   --  One lint that did not hold.
   type Finding is record
      Message : Ada.Strings.Unbounded.Unbounded_String;
      Level   : Note_Schema.Severity;
   end record;

   --  The findings, in the schema's order.
   package Finding_Vectors is new Ada.Containers.Vectors (Positive, Finding);

   --  One finding for every `lints:` rule that does not hold, each with its
   --  own severity. A rule of severity `ignore` is not evaluated. A schema
   --  with no `lints:` gives none. The note is linted as an update. `when`,
   --  `for_each` and `where` work as for Validate_Note, except that a
   --  per-item lint gives one finding for every failing item. A lint with
   --  `fails_when` gives one for each different message.
   function Lint_Note
     (Schema : JSON.Value; Note, Path : String) return Finding_Vectors.Vector;

   --  A schema id, or none.
   subtype Maybe_Text is Synapse.Core.Optional_Text.Option;

   --  The `schema:` field of a note's frontmatter, quoted or not. A list, a
   --  mapping or an empty value is no identifier.
   function Schema_Id (Note : String) return Maybe_Text;

   --  The name a rule's failure is reported under: `InvalidArguments`,
   --  `UnknownOperator`, `PatternTooComplex`, and the exception's own name for
   --  anything else.
   function Fault_Name (E : Ada.Exceptions.Exception_Occurrence) return String;

end Synapse.Core.Note_Check;
