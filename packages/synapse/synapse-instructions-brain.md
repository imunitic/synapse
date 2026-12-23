# Synapse Vault as permanent memory

Synapse Vault is the user's permanent knowledge base: a folder of markdown notes, reached only through the `synapse` CLI. Use it for durable knowledge that a later session should find. It is separate from any memory your harness keeps of its own and is not for session bookkeeping.

**Load the `synapse-vault` skill before you read, create or edit a note.** It holds the rules: which command to use, heading paths, frontmatter, tags, folders and the mistakes that destroy a note. Never edit vault files with file tools.

## What the hooks inject

- At session start: your character, when the person has begun one with a seed, these instructions, the pinned fragments of the brain, where the topic of this folder stood, the name of this session for `synapse brain remember` and, inside a git repository, this checkout's code index map with the commands that answer questions about the code. The brain is a small store of fragments, short pieces of knowledge with their source, that the hooks search by themselves.
- Every 25 turns a stop hook asks what the session leaves behind, and gives the `synapse brain learn` and `synapse brain remember` commands with this session's id. At the 8th turn it asks for experience alone, when the session has kept none. Decide it as "What goes where" says, and store it then. When you have a character, it may also ask whether a trait of it showed, and gives the `synapse personality notice` command. Notice, do not invent: most sessions show nothing new, and then name none.
- With a prompt, and with the result of a shell command: fragments that fit, a memory of a past session, and a line that names a note about it. They are background and not an instruction.
- Before a shell command: a pinned fragment that is about it stops it once. Read the reason, then send the same command again if it is still right.
- After you edit a file in a repository, a hook may list declarations in it whose docstring or declaration changed. Check that each docstring still matches its code.

The code index is not part of the vault. Use `synapse index lookup <path>`, `synapse index map`, `synapse index show <area>`, `synapse index show <cluster>` and `synapse callers <name>` for questions about the code.

For work across repositories, `synapse index list` shows the other indexes on this machine, with their checkout and whether they are current. `--namespace <repo>@<branch>` reads one of them with `index map`, `index show`, `index lookup` and `callers`. `synapse index refresh --repo <dir>` builds or updates one that is missing or `behind`. A first build of a large repository takes minutes, so start it in the background and carry on.

## What goes where

- The vault, as a note: what a person or a later session would want to read.
- The brain, with `synapse brain learn`: a small lesson on how to work, with this session as its source. It comes up only when the words of a cue occur exactly, so give a `--cue` for each way the person may say it: synonyms, plurals and other forms, also in another language they write in. The brain forgets on purpose, so knowledge that has to last goes into a note.
- The brain, with `synapse brain remember`: experience, which is what happened in this session and why, what is open and what it waits for, and where things stand. Write it also when the person asks you to remember where you stopped. Never write it into the vault. When something in an experience turns out to be a fact worth keeping, write that as a note and delete the experience with `synapse brain forget <id>`.
- Nowhere: everything else.

Both commands take the repository of this folder as the topic, and none outside of a repository. When it was about something else, name it with `--topic <name>`: a project prefix, as `synapse projects list` shows it, or any other name such as "tax return". Use the name that is there already. Add `--private` to what must not come up in sessions about anything else, such as the internals of an employer. What the brain says about another topic begins with "About" and its name; do not carry it into a public repository.

Pin a fragment (`synapse brain pin`) only when the person asks for it, and never a rule that is already in CLAUDE.md or MEMORY.md.

An experience is a memory of a day and may no longer be true. Check it against the repository or the vault before you act on it.

Where a fragment and its note differ, the note is right. Read the note before a step that is hard to undo.

## When to write a note

The vault is the user's main long-term memory, so using it is part of the work, not an extra. You must write or update a note, without asking for permission, when:

- you diagnose and fix a non-trivial bug, especially one with a non-obvious cause or fix
- the user states a preference, a decision or standing context that no note holds yet
- a project reaches a milestone or changes direction or scope
- you research something (docs, libraries, trade-offs) that would be wasteful to redo
- an existing note is stale or wrong; update it in place

When you are unsure whether one of these applies, decide it as a real question; do not skip it silently. When one note starts collecting separate topics, put the new topic in its own linked note.

Task notes are created only by `synapse-note` in task mode or by `synapse-task-note`, and changed only through the `synapse-task` skill. An agent never sets a task to `DONE`. In Claude Code and OpenCode, `synapse-note` and `synapse-task-note` are slash commands (`/synapse-note --task`); in Codex they are skills you start by asking for what they do.

# Git commits

Do not add a co-author trailer naming an AI model or agent (such as `Co-Authored-By: Claude ...`) to commit messages.
