---
name: synapse-note
description: Create a plain or task note in Synapse Vault, list tracked tasks, or search existing notes. Use when the user asks to make or save a note, to track something as a task, to list the tasks, or whether a note already exists.
---

# Synapse Note

Create a note in Synapse Vault, list tracked tasks, or search existing notes.

## Determining what the user wants

Read the intent from what the user asks:

- Asking to list tracked tasks ("list my tasks", "what tasks are open"): **list mode**. Follow "List mode" and create nothing.
- Asking whether a note exists ("is there already a note about X", "search the vault for X"): **search mode**. The query is the text the user wants found, quotes stripped. Follow "Search mode" and create nothing.
- Asking to create a tracked, checklist-based task ("make a task for X", "track this as a task"): **task mode**. Create a tracked task note under `tasks/`.
- Asking to create any other note ("make a note about X", "save this as a note"): **bare mode**. Create a plain note in a category folder.

The title is what the user names or describes, without the words that signal the mode. Examples:

- "make a note about my idea" creates a bare note titled "My idea".
- "track this as a task: implement Foo" creates a task note titled "Implement Foo". It is created as the `synapse-task` skill says, and its `task_id` comes from the id procedure, never from the title.

The title is the plain topic. It never carries an id.

## List mode

List mode lists tracked tasks: notes with a `task_id`.

Run `synapse vault-search --fields frontmatter.task_id,frontmatter.status,frontmatter.title` with `{"var": "frontmatter.task_id"}` on stdin. Each row carries the task id, status and title.

Group the rows by prefix (the part of `task_id` before the last `-NNN`), using whatever prefixes appear. Within each prefix, split into:

- **Open**: `status` is `TODO`, `IN-PROGRESS` or `REVIEW`, or missing.
- **Closed**: `status` is `DONE` or `CANCELED`.

Sort each group numerically by task id (`proj-009` before `proj-010`). Report one section per prefix and state, titled `{prefix} — open` and `{prefix} — closed`, one line per task as `{task_id} — {title} [{status}]`. Leave out empty sections. End with the total count.

Do not modify any file in list mode.

## Search mode

1. Run `synapse vault-search-text "{query}"` for full-text, relevance-ranked matches.
2. If the query targets metadata (a tag, a task id, a status), also run `synapse vault-search --fields frontmatter.title` with a matching JsonLogic filter on stdin, for example `{"==": [{"var": "frontmatter.task_id"}, "proj-032"]}`.
3. Report each match once as `{title} — {path relative to the vault root}`. If nothing matches, say so plainly, so the caller knows it may create a new note.

Do not modify any file in search mode.

## Creating a note

**Task mode** follows the `synapse-task` skill's "Creating a task note" from start to end: search, prefix, id, folder, template and status. Nothing below applies to it.

**Bare mode** follows these steps in order. Load the `synapse-vault` skill first; it holds the shared procedures named here.

### 1. Search first

Run search mode on the title's topic. If an existing note covers it, tell the user and link to or extend that note instead of writing a duplicate. Create a new note only when nothing covers the topic.

### 2. Prefix and id

Resolve the project prefix as `synapse-vault`'s "The project prefix" says, then take the `note_id` from its "The next id". Bare mode never asks for either: with no prefix, the id is `note-NNN`.

### 3. Choose the category

`Index.md` is the authority on the vault's folders. Every top-level folder it lists, except `designs/` and `tasks/`, is a category. Offer those categories with the description `Index.md` gives each one. Do not hardcode a list; a fresh vault has `research/`, `scratchpad/` and `inbox/`, but the owner may have changed them.

Ask the user for the category only when it is not clear from what the user said. Bare mode asks for nothing else.

Use the folder name exactly as `Index.md` spells it. The note goes flat at `{category}/{filename}.md`. Never put it into a subfolder of a category (such as `inbox/high/`); sorting notes into those is the owner's call.

### 4. Write the note

1. Filename: the title with `/ : * ? " < > |` replaced by `-` and repeated whitespace collapsed. No timestamp, slug or number.
2. Tags: choose only entries from the configured vocabulary, following the tag procedure in the `synapse-vault` skill. The `tags` field is required; an empty list is fine.
3. Time: run `synapse now` once and use that value for both `created` and `updated`. Never infer the time.
4. Build the content. Quote frontmatter values as the template shows (rule in the `synapse-vault` skill's Frontmatter section). A bare note always has a `## Summary` with real content; never write an empty skeleton to fill in later.

   ```
   ---
   schema: vault-note/v1
   title: "{title}"
   note_id: "{id}"
   created: "{now}"
   updated: "{now}"
   tags: [{comma-separated tags, or empty}]
   ---

   # {title}

   ## Summary

   {essential content}

   ## References

   - [[Wikilink]] mentioned above
   ```

   `## References` is optional. Leave it out while the note has no wikilinks. Once the body has wikilinks, list each of them there; do not introduce new links in References.

5. Write it with `synapse vault-write "{category}/{filename}.md"`, content on stdin.

## Confirm

Report the file path, and the id with its link as the `synapse-vault` skill's "Give the link with the name" says: `{id}, synapse://note/{id}`.

- Bare mode: also report the Summary that was written.
- Task mode: remind the user that the `synapse-task` skill manages later status changes.
