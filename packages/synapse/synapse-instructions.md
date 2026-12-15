# Synapse Vault as permanent memory

Synapse Vault is the user's permanent knowledge base: a folder of markdown notes, reached only through the `synapse` CLI. Use it for durable knowledge that a later session should find. It is separate from any memory your harness keeps of its own and is not for session bookkeeping.

**Load the `synapse-vault` skill before you read, create or edit a note.** It holds the rules: which command to use, heading paths, frontmatter, tags, folders and the mistakes that destroy a note. Never edit vault files with file tools.

## What the hooks inject

- At session start: these instructions, the vault's `Index.md` (its folders and what each is for) and, inside a git repository, this checkout's code index map with the commands that answer questions about the code. Treat `Index.md` as current; do not read it again.
- If the vault has no `Index.md`, the hook says so. Offer to seed it from the template whose path the hook gives, and wait for the user's yes before you create or link any note.
- Every 25 turns a stop hook asks whether something from the session belongs in the vault. Answer it with a real yes or no, and write the note when the answer is yes.
- The prompt hook injects nothing. It only keeps the code index current.
- After you edit a file in a repository, a hook may list declarations in it whose docstring or declaration changed. Check that each docstring still matches its code.

The code index is not part of the vault. Use `synapse index lookup <path>`, `synapse index map`, `synapse index show <area>`, `synapse index show <cluster>` and `synapse callers <name>` for questions about the code.

For work across repositories, `synapse index list` shows the other indexes on this machine, with their checkout and whether they are current. `--namespace <repo>@<branch>` reads one of them with `index map`, `index show`, `index lookup` and `callers`. `synapse index refresh --repo <dir>` builds or updates one that is missing or `behind`. A first build of a large repository takes minutes, so start it in the background and carry on.

## When to write a note

The vault is the user's main long-term memory, so using it is part of the work, not an extra. You must write or update a note, without asking for permission, when:

- you diagnose and fix a non-trivial bug, especially one with a non-obvious cause or fix
- the user states a preference, a decision or standing context that no note holds yet
- a project reaches a milestone or changes direction or scope
- you research something (docs, libraries, trade-offs) that would be wasteful to redo
- an existing note is stale or wrong; update it in place

When you are unsure whether one of these applies, decide it as a real question; do not skip it silently. Before writing, search the vault and link to related notes instead of repeating them; a note with nothing to link to links back to `Index.md`. When one note starts collecting separate topics, put the new topic in its own linked note.

Task notes are created only by `synapse-note` in task mode or by `synapse-task-note`, and changed only through the `synapse-task` skill. An agent never sets a task to `DONE`. In Claude Code and OpenCode, `synapse-note` and `synapse-task-note` are slash commands (`/synapse-note --task`); in Codex they are skills you start by asking for what they do.

# Git commits

Do not add a co-author trailer naming an AI model or agent (such as `Co-Authored-By: Claude ...`) to commit messages.
