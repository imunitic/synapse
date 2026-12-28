with Synapse.Core.JSON;
with Synapse.Core.Results;
with Synapse.Core.Language;
with Synapse.Core.Language.Parser;
with Synapse.Core.Language.Source_Errors;

--  Note schemas and schema overrides, written in the language of `.synapse`
--  files. A schema names the parts of a note, each with the word that says
--  what it is:
--
--    Schema Vault_Design_Note [Version => 1, Description => "..."] {
--       Field    title         [Type => String, Required => True];
--       Heading  Title         [Equals => "frontmatter.title"];
--       Preamble Compiled_Task [Marker => "> Compiled task:"];
--       Section  Problem;
--       Section  Alternatives_considered [Under => Approach];
--       Check    Filename_Is_Title [Rule => {...}, Message => "..."];
--       Lint     No_Hard_Wrap  [Fails_When => [
--                                  [:note, blocks, :block],
--                                  [:block, lines, :lines],
--                                  [gt, :lines, 1]],
--                               Message => "...", Severity => Warn];
--    }
--
--  The part kinds are Field, Heading, Preamble, Lead, Checklist, Section,
--  Check and Lint. Two types say where a tool finds a note's id and status,
--  whatever they are called: a Field may take `Type => Id` (a string that
--  never changes, is unique in the vault and has the id pattern, so it takes
--  no `Pattern`, `Unique` or `Fixed`) or `Type => Status` (a string, which
--  needs `Enum`); a Section may take `Type => Status` only, also with `Enum`.
--  A schema has at most one part of each.
--
--  A Check or Lint says its rule in one of two forms. `Fails_When` is a list
--  of patterns (Synapse.Core.Patterns) that fit a note that is wrong, and
--  `Message` may name their variables. `Rule` is JsonLogic that has to hold,
--  with `When` (a rule over the note), `For_Each` (the path of a list in the
--  note's data) and `Where` (a rule over an item, only with `For_Each`);
--  none of these four can stand beside `Fails_When`. A Lint may take
--  `Message`, a Check needs it.
--
--  An override has the same form under the keyword
--  `Override` and names the parts it changes. Read parses one text and checks
--  what it can on its own: the attributes of each part kind and the kind of
--  their values, `Version` on both kinds, a part name used once, one Heading,
--  Lead and Checklist at most, a section's Type, and, in a schema, `Under`,
--  the attributes each part kind requires, `For_Each` with every `Where`,
--  the rules of the types Id and Status, and that every property a pattern
--  names is a Field, wherever it stands. An override's `Under`, the
--  attributes a part it adds requires, its `Where`, the rules of Id and
--  Status and the properties are checked when Apply applies it to its
--  schema.

package Synapse.Core.Schema_Language with
  SPARK_Mode => Off
is

   --  The parsed form of a `.synapse` file.
   package Language renames Synapse.Core.Language;

   --  The errors Read and Apply report.
   package Source_Errors renames Synapse.Core.Language.Source_Errors;

   --  Whether a definition is a schema or an override of one.
   type Kind is (Schema_Kind, Override_Kind);

   --  A definition, or the first error.
   package Read_Results is new Synapse.Core.Results
     (Language.Definition, Source_Errors.Source_Error);

   --  `Schema` and `Override`, both with a body of items called "part",
   --  whose item kinds are the part kinds; no chains; `Schema` and
   --  `Override` reserved.
   function Schema_Grammar return Language.Parser.Grammar;

   --  The checked definition in Source, or the first thing wrong with it at
   --  the line and column of the offending word. File goes into every error;
   --  it may be empty.
   function Read (Source, File : String) return Read_Results.Result
   with Pre => Source'Last < Positive'Last;

   --  Whether a definition Read accepted is a schema or an override.
   function Kind_Of (Def : Language.Definition) return Kind;

   --  Name in lower case, `_` as `-`, then "/v" and Version:
   --  ("Vault_Design_Note", 1) is "vault-design-note/v1".
   function Id_Of (Name : String; Version : Positive) return String;

   --  The id of a definition Read accepted, from its name and Version.
   function Id_Of (Def : Language.Definition) return String;

   --  The schema document of a schema Read accepted, in the shape that
   --  Note_Schema.Validate_Schema checks: `schema`, `id`,
   --  `frontmatter.fields` (one member per Field, in written order), `body`
   --  (`h1` from the Heading, `preamble`, `lead`, `checklist`, `sections`
   --  with each section that has `Under` in its parent's `children`, and
   --  `section_order: relative` when there are sections), `checks` and
   --  `lints`. The checks start with the ones a Field's `Unique` and
   --  `In_Vocabulary` give, in field order, each named "from field
   --  {name}", then each Check as written. The check of `In_Vocabulary` on
   --  a field that is not `Required` has a `when` that skips it for a note
   --  without the field.
   --  A field of type Id is a string with the id pattern, `mutable: false`,
   --  `role: "id"` and the check of `Unique`; a field of type Status is a
   --  string with its `enum` and `role: "status"`; a section of type Status
   --  has `role: "status"` next to its `content`.
   --  A Check or Lint is its `name` as written, its rule, `message` when
   --  given, and a lint's `severity`. With `Fails_When` the rule is
   --  `fails_when`, the patterns as Patterns.To_JSON gives them, and `on`
   --  with the value "create" for `On => Create`. With `Rule` it is that
   --  rule's members (wrapped in `on_create` with `On => Create`) plus
   --  `when`, `for_each` and `where` when given.
   --  Defaults the text leaves out are filled in; `Description` is not
   --  carried over.
   function To_JSON (Def : Language.Definition) return Synapse.Core.JSON.Value
   with Pre => Kind_Of (Def) = Schema_Kind;

   --  Base with Override applied, both accepted by Read; the result is a
   --  schema To_JSON takes. The override must have Base's id, else an error
   --  at its name. Each override part finds the base part of its name: of
   --  the same kind, each attribute it gives replaces the base's or is
   --  added; of another kind, it is an error at the part's kind word. A
   --  name Base lacks adds a part at the end (a section with `Under` after
   --  its parent's last child), which then needs the attributes its kind
   --  requires, else an error at its name. A second Heading, Lead or
   --  Checklist is an error, and `Under` must name a section of the result
   --  that is not under another. A part of the result with `Where` and no
   --  `For_Each` is an error at `Where`.
   --
   --  A change with `Rule` takes away the base part's `Fails_When`, and one
   --  with `Fails_When` its `Rule`, `When`, `For_Each` and `Where`. `When`,
   --  `For_Each` or `Where` without `Rule` for a part with `Fails_When` is
   --  an error at that attribute. In the result a changed part's patterns
   --  must name fields of the schema, and its message their variables.
   --
   --  No part can be removed. Errors carry
   --  no file; the caller adds it.
   function Apply
     (Base, Override : Language.Definition) return Read_Results.Result
   with
     Pre =>
       Kind_Of (Base) = Schema_Kind
       and then Kind_Of (Override) = Override_Kind;

end Synapse.Core.Schema_Language;
