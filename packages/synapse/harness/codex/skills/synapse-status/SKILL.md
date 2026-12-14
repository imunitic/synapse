---
name: synapse-status
description: Read-only report of what in Synapse Vault currently needs a human decision.
---

# Synapse Status

`synapse status` prints what in Synapse Vault currently needs a human decision. It looks only at `designs/` and `tasks/` and writes nothing. Run it on demand or from a schedule the user sets up. Do not run it at session start.

## Usage

Run this when the user asks for a vault status check, or names this skill.

## Producing the report

Run `synapse status` and print its output in your reply, so the user does not have to open the tool output. If it fails (for example, no vault is configured), say so and stop. There is no fallback.

The report has up to five sections. A section with no items is left out. When every section is empty, the report is the single line "Vault is clear -- nothing outstanding."

- **Discussing:** design notes whose status is `Discussing`.
- **Ready, not yet compiled:** `Ready` design notes with no `Compiled task:` line.
- **Open questions:** `Ready` design notes with a non-empty `## Open Questions`. Each line names the compiled task, or says "not compiled". A note whose compiled task is `DONE` is left out.
- **In progress (unchecked items):** task notes with status `TODO` or `IN-PROGRESS`, with the number of unchecked checklist items.
- **Awaiting review:** task notes with status `REVIEW`.

Each line starts with the note's id in brackets (`note_id` for a design note, `task_id` for a task note), so the user can refer to it directly ("open proj-007").

For a tool that reads the report, `synapse status --format json` prints `synapse-status/v1`: the fields `format`, `vault`, `clear` and `categories`. Each category has a `key` (`discussing`, `ready_uncompiled`, `open_questions`, `in_progress`, `awaiting_review`), a `title` and its `items`. Every category is present, empty or not. Each item has `path`, `id` and `title`; open-question items add `compiled_task` (null when there is none), and in-progress items add `unchecked`.

## Constraints

- Read-only. Never call `vault-write`, `vault-edit`, `vault-patch` or any other command that changes the vault. A step that seems to need one is out of scope.
- Print plain chat text. Do not produce an artifact or web page.
