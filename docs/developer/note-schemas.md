# How note schemas are enforced

How a write is held to [a note schema](../cli/synapse-note-schema.md), and the form a schema is read into.

## The write path

`vault-write` and `vault-patch` go through the `SchemaValidationStore` boundary. It always sits directly above `DiskStore`, even with no integration configured. On a write it:

1. Reads the existing note, if any, and the candidate's `schema` field. Removing a schema from a note that declares one is rejected.
2. Rejects an unsafe schema id.
3. Decides the mode: `create` (no existing note), `migration` (an existing note that had no schema, or another one), or `update`.
4. Sets `updated` to the current local time on an update, before validation.
5. Loads the schema, applies the vault's override if there is one, and validates the note against the result. It loads the `<stem>.conf` vocabulary files the schema's rules use (see [Schema rule language](../cli/synapse-schema-rules.md#vocabularies-resolved-by-reference-not-declared)). On create and migration it scans the vault for a note with the same identity, but only when the schema uses `id_is_unique`.
6. Writes through the inner store only if every check passes. Otherwise it returns a 422-style rejection with the message.

A rejected write never reaches the disk or Git. Validation is a correctness boundary, not a configurable integration.

## The JSON form

A schema is read into a JSON value, and validation works on that value. A pipeline's `Input` is written directly in this JSON form (see [synapse-pipeline-language.md](../cli/synapse-pipeline-language.md#input)). Its keys follow the parts:

| Part or attribute | JSON |
|---|---|
| `Field` | a member of `frontmatter.fields`, in written order |
| `Type`, `Items` | `type`, `items`, in lower case (`"string"`, `"timestamp"`, `"list"`, `"integer"`, `"boolean"`) |
| `Required`, `Min_Length`, `Const`, `Pattern`, `Enum`, `Update_On`, `Description` | `required`, `min_length`, `const`, `pattern`, `enum`, `update_on`, `description` |
| `Fixed => True` | `mutable: false` |
| `Type => Id` | `type: "string"`, the id `pattern`, `mutable: false`, `role: "id"`, and the derived check of `Unique` |
| `Type => Status` | on a field, `type: "string"` with its `enum` and `role: "status"`; on a section, `role: "status"` beside its `content` |
| `Heading` | `body.h1` with `required`, `count: 1` and `equals` |
| `Preamble` | an entry of the `body.preamble` array |
| `Lead` | `body.lead` |
| `Checklist` | `body.checklist` |
| `Section` | an entry of `body.sections`, or of its parent's `children` with `Under`; `body.section_order` is `"relative"` |
| `Check` | an entry of `checks`: `name` as written, `fails_when` and `message`, and `on` with the value `"create"` for `On => Create`. With `Rule`, the rule's members plus `message`; `On => Create` wraps the rule as `{"on_create": rule}`; `When`, `For_Each` and `Where` as `when`, `for_each` and `where` |
| `Lint` | an entry of `lints`: `name` as written, `fails_when` or the rule's members, plus `severity` in lower case, and `message`, `when`, `for_each` and `where` when given |

In `fails_when`, a list of patterns and each pattern is an array. A text, a number, `True` and `False` are the JSON values, a variable is `{"variable": "link"}` and any other word is `{"name": "blocks"}`. A pipeline's `Input` does not take `fails_when`.

Two things exist only in the JSON form. A field rule may have `type: "any"`, which constrains nothing. `frontmatter.field_order: "relative"` requires the declared fields to appear in the note in the order the schema declares them.
