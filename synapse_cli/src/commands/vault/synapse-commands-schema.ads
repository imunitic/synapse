--  `synapse schema`: the note schemas of the vault and of the package.
--
--    schema list [--json]          each schema: id, vault or package, and the
--                                  number of notes that declare it
--    schema show <id> [--json]     its text and what it says in words
--    schema check <file>|- [--json]  the problems of one schema text
--    schema new <kind> [--json]    a starting schema in the vault
--
--  The vault is the one `vault-check` uses. A schema of the vault lives at
--  `{Vault}/.synapse/schema/{kind}/v{n}.synapse`; the ids of the shipped
--  schemas are reserved.
package Synapse.Commands.Schema is

   --  `list` prints `id<TAB>vault|package<TAB>notes` per schema, and a
   --  fourth column with the problem of one that cannot be used. With
   --  `--json`: `{"schemas": [{"id", "source", "path", "notes", "reserved",
   --  "id_field", "status", "problem"}]}`, where `id_field` and `status` are
   --  Schema_Summary's and null for a schema with a problem.
   --
   --  `show` prints the schema's text and then Schema_Summary.Summary_Text.
   --  With `--json`: `{"id", "source", "path", "text", "summary",
   --  "skeleton", "problem"}`. An unknown id is "no schema {id}" and 1; a
   --  schema that cannot be used gives its problem, null summary and
   --  skeleton, and 1.
   --
   --  `check` reads a schema text from a file or standard input and prints
   --  each problem as `[file:]line:column: message`: what Schema_Language.Read
   --  finds, Note_Schema.Validate_Schema on its document (at 1:1), a
   --  shipped id outside the shipped file itself, and, for a file under
   --  `.synapse/schema/`, an id its path does not give. With `--json`:
   --  `{"problems": [{"file", "line", "column", "message"}]}`. 1 when there
   --  are problems.
   --
   --  `new` takes a kind of lower case letters and digits in words joined by
   --  `-` and writes `{Vault}/.synapse/schema/{kind}/v1.synapse`, a schema
   --  that `check` accepts; it prints the path, or `{"id", "path"}` with
   --  `--json`. A shipped id or a file that is there already is refused
   --  with 1.
   --
   --  Anything else is a usage error, 2.
   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Commands.Schema;
