---
name: synapse-task
description: Create and update Synapse Vault task notes. Use when creating a task note, when work on a task starts or finishes (status TODO -> IN-PROGRESS -> REVIEW, never DONE), when checking off checklist items, when appending to a task's Notes, or when turning a task note into a GitHub issue.
---

# Synapse Task

A task note is a vault note with `schema: vault-task-note/v1`. It has `task_id` and `status` in its frontmatter, lead prose, a `## Checklist` of flat `- [ ]` items, and a `## Notes` section. This skill holds the rules for creating task notes, moving their status, and writing their notes. It applies to every task note, whatever its project prefix. Never hardcode a project or prefix.

All vault access goes through the `synapse` CLI. Never edit vault files with file tools.

## When to apply (without being asked)

1. **Work starts on a task.** As soon as the user confirms work is beginning, before any code is written, set `status` to `IN-PROGRESS` and update `updated`.
2. **Work on a task finishes.** After the work is committed and the checklist is up to date, set `status` to `REVIEW` if every item is checked, or keep `IN-PROGRESS` if any item is open. Update `updated` and append a dated entry to `## Notes`.

## Status rules

- Status moves `TODO` -> `IN-PROGRESS` -> `REVIEW`. A new task note starts at `TODO`.
- Any `- [ ]` item open: `IN-PROGRESS`. All items `- [x]`: `REVIEW`. Checklist unclear or missing: `IN-PROGRESS`.
- **Never set `DONE`.** A person sets `DONE`. An agent stops at `REVIEW`.

## Creating a task note

Create task notes with the `synapse-note` skill in task mode, or with the `synapse-task-note` skill when compiling a `Ready` design note. Both follow this section. Never write a task note in any other shape.

1. Search first: `synapse vault-search-text "<topic>"`. If a task note for the same work exists, link to it or update it instead of writing a duplicate.
2. Resolve the project prefix as the `synapse-vault` skill's "The project prefix" says; a task note asks the user when none is found.
3. Take the `task_id` from `synapse-vault`'s "The next id", zero-padded to three digits (`proj-007`).
4. The title is the plain topic. It never carries the id. The filename is the title with `/ : * ? " < > |` replaced by `-` and repeated whitespace collapsed. The path is `tasks/{prefix}/{filename}.md`.
5. Pick tags from the configured vocabulary (procedure in the `synapse-vault` skill). `tags` is required; an empty list is fine.
6. Fetch the time once with `synapse now`. Use that value for both `created` and `updated`. Never infer the time.
7. Write the note with `synapse vault-write "<path>"`, content on stdin. Fill in real lead prose and at least one real checklist item. Never write an empty skeleton.

```md
---
schema: vault-task-note/v1
title: "{title}"
project: "{prefix}"
task_id: "{prefix}-NNN"
created: "{now}"
updated: "{now}"
tags: []
status: TODO
---

# {title}

> Design note: [[{design note title}]]

{lead prose: what the task is and why}

## Checklist

- [ ] {first step}
- [ ] {second step}

## Notes

- {constraint the implementor must not miss}
- Out of scope: {exclusion} ({reason})
```

Quote frontmatter values as the template shows (rule in the `synapse-vault` skill's Frontmatter section). The `> Design note:` line is only for a task compiled from a design note; it must come directly after the `# ` heading. Never change `task_id` or `created` after creation.

## Note shape

- Exactly one `# ` heading: the title.
- Lead prose directly under it.
- `## Checklist` with flat `- [ ]` items. No nested items. No `## Step` headings; never put checklist items directly under the `# ` heading.
- `## Notes`, at most once.

For a code task, a substantive item (a type definition, an API surface, an interface signature) carries a one-line description and a fenced code block with the exact interface, indented under the item. Copy the signatures from the design note without paraphrasing. Non-code tasks need no code blocks.

````md
- [ ] Implement Foo

  One-line description and any non-obvious constraint.

  ```
  // path/to/file
  the exact interface or type definition
  ```
````

## Notes format

- Notes written before work starts are flat bullets directly under `## Notes`: key constraints, deliberate exclusions with reasons, and the goal in one line for a small task.
- Each later entry (a completion, a review round, a recompile) is one `### YYYY-MM-DD — short summary` sub-heading with flat bullets under it. The schema requires exactly that title pattern.
- No nested bullets. No new `##` headings.
- A completion entry says what changed, key decisions or deviations from the plan, files added or modified, and the validation result (test or check counts). Keep it factual.

## Updating a task note

1. Find the note: `synapse vault-search --fields content` with `{"==": [{"var": "frontmatter.task_id"}, "<task-id>"]}` on stdin. One call returns the path and the full body.
2. To check off one item, replace its exact line with `synapse vault-edit`:

   ```
   printf '%s\n' "- [x] Step two" | synapse vault-edit "<path>" --old "- [ ] Step two"
   ```

3. Decide the new status from the checklist (see "Status rules").
4. Run `synapse now`, then set the two fields:

   ```
   synapse frontmatter set "<path>" status "<STATUS>"
   synapse frontmatter set "<path>" updated "<now>"
   ```

5. On completion, append the dated entry to `## Notes`:

   ```
   printf '%s\n' "### YYYY-MM-DD — short summary" "" "- what changed" "- validation result" | \
     synapse vault-patch "<path>" --heading "{H1 title}::Notes" --append --create
   ```

Heading targets are `::`-joined paths from the `# ` heading: `"{H1 title}::Notes"`, never `"Notes"`. `synapse vault-doc-map "<path>"` lists the valid targets. To replace the whole checklist, target `"{H1 title}::Checklist"` with `--replace`. Never `--replace` the `# ` heading itself: its section contains `## Checklist` and `## Notes`.

## Creating a GitHub issue from a task

1. **Title:** `<task_id> — <title>`, from the frontmatter fields.
2. **Body:** the lead prose and the whole checklist, including code blocks, unchanged. Pass it with `--body-file`.
3. **First comment:** the whole `## Notes` section, dated sub-headings included, unchanged.
4. **State:** every issue is created open. Leave it open for `TODO`, `IN-PROGRESS` and `REVIEW`. For `DONE`, run `gh issue close <n>`. For `CANCELED`, run `gh issue close <n> --reason "not planned"`.

```sh
gh issue create --repo <owner>/<repo> --title "<task_id> — <title>" --body-file body.md
gh issue comment <n> --repo <owner>/<repo> --body-file notes.md
```

To change an existing issue body, use `gh issue edit <n> --body-file <file>`. To change a comment, use `gh api repos/<owner>/<repo>/issues/comments/<comment-id> -X PATCH -f body="$(cat <file>)"`; `gh api repos/<owner>/<repo>/issues/<n>/comments` lists the comment ids.

## Guardrails

- **Never write `DONE`** into `status`, by any command.
- **Never land work on the default branch while its task note is not `DONE`.** Landing means merging the pull request or pushing to `main`/`master` in any way. Committing to a feature branch, pushing it and opening or updating a pull request are fine at `IN-PROGRESS` and `REVIEW`.
- Each commit, push and merge needs its own request from the user. An earlier request does not cover the next one.
- Keep a task's history readable: one commit per task, or a few that each stand on their own. Do not commit after every checked item.
- Do not change a task note's shape outside this skill: no extra headings, no dropped checklist.
- Keep note wording factual. No speculation.
