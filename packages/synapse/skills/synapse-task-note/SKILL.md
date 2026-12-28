---
name: synapse-task-note
description: Compile a Ready design note into one tracked task note in Synapse Vault. Use when the user wants to turn a settled design into a tracked task.
---

# Synapse Task Note: Compile a Design into a Task Note

This skill turns a `Ready` design note into one task note. A design note (`schema: vault-design-note/v1`, under `designs/{project}/`) records a discussed approach; its `## Status` line is `Discussing`, `Ready` or `Reference`. A task note tracks the work as a checklist. The `synapse-task` skill owns the task note's template, id, Notes format and status rules. This skill only compiles the design into a checklist and creates the note by that skill's procedure.

One design note compiles into exactly one task note with one `task_id`. The checklist items are the steps.

## When this runs

Use this skill when the user wants to turn a settled design into a tracked task ("let's compile a task note", "make this a task now"). The topic is the design the user is discussing or names. To see progress later, ask the `synapse-note` skill to list the tracked tasks, or read the task note.

## Prerequisites

Find the design note with `synapse vault-search-text "{topic}"` and keep only results under `designs/`.

- No matching design note: reply "No Ready design note found for '{topic}'. Start or continue that design note first." Never write a checklist without a design.
- Status `Discussing`: reply "Design note for '{topic}' is still in Discussing. Finish it first."
- Status `Reference`: reply "Design note for '{topic}' concluded as Reference, so there is nothing to compile. Reopen the design discussion and mark it Ready if that has changed."
- A task note already exists for this design: the design note has a `> Compiled task:` line, or `synapse vault-backlinks "{design note path}"` lists a `tasks/` note. Show its title, `status` and checked/total items, and ask: view it, or recompile. Recompile only after the user confirms.

### Recompiling

A recompile updates the existing task note in place with `synapse vault-write`. It never creates a second note and never changes the `task_id`.

- Keep `task_id`, `created`, `status`, the filename and every dated `###` entry under `## Notes`.
- Replace the checklist and the flat pre-work bullets under `## Notes`.
- Keep `- [x]` on items that survive the recompile unchanged.
- Add one dated entry under `## Notes`, `### YYYY-MM-DD — Recompiled: {short reason}`, with bullets on what the old plan got wrong and what changed.
- Set `updated` from `synapse now`.

## Compiling the checklist

1. Read the design note in full with `synapse vault-read`.
2. Break the approach into small, ordered steps that can each be finished on their own.
3. Write each step as one flat `- [ ] {Do}` item. For a substantive code step, add the description and code block the `synapse-task` skill's "Note shape" section describes. Fold files, tests and acceptance checks into the item's own text (for example "...; test: X returns Y"); do not add separate fields or headings.
4. List explicit exclusions: things an implementer might also try that are out of scope. They go into `## Notes`.

## Creating the note

Follow the `synapse-task` skill's "Creating a task note" section, with these inputs:

- **Title:** a short plain description of the plan, such as "Rollup direct storage implementation". No id in it.
- **Search first (step 1):** already done. "Prerequisites" looked for an existing task note for this design through the `> Compiled task:` line and `vault-backlinks`. Also run `synapse vault-search-text "{title}"` once to catch a task note for the same work that does not link to this design.
- **Project (step 2):** the design note's `project` frontmatter holds the prefix (for example `project: "core"`). Use it as is; do not ask again.
- **Body:** `> Design note: [[{design note title}]]` directly after the `# ` heading, then lead prose, then `## Checklist` with the compiled items.
- **`## Notes`:** flat bullets with the key constraints and the exclusions from step 4 with their reasons.

## Linking back

Add a link from the design note to the task note, directly after the design note's `# ` heading:

```
printf '> Compiled task: [[%s]]\n\n' "{task note title}" | \
  synapse vault-patch "{design note path}" --heading "{design note title}" --prepend
```

Do not change the design note's status. From here on the task note's `status` tracks progress.

## Confirm

Report the path, title and `task_id` of the task note, the `task_id` with its link: `{task_id}, synapse://note/{task_id}`. Tell the user that the `synapse-task` skill moves `status` from `TODO` to `IN-PROGRESS` to `REVIEW` once work starts, and that a person sets `DONE`.

---

## Example

```
User: let's compile a task note for "rollup direct storage"

Agent:  [reads designs/{project}/Rollup direct storage.md, Status: Ready]
        [no linked task note]

        Compiled checklist:
        - [ ] Add ReplacingMergeTree target table for the daily rollup
        - [ ] Point the rollup MV at the new table instead of AggregatingMergeTree
        - [ ] Migrate existing daily/monthly rollups (drop+recreate, sort-key change)
        - [ ] Update the 5 retrofitted dashboards' rollup queries to drop argMaxMerge

        Created: tasks/{project}/Rollup direct storage implementation.md (task_id: {prefix}-005)
        Linked from designs/{project}/Rollup direct storage.md.

        The synapse-task skill moves the status once you start work.
```
