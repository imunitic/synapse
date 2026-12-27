with Synapse.Core.JSON;

--  A note schema for a person: its parts in words, a starting note, and
--  where a note of it keeps its id and its status. Everything is computed
--  from the checked schema document that Schema_Language.To_JSON gives, so
--  a vault schema and a package schema are summed up the same way.

package Synapse.Core.Schema_Summary with
  SPARK_Mode => Off
is

   --  The JSON values schema documents are given as.
   package JSON renames Synapse.Core.JSON;

   --  The schema Doc in words:
   --
   --    {"id": "...",
   --     "fields":   [{"name", "type", "required", "rules": ["..."],
   --                   "description"}],
   --     "sections": [{"title", "title_pattern", "level", "required",
   --                   "repeatable", "parent"}],
   --     "checks":   [{"name", "message"}],
   --     "lints":    [{"name", "message", "severity"}],
   --     "id_field": "...",
   --     "status":   {"field": "..."} | {"section": "..."}}
   --
   --  Fields and sections come in schema order, a section's children right
   --  after it. A field's type is `id` or `status` for those types, and
   --  `list of {items}` for a list. Its rules are words such as `one of A,
   --  B`, `always X`, `never changes`, `unique in the vault`, `must match
   --  P`, `at least N characters`, `in V` and `updated by vault-write`.
   --  `id_field` is the name of the field with `role: "id"`; `status` is the
   --  field, else the section, with `role: "status"`. A member that is not
   --  there is null: a section's title_pattern and parent, a check's or a
   --  lint's message, a field's description, and `id_field` and `status`.
   function Summary_JSON (Doc : JSON.Value) return JSON.Value;

   --  The same as Summary_JSON, as plain lines for a terminal, each ending
   --  in a line feed.
   function Summary_Text (Doc : JSON.Value) return String;

   --  A starting note of Doc: frontmatter with every required field
   --  (`schema` set to the id, a field with `const` set to it, one with
   --  `enum` set to its first value, any other left empty), then `# ` and
   --  nothing more when the schema has a heading, the markers of the
   --  required preambles, and each required section with a title as a
   --  heading at its level, in order; a child only under a parent that is
   --  there. Text in quotes only where YAML needs them. A note made from it
   --  is not expected to pass until a person fills it in.
   function Skeleton (Doc : JSON.Value) return String;

end Synapse.Core.Schema_Summary;
