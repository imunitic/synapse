# Schema rule language (`Check` and `Lint`)

A schema's `Check` and `Lint` parts (see [Note Schemas](synapse-note-schema.md)) each carry a rule as a JSON value after `Rule =>`. The rule is written in one small expression language: the same [JsonLogic](https://jsonlogic.com/) evaluator `vault-search` uses to filter notes, with a few note-specific operators added. One evaluator and one syntax serve both.

```
Check Filename_Is_Title [Rule => {"eq": [{"var": "filename.stem"}, {"var": "frontmatter.title"}]},
                         Message => "filename.stem: must equal frontmatter.title"];
```

A rule is a JSON object with one key, the operator, whose value holds the operator's arguments. Operators compose: any argument can itself be another operator, nested as deep as the rule needs. A rule that reads `frontmatter` or `body` reads the same way a `vault-search` query does.

After `Rule =>`, the `{` starts a JSON value that runs to its matching `}`, so a rule may span several lines.

## Operator names

A rule may name a comparison by its symbol or by a word. The word is renamed to the symbol when the schema is loaded:

| Word | Operator |
|---|---|
| `eq` | `==` |
| `ne` | `!=` |
| `lt` | `<` |
| `lte` | `<=` |
| `gt` | `>` |
| `gte` | `>=` |
| `not` | `!` |

The shipped schemas use both forms: `eq` and `lte` in their older checks, `==`, `!=`, `>` and `!` in their rules over blocks and sections. `and`, `or`, `in`, `var`, `glob`, `regexp`, `all` and `xor` have only the names below.

## Built-in operators

| Operator | Meaning |
|---|---|
| `var` | Looks up a dotted path in the data tree (see [The data tree](#the-data-tree)): `{"var": "frontmatter.title"}`. An empty path (`{"var": ""}`) is the current element inside `all` (see below), or the whole data tree everywhere else. A missing path gives `null`, not an error. |
| `and` / `or` | True if every / any operand is truthy. |
| `not` (`!`) | Negates one operand. |
| `eq` (`==`) / `ne` (`!=`) | Deep equality between two operands, or its negation. `null == null` is `true`; a rule that also needs both sides present checks that separately (for example `{"ne": [{"var": "frontmatter.a"}, null]}`). |
| `in` | `[needle, haystack]`: true if `needle` is in a `haystack` array (deep-equal membership) or is a substring of a `haystack` string. |
| `lt` / `lte` / `gt` / `gte` (`<` / `<=` / `>` / `>=`) | Numeric or lexicographic comparison, whichever both operands agree on. Two digit-only strings compare lexicographically (`"9" < "10"` is `false`); a string against a number is converted. |
| `glob` / `regexp` | Match a string value against a pattern: `[pattern, value]`. |
| `all` | `[array, condition]`: true if `condition` holds for every element of `array`, and true on an empty array. Inside `condition`, `{"var": ""}` is the current element. A path whose first segment is a member of the current element reads that element, when the element is an object; every other path still resolves against the whole data tree. See [Iterating a list](#iterating-a-list-all). |
| `xor` | True if exactly one operand is truthy. |
| `starts_with` | `[value, prefix]`: true if `value` starts with `prefix`. A `value` or `prefix` that is not a string gives `false`, not an error; an empty `prefix` gives `true`. |

## Custom operators

A few note-specific checks cannot be built from the operators above. Each is one function registered in the same table as the built-ins; there is no plugin or dynamic loading.

| Operator | Arguments | Meaning |
|---|---|---|
| `on_create` | one sub-expression | Gives `true` without evaluating its argument when the note is not being created (`is_create` is `false`); otherwise gives its argument's value. A `Check` with `On => Create` is wrapped in it. |
| `hard_wrap` | `[text, max_chars]` | True only if every paragraph in `text` is filled toward `max_chars` the way a greedy word wrap would fill it. This is the opposite check, for a schema that requires wrapping. |

A wrapped paragraph is found by a per-item lint over `body.blocks` (see [Rules over blocks and sections](#rules-over-blocks-and-sections)), not by an operator.

Every operator, built-in or custom, gives only a boolean. None of them allocates or does I/O, and none produces its own message (see [Messages](#messages)).

## The data tree

Every rule is evaluated against one tree, built for each note:

```
{
  frontmatter: { <field>: string | [string, ...] },
  body: {
    prose: "<body text after frontmatter>",
    section_names: ["<heading title>", ...],
    blocks: [<block>, ...],               // only when the schema reads it
    sections: { "<heading path>": <section>, ... }   // only when the schema reads it
  },
  path: "<repo-relative path>",
  filename: { stem: "<path's filename, extension and directory stripped>" },
  is_create: bool,
  id_is_unique: bool | null,      // null on an ordinary update: never computed
  created_epoch: number | null,   // from frontmatter.created; null if missing or malformed
  updated_epoch: number | null,   // from frontmatter.updated; null if missing or malformed
  vocabularies: { "<conf-file stem>": [item, ...] }
}
```

- **`frontmatter`** holds every declared frontmatter field. A list field is a JSON array whichever list style the note uses: flow (`tags: [a, b]`) and block (`tags:` with `- a` lines) give the same value.
- **`body.section_names`** is a flat list of heading titles, with no position and no content. It lets one rule cover both frontmatter and body structure, for example "a task note whose `status` is `REVIEW` has a `Notes` section": `{"or": [{"ne": [{"var": "frontmatter.status"}, "REVIEW"]}, {"in": ["Notes", {"var": "body.section_names"}]}]}`.
- **`body.blocks`** and **`body.sections`** are the body parsed into paragraphs, list items and the other blocks, and into its sections. [Blocks and sections](#blocks-and-sections) lists their members. They are built only when a rule, a `When`, a `For_Each` or a `Where` of the schema names `body.blocks` or `body.sections`, so a schema that does not read them costs nothing extra.
- **`id_is_unique`** is computed by the write path, not by an operator. On creation or a schema migration, the write path scans the vault for another note with the same `note_id` or `task_id`, but only when the schema uses `id_is_unique`. A field with `Unique => True` adds such a check (see [Derived checks](synapse-note-schema.md#derived-checks)). A schema without one triggers no scan. On an ordinary update the value is `null`, not `false`, so `{"on_create": {"var": "id_is_unique"}}` reads correctly either way.
- **`created_epoch`** and **`updated_epoch`** turn `frontmatter.created` and `frontmatter.updated` into Unix instants, so `{"lte": [{"var": "created_epoch"}, {"var": "updated_epoch"}]}` compares real time instead of strings. A string compare gets a daylight-saving change wrong, since `"+01:00"` sorts before `"+02:00"` even when it names the later instant.

## Blocks and sections

`body.blocks` is the list of the body's blocks, in order. Each block is an object:

| Member | Value |
|---|---|
| `kind` | `paragraph`, `heading`, `quote`, `table_row`, `code`, `list_item` or `task_item` |
| `text` | The block's text. A paragraph, quote or list item has its lines joined with one space; a quote drops each line's `>` and one space; a list item drops its marker, a task item also its `[ ] ` or `[x] `; a heading is its title without the `#`s; a code block is the lines between its fences, joined with a line feed. |
| `line` | The block's first line, counted from 1 in the whole note file, frontmatter included. For a code block, the opening fence. |
| `lines` | The number of lines from the block's first line to its last non-blank line. A paragraph written as one line has `1`. |
| `section` | The heading path the block is in, below the H1, as `vault-patch` names it (`Approach::Alternatives considered`). `""` above the first `##` heading and for the H1 itself. |
| `words` | The number of runs of characters in `text` that are not a space, tab or line feed. |
| `links` | The targets of the wikilinks in the block, normalized, each once, in order. |
| `depth` | List and task items only: `0` at column zero, one more for every 2 spaces or 1 tab of indentation. |
| `checked` | Task items only: `true` for `- [x] ` or `- [X] `. |

A paragraph is a run of lines that are not blank, a fence, a heading, a quote, a table row, a list item or indented. A list item runs from its marker line over the indented lines after it, up to a line at column zero or a fence. A line that fits no block, such as an indented line after no list item, belongs to none.

`body.sections` is an object from each section's heading path to the section:

| Member | Value |
|---|---|
| `text` | The section's own content, from below its heading to the next heading of any level, blank lines and spaces trimmed at both ends |
| `line` | The line of its heading in the whole note file |
| `words` | As for a block, over `text` |
| `links` | As for a block, over the section's own content |

When two sections have the same heading path, the first one is kept. A missing section reads as `null`, so `{"var": "body.sections.Summary.words"}` is `null` in a note without a `## Summary`. A `var` path splits at every `.`, so a section whose heading contains a dot cannot be read this way.

## Rules over blocks and sections

A `Check` or `Lint` may take three more attributes:

| Attribute | Value | Meaning |
|---|---|---|
| `When` | a rule over the note's data | The check or lint runs only when it is true. |
| `For_Each` | the path of a list, such as `"body.blocks"` | The rule runs once for every item of the list. A value that is not a list has no items. |
| `Where` | a rule over an item | Only with `For_Each`: an item for which it is false is skipped. |

With `For_Each`, the rule and `Where` read the item's own members (`{"var": "kind"}`, `{"var": "text"}`) and the note's data under `note.` (`{"var": "note.frontmatter.status"}`). `When` reads the note's data directly, as any rule without `For_Each` does.

A failing item is reported as `path:line: message`, with the `line` of the item, or `path: message` for an item without a `line`. A per-item `Check` reports the first item that fails and blocks the write. A per-item `Lint` reports every item that fails, each as its own finding.

The shipped `No_Hard_Wrap` lint flags each paragraph written over more than one line:

```
Lint No_Hard_Wrap [For_Each => "body.blocks",
                   Where    => {"==": [{"var": "kind"}, "paragraph"]},
                   Rule     => {"==": [{"var": "lines"}, 1]},
                   Message  => "a paragraph is wrapped by hand",
                   Severity => Warn];
```

The shipped `Links_Listed` check on design notes reads both the item and the note. Inside `all`, the items are strings, so `note.body.sections.References.links` reads the note's data:

```
Check Links_Listed [When     => {"!": {"!": {"var": "body.sections.References"}}},
                    For_Each => "body.blocks",
                    Where    => {"and": [{"!=": [{"var": "section"}, ""]},
                                         {"!=": [{"var": "section"}, "References"]}]},
                    Rule     => {"all": [{"var": "links"},
                                         {"in": [{"var": ""},
                                                 {"var": "note.body.sections.References.links"}]}]},
                    Message  => "a link used here is missing from References"];
```

`When` and `Where` cannot be a bare `null`, so "the note has a References section" is written as `{"!": {"!": ...}}`, which is true exactly when the section exists. A rule over one section needs no `For_Each`: `{">": [{"var": "body.sections.Summary.words"}, 0]}` is true when the Summary has at least one word.

## Vocabularies: resolved by reference, not declared

`vocabularies` is keyed by a conf file's name without its extension (`synapse-tag-vocabulary`, not `synapse-tag-vocabulary.conf`). The key cannot contain a `.`, since a `var` path has no way to escape one. A schema never lists the vocabulary files it needs. When the schema is loaded, the write path looks through its checks and lints for every `{"var": "vocabularies.<stem>"}` and loads exactly those files, wherever they resolve in the configuration tiers (see [synapse-config.md](synapse-config.md#where-a-conf-file-actually-lives)). The checks `In_Vocabulary` derives use the same references. To use a new vocabulary, put a `<stem>.conf` file where the tiers look and name it in a rule or in `In_Vocabulary`.

A conf file's shape decides its items: a `key=value` line (the shape of `synapse-projects.conf`) gives the value; a plain line (the shape of `synapse-tag-vocabulary.conf`) gives the whole line.

### Iterating a list (`all`)

"Every tag must be in the vocabulary" needs one quantifier and two built-ins:

```
{"all": [{"var": "frontmatter.tags"},
         {"in": [{"var": ""}, {"var": "vocabularies.synapse-tag-vocabulary"}]}]}
```

Inside `all`, `{"var": ""}` is the tag being tested, while `{"var": "vocabularies.synapse-tag-vocabulary"}` still resolves against the whole data tree. `In_Vocabulary => "synapse-tag-vocabulary"` on a `List` field writes this check for you.

When the elements are objects, such as the blocks of `body.blocks`, a path whose first segment is a member of the element reads the element. This view rule is true when no block has "TBD" in its `text`:

```
{"all": [{"var": "body.blocks"}, {"!": {"in": ["TBD", {"var": "text"}]}}]}
```

A path the element lacks, such as `frontmatter.status`, still reads the whole data tree.

## Messages

An operator gives only a boolean, so the text a failing rule reports comes from elsewhere:

- A `Check` must have a `Message`. That text is what a failing check reports.
- A check derived from `Unique` or `In_Vocabulary` has a fixed message (see [Derived checks](synapse-note-schema.md#derived-checks)).
- A `Lint` may have a `Message`. A lint without one reports `rule failed: ` followed by the rule's JSON, for example `rule failed: {"!":{"starts_with":[{"var":"frontmatter.title"},{"var":"frontmatter.task_id"}]}}`.
- A check or lint with `For_Each` puts the failing item's line before its message: `path:line: message` (see [Rules over blocks and sections](#rules-over-blocks-and-sections)).

## Severity (`Lint` only)

A `Lint` has a `Severity` that decides what happens when it fails; see [Lints in Note Schemas](synapse-note-schema.md#lints) for `Ignore`, `Warn` and `Error`. A `Check` has no severity: every failing check blocks the write.

## Composing a named operator

A custom operator sits in the same table as every built-in, so it composes with `and`, `or` and `xor` instead of being a whole rule on its own:

```
Lint  Filled_To_72    [Rule => {"hard_wrap": [{"var": "body.prose"}, 72]}, Severity => Warn];

Check Review_Is_Filled [Rule => {"or": [{"ne": [{"var": "frontmatter.status"}, "REVIEW"]},
                                        {"hard_wrap": [{"var": "body.prose"}, 72]}]},
                        Message => "body: must be filled to 72 columns once status reaches REVIEW"];
```

Both go through the same evaluator. Use the bare form when the whole rule is one operator, and put it inside a composition when it has to combine with something else.

## Examples from the shipped schemas

`On => Create` for a check that runs once, on creation:

```
Check Created_Is_Updated [On => Create,
                          Rule => {"eq": [{"var": "created_epoch"}, {"var": "updated_epoch"}]},
                          Message => "frontmatter.created: must equal frontmatter.updated on creation"];
```

A field whose value must be unique in the vault and keep its value after creation:

```
Field note_id [Type => String, Required => True, Fixed => True, Unique => True,
               Pattern => """^[a-z][a-z0-9-]*-[0-9]{3,}$"""];
```

A field whose value must be in a vocabulary file:

```
Field project [Type => String, Required => True, Min_Length => 1,
               In_Vocabulary => "synapse-projects"];
```

A lint that flags a title repeating its own id (`sb-908 — Something` when `task_id` is `sb-908`):

```
Lint Title_Without_Id [Rule => {"!": {"starts_with": [{"var": "frontmatter.title"},
                                                      {"var": "frontmatter.task_id"}]}},
                       Severity => Warn];
```

## Overrides for common changes

An override in `<vault>/.synapse/schema-overrides/{kind}/v{n}.synapse` changes a shipped schema by naming its parts (see [Schema overrides](synapse-note-schema.md#schema-overrides)). These are the common changes.

Raising `No_Hard_Wrap` to an error, so a wrapped paragraph blocks the write:

```
Override Vault_Note [Version => 1] {
   Lint No_Hard_Wrap [Severity => Error];
}
```

Relaxing a pattern, here an id with two digits or more instead of three:

```
Override Vault_Note [Version => 1] {
   Field note_id [Pattern => """^[a-z][a-z0-9-]*-[0-9]{2,}$"""];
}
```

Making an optional section required:

```
Override Vault_Design_Note [Version => 1] {
   Section Open_Questions [Required => True];
}
```

Adding a lint. A new part needs the attributes its kind requires, here `Rule`. This one flags every paragraph longer than 120 words:

```
Override Vault_Task_Note [Version => 1] {
   Lint Long_Paragraph [For_Each => "body.blocks",
                        Where    => {"==": [{"var": "kind"}, "paragraph"]},
                        Rule     => {"<=": [{"var": "words"}, 120]},
                        Message  => "a paragraph has more than 120 words",
                        Severity => Warn];
}
```

Adding a check works the same way, with `Rule` and `Message`. It runs after the schema's own checks.
