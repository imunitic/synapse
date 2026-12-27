---
name: synapse-design-note
description: Start or continue a design discussion as a Synapse Vault design note. Use when the user wants to design or think through something, to resume a design discussion, or to list the design notes.
---

# Synapse Design Note

A design note records one design discussion in Synapse Vault, under `designs/{project}/`. Because it lives in the vault, every project can find it. A discussion stays `Discussing` until it concludes as `Ready` (there is something to build; the synapse-task-note skill compiles it into a task note) or `Reference` (a decision with nothing to build).

## When this runs, and what the user means

Read the intent from how the user asks:

- A topic named or described ("let's design X", "let's think through Y"): follow "With a topic" below.
- Asking to pick up a design where it left off ("continue the design note", "resume that design"): follow "Resuming a design" below.
- Asking what design notes exist ("what design notes are there", "list the designs"): follow "Listing design notes" below.
- Only "let's write a design note", with no topic: follow "No specific request" below.

## Prerequisites

- The `synapse` CLI must be on `PATH`. If it fails (for example, no vault is configured), say so and stop. There is no fallback.
- Reach the vault only through the `synapse` CLI. Never edit vault files with file tools.
- Create the note with `synapse vault-write`. Replace a whole section with `synapse vault-patch <path> --heading "{Topic}::{Section}" --replace`. Change text inside a section with `synapse vault-edit <path> --old <text>` (new text on stdin). `synapse vault-doc-map <path>` lists the valid heading targets.

## Finding design notes by status

The status of a design note is the line directly under its `## Status` heading. To find the notes with one status, pass this rule on stdin to `synapse vault-search --fields frontmatter.note_id,frontmatter.title`, with `{Status}` replaced by `Discussing`, `Ready` or `Reference`:

```
{"and": [
  {"glob": ["designs/*", {"var": "path"}]},
  {"regexp": ["## Status\n+{Status}", {"var": "content"}]}
]}
```

Each output row is `path<TAB>note_id<TAB>title`.

## Handling the request

**No specific request:**
1. Find the notes with status `Discussing`.
2. If there are any, show each one's title and the section the discussion last worked on, and offer to resume one.
3. If there are none, ask "What are we designing?"

**With a topic:**
1. Search before creating. Run `synapse vault-search-text "{topic}" --path-filter` with `{"glob": ["designs/*", {"var": "path"}]}` on stdin, and also look for a design note whose title matches the topic.
2. If a match has status `Discussing`, ask "Resume this design, or start fresh?"
3. If a match has status `Ready`, ask "Already marked Ready. Reopen it to revise, or start a new note?"
4. If a match has status `Reference`, ask "This concluded as Reference (nothing to build). Reopen it to revise, or is it still accurate?"
5. Otherwise start a new design note (see "Project and id" below).

**Resuming a design:**
1. Find the notes with status `Discussing`.
2. Several: list them and ask which one to continue.
3. One: resume it.
4. None: say "No incomplete design note found. Tell me what you want to design and I will start one."

**Listing design notes:**
1. Run the status lookup three times, once each for `Discussing`, `Ready` and `Reference`.
2. If all three are empty, say "No design notes yet. Tell me what you want to design and I will start one."
3. Otherwise print two groups: **Active** (`Discussing`, then `Ready`) and **Closed** (`Reference`). One line per note, with the id, title and status in backticks.

## Project and id

Every design note belongs to one project. Its `project` frontmatter value is the project's prefix, and it decides the folder `designs/{project}/`. Task notes use the same prefix and folder pattern (`tasks/{project}/`), so `synapse vault-search` can filter both together.

Resolve the prefix as the `synapse-vault` skill's "The project prefix" says (a design note asks the user when none is found), and take the `note_id` from its "The next id".

The id lives only in frontmatter. The title, the `# ` heading and the filename are the plain topic, with no id and no project prefix.

## Workflow

The discussion is free-form, with no fixed order of steps. Create the note at the first substantive answer, and give its id and link when you do: `{note_id}, synapse://note/{note_id}`. Update it after every meaningful exchange; do not wait until the end.

Angles worth covering (skip the ones that do not apply):
- What problem are we solving, and why now?
- What is the chosen approach? For each real alternative, one line on why not.
- What are the hard constraints?
- What is risky, and what must be decided now rather than later?

### Write the note as settled understanding

**The note states what is true now. It is not a transcript of the discussion.** Write every section as if written fresh today, for a reader who was not in the conversation. Never write phrases like "corrected during discussion", "the user pointed out", "originally X, now Y" or "investigation showed".

- `## Problem`, `## Constraints` and `## Open Questions` hold direct, current statements only.
- `## Approach` and `### Alternatives considered` may record a rejected alternative, because it is useful later. State it as a fact about the solution: "X fails because Y." Do not describe how the discussion found it.

**Prune `## Open Questions` every time you touch the note.** The section holds only questions that are still open. When a question is answered, delete its bullet. If the answer matters, write it as a settled fact in `## Approach`, or in `### Alternatives considered` if it rejected an option. Never leave a "Resolved" or "Revised" bullet behind.

`## References` lists every `[[wikilink]]` used in the body, so a reader sees all of them in one place. Add a link to it every time you add a wikilink to the body.

### Concluding: Discussing, Ready or Reference

A note stays `Discussing` by default. Mark it `Ready` only when both of these hold:
- `## Approach` is complete and actionable. It has no hedges standing in for an open decision ("TBD", "leaning toward", "something like", "a plausible shape").
- No question left in `## Open Questions` blocks the work. A deferred question that synapse-task-note does not need answered is allowed; a blocking one is not.

Then:
- Both hold: set `Ready` and say "Design note ready: `designs/{project}/{Topic}.md` ({note_id}, synapse://note/{note_id}). Ask me to compile it into a task note whenever you want to implement it."
- There is nothing to build: set `Reference` and say "Design note concluded as Reference: `designs/{project}/{Topic}.md` ({note_id}, synapse://note/{note_id}). No task note needed."
- Anything else: it stays `Discussing`. This is the usual outcome and needs no apology.

If you are unsure which applies, ask the user.

The `## Status` line is the note's only lifecycle marker. A `Ready` or `Reference` note keeps that status; there is no closing or renaming step.

## Design Note Format

```
---
schema: vault-design-note/v1
title: "{Topic}"
project: "{prefix}"
note_id: "{prefix}-NNN"
created: "{now}"
updated: "{now}"
tags: ["{tag}"]
---

# {Topic}

## Status
Discussing

## Problem
{What we are solving, why it matters, why now}

## Approach
{The chosen approach}

### Alternatives considered
- {Option}: why not

## Constraints
{Hard constraints}

## Open Questions
- {A question that is still open}

## References
- [[Wikilink]] used above
```

- Quote frontmatter values as the template shows (the rule is in the `synapse-vault` skill's Frontmatter section).
- `{now}` is the output of `synapse now`, fetched once. Use the same value for `created` and `updated`. Never infer the time.
- Tags come only from the configured vocabulary (procedure in the `synapse-vault` skill). `tags` is required; an empty list `[]` is fine.
- The status value (`Discussing`, `Ready` or `Reference`) goes on the line directly under `## Status`, and the first bullet of `## Open Questions` directly under its heading, with no blank line between. The report `Status` (`synapse vault-search --report Status`) only recognizes them there.
- `### Alternatives considered`, `## Open Questions` and `## References` are optional. Leave out a section that would be empty. Never add a suffix to a heading (such as `## Open Questions (optional)`): the schema and the report `Status` match the exact heading text.
- There is no `## Notes` or changelog section.
- Do not write a `> Compiled task:` line. The synapse-task-note skill adds it under the `# ` heading when it compiles the note.

## Filename

`designs/{project}/{Topic}.md`, where `{project}` is the note's `project` value. The filename is the title with `/ : * ? " < > |` replaced by `-` and repeated whitespace collapsed. No slug, no timestamp, no number.

## Integration

- The synapse-task-note skill reads the matching `Ready` note as its only input.
- `synapse vault-search --report Status [--format json]` reports `Discussing` notes, `Ready` notes not yet compiled, and `Ready` notes with open questions. A vault may change `Status` by putting its own `Status.synapse` in the vault's `.synapse/reports/`, or write its own reports beside it there.

## Example

```
User: let's design "rollup direct storage"

Agent: [searches designs/ for existing matches; none found]

       What are we designing?

User: Replacing the AggregatingMergeTree rollup resolution with direct-value storage.

Agent: [creates designs/{project}/Rollup direct storage.md, Status: Discussing]

       What's driving this over just tuning the current argMaxMerge query?
...
User: The resolution cost alone dominates the query, tuning won't fix that. Mark it ready.

Agent: Design note ready: designs/{project}/Rollup direct storage.md.
       Ask me to compile the task note whenever you're ready to implement.
```
