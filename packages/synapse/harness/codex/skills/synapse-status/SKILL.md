---
name: synapse-status
description: Read-only report of what in Synapse Vault currently needs a human decision.
---

# Synapse Status

`synapse vault-search --report Status` prints what in Synapse Vault currently needs a human decision. It looks only at `designs/` and `tasks/` and writes nothing. Run it on demand or from a schedule the user sets up. Do not run it at session start.

## Usage

Run this when the user asks for a vault status check, or names this skill.

## Producing the report

Run `synapse vault-search --report Status` and print its output in your reply, so the user does not have to open the tool output. If it fails (for example, no vault is configured), say so and stop. There is no fallback.

The report has five sections, always in this order. Each section prints its title on a line of its own, then one line per note, with an empty line between sections. A section with no notes prints only its title.

- **Discussing:** design notes whose status is `Discussing`.
- **Ready, not yet compiled:** `Ready` design notes with no `Compiled task:` line.
- **Open questions:** `Ready` design notes with a non-empty `## Open Questions`, whether their task is done or not.
- **In progress:** task notes with status `TODO` or `IN-PROGRESS`, with that status.
- **Awaiting review:** task notes with status `REVIEW`.

Each note's line is tab-separated: its path, its title, its id (`note_id` for a design note, `task_id` for a task note) and then its `project` (design notes) or `status` (task notes). Show the id with each note, so the user can refer to it directly ("open proj-007").

For a tool that reads the report, `synapse vault-search --report Status --format json` prints `synapse-vault-search/v1`: the fields `format` and `sections`. Each section has an `id` (`Discussing`, `Not_Compiled`, `Open_Questions`, `In_Progress`, `Awaiting_Review`), a `title` and its `rows`. Every section is present, empty or not. Each row has a `path` and its `fields`, keyed by field path (`frontmatter.title`, `frontmatter.note_id` or `frontmatter.task_id`, and `frontmatter.project` or `frontmatter.status`).

`Status` is a report file that Synapse ships, not code. A vault may change it by putting its own `Status.synapse` in the vault's `.synapse/reports/`, or write its own reports beside it there. `synapse vault-search --reports` lists the reports there are.

## Constraints

- Read-only. Never call `vault-write`, `vault-edit`, `vault-patch` or any other command that changes the vault. A step that seems to need one is out of scope.
- Print plain chat text. Do not produce an artifact or web page.
