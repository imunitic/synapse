---
name: synapse-vault-tidy
description: "One on-demand tidy pass over Synapse Vault: recategorization and note-health findings as a single proposal. Use when the user asks to tidy the vault or check its health, such as to find orphaned or duplicate notes."
---

# Synapse Vault Tidy: recategorization proposals and note-health fixes

One pass over the vault's category folders (the folders `Index.md` lists, such as `inbox/`, `research/` and `scratchpad/`). It finds what a person would otherwise have to notice by hand: a note in the wrong folder, notes that share enough to deserve their own folder, a folder nobody uses any more, broken links, notes nothing links to, and duplicate titles. It fills missing `title` and `created` fields directly and writes everything else as one proposal note for the vault owner. It runs only when asked.

Out of scope: `designs/` and `tasks/` (`synapse vault-search --report Status` shows the gaps there), `Index.md` and a vault-root `README.md`.

## When this runs

Run this when the user asks to tidy the vault or check its health ("tidy the vault", "find orphaned or duplicate notes"), or names this skill.

## Prerequisites

The `synapse` CLI must be on `PATH` with a vault configured. Reach the vault only through `synapse` commands (see the `synapse-vault` skill). The one exception is Step 3's history check, a plain `git log` against the vault's own git repository, and reading file times with `stat` in Steps 2 and 4. If a link command (`vault-backlinks`, `vault-links`, `vault-unresolved`, `vault-orphans`, `vault-deadends`) fails, stop and report it.

## Step 1: Inventory

Read every note in scope once. Later steps reuse this inventory and do not read notes again.

Run `synapse vault-search --fields frontmatter,tags,content` with this filter on stdin:

```
{"and": [
  {"!": [{"glob": ["designs/*", {"var": "path"}]}]},
  {"!": [{"glob": ["tasks/*", {"var": "path"}]}]},
  {"!=": [{"var": "path"}, "Index.md"]},
  {"!=": [{"var": "path"}, "README.md"]}
]}
```

Each row gives a note's path, frontmatter, tags and content.

Then run `synapse vault-orphans`, `synapse vault-deadends` and `synapse vault-unresolved` once each, for the whole vault. For each note in scope, also run `synapse vault-backlinks <path>` and `synapse vault-links <path>`; Step 4 needs which folders a note's links point to.

Steps 2 to 4 work only on paths, frontmatter, tags and links. Step 5 is the first step that reads note bodies, and only for the candidates Step 4 found.

File times are not a `vault-search` field. When Step 2 or Step 4 needs one, read it with `stat` on the note's file under `SYNAPSE_VAULT_DIR`.

## Step 2: Fill missing frontmatter (applied directly)

These two fixes have exactly one correct answer, so apply them without asking:

- Missing `title`: the filename without `.md`.
- Missing `created`: the file's modification time, written in the format `synapse now` prints (RFC3339 with a numeric offset).

Apply each with `synapse frontmatter set <path> <key> <value>`, which writes only that field. A title that contains a comma would become a list that way; write it with `printf '%s' "{title}" | synapse vault-patch <path> --frontmatter title` instead.

## Step 3: Note-health findings (reported, not fixed)

Each of these needs a judgment about intent, so it goes into the proposal instead of being fixed:

- **Broken links**: every `vault-unresolved` row whose source note is in scope. If the vault has a git repository (`{vault}/.git` exists), find out why the link is broken. If git is missing or fails, report the link without a reason.
  - `git -C {vault} log --all --diff-filter=A --name-only --pretty=format: -- "**/{target}.md"`: a hit means a note with that title existed once. Report "used to be a note: find its new name, or it was deleted".
  - No hit: run `git -C {vault} log --all -p -S"[[{target}]]" -- .` and look at the earliest match. If the link first appears in a new file, report "born broken: never pointed at a real note; probably meant as plain text or an external reference".
  - Neither check gives a reason: report the target alone.
- **Orphaned notes**: notes in scope that appear in both `vault-orphans` (no backlinks) and `vault-deadends` (no outgoing links).
- **Duplicate titles**: group notes by title, lowercased, trimmed and with whitespace collapsed. Every group with two or more notes is a finding. Titles that are only similar are Step 5's call.

## Step 4: Recategorization signals

Mechanical checks on the inventory, without reading note bodies:

- **Weak folder fit**: a note that is not an orphan, shares no tag with any other note in its folder, and has fewer than half of its links and backlinks pointing into that folder.
- **Uncovered cluster**: a tag or keyword held by three or more notes in two or more folders, with no top-level folder in `Index.md` named for it.
- **Stale folder**: a top-level folder in scope whose newest note was last modified more than 90 days ago. It is a candidate for merging into another folder.

## Step 5: Recategorization judgment

For each Step 4 candidate, read the content of the notes involved and decide:

- Weak-fit note: does it belong in another existing folder, or is it fine where it is and only short on tags and links?
- Cluster: is it a real new category, or a coincidental shared keyword?
- Stale folder: has it stopped being useful, or is it a narrow folder that is still in use?

Do not move notes or create folders. Each conclusion becomes one line in the proposal.

## Step 6: Write the proposal

If Steps 3 to 5 found nothing, do not write a note; say so in the report.

Otherwise create one plain note, `inbox/Vault tidy — {YYYY-MM-DD}.md`, with today's date from `synapse now`. Create it the way the `synapse-note` skill creates a plain note: its `note_id`, tags and time come from that skill's steps, and it is written with `synapse vault-write`. If `Index.md` has no `inbox/` section, add one in the same step. Leave out a section that has no findings.

```
---
schema: vault-note/v1
title: "Vault tidy — {YYYY-MM-DD}"
note_id: "{id}"
created: "{now}"
updated: "{now}"
tags: [{tags, or empty}]
---

# Vault tidy — {YYYY-MM-DD}

## Summary

{number of recategorization proposals and note-health findings, in one or two sentences}

## Recategorization

- {note or cluster}: {proposed move, new folder or merge}, because {reasoning}

## Note health

- Broken link in [[{note}]]: {target} ({"used to be a note" or "born broken", when Step 3 found a reason})
- Orphaned: [[{note}]]
- Possible duplicate: [[{note A}]] / [[{note B}]]
```

Do not edit `Index.md` beyond adding the `inbox/` section. Creating or renaming a folder is the vault owner's decision.

## Step 7: Report

Reply with a short summary:

- How many frontmatter fields Step 2 filled, with the note names.
- How many recategorization proposals and note-health findings went into the proposal, with a link to it.
- If nothing was found: "The vault is in good shape: nothing to fix or propose."

## Constraints

- Never move, edit or reorganize anything in `designs/` or `tasks/`, and never touch `Index.md` (except the `inbox/` section) or a vault-root `README.md`.
- Never move a note or create a folder. Recategorization is a proposal only.
- Step 2's frontmatter fills are the only fixes applied directly. Broken links, orphans and duplicates are proposals.
- Run only when asked. Nothing schedules this skill, though the user may set up a schedule that runs it.
