# Views and reports of the vault

A **view** is a saved question about the vault: a JsonLogic rule that picks notes, and the fields
each row shows. A **report** is a set of views under one name, as a pipeline is a set of steps.
`synapse vault-search` runs both, and `synapse vault-check` checks them. For the vault itself and
the other `vault-*` commands, see [synapse-vault.md](synapse-vault.md).

Views and reports are written in the language of `.synapse` files, the same one
[synapse-pipeline-language.md](synapse-pipeline-language.md) describes for pipelines. This page
covers what is the same and what is only for views and reports.

## An example

`Ready_Without_Task.synapse`, in the vault's `.synapse/views/`:

```
-- Designs that are ready to build and have no task note yet.
View Ready_Without_Task [Description => "Designs that are ready and have no task yet.",
   Where  => {"and": [{"glob": ["designs/*", {"var": "path"}]},
                      {"regexp": ["## Status\n+Ready", {"var": "content"}]},
                      {"!": {"regexp": ["\n> -? ?Compiled task:", {"var": "content"}]}}]},
   Sort   => "frontmatter.updated", Order => Descending,
   Fields => ["frontmatter.title", "frontmatter.project"]];
```

`Status.synapse`, in the vault's `.synapse/reports/`:

```
Report Status [Description => "What in the vault needs a decision."] {
   Discussing     [View => Designs_Discussing];
   Not_Compiled   [View => Ready_Without_Task, Title => "Ready, not yet compiled"];
   Open_Questions [Title => "Ready, with open questions",
                   Where => {"regexp": ["## Open Questions\n+- ", {"var": "content"}]},
                   Fields => ["frontmatter.title"]];
}
```

The first two sections of the report name a view. The third writes its rule inline, with the
attributes of a view, because no other report asks that question.

Run them with:

```
synapse vault-search --view Ready_Without_Task
synapse vault-search --report Status
```

## The language

The generic part is shared with pipelines. These rules are described in
[synapse-pipeline-language.md](synapse-pipeline-language.md#lexical-rules) and hold here the same
way:

- Comments run from `--` to the end of the line.
- Names are a letter followed by letters, digits and underscores, and are case-sensitive.
- Strings are double-quoted with JSON escapes. A `"""..."""` block takes its text as it is.
- Integers are plain decimals.
- After `=>`, a `{` or `[` starts a JSON value that runs to its matching close.
- A definition is `Kind Name [attributes];`, or `Kind Name [attributes] { Item [attributes]; ... }`
  for a kind with a body. A definition may leave out its attribute list; an item may not.
- Every error gives its file, line and column.

What is different from pipelines:

- There are two kinds: `View`, which has no body, and `Report`, whose body is a list of sections.
- `View` and `Report` are reserved words.
- A report has no edges: `A -> B` is not allowed in its body.
- Durations do not exist here. Every attribute takes a name, a string, an integer or a JSON value.

## Views

A view takes these attributes:

| Attribute | Value | Required | Meaning |
|---|---|---|---|
| `Description` | string | no | One line on what the view shows. `--views` lists it. |
| `Where` | JSON object | yes | A JsonLogic rule over `path`, `frontmatter`, `tags` and `content`, the members `vault-search` reads, and `body.blocks` and `body.sections` (see below). A note is a row when the rule is true for it. |
| `Fields` | JSON array of strings | yes | The values each row shows, as field paths such as `frontmatter.title`. Each must be a non-empty string. `[]` shows the path alone. |
| `Sort` | string | no | A field path to sort the rows by. Without it, rows come in the store's order. |
| `Order` | `Ascending` or `Descending` | no | The sort order. Default `Ascending`. |
| `Limit` | integer, 1 or more | no | Keep only the first rows, after sorting. Without it, there is no limit. |

Each attribute may be given once. An attribute a view does not take is an error.

The JsonLogic operators are those of `vault-search`. `glob` and `regexp` match a pattern against a
string value; [synapse-schema-rules.md](synapse-schema-rules.md) lists the operators.

`regexp` is a small matcher, not a full regular expression engine: it knows literals, `.` (any
character, a line break included) and `*`, `+` or `?` after one character. `^` and `$` hold only at
the start and the end of the whole pattern, and then anchor the start and end of the whole text, not
of a line. There are no character classes and no groups: `[a-z]` and `(a|b)` are read as their own
characters. To match a line, put the line break before it, as `"\n> -? ?Compiled task:"` above
matches the line `> Compiled task:` (or `> - Compiled task:`) and not the same words inside a
paragraph.

A rule or a field may read `body.blocks`, the note's paragraphs, list items and other blocks, and
`body.sections`, its sections by heading path. Their members are those a schema rule reads, listed in
[synapse-schema-rules.md](synapse-schema-rules.md#blocks-and-sections). They are built only for a
view whose `Where` or one of whose `Fields` names `body.blocks` or `body.sections`, so a view over
frontmatter alone reads no more than before. A field such as `body.sections.Status.text` shows a
section's text; a rule over one section reads it directly:

```
View Empty_Summary [Where  => {"and": [{"==": [{"var": "frontmatter.schema"}, "vault-note/v1"]},
                                       {"!": {">": [{"var": "body.sections.Summary.words"}, 0]}}]},
                    Fields => ["frontmatter.title", "path"]];
```

There is no `some`, so "some block fails" is written as "not every block passes", with `all` and
`!`. Inside `all` over blocks, a path such as `text` or `kind` reads the block, and a path the block
lacks, such as `frontmatter.status`, reads the note:

```
{"!": {"all": [{"var": "body.blocks"}, {"!": {"in": ["TBD", {"var": "text"}]}}]}}
```

How `Sort` orders the rows:

- Numbers come first, by value, then strings, by their bytes.
- A missing value, `null`, or any other kind of value comes last, in either order.
- Rows with the same value keep the store's order.

A view only reads notes. It reads nothing else: not the records of runs, not another program's
data. It runs no command and never changes a note.

## Reports

A report takes one attribute of its own:

| Attribute | Value | Required | Meaning |
|---|---|---|---|
| `Description` | string | no | One line on what the report shows. `--reports` lists it. |

Its body is a list of sections, each `Id [attributes];`. A section either names a view or writes its
own rule:

| Attribute | Value | Meaning |
|---|---|---|
| `View` | name | The view this section runs. |
| `Title` | string | The heading of the section. Default: the section's id, with each `_` read as a space. |
| `Where`, `Fields`, `Sort`, `Order`, `Limit` | as for a view | The section's own rule, in place of `View`. |

The rules for a section:

- It gives either `View` or `Where`. It cannot give both.
- A section with `View` takes no other view attribute. Only `Title` may be added.
- A section with `Where` also needs `Fields`, as a view does.
- Two sections of one report cannot have the same id.
- A `View` that names a view that does not exist is an error, at the view's name.

The sections run in the order they are written.

## Where views and reports live

A definition is one `.synapse` file, named after what it declares: `Ready_Without_Task.synapse`
holds `View Ready_Without_Task`. Views go in a folder called `views/`, reports in one called
`reports/`.

There are two places:

- **The vault's own**, in `<vault>/.synapse/views/` and `<vault>/.synapse/reports/`, beside the
  vault's schemas in `.synapse/schema/`. They travel with the vault to every machine.
- **The ones Synapse ships**, in `$SYNAPSE_CONTENT_ROOT/views/` and
  `$SYNAPSE_CONTENT_ROOT/reports/`.

A vault definition replaces a shipped one of the same kind and id. So to change the shipped report
`Status`, copy `Status.synapse` into the vault's `.synapse/reports/` and edit the copy.

What counts as a problem:

- A file whose name is not the name it declares.
- A view in `reports/`, or a report in `views/`.
- Two files with one id in the same place (both vault, or both shipped), even a view and a report.
  Neither is used.
- A file that cannot be read, or has a syntax or attribute error.
- A report that names a view that does not exist, after the vault's views have replaced the
  shipped ones.

A file with a problem does not stop the others. A vault file with a problem still hides the shipped
one it would replace, so a broken change is never silently swapped for the original. A folder that
does not exist is no problem.

Synapse ships the report `Status` and its views: `Designs_Discussing`, `Ready_Without_Task`,
`Ready_With_Open_Questions`, `Tasks_Open` and `Tasks_In_Review`. It also ships `Recently_Updated`,
the ten notes updated last.

It also ships the report `Vault_Health`, the notes each shipped note rule flags (see
[synapse-note-schema.md](synapse-note-schema.md#the-shipped-rules)). It has one section per view,
titled after the rule:

| Section | View | Notes it lists |
|---|---|---|
| `No_Hard_Wrap` | `Wrapped_Paragraphs` | Notes with a schema that have a paragraph wrapped by hand |
| `No_Hedges` | `Ready_With_Hedges` | Ready designs with "TBD", "leaning toward" or "something like" |
| `No_Transcript` | `Transcript_Wording` | Designs that say "the user pointed out" or "corrected during discussion" |
| `Links_Listed` | `Links_Not_Listed` | Designs with a References section that miss a link used in a section |
| `Summary_Has_Content` | `Empty_Summary` | Plain notes whose Summary is empty |

Each view tests the blocks the same way its schema rule does. `vault-check` reports the same notes,
each with its line; the report lists them by title and path.

## Running and listing them

```
synapse vault-search --view <id> [--source -] [--format json|text]
synapse vault-search --report <id> [--source -] [--format json|text]
synapse vault-search --views [--format json|text]
synapse vault-search --reports [--format json|text]
```

- `--view` runs a view instead of a rule on standard input. `--view`, `--report` and a rule on
  standard input exclude each other.
- `--report` runs every section of a report.
- `--views` and `--reports` list the definitions, one line each:
  `id<TAB>shipped|vault<TAB>description`.
- `--source -` reads the view or report `<id>` from standard input, in place of its file. It is for
  trying a draft before saving it. The draft must be of the kind asked for and declare that id.
- When the view or report cannot be used, `vault-search` prints its problems as
  `file:line:column: message` and exits `1`.

In text form, a view prints the rows exactly as a rule does: `path<TAB>field1<TAB>...`, or the bare
path when it has no fields. A string value prints as it is, any other value as compact JSON. A
report prints each section's title on a line of its own above its rows, with an empty line between
sections.

## The JSON formats

`--format json` is for Synapse Desktop and for scripts. The default is `text`.

### `synapse-vault-search/v1`: the rows

Every search is a report in JSON. A rule on standard input and a view give one section; a report
gives one section for each of its sections. So one reader reads all three.

```json
{"format": "synapse-vault-search/v1",
 "sections": [
   {"id": "Not_Compiled", "title": "Ready, not yet compiled",
    "rows": [
      {"path": "designs/synapse/Some design.md",
       "fields": {"frontmatter.title": "Some design", "frontmatter.project": "synapse"}}]}]}
```

- A section's `id` is the view's or the section's id. For a rule on standard input it is `search`.
- `title` is the section's title. For a view it is the view's id, with each `_` read as a space.
- Each row's `fields` are keyed by their field path. A value keeps its JSON type.

### `synapse-vault-search-definitions/v1`: the list

`--views` and `--reports` give:

```json
{"format": "synapse-vault-search-definitions/v1",
 "views": [
   {"id": "Tasks_Open", "description": "Task notes that are to do or in progress.",
    "shipped": true, "file": "/path/to/views/Tasks_Open.synapse",
    "fields": ["frontmatter.title", "frontmatter.task_id", "frontmatter.status"]}]}
```

Each view also has `fields`: its `Fields`, in their order.

For `--reports`, the member is `reports`, and each report also has `sections`: each with its `id`,
its `title` and the `view` it names, or `null` when it writes its own rule.

## Checking them

`synapse vault-check` checks every view and report file, the vault's and the shipped ones, after
the notes. Each problem prints as `file:line:column: message`, and the summary line counts the files
and their problems:

```
337 notes: 229 schema-declaring (229 conformant, 0 violations), 108 legacy, 7 view and report files (0 problems)
```

It exits `1` when any note does not conform or any definition has a problem.

`synapse vault-check --source -` checks only the one view or report on standard input, and no notes.
A report's views are looked up among the vault's and the shipped views. This is how to check a
definition before saving it:

```
$ synapse vault-check --source - < Draft.synapse
4:4: the section 'Open_Questions' needs 'Fields'
1 view and report files (1 problems)
```

`--format json` gives `synapse-vault-check/v1`:

```json
{"format": "synapse-vault-check/v1",
 "notes": {"checked": 337, "conformant": 229, "violations": 0, "legacy": 108},
 "violations": [{"name": "...", "message": "..."}],
 "definitions": [{"file": "...", "id": "Tasks_Open", "kind": "view"}],
 "problems": [{"file": "...", "line": 4, "column": 4, "message": "..."}],
 "lint": [{"name": "...", "message": "..."}]}
```

`definitions` lists the files that loaded. With `--source -`, a problem's `file` is empty.
