---
name: synapse-vault
description: Synapse Vault is durable memory; its notes have to be looked up, and at most Index.md or a few fragments of the brain are auto-injected. Load before answering from your own reasoning about tooling, a past decision, a convention or a gotcha a previous session may have recorded, and before creating or editing any vault note.
---

# Synapse Vault: how to read and write it safely

Synapse Vault is a folder of markdown notes that holds what earlier sessions learned. You reach it only through the `synapse` CLI. **Never read or write vault files with file tools (`Read`, `Write`, `Edit`, `cat`, `sed`).** If the CLI fails (not installed, no vault configured), report that and stop; do not fall back to file tools.

Every `vault-*` command finds the vault itself (`SYNAPSE_VAULT_DIR`). Pass vault-relative paths such as `research/Foo.md`, never an absolute path.

## Search before you answer

The SessionStart hook injects at most the vault's `Index.md` (the folder layout). In a session with a brain it does not inject `Index.md` either: the instructions then say "There is a brain", and the hooks bring up short fragments and lines that name a note. Every note has to be looked up. Search the vault before you answer from your own reasoning about:

- how a tool behaves, especially an option you have not used before
- whether a decision was already made, and why
- a convention, a naming rule, a threshold or a measured number
- anything you would start with "I think it works like..."

```
synapse brain ask <text>                   with a brain: it, the vault and memories of past sessions, each line with its origin
synapse vault-search-text <query>          full-text, best 10 notes: path, score, matching line ranges
synapse vault-search --fields <f1,f2,...>  patterns or JsonLogic on stdin
synapse vault-list                         every note path
synapse vault-read <path>                  the whole note (there is no partial read)
synapse vault-doc-map <path>               a note's heading paths, block ids and frontmatter keys
```

`vault-search-text` returns line ranges, never the matched text; read the note with `vault-read`. With `vault-search`, use `--fields` (for example `frontmatter.title,frontmatter.status`) to get the values you need in the same call.

Links are not searchable through `vault-search`. Use the link commands instead:

```
synapse vault-backlinks <path>    notes that link to this note
synapse vault-links <path>        notes this note links to
synapse vault-unresolved          links whose target does not exist
synapse vault-orphans             notes nothing links to
synapse vault-deadends            notes that link to nothing
synapse vault-ambiguous           links that match more than one note
```

A search that finds nothing is a real result. Say so in one line in the note you then write.

When `synapse-open` is on the `PATH` and the person asks to see a note in the app, run `synapse-open note <id or path>`. Never run it on your own initiative: it takes the focus from what the person is doing.

### Give the link with the name

The first time a reply names a note, give its id and its link side by side: `synapse-180, synapse://note/synapse-180`. Later mentions in the same reply give the id alone. A note without an id gets its path in the link, with each space as `%20`. Name a view, a report or a schema the same way: `Vault_Health, synapse://report/Vault_Health`, `Ready_Without_Task, synapse://view/Ready_Without_Task`, `vault-task-note/v1, synapse://schema/vault-task-note/v1`. When the reply points at one section of a note, link the section: `synapse://note/synapse-176#Open%20Questions`, with a sub-section as `Approach::Alternatives%20considered`. Write the link as plain text, not as a Markdown link. Printing a link opens nothing: in Synapse Desktop's terminal the person opens it with Cmd or Ctrl and a click, and elsewhere the system opens it in the app.

## Views and reports

A view is a saved `vault-search`: a list of patterns that picks notes and the fields each row shows. A report is a named set of views. Use them when the question is already saved, instead of writing the rule again:

```
synapse vault-search --views              the views: id, shipped or vault, description
synapse vault-search --reports            the reports, the same way
synapse vault-search --view <id>          the rows of one view
synapse vault-search --report <id>        every section of a report, each under its title
```

Add `--format json` when a program reads the output. For example, `synapse vault-search --report Status` shows what in the vault needs a decision. Write a rule on stdin for a one-off question.

To write a view or a report, put one definition in one `.synapse` file named after it. Views go in the vault's `.synapse/views/`, reports in `.synapse/reports/`. A vault file replaces a shipped one of the same id. These files are not notes and no `vault-*` command writes them: give the person the definition, and they save it (in Synapse Desktop, with Save on the view's page).

```
View Tasks_Open [Description => "Task notes that are to do or in progress.",
   Where  => [
      [:note, folder, "tasks"],
      [:note, "status", ["TODO", "IN-PROGRESS"]]],
   Sort   => "frontmatter.updated", Order => Descending, Limit => 20,
   Fields => ["frontmatter.title", "frontmatter.status"]];

Report Work [Description => "Open and reviewable tasks."] {
   Open   [View => Tasks_Open];
   Review [Title => "Awaiting review",
           Where => [[:note, folder, "tasks"], [:note, "status", "REVIEW"]],
           Fields => ["frontmatter.title"]];
}
```

- A pattern is `[thing, name, value]` or `[operator, value, value]`, and all of them have to fit. `:note` is the note; any other `:name` is a variable that gets its value in the last place of a pattern above. A name without quotes is one Synapse knows (`folder`, `path`, `content`, `sections`, `blocks` and others); one in quotes is a property. A list as the value means one of these. Operators: `eq`, `ne`, `lt`, `lte`, `gt`, `gte`, `contains`, `starts_with`, `matches`, `glob` and `not`. The same list on stdin is a one-off search: `echo '[[:note, "status", "REVIEW"]]' | synapse vault-search --fields frontmatter.title`.
- A JSON object is a JsonLogic rule, the older form. Use it only for an `or` across different things.
- A view needs `Where` and `Fields` (a JSON array of field paths). `Description`, `Sort`, `Order` (`Ascending` or `Descending`) and `Limit` are optional.
- A report section gives either `View => <id>` or its own `Where` and `Fields`, never both. `Title` is optional.
- Check a draft before anyone saves it: `synapse vault-check --source - < Draft.synapse` prints each problem as `line:column: message`. Try its rows with `synapse vault-search --view <id> --source - < Draft.synapse`.

## Which command changes a note

- **`synapse vault-edit <path> --old <text>`** for any change inside a section, including flipping one checklist item from `- [ ]` to `- [x]`. It replaces one exact piece of text with the new text from stdin (empty stdin deletes it). It fails and writes nothing when the text occurs zero times or more than once; the error gives the line numbers of the matches. Add more surrounding text to make it unique, or pass `--all` to replace every occurrence. Use `--old-file <file>` for text that does not fit on a command line.
- **`synapse vault-patch <path> --heading <path>`** to add to a section (`--append`, `--prepend`), replace a whole section (`--replace`, the default) or rename a heading (`--rename-heading`). `--create` adds the section when it is missing. `--block <id>` targets a single line ending in ` ^{id}`.
- **`synapse frontmatter set <path> <key> <value>`** to set one frontmatter key. Use `--add-tag <tag>` and `--remove-tag <tag>` for `tags`. `synapse frontmatter get <path> <key>` reads one value.
- **`synapse vault-write <path>`** for a new note or a full rewrite. It takes the whole note on stdin.
- **`synapse vault-rename <old> <new>`** to move or rename a note; it rewrites every wikilink to it. **`synapse vault-delete <path>`** removes a note and turns links to it into plain text.

Task notes are the exception: change their status, checklist and `## Notes` only by following the `synapse-task` skill.

## Heading paths

A heading target is a `::`-joined path from the H1. The `## Notes` section of a note titled "Foo" is `"Foo::Notes"`, never just `"Notes"`. A `### Bar` under it is `"Foo::Notes::Bar"`. Run `synapse vault-doc-map <path>` to list the valid targets instead of guessing.

## What destroys a note, and what the CLI refuses

The CLI refuses these and writes nothing:

- **A heading `--replace` that would drop sub-headings.** The new text must contain every sub-heading of the old section. The error names the missing ones. Pass `--drop-subsections` only when removing them is the point. This also protects the whole note: the H1's section is everything below it.
- **`vault-edit` with zero or several matches** (see above).
- **A write that breaks the note's schema** (see "Frontmatter").

These succeed and still damage the note:

- **Content is spliced in exactly as given.** Heading levels in your text are not adjusted to the target. If you write `## Sub` into a `##` section, it becomes a sibling section. `--append` always lands at the end of the target's own section.
- **To add text between the H1 and the first `##`**, use `--prepend` on the H1. A `--replace` on the H1 replaces the whole note.
- **`synapse frontmatter set` turns a value with a comma into a list.** To set a scalar that contains a comma, use `printf '%s' "{value}" | synapse vault-patch <path> --frontmatter <key>`.
- **`vault-patch --frontmatter <key>` writes stdin verbatim as one scalar, trailing newline included.** `echo x |` stores `"x\n"`; pipe with `printf '%s'`. It cannot write a list.

## Verify the whole note, not only the part you changed

Re-reading the part you changed only shows that the change landed. After a section replace or a large edit, check the rest of the note too: compare the `vault-doc-map` output or the note's length with what it was before.

## Undoing a mistake

When the vault uses the git integration (`SYNAPSE_VAULT_INTEGRATIONS=git`), every write is committed, and the previous version is in the vault's git history (`git -C <vault> log -- <path>`, then `git show <sha>:<path>`). The default `disk` backend keeps no history.

## Creating notes

Search first. If a note already covers the topic, link to it or extend it instead of writing a duplicate.

Create notes with the authoring skills:

- `synapse-note` creates a plain note in a category folder.
- `synapse-note`, asked to track something as a task, creates a tracked task note under `tasks/{project}/`.
- `synapse-design-note` creates a design note under `designs/{project}/`.
- `synapse-task-note` compiles a `Ready` design note into a task note.

They pick the folder, the id, the tags and the time. If you must create a note with `vault-write` directly, follow the steps of the matching skill exactly. After creating a note, report its id and its link as "Give the link with the name" says.

The rules every note follows:

- **Title.** `title`, the `# ` heading and the filename are the plain topic. They never carry an id.
- **Filename.** The title with `/ : * ? " < > |` replaced by `-` and repeated whitespace collapsed. No slug, no timestamp, no number.
- **Ids.** The id lives only in frontmatter, as `task_id` (task notes) or `note_id` (other notes), and comes from "The next id" below.
- **No empty skeletons.** Write a note when you have its content. A plain note always has a `## Summary` with real content.
- **Links.** Wikilinks: `[[filename]]` or `[[filename|display text]]`, without `.md`. Link a new note to at least one related note, or to `[[Index]]` if nothing else fits.
- **No hard wrap.** Write each paragraph and each list item as one line. Headings, list items, table rows, frontmatter and code blocks keep their own lines. If entries need separate lines, make them list items; do not rely on trailing spaces or a trailing `\`.

### The project prefix

Each project has a short prefix (`proj`), used in ids and in the `project` field. `synapse projects list` prints `project-name=prefix` lines; `synapse projects add <name> <prefix>` adds one and refuses a malformed or taken name or prefix. Never edit `synapse-projects.conf` by hand, and never assume a prefix.

1. Identify the current project from context: the repository's `CLAUDE.md` (its title or "About" section) or `git remote`.
2. Use the prefix of the line in `synapse projects list` whose project name matches, ignoring case and whitespace.
3. If none matches, look in the vault: `synapse vault-search-text` for the project or repository name, and `synapse vault-search` on `{"var": "frontmatter.task_id"}` for the prefixes in use. Use a prefix only if exactly one clearly belongs to this project.
4. If still none: a task or design note asks the user "What's the project prefix?" as a free-text question, without suggesting another project's prefix. A plain note does not ask; it goes on without a prefix.
5. When step 3 or 4 found a pair that `synapse projects list` lacks, add it with `synapse projects add <name> <prefix>`.

The folder of a design or task note is the prefix, the same value as its `project` field: `designs/{prefix}/`, `tasks/{prefix}/`. Projects that share a prefix share the folder.

### The next id

`task_id` and `note_id` share one counter per prefix.

1. Run `synapse vault-search --fields frontmatter.task_id,frontmatter.note_id` with this on stdin:

   ```
   {"or": [{"!=": [{"var": "frontmatter.task_id"}, null]}, {"!=": [{"var": "frontmatter.note_id"}, null]}]}
   ```

2. Across both columns, take the highest number among values `{prefix}-NNN` and add 1; start at 1 if there are none.
3. Write it zero-padded to three digits: `proj-001`, `proj-037`. Use more digits only past 999.
4. A plain note with no prefix gets `note-NNN`, from its own counter, found the same way among `note_id` values `note-NNN`.

## Frontmatter

- **Quote every value filled in from a placeholder**: `title`, the id, `project`, `created`, `updated` and each tag, as in `note_id: "proj-007"` and `project: "proj"`. An unquoted all-digit value is read as a number. `schema` and `status` are fixed words and are written unquoted, as the templates show.
- **Time comes from `synapse now`.** Run it once and use the same value for `created` and `updated`. Never infer or type the time. The CLI updates `updated` on later writes.
- **Schemas.** A note that declares `schema:` (`vault-note/v1`, `vault-task-note/v1`, `vault-design-note/v1`) is checked against that schema on every `vault-write` and `vault-patch`, and a write that breaks it is refused. A note without `schema:` is never checked; do not add `schema:` to old notes. `synapse vault-check` audits every note that declares a schema. To write a schema of one's own, follow the `synapse-schema` skill.

## Tags

`tags` is required in every schema; an empty list is fine. Tags come only from the vocabulary file `synapse-tag-vocabulary.conf`: one tag per line, `#` starts a comment.

Read the first of these that exists:

1. `$XDG_CONFIG_HOME/synapse/synapse-tag-vocabulary.conf`, when `$XDG_CONFIG_HOME` is set
2. `~/.config/synapse/synapse-tag-vocabulary.conf`
3. `~/.claude/synapse-tag-vocabulary.conf`

If none exists, create it at the first location when `$XDG_CONFIG_HOME` is set, else at the second when `~/.config` exists, else at the third.

Prefer an existing tag. Add a new tag to the file only for a concept no existing tag covers, and add it before you use it. Tag a note while you write it; there is no separate tagging pass. You may add or remove any tag on a note, including one a person added.

To tag many existing notes at once, decide from the title, the folder and the frontmatter (`project`, the id prefix) first. Read a note's body only when those do not give at least one tag.

## Folders

`Index.md` is the authority on the vault's folders and what each is for. Read it before choosing a folder: with a brain the session start does not inject it, so run `synapse vault-read Index.md` first.

- `designs/` and `tasks/` are fixed. Notes there go into a project subfolder: `designs/{project}/`, `tasks/{project}/`, with `{project}` the project's prefix, the note's `project` value. Only the authoring skills write there.
- Every other top-level folder in `Index.md` is a category a plain note can go in. If nothing fits, use the catch-all folder `Index.md` names (`inbox/` by default).
- Folders go at most two levels deep (`folder/subfolder`).
- When you create a new top-level folder, add its section to `Index.md` in the same step.
- New inbox notes go flat into `inbox/`. Subfolders such as `inbox/high/` are for the owner to sort notes into by hand; never create them or move notes into them.
