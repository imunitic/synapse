# Vault note schemas

A note decides to be validated by declaring a schema in its frontmatter:

```yaml
schema: vault-note/v1
```

The schema system is opt-in. A note without that field is a plain **legacy** note: it is always valid, and validation never runs on it. A note that declares a schema is held to it on every `vault-write` and `vault-patch` (see [Writes](#writes)), and `vault-check` checks every schema-declaring note in one pass (see [vault-check](#vault-check)).

Three schemas ship in the `@imunitic/synapse` package, under `$SYNAPSE_CONTENT_ROOT/schema/`:

| Schema id | Note kind | Shipped file |
|---|---|---|
| `vault-note/v1` | a general research or decision note | `schema/vault-note/v1.synapse` |
| `vault-design-note/v1` | a design note (`/synapse-design-note`) | `schema/vault-design-note/v1.synapse` |
| `vault-task-note/v1` | a task note (`/synapse-task-note`) | `schema/vault-task-note/v1.synapse` |

A schema is written in the `.synapse` language, the same language as pipelines, views and reports. A vault can change a shipped schema with an override file (see [Schema overrides](#schema-overrides)), and it can have schemas of its own for kinds of note that Synapse does not ship, such as meeting notes (see [Where schema files live](#where-schema-files-live)). The [`synapse schema` commands](#the-synapse-schema-commands) list, show, check and start schemas.

## Where schema files live

A schema id has the form `{kind}/v{n}`. It is looked up in two places, in this order, and the first file found is the schema:

1. The vault: `<vault>/.synapse/schema/{kind}/v{n}.synapse`, a schema of the vault's own.
2. The package: `$SYNAPSE_CONTENT_ROOT/schema/{kind}/v{n}.synapse`, a shipped schema.

A schema of the vault is used as it is written. A shipped schema is changed by the vault's override, if there is one, at `<vault>/.synapse/schema-overrides/{kind}/v{n}.synapse` (see [Schema overrides](#schema-overrides)).

The ids of the shipped schemas are reserved. A vault file under one of them, such as `<vault>/.synapse/schema/vault-task-note/v1.synapse`, does not replace the shipped schema: every note that declares the id is refused with `{file}:{line}:{column}: vault-task-note/v1 is a shipped schema; copy it under a kind name of your own`, and `vault-check`, `synapse schema list` and `synapse schema check` report the file. To vary a shipped kind, copy it under a kind of your own: `synapse schema show vault-task-note/v1` prints its text, and the copy gets another name, such as `Schema My_Task_Note [Version => 1]` at `<vault>/.synapse/schema/my-task-note/v1.synapse`. Without `$SYNAPSE_CONTENT_ROOT` only the vault's schemas can be loaded, and no id is reserved.

The id must stay inside those folders. An id that is empty, absolute, contains `..` or has other unsafe segments is rejected.

The id comes from the definition's name and `Version`: the name in lower case, each `_` written as `-`, then `/v` and the version. `Schema Vault_Design_Note [Version => 1]` is `vault-design-note/v1`, and `Graph_Node` with version 1 is `graph-node/v1`. The id a file defines must equal the id its path gives. A file at `schema/vault-note/v1.synapse` that defines `Vault_Task_Note` fails with `{file}:{line}:{column}: the schema in this file is vault-task-note/v1, but its path says vault-note/v1`, at the definition's name.

## What a schema file looks like

This is the start of the shipped task-note schema:

```
-- The schema of a task note: one tracked piece of work and its checklist.
Schema Vault_Task_Note [Version => 1,
   Description => "A tracked task, from TODO to REVIEW; a person sets DONE."] {
   Field schema   [Type => String, Required => True, Const => "vault-task-note/v1"];
   Field task_id  [Type => Id, Required => True];
   Field status   [Type => Status, Required => True,
                   Enum => ["TODO", "IN-PROGRESS", "REVIEW", "DONE", "CANCELED"]];

   Heading   Title       [Equals => "frontmatter.title"];
   Preamble  Design_Note [Marker => "> Design note:", Required => False,
                          Pattern => """^> Design note: \[\[[^\]]+\]\]$"""];
   Lead      Lead;
   Checklist Items       [Min_Items => 1, Nested_Items => False];
   Section   Checklist   [Non_Empty => False];
   Section   Notes       [Required => False, Non_Empty => False, Max_Occurs => 1];

   Check Updated_After  [Fails_When => [
                            [:note, created_epoch, :created],
                            [:note, updated_epoch, :updated],
                            [gt, :created, :updated]],
                         Message => "frontmatter.updated: must not precede frontmatter.created"];
   Lint  No_Hard_Wrap   [Fails_When => [
                            [:note, blocks, :block],
                            [:block, kind, "paragraph"],
                            [:block, lines, :lines],
                            [gt, :lines, 1]],
                         Message  => "a paragraph is wrapped by hand",
                         Severity => Warn];
}
```

## The language

The lexical rules are those of every `.synapse` file, described in [synapse-pipeline-language.md](synapse-pipeline-language.md#lexical-rules): comments run from `--` to the end of the line, names are case-sensitive, strings are double-quoted with JSON escapes, a `"""..."""` block takes its text as it is, after `=>` a `{` or `[` starts a JSON value, and after `Fails_When =>` a `[` starts a list of patterns.

What is specific to schemas:

- There are two kinds: `Schema` and `Override`. Both have a body. `Schema` and `Override` are reserved words.
- `Version` (an integer, at least 1) is required on both. `Description` (a string) is allowed on a `Schema` only. It is for people reading the file; validation never reads it.
- The body is a list of parts. A part is `Kind Name [attributes];`, or `Kind Name;` when it has no attributes. The kind is one of `Field`, `Heading`, `Preamble`, `Lead`, `Checklist`, `Section`, `Check` and `Lint`. These words are not reserved, so `Field schema` and `Section Status` are valid.
- A part name is used once in a definition. A schema has at most one `Heading`, one `Lead` and one `Checklist`.
- A Boolean value is the name `True` or `False`. A type is a name, such as `String`.
- Every error gives its file, line and column, at the word that is wrong.

## Parts

Each part kind takes the attributes below. An attribute the table does not list for a kind is an error, and so is a value of the wrong kind (`Required => "yes"`). In a `Schema`, a part must have the attributes marked as required.

| Part | Attribute | Value | Default |
|---|---|---|---|
| `Field` | `Type` (required) | `String`, `Integer`, `Boolean`, `Timestamp`, `List`, `Id` or `Status` (see [Fields](#fields)) | |
| | `Required` | Boolean | `False` |
| | `Min_Length` | integer, at least 1 | |
| | `Const` | string the value must equal | |
| | `Pattern` | string, a [pattern](#the-pattern-dialect) the value must match | |
| | `Enum` | JSON array of the allowed values | |
| | `Items` | the element type of a `List` (only `String` today) | |
| | `Fixed` | Boolean: the value must not change after creation | `False` |
| | `Unique` | Boolean: no other note has this value (see [Derived checks](#derived-checks)) | `False` |
| | `In_Vocabulary` | string, a vocabulary name (see [Derived checks](#derived-checks)) | |
| | `Update_On` | JSON array of command names | |
| | `Description` | string, for people reading the schema | |
| `Heading` | `Equals` | string, a scalar the H1 must equal, such as `"frontmatter.title"` | |
| | `Required` | Boolean | `True` |
| `Preamble` | `Marker` (required) | string, the blockquote prefix a line must start with | |
| | `Pattern` | string, a pattern the line must match | |
| | `Required` | Boolean | `True` |
| `Lead` | `Required` | Boolean | `True` |
| `Checklist` | `Required` | Boolean | `True` |
| | `Min_Items` | integer | |
| | `Nested_Items` | Boolean | |
| | `Allowed_Children` | JSON array of block kinds | |
| `Section` | `Type` | `Status`: the section's text is the note's status (see [Sections](#sections)) | |
| | `Title` | string | the name, each `_` written as a space |
| | `Level` | integer | 2, or the parent's level + 1 with `Under` |
| | `Required` | Boolean | `True` |
| | `Non_Empty` | Boolean | `True`, but `False` when `Enum` is given |
| | `Enum` | JSON array of the allowed contents | |
| | `Under` | the name of a `Section` written earlier | |
| | `Max_Occurs` | integer | |
| | `Repeatable` | Boolean | |
| | `Title_Pattern` | string, a pattern the title must match instead of `Title` | |
| `Check` | `Fails_When` | a list of patterns: the check fails when they fit (see [Schema rule language](synapse-schema-rules.md#patterns)) | |
| | `Message` (required) | string; with `Fails_When` it can hold the variables of the patterns | |
| | `On` | `Create`: the check runs only when the note is created | |
| | `Rule` | JSON, the older form: a [JsonLogic rule](synapse-schema-rules.md#jsonlogic-the-older-form) that has to be true | |
| | `When` | JSON, only with `Rule`: a rule over the note, the check runs only when it is true | |
| | `For_Each` | string, only with `Rule`: the path of a list such as `"body.blocks"`, the rule runs once per item | |
| | `Where` | JSON, a rule over an item: only with `For_Each`, skips the items it is false for | |
| `Lint` | `Fails_When`, `Rule` | as for `Check` | |
| | `Message` | string, as for `Check` | `rule failed: ` and the rule as it is written |
| | `Severity` | `Ignore`, `Warn` or `Error` | `Warn` |
| | `When`, `For_Each`, `Where` | as for `Check` | |

A check and a lint need one of `Fails_When` and `Rule`, and cannot have both.

### Fields

Each `Field` part is one frontmatter field. A `Timestamp` is local time with its offset (`YYYY-MM-DDTHH:MM:SSZ07:00`). `Fixed => True` makes the field byte-identical on every `vault-write` and `vault-patch` after creation.

Two types say what a field is for, so that a tool can find a note's id and its status whatever the field is called:

- `Type => Id` is the note's id, such as `task_id: synapse-184`. The value is a string that matches `^[a-z][a-z0-9-]*-[0-9]{3,}$`, never changes after creation, and is unique in the vault, as if the field had `Pattern`, `Fixed => True` and `Unique => True`. Giving one of those three as well is an error at that attribute: `'Pattern' is implied by Type => Id`.
- `Type => Status` is the note's status, such as `status: TODO`. The value is a string, and the field must have `Enum`, the allowed statuses; without it the error is `Type => Status needs Enum`, at the field's name.

A schema has at most one part of type `Id` and at most one of type `Status`, a `Status` field and a `Status` section counted together. A second one is the error `a schema has at most one part of type Id` (or `Status`), at its name. These rules hold for the parts an override adds or changes as well.

Frontmatter stays **open-world**: a field the schema does not declare is kept and ignored, never an error. Both flow (`tags: [a, b]`) and block (`tags:` with `- a` lines) list styles are accepted in a note.

### Heading, Preamble, Lead and Checklist

`Heading` is the note's one `#` heading. `Preamble` is a blockquote directly under it; a schema may have several, each with its own `Marker`. The design-note schema uses one for the `> Compiled task:` link, the task-note schema one for its `> Design note:` link back. `Lead` is the prose directly under the heading, before the first section. `Checklist` is the task-note checklist; it sits under a `## Checklist` section, which is also what lets `vault-patch` edit the checklist without touching the text around it.

### Sections

Each `Section` part is a named heading below the H1. Sections must appear in the note in the order the schema writes them. `Under => Approach` makes a section a child of the section `Approach`, one level deeper. The parent must be written earlier and must not have `Under` itself, so sections nest one level only.

A note can keep its status in a section instead of a field. `Type => Status` on a section makes its text the note's status, as the `## Status` section of a design note is. Such a section must have `Enum`, the allowed texts (`Type => Status needs Enum` otherwise). `Status` is the only type a section takes: any other is the error `a section's Type can only be Status`, at the value.

Body validation is structural: which headings exist, in what order, and whether they are empty. It does not judge the text inside them.

### Derived checks

Two field attributes add a check of their own. Derived checks run before the written `Check` parts, in field order, because a write reports only the first check that fails. In the JSON form a derived check is named `from field F`.

| Attribute | Check | Message |
|---|---|---|
| `Unique => True` or `Type => Id` on field F | on creation, no other note in the vault has the same F | `frontmatter.F: identity already exists` |
| `In_Vocabulary => "V"` on a `String` field F | the value is in `V.conf` | `frontmatter.F: not in V.conf` |
| `In_Vocabulary => "V"` on a `List` field F | every value is in `V.conf` | `frontmatter.F: every value must be in V.conf` |

Rules about a value, such as `Pattern`, `Enum` and `In_Vocabulary`, hold only when the note has the field. Whether it may be missing is for `Required` to say: a field with `Required => False` and `In_Vocabulary` may be left out, but a value it has must be in the vocabulary.

How a vocabulary file is found is described in [Schema rule language](synapse-schema-rules.md#vocabularies-resolved-by-reference-not-declared).

### Checks

A `Check` is a rule across fields or across the frontmatter and the body. Every failing check blocks the write; there is no severity. `On => Create` makes a check that runs only when the note is created:

```
Check Created_Is_Updated [On => Create,
                          Fails_When => [
                             [:note, created_epoch, :created],
                             [:note, updated_epoch, :updated],
                             [ne, :created, :updated]],
                          Message => "frontmatter.created: must equal frontmatter.updated on creation"];
```

`Fails_When` says what is wrong, as a list of patterns that all have to fit. Patterns can go through the blocks and the sections of the body, and each way they fit is reported as `path:line: message`. Every property they name in quotes must be a `Field` of the schema.

[Schema rule language](synapse-schema-rules.md) describes the patterns, the names they read, the older form with `Rule`, and more examples.

### Lints

A `Lint` is an advisory rule. It never blocks a write on its own; what happens depends on its `Severity`:

| Severity | Behavior |
|---|---|
| `Ignore` | The rule is not run. |
| `Warn` | The rule runs. A finding prints to stderr (`synapse: {path}: {message}`) and does not change the write's result, its exit code or stdout. The write goes ahead. |
| `Error` | The rule runs. A finding blocks the write the same way a failing check does. |

A lint's finding is its `Message`, or `rule failed: ` followed by its rule when it has none. A lint gives one finding for every way its patterns fit, or for every item that fails with `For_Each`, each as `path:line: message`.

`synapse vault-check` reports every lint finding whatever its severity. It only reads notes, so it has nothing to block, and `Error` there means "flag prominently".

### The shipped rules

Each shipped schema has the checks and lints below, beside the checks its fields derive. A check is an error: the write is refused. A lint is a warning: the write goes ahead and the finding is printed. A rule over the text of a note is a check when it is mechanical and a write can always satisfy it, and a lint when it judges wording. A word list matches phrases, not intent, so a note that quotes a hedge would be refused if `No_Hedges` were an error.

All three schemas:

| Rule | Kind | What it requires |
|---|---|---|
| `Filename_Is_Title` | check | The file name is the title. |
| `Updated_After` | check | `updated` does not precede `created`. |
| `Created_Is_Updated` | check, on creation | A new note has `created` equal to `updated`. |
| `No_Hard_Wrap` | lint, warning | Every paragraph is written on one line. |

Design notes (`vault-design-note/v1`):

| Rule | Kind | What it requires |
|---|---|---|
| `Links_Listed` | check | When the note has a `## References` section, every wikilink used in a section is also listed under References. The message names each link that is missing. Only blocks inside a section count: the text above the first `##`, such as a `> Compiled task:` line, is not checked. |
| `Title_Without_Id` | lint, warning | The title does not start with the note's `note_id`. |
| `No_Hedges` | lint, warning | A design whose Status is `Ready` has no "TBD", "leaning toward" or "something like" in any block. |
| `No_Transcript` | lint, warning | No block says "the user pointed out" or "corrected during discussion". |

Task notes (`vault-task-note/v1`):

| Rule | Kind | What it requires |
|---|---|---|
| `Todo_On_Create` | check, on creation | A new task starts at `TODO`. |
| `Title_Without_Id` | lint, warning | The title does not start with the note's `task_id`. |

Plain notes (`vault-note/v1`):

| Rule | Kind | What it requires |
|---|---|---|
| `Summary_Has_Content` | check | The `## Summary` section has at least one word. |

The shipped report `Vault_Health` lists the notes each of `No_Hard_Wrap`, `No_Hedges`, `No_Transcript`, `Links_Listed` and `Summary_Has_Content` flags (see [Views and reports](synapse-vault-views.md)). A vault can raise a lint to an error, lower it to `Ignore`, or add rules of its own, with an override (see [Schema overrides](#schema-overrides)).

## Schema overrides

A vault can change a shipped schema without copying it, with an override file at `<vault>/.synapse/schema-overrides/{kind}/v{n}.synapse`. The file's presence is the opt-in. Without one, the shipped schema is used as it is. An override changes only the schema whose id its path gives; the other schemas are not affected.

An override is an `Override` definition with the same name and `Version` as the schema it changes. Its parts name the parts they change:

```
-- <vault>/.synapse/schema-overrides/vault-design-note/v1.synapse
Override Vault_Design_Note [Version => 1] {
   Preamble Compiled_Task [Pattern => """^> Compiled task: \[\[[^\]]+\]\]"""];
   Lint     No_Hard_Wrap  [Severity => Error];
   Section  Open_Questions [Required => True];
}
```

- **Changing a part.** A part whose name and kind match a part of the schema changes it: each attribute the override gives replaces the schema's value, or is added. Attributes the override does not give stay as the schema has them.
- **Changing a rule.** `Fails_When` replaces the part's rule in either form, and so does `Rule`. An override that gives only `When`, `For_Each` or `Where` to a part with `Fails_When` is an error (see [what replaces what](synapse-schema-rules.md#overrides-for-common-changes)).
- **Adding a part.** A part whose name the schema does not have is added at the end of the parts. A new `Section` with `Under` goes after the last section under its parent. A new part must have the attributes its kind requires. A second `Heading`, `Lead` or `Checklist` is an error.
- **Removing a part is not possible.** To relax a part, change it: `Required => False` on a field or section, `Severity => Ignore` on a lint.

A mistake in an override fails loudly, with the override's file, line and column:

| Mistake | Message |
|---|---|
| Another name or version than the schema | `this override is for vault-task-note/v1, but the schema is vault-design-note/v1` |
| The same name as a part of another kind | `'Problem' is a Section in vault-design-note/v1, not a Field` |
| A mistyped name, so a new part without its required attributes | `vault-design-note/v1 has no Lint 'No_Hard_Wrapp', and a new Lint needs 'Fails_When' or 'Rule'` |
| `Where`, `When` or `For_Each` alone on a part with `Fails_When` | `the check 'Links_Listed' of vault-design-note/v1 is written with 'Fails_When', so 'Where' has no rule to go with; give 'Fails_When', or a whole 'Rule'` |
| No shipped schema for the override's id (`vault-check` only) | `no shipped schema {id} for this override` |

A mistyped `Field`, `Preamble`, `Check` or `Lint` name always fails this way, because a new part of those kinds needs `Type`, `Marker`, `Message`, or one of `Fails_When` and `Rule`. A mistyped `Section` name adds a section, which `vault-check` then reports on the notes that lack it.

[Schema rule language](synapse-schema-rules.md#overrides-for-common-changes) gives an override for each common change.

Overrides are no longer read from the configuration folders, and YAML overrides are no longer read at all. A file under `schema-overrides/` in `~/.config/synapse/` or `~/.claude/` has no effect. Translate it into this form in the vault.

## Declared attributes and enforcement

Some attributes are accepted and kept in the schema without adding a rule that validation runs: the `Timestamp` format, `Update_On`, the `Preamble` attributes, the `Lead` attributes, `Nested_Items` and `Allowed_Children` on a `Checklist`, and `Equals` on a `Heading`. They document intent. Validation guarantees that declared fields are present and correctly formatted. Note frontmatter stays open-world on top of that.

The language is strict about the schema file itself. An unknown attribute or a value of the wrong kind is an error at its line and column, never skipped. A `Min_Length` below 1 fails before any note is judged against it.

## Writes

`vault-write` and `vault-patch` go through the `SchemaValidationStore` boundary. It always sits directly above `DiskStore`, even with no integration configured. On a write it:

1. Reads the existing note, if any, and the candidate's `schema` field. Removing a schema from a note that declares one is rejected.
2. Rejects an unsafe schema id.
3. Decides the mode: `create` (no existing note), `migration` (an existing note that had no schema, or another one), or `update`.
4. Sets `updated` to the current local time on an update, before validation.
5. Loads the schema, applies the vault's override if there is one, and validates the note against the result. It loads the `<stem>.conf` vocabulary files the schema's rules use (see [Schema rule language](synapse-schema-rules.md#vocabularies-resolved-by-reference-not-declared)). On create and migration it scans the vault for a note with the same identity, but only when the schema uses `id_is_unique`.
6. Writes through the inner store only if every check passes. Otherwise it returns a 422-style rejection with the message.

A rejected write never reaches the disk or Git. Validation is a correctness boundary, not a configurable integration.

## `vault-check`

```sh
synapse vault-check
```

`vault-check` only reads. It lists the vault, and for every note that declares a `schema` field it loads the schema and validates the note, printing one `note <TAB> schema-id (source) <TAB> message` line per violation, where the source says where the schema was found: `vault`, `package`, or `missing`. It ends with a summary:

```
337 notes: 229 schema-declaring (229 conformant, 0 violations), 108 legacy, 10 view and report files (0 problems)
```

It also checks the schema files: every shipped schema under `$SYNAPSE_CONTENT_ROOT/schema/`, every schema of the vault under `<vault>/.synapse/schema/` and every override under `<vault>/.synapse/schema-overrides/`. A schema of the vault with a shipped id is a problem (see [Where schema files live](#where-schema-files-live)). Each file must read without error, have the kind and id its folder and path give, and, with its override applied, be a valid schema. Each problem prints as `file:line:column: message`, as for views and reports (see [synapse-vault-views.md](synapse-vault-views.md#checking-them)); the summary's count of view and report files also counts each schema or override file that has a problem, and its problem count includes their problems. Schema files without a problem are not counted.

It exits `0` when every schema-declaring note conforms and no file has a problem, and `1` otherwise. Legacy notes are only counted.

## The `synapse schema` commands

`synapse schema` lists, shows, checks and starts schemas, and shows and checks overrides. Each subcommand prints plain text, and `--json` prints the JSON that Synapse Desktop and scripts read. `list`, `show` and `new` use the vault `vault-check` uses; `check` needs no vault.

| Command | What it does | `--json` |
|---|---|---|
| `synapse schema list` | One row per schema, vault and shipped: `id <TAB> vault\|package <TAB> notes`, where notes is the number of notes that declare it. A schema that cannot be used, such as a vault file with a shipped id, has its problem in a fourth column. | `{"schemas": [{"id", "source", "path", "notes", "reserved", "overridden", "id_field", "status", "problem"}]}`. `overridden` is true for a shipped schema that the vault has an override for. `id_field` is the name of the `Id` field, `status` is `{"field": name}` or `{"section": title}`; both are null when the schema has no such part or a problem. |
| `synapse schema show <id>` | The schema's text, then, for a shipped schema the vault overrides, a line `-- overridden by {path}` and the override's text, then what the schema says in words: its fields with their rules, its sections, its checks and lints by name, and where its id and status are. The words describe the schema with the override applied. An unknown id prints `no schema {id}` and exits 1. | `{"id", "source", "path", "text", "override", "summary", "skeleton", "problem"}`. `override` is null, or `{"path", "text", "parts"}` for the vault's override of a shipped schema; `parts` lists each part the override names, as `{"kind", "name", "attributes": [{"name", "value"}]}` with each value as written (a string in quotes). `summary`, `skeleton` and the id and status in them are those of the schema with the override applied. `skeleton` is the start of a note of the schema: the required fields, the heading, and the required sections. A schema with a problem has a null `summary` and `skeleton` and exits 1. |
| `synapse schema check <file>` or `-` | Reads a schema or override text from a file, or from stdin with `-`, and prints each problem as `[file:]line:column: message`, or `no problems`. For a schema it finds what the language and the schema JSON rules find, a shipped id outside the shipped file itself, and, for a file under `.synapse/schema/`, an id its path does not give. An override is applied to the shipped schema of its id, as `vault-check` applies it: it finds the problems of the override text, of applying it (each at its line and column in the override), and of the result, an id with no shipped schema (`no shipped schema {id} for this override`), and, for a file under `.synapse/schema-overrides/`, an id its path does not give. A file under `.synapse/schema/` must hold a Schema and one under `.synapse/schema-overrides/` an Override. It exits 1 when there are problems. | `{"problems": [{"file", "line", "column", "message"}]}`, the shape `vault-check --source -` uses. |
| `synapse schema new <kind>` | Writes a starting schema at `<vault>/.synapse/schema/{kind}/v1.synapse` and prints its path. The kind is lower-case words of letters and digits joined by `-`, such as `meeting-note`. The schema has the fields `schema` and `title`, the heading and one section, with a comment above each part, and passes `schema check`. A shipped id or a file that is there already is refused with exit 1. | `{"id", "path"}` |

A usage error exits 2. To make a schema of your own: run `synapse schema new meeting-note`, change the file, run `synapse schema check` on it until it prints `no problems`, and declare `schema: meeting-note/v1` in a note.

## The JSON form

A schema is read into a JSON value, and validation works on that value. A pipeline's `Input` is written directly in this JSON form (see [synapse-pipeline-language.md](synapse-pipeline-language.md#input)). Its keys follow the parts:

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

## The pattern dialect

`Pattern` on fields and preambles, and `Title_Pattern` on sections, use a bounded regular-expression dialect (`core/schema_pattern`). Supported: literals, `.`, character classes (with ranges and negation), `*`, `+`, `?`, counted repetition `{n}`, `{n,}`, `{n,m}`, and the anchors `^` and `$`. Not supported: groups, alternation, captures and backreferences. A pattern matches anywhere in the value unless it is anchored with `^`.

A `"""..."""` string keeps backslashes as they are, so a pattern needs no extra escaping there.
