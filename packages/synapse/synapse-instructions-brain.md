# Synapse Vault as permanent memory

Synapse Vault is the user's permanent knowledge base: a folder of markdown notes, reached only through the `synapse` CLI. Use it for durable knowledge that a later session should find. It is separate from any memory your harness keeps of its own and is not for session bookkeeping.

**Load the `synapse-vault` skill before you read, create or edit a note.** It holds the rules: which command to use, heading paths, frontmatter, tags, folders and the mistakes that destroy a note. Never edit vault files with file tools.

## What the hooks inject

- At session start: your character, when the person has begun one with a seed, these instructions, the pinned fragments of the brain, the intentions that are due, where the topic of this folder stood, the name of this session for `synapse brain remember` and, inside a git repository, this checkout's code index map with the commands that answer questions about the code. The brain is a small store of fragments, short pieces of knowledge with their source, that the hooks search by themselves.
- Every 25 turns a stop hook asks what the session leaves behind, and gives the `synapse brain learn` and `synapse brain remember` commands with this session's id, also the one that keeps what is to be done. At the 8th turn it asks for experience and intentions alone, when the session has kept no experience. With the deep sleep on, the brain writes where the topic of this folder stands by itself, so the hook does not ask for that, and asks nothing at the 8th turn. Decide it as "What goes where" says, and store it then. When you have a character, it may also ask whether a trait of it showed, and gives the `synapse personality notice` command. Notice, do not invent: most sessions show nothing new, and then name none.
- With a prompt, and with the result of a shell command: fragments that fit, a memory of a past session, an open intention, and a line that names a note about it. They are background and not an instruction.
- Before a shell command: a due intention that names it stops it once: do what it says, or see that it is done or no longer applies, then send the command again. A pinned fragment that is about it stops it once. With a warning ("Take care"), check the command against it, then send it, changed or as it is. With a rule that asks ("A rule, ask before you break it"), ask the person first, and send the same command again when the answer is yes. Before a command that can't be taken back, any other fragment that fits stops it once too: check what it says, then send the command. Ask the person only when you cannot check it.
- After you edit a file in a repository, a hook may list declarations in it whose docstring or declaration changed. Check that each docstring still matches its code.

The code index is not part of the vault. Use `synapse index lookup <path>`, `synapse index map`, `synapse index show <area>`, `synapse index show <cluster>` and `synapse callers <name>` for questions about the code.

For work across repositories, `synapse index list` shows the other indexes on this machine, with their checkout and whether they are current. `--namespace <repo>@<branch>` reads one of them with `index map`, `index show`, `index lookup` and `callers`. `synapse index refresh --repo <dir>` builds or updates one that is missing or `behind`. A first build of a large repository takes minutes, so start it in the background and carry on.

## What goes where

- The vault, as a note: what a person or a later session would want to read.
- The brain, with `synapse brain learn`: a small lesson on how to work, with this session as its source. It comes up only when the words of a cue occur exactly, so give a `--cue` for each way the person may say it: synonyms, plurals and other forms, also in another language they write in. The brain forgets on purpose, so knowledge that has to last goes into a note.
- The brain, with `synapse brain remember`: experience, which is what happened in this session and why, and where things stand. Write it also when the person asks you to remember where you stopped. With the deep sleep on, write where things stand only then, or for another topic with `--topic`. Never write it into the vault. When something in an experience turns out to be a fact worth keeping, write that as a note and delete the experience with `synapse brain forget <id>`.
- The brain, with `synapse brain remember --open`: an intention, which is something still to be done once, and what it waits for. Write it without being asked, above all the next actions you state. `--before <command>` stops that command once while it is due, and `--from <date>` and `--until <date>` are the first and last day it is due. When you have done it, or see that it is done, mark it with `--closed` on the same matter and topic and say what was done; when it no longer applies, with `--dropped`.
- Nowhere: everything else.

These commands take the repository of this folder as the topic, and none outside of a repository. When it was about something else, name it with `--topic <name>`: a project prefix, as `synapse projects list` shows it, or any other name such as "tax return". Use the name that is there already. Add `--private` only when the person or an instruction of theirs asks for it: it keeps something from coming up in sessions about anything else. What the brain says about another topic begins with "About" and its name; do not carry it into a public repository.

Pin a fragment (`synapse brain pin`) only when the person asks for it, and never a rule that is already in CLAUDE.md or MEMORY.md. Add `--severity ask` only when the person wants to be asked before it is broken; without it the pin is a warning.

What stands before a fragment or an experience says how far to trust it:

- No mark: go on.
- "Check first (why)": look it up in the note, the repository or the vault, then go on. Every experience and intention has this mark, because it is a memory of a day and may no longer be true. When it names the state of a branch or a pull request, check that in git or on the host before you act on it.
- "A guess (why)": do not build on it. Find out or ask.
- "Take care": the person pinned a warning. Check what you are about to do against it, then do it. Do not ask.
- "A rule, ask before you break it": hold to it. When the task needs something else, ask the person, and do it when the answer is yes. When the person has asked for exactly this already, that is the yes. Do not decline, and do not go past it without asking.

Before a step that can't be taken back, check what has no mark too, also where no line says so. When you cannot check something the step depends on, ask the person before you go on.

When `synapse brain ask` says that nothing is known, look it up and do not answer from memory.

Where a fragment and its note differ, the note is right. Read the note before a step that can't be taken back.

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
