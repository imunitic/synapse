# Schema rule language (`Check` and `Lint`)

A schema's `Check` and `Lint` parts (see [Note Schemas](synapse-note-schema.md)) each carry a rule. A rule is a list of patterns after `Fails_When =>`, and it says when something is wrong:

```
Check Filename_Is_Title [Fails_When => [
                            [:note, file_name, :file],
                            [:note, "title", :title],
                            [ne, :file, :title]],
                         Message => "filename.stem: must equal frontmatter.title"];
```

Read it from top to bottom: the note has a file name, call it `:file`; the note has a title, call it `:title`; the two are not equal. When all three are so, the check fails.

The same patterns pick the notes of a view (see [Views and reports](synapse-vault-views.md)), decide whether an edge of a pipeline is taken (see [Results and guards](synapse-pipeline-language.md#results-and-guards)) and search the vault with `synapse vault-search`.

There is an older form, a [JsonLogic](https://jsonlogic.com/) rule after `Rule =>`, which says what has to be true instead. It stays valid; [JsonLogic, the older form](#jsonlogic-the-older-form) describes it and says what it is still needed for.

## Patterns

A pattern is a list of three: `[thing, name, value]` or `[operator, value, value]`. A rule is a list of patterns, and all of them have to fit.

- **A variable** is a colon and a name, such as `:block`. It gets its value in the last place of a pattern: `[:note, blocks, :block]` goes through the blocks of the note and calls each one `:block`. The same variable in two places is the same thing, so a variable that has a value already has to have the same one again.
- **The thing** in the first place is a variable or a text. A text is the heading path of a section of the note, such as `"References"` or `"Approach::Alternatives considered"`.
- **Every rule starts at something known.** That is `:note` in a schema, a view and a search, and `:result` on an edge of a pipeline. Any other variable has to stand in the last place of a pattern above before it can stand in a first place.
- **A name without quotes** is one that Synapse knows, from the table under [Names](#names).
- **A name in quotes** is a property of the note, such as `"status"`, or a field of the result's `data`. In a schema it must be a `Field` of that schema.
- **The value** in the last place is a variable, a text, a number, `True`, `False` or a list of texts, numbers, `True` and `False`. A list means "one of these": `[:note, "status", ["TODO", "IN-PROGRESS"]]`.
- **A name or a property that stands for a list** fits once for each item: `[:block, links, :link]` goes through the links of the block.
- **What is missing does not fit.** A pattern about a property the note does not have, or a section it does not have, fits nothing. There is no `null`.

Properties of a note are texts, so a Boolean property is compared with a text: `[:note, "pinned", "true"]`. Numbers are whole numbers without a sign. A number and a text that reads as the same number are equal, so `12` and `"12"` are the same.

A rule may span several lines and hold comments, which run from `--` to the end of the line.

### Operators

| Operator | Holds when |
|---|---|
| `eq` | the first value is equal to the second |
| `ne` | the first value is not equal to the second |
| `lt` | the first value is less than the second |
| `lte` | the first value is less than or equal to the second |
| `gt` | the first value is greater than the second |
| `gte` | the first value is greater than or equal to the second |
| `contains` | the first text has the second in it |
| `starts_with` | the first text begins with the second |
| `matches` | the first text fits the regular expression in the second |
| `glob` | the first text fits the glob in the second |
| `not` | nothing fits all the patterns in it |

- The two values are variables or fixed values. A block, the note and the result cannot be compared; their names can. A section can, by its heading path.
- A list in the last place means "one of these" here too: `[contains, :text, ["TBD", "leaning toward"]]`. For `ne` it means "none of these": `[ne, :section, ["", "References"]]`.
- Two texts are ordered as texts, so `"9"` is greater than `"10"`. A text beside a number is read as a number.
- `matches` knows only a small part of regular expressions; [Views and reports](synapse-vault-views.md#regular-expressions) says which.
- `not` takes one or more patterns: `[not, ["Summary", words, :words], [gt, :words, 0]]` holds when the Summary has no words, and also when there is no Summary. A variable that appears first inside a `not` has no value after it. A `not` cannot stand inside a `not`.

There is no `or`. Most rules that seem to need one are a list of values, two checks, or a `not`. "A note in `REVIEW` has a `Notes` section" fails when the status is `REVIEW` and there is no such section:

```
Fails_When => [
   [:note, "status", "REVIEW"],
   [not, [:note, sections, "Notes"]]]
```

### Names

| Of | Name | Gives |
|---|---|---|
| note | `path` | a text: the path in the vault, such as `tasks/synapse/Some task.md` |
| note | `folder` | a text: the first folder of the path, such as `tasks`; missing for a note in no folder |
| note | `file_name` | a text: the name of the file without its folders and its extension |
| note | `content` | a text: the whole note, frontmatter included |
| note | `created_epoch` | a number: the property `created` in seconds, missing when it is no time |
| note | `updated_epoch` | a number: the property `updated` in seconds, missing when it is no time |
| note | `sections` | each section, as its heading path |
| note | `blocks` | each block, in order |
| section | `text` | a text |
| section | `words` | a number |
| section | `line` | a number |
| section | `links` | each link, a text |
| block | `kind` | a text |
| block | `text` | a text |
| block | `words` | a number |
| block | `line` | a number |
| block | `lines` | a number |
| block | `section` | the section it is in, as its heading path |
| block | `links` | each link, a text |
| block | `depth` | a number, for list and task items only |
| block | `checked` | `True` or `False`, for task items only |
| result | `outcome` | a text |
| result | `summary` | a text |

[Blocks and sections](#blocks-and-sections) says what the names of a block and a section stand for. The two epochs compare real time: as texts, `"+01:00"` sorts before `"+02:00"` even when it names the later instant.

A section's heading path can stand in both places. `[:block, section, :section]` gives `:section` a value that can be compared with a text, and `[:section, words, :words]` then reads that section.

### Where patterns stand

| Attribute | Of | What it decides |
|---|---|---|
| `Fails_When` | a `Check` or a `Lint` of a schema | The check or lint fails when the patterns fit. |
| `Where` | a view, or a section of a report | The note is shown when the patterns fit, once however many ways there are. |
| `When` | an edge of a pipeline | The edge may be taken when the patterns fit the step's result. |

The standard input of `synapse vault-search` takes patterns too: a rule that begins with `[` is a list of patterns.

`Fails_When` stands alone: `Rule`, `When`, `For_Each` and `Where` beside it are errors. `On => Create` works with it.

### Variables in a message

A variable in a `Message` is replaced by its value. This check names every link that is missing:

```
Check Links_Listed [Fails_When => [
                       [:note, sections, "References"],
                       [:note, blocks, :block],
                       [:block, section, :section],
                       [ne, :section, ["", "References"]],
                       [:block, links, :link],
                       [not, ["References", links, :link]]],
                    Message => ":link is missing from References"];
```

- The patterns can fit in several ways, here once for each missing link. Each different message is reported once for each line, as `path:line: message`. The line is that of the block or the section the patterns reached last. A rule that reaches neither gives the message alone.
- The name of a variable ends at the first character that is no letter, digit or `_`.
- A colon before a blank, a digit or another colon, or right after a colon, is plain text, so `path: text` and `Approach::Alternatives` stand as they are.
- A section is written as its heading path, a block as its text and the note as its path.
- A lint without a `Message` reports `rule failed: ` and its patterns, cut to 512 bytes.

### What is an error

A mistake in a rule is an error of the file, with its line and column, before any note is checked:

| Mistake | Message |
|---|---|
| A name Synapse does not know | `a block has no name 'blcoks'; its names are kind, text, ...` |
| An operator there is not | `'gx' is no operator; the operators are eq, ne, ...` |
| A variable used before it has a value | `':x' has no value yet; it has to stand in the last place of a pattern above` |
| A property no `Field` declares, in a schema | `the schema has no field 'x'` |
| A property of a block or a section | `only :note and :result have properties; 'x' in quotes is one` |
| Something that is no pattern | `a pattern is [thing, name, value] or [operator, value, value]` |
| A variable in the message that the rule does not have | `':x' in the message is no variable of the rule` |
| A variable in the message that is only inside a `not` | `':x' in the message has a value only inside a not` |

The quotes matter for this. A rule that never fits is a check that never fails, so a mistyped name must not pass as a property that no note has.

A rule that goes through too many combinations is stopped, and the check fails with `the check 'X' takes too long`. This happens when a rule goes through the blocks of a long note twice without a pattern that ties the two together.

## Examples from the shipped schemas

A lint over the blocks of the body. It gives one finding for each paragraph written over more than one line:

```
Lint No_Hard_Wrap [Fails_When => [
                      [:note, blocks, :block],
                      [:block, kind, "paragraph"],
                      [:block, lines, :lines],
                      [gt, :lines, 1]],
                   Message  => "a paragraph is wrapped by hand",
                   Severity => Warn];
```

A check over one section, for a Summary that is empty or missing:

```
Check Summary_Has_Content [Fails_When => [
                              [not, ["Summary", words, :words], [gt, :words, 0]]],
                           Message => "the Summary is empty"];
```

A lint that ties a section to the blocks: a design whose Status is `Ready` has no hedges in it:

```
Lint No_Hedges [Fails_When => [
                   ["Status", text, "Ready"],
                   [:note, blocks, :block],
                   [:block, text, :text],
                   [contains, :text, ["TBD", "leaning toward", "something like"]]],
                Message  => "a Ready design states decisions, not hedges",
                Severity => Warn];
```

`On => Create` for a check that runs once, on creation:

```
Check Created_Is_Updated [On => Create,
                          Fails_When => [
                             [:note, created_epoch, :created],
                             [:note, updated_epoch, :updated],
                             [ne, :created, :updated]],
                          Message => "frontmatter.created: must equal frontmatter.updated on creation"];
```

A lint that flags a title repeating its own id (`sb-908 — Something` when `task_id` is `sb-908`):

```
Lint Title_Without_Id [Fails_When => [
                          [:note, "title", :title],
                          [:note, "task_id", :id],
                          [starts_with, :title, :id]],
                       Severity => Warn];
```

Two rules need no check of their own, because an attribute of the field writes it. A field whose value must be unique in the vault and keep its value after creation:

```
Field note_id [Type => String, Required => True, Fixed => True, Unique => True,
               Pattern => """^[a-z][a-z0-9-]*-[0-9]{3,}$"""];
```

A field whose value must be in a vocabulary file:

```
Field project [Type => String, Required => True, Min_Length => 1,
               In_Vocabulary => "synapse-projects"];
```

## Blocks and sections

The body of a note is read as blocks and as sections. In patterns they are `[:note, blocks, :block]` and `[:note, sections, :section]`; a JsonLogic rule reads the list `body.blocks` and the object `body.sections`. A block has these names:

| Name | Value |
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

A section is found by its heading path, and has these names:

| Name | Value |
|---|---|
| `text` | The section's own content, from below its heading to the next heading of any level, blank lines and spaces trimmed at both ends |
| `line` | The line of its heading in the whole note file |
| `words` | As for a block, over `text` |
| `links` | As for a block, over the section's own content |

When two sections have the same heading path, the first one is kept. A pattern about a missing section does not fit. In JsonLogic a missing section reads as `null`, so `{"var": "body.sections.Summary.words"}` is `null` in a note without a `## Summary`, and a `var` path splits at every `.`, so a section whose heading contains a dot can be read only with patterns.

## Messages

The text a failing rule reports:

- A `Check` must have a `Message`. That text is what a failing check reports, with its [variables](#variables-in-a-message) replaced when the rule is written with patterns.
- A check derived from `Unique` or `In_Vocabulary` has a fixed message (see [Derived checks](synapse-note-schema.md#derived-checks)).
- A `Lint` may have a `Message`. A lint without one reports `rule failed: ` followed by its rule as it is written: the patterns, for example `rule failed: [[:note, "title", :title], [:note, "task_id", :id], [starts_with, :title, :id]]`, or the JSON of a `Rule`.
- A rule that reaches a block or a section puts its line before the message: `path:line: message`. So does a `Rule` with `For_Each` (see [Rules over blocks and sections](#rules-over-blocks-and-sections)).
- A check with patterns reports every way they fit, each on a line of its own, and so does a lint, each as its own finding. A check with `For_Each` reports only the first item that fails.

## Severity (`Lint` only)

A `Lint` has a `Severity` that decides what happens when it fails; see [Lints in Note Schemas](synapse-note-schema.md#lints) for `Ignore`, `Warn` and `Error`. A `Check` has no severity: every failing check blocks the write.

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

Changing what a shipped check looks for. A new `Fails_When` takes the place of the old one, and so does a `Rule`; the message stays unless the override gives another. A variable in the message must be one of the new rule. This one also lets a design leave out links to `Index`:

```
Override Vault_Design_Note [Version => 1] {
   Check Links_Listed [Fails_When => [
                          [:note, sections, "References"],
                          [:note, blocks, :block],
                          [:block, section, :section],
                          [ne, :section, ["", "References"]],
                          [:block, links, :link],
                          [ne, :link, "Index"],
                          [not, ["References", links, :link]]]];
}
```

What replaces what:

| The override gives | The shipped part has | Result |
|---|---|---|
| `Fails_When` | `Fails_When` | The new patterns replace the old ones. |
| `Fails_When` | `Rule` | `Rule`, `When`, `For_Each` and `Where` are gone. |
| `Rule`, with or without `When`, `For_Each` and `Where` | `Fails_When` | `Fails_When` is gone. |
| Only `When`, `For_Each` or `Where` | `Fails_When` | An error, at that attribute: there is no `Rule` for it to go with. |

All shipped checks and lints have `Fails_When`. So an override that gives only a `Where`, `When` or `For_Each` has to give the whole rule.

Adding a lint. A new part needs the attributes its kind requires, here `Fails_When`. This one flags every paragraph longer than 120 words:

```
Override Vault_Task_Note [Version => 1] {
   Lint Long_Paragraph [Fails_When => [
                           [:note, blocks, :block],
                           [:block, kind, "paragraph"],
                           [:block, words, :words],
                           [gt, :words, 120]],
                        Message  => "a paragraph has :words words, more than 120",
                        Severity => Warn];
}
```

Adding a check works the same way, with `Fails_When` and `Message`. It runs after the schema's own checks.

## JsonLogic, the older form

Before patterns, every rule was a [JsonLogic](https://jsonlogic.com/) value after `Rule =>`. Such rules stay valid. A `Rule` says what has to be true, so the check fails when it is false:

```
Check Filename_Is_Title [Rule => {"eq": [{"var": "filename.stem"}, {"var": "frontmatter.title"}]},
                         Message => "filename.stem: must equal frontmatter.title"];
```

It is still needed where patterns cannot stand or cannot say it:

- the `checks` of a pipeline's `Input` and of a `Data`, and the `when` of a step that chooses its pipeline, which are inside a JSON value;
- `or` across different things, when two checks or two views will not do;
- the operator `hard_wrap`;
- a rule of one's own over a [vocabulary](#vocabularies-resolved-by-reference-not-declared), beyond what `In_Vocabulary` does.

A rule is a JSON object with one key, the operator, whose value holds the operator's arguments. Operators compose: any argument can itself be another operator, nested as deep as the rule needs. After `Rule =>`, the `{` starts a JSON value that runs to its matching `}`, so a rule may span several lines.

The sections from here on are about JsonLogic rules only.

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

`and`, `or`, `in`, `var`, `glob`, `regexp`, `all` and `xor` have only the names below.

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
| `on_create` | one sub-expression | Gives `true` without evaluating its argument when the note is not being created (`is_create` is `false`); otherwise gives its argument's value. A `Check` with `On => Create` and a `Rule` is wrapped in it. |
| `hard_wrap` | `[text, max_chars]` | True only if every paragraph in `text` is filled toward `max_chars` the way a greedy word wrap would fill it. This is the opposite check, for a schema that requires wrapping. |

A wrapped paragraph is found by a lint over the blocks, such as `No_Hard_Wrap` (see [Examples from the shipped schemas](#examples-from-the-shipped-schemas)), not by an operator.

Every operator, built-in or custom, gives only a boolean. None of them allocates or does I/O, and none produces its own message (see [Messages](#messages)).

## The data tree

Every rule is evaluated against one tree, built for each note. Patterns read the same tree through their [names](#names):

```
{
  frontmatter: { <field>: string | [string, ...] },
  body: {
    prose: "<body text after frontmatter>",
    section_names: ["<heading title>", ...],
    blocks: [<block>, ...],               // only when the schema reads it
    sections: { "<heading path>": <section>, ... }   // only when the schema reads it
  },
  content: "<the whole note, frontmatter included>",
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
- **`body.blocks`** and **`body.sections`** are the body parsed into paragraphs, list items and the other blocks, and into its sections. [Blocks and sections](#blocks-and-sections) lists their members. They are built only when a rule of the schema reads them: patterns about a block or a section, or a `Rule`, a `When`, a `For_Each` or a `Where` that names `body.blocks` or `body.sections`, so a schema that does not read them costs nothing extra.
- **`id_is_unique`** is computed by the write path, not by an operator. On creation or a schema migration, the write path scans the vault for another note with the same `note_id` or `task_id`, but only when the schema uses `id_is_unique`. A field with `Unique => True` adds such a check (see [Derived checks](synapse-note-schema.md#derived-checks)). A schema without one triggers no scan. On an ordinary update the value is `null`, not `false`, so `{"on_create": {"var": "id_is_unique"}}` reads correctly either way.
- **`created_epoch`** and **`updated_epoch`** turn `frontmatter.created` and `frontmatter.updated` into Unix instants, so `{"lte": [{"var": "created_epoch"}, {"var": "updated_epoch"}]}` compares real time instead of strings. A string compare gets a daylight-saving change wrong, since `"+01:00"` sorts before `"+02:00"` even when it names the later instant.

## Rules over blocks and sections

A `Check` or `Lint` with a `Rule` may take three more attributes:

| Attribute | Value | Meaning |
|---|---|---|
| `When` | a rule over the note's data | The check or lint runs only when it is true. |
| `For_Each` | the path of a list, such as `"body.blocks"` | The rule runs once for every item of the list. A value that is not a list has no items. |
| `Where` | a rule over an item | Only with `For_Each`: an item for which it is false is skipped. |

With `For_Each`, the rule and `Where` read the item's own members (`{"var": "kind"}`, `{"var": "text"}`) and the note's data under `note.` (`{"var": "note.frontmatter.status"}`). `When` reads the note's data directly, as any rule without `For_Each` does.

A failing item is reported as `path:line: message`, with the `line` of the item, or `path: message` for an item without a `line`. A per-item `Check` reports the first item that fails and blocks the write. A per-item `Lint` reports every item that fails, each as its own finding.

This is `No_Hard_Wrap` from above in the older form:

```
Lint No_Hard_Wrap [For_Each => "body.blocks",
                   Where    => {"==": [{"var": "kind"}, "paragraph"]},
                   Rule     => {"==": [{"var": "lines"}, 1]},
                   Message  => "a paragraph is wrapped by hand",
                   Severity => Warn];
```

This is `Links_Listed` in the older form. It reads both the item and the note, and its message cannot name the link. Inside `all`, the items are strings, so `note.body.sections.References.links` reads the note's data:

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

## Composing a named operator

A custom operator sits in the same table as every built-in, so it composes with `and`, `or` and `xor` instead of being a whole rule on its own:

```
Lint  Filled_To_72    [Rule => {"hard_wrap": [{"var": "body.prose"}, 72]}, Severity => Warn];

Check Review_Is_Filled [Rule => {"or": [{"ne": [{"var": "frontmatter.status"}, "REVIEW"]},
                                        {"hard_wrap": [{"var": "body.prose"}, 72]}]},
                        Message => "body: must be filled to 72 columns once status reaches REVIEW"];
```

Both go through the same evaluator. Use the bare form when the whole rule is one operator, and put it inside a composition when it has to combine with something else.
