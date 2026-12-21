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

The shipped schemas use `eq`, `lte` and `!`. `and`, `or`, `in`, `var`, `glob`, `regexp`, `all` and `xor` have only the names below.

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
| `all` | `[array, condition]`: true if `condition` holds for every element of `array`, and true on an empty array. Inside `condition`, `{"var": ""}` is the current element; every other path still resolves against the whole data tree. See [Iterating a list](#iterating-a-list-all). |
| `xor` | True if exactly one operand is truthy. |
| `starts_with` | `[value, prefix]`: true if `value` starts with `prefix`. A `value` or `prefix` that is not a string gives `false`, not an error; an empty `prefix` gives `true`. |

## Custom operators

A few note-specific checks cannot be built from the operators above. Each is one function registered in the same table as the built-ins; there is no plugin or dynamic loading.

| Operator | Arguments | Meaning |
|---|---|---|
| `on_create` | one sub-expression | Gives `true` without evaluating its argument when the note is not being created (`is_create` is `false`); otherwise gives its argument's value. A `Check` with `On => Create` is wrapped in it. |
| `no_hard_wrap` | `[text]` | True unless some paragraph in `text` is wrapped across two or more lines instead of written as one line. Table rows, list continuations and fenced code never count as a wrapped paragraph. |
| `hard_wrap` | `[text, max_chars]` | True only if every paragraph in `text` is filled toward `max_chars` the way a greedy word wrap would fill it. This is the opposite check, for a schema that requires wrapping. |
| `no_stray_frontmatter` | `[text]` | True unless `text` has a line shaped like a frontmatter key (`key: value` at column zero) outside the note's real frontmatter block. It catches a pasted block that looks like it belongs in the header. |

Every operator, built-in or custom, gives only a boolean. None of them allocates or does I/O, and none produces its own message (see [Messages](#messages)).

## The data tree

Every rule is evaluated against one tree, built for each note:

```
{
  frontmatter: { <field>: string | [string, ...] },
  body: {
    prose: "<body text after frontmatter>",
    section_names: ["<heading title>", ...]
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
- **`id_is_unique`** is computed by the write path, not by an operator. On creation or a schema migration, the write path scans the vault for another note with the same `note_id` or `task_id`, but only when the schema uses `id_is_unique`. A field with `Unique => True` adds such a check (see [Derived checks](synapse-note-schema.md#derived-checks)). A schema without one triggers no scan. On an ordinary update the value is `null`, not `false`, so `{"on_create": {"var": "id_is_unique"}}` reads correctly either way.
- **`created_epoch`** and **`updated_epoch`** turn `frontmatter.created` and `frontmatter.updated` into Unix instants, so `{"lte": [{"var": "created_epoch"}, {"var": "updated_epoch"}]}` compares real time instead of strings. A string compare gets a daylight-saving change wrong, since `"+01:00"` sorts before `"+02:00"` even when it names the later instant.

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

## Messages

An operator gives only a boolean, so the text a failing rule reports comes from elsewhere:

- A `Check` must have a `Message`. That text is what a failing check reports.
- A check derived from `Unique` or `In_Vocabulary` has a fixed message (see [Derived checks](synapse-note-schema.md#derived-checks)).
- A `Lint` has no `Message`. A finding reads `rule failed: ` followed by the rule's JSON, for example `rule failed: {"no_hard_wrap":{"var":"body.prose"}}`.

## Severity (`Lint` only)

A `Lint` has a `Severity` that decides what happens when it fails; see [Lints in Note Schemas](synapse-note-schema.md#lints) for `Ignore`, `Warn` and `Error`. A `Check` has no severity: every failing check blocks the write.

## Composing a named operator

A custom operator sits in the same table as every built-in, so it composes with `and`, `or` and `xor` instead of being a whole rule on its own:

```
Lint  No_Hard_Wrap   [Rule => {"no_hard_wrap": {"var": "body.prose"}}, Severity => Warn];

Check Ready_Is_Clean [Rule => {"and": [{"no_hard_wrap": {"var": "body.prose"}},
                                       {"eq": [{"var": "frontmatter.status"}, "Ready"]}]},
                      Message => "body: must be wrap-clean once status reaches Ready"];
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

Adding a lint. A new part needs the attributes its kind requires, here `Rule`:

```
Override Vault_Task_Note [Version => 1] {
   Lint No_Stray_Frontmatter [Rule => {"no_stray_frontmatter": {"var": "body.prose"}},
                              Severity => Warn];
}
```

Adding a check works the same way, with `Rule` and `Message`. It runs after the schema's own checks.
