# How the Vault is built

The hooks and the storage behind [the Vault](../user/the-vault.md). The commands and settings are in [Synapse Vault](../cli/synapse-vault.md).

![Synapse Vault overview](../diagrams/synapse-vault-overview.png)

## Hooks

Nothing here runs on a schedule; a session event triggers everything.

| Hook | Fires | What it does |
|---|---|---|
| `synapse-hook session-start` | `SessionStart` | Injects the vault's top-level `Index.md`, so its contents are known from the first turn. With a [brain](../user/the-brain.md) it injects the brain's pinned fragments, where the work on the project stands and one line on how to search instead, and the `synapse-vault` skill reads `Index.md` when a note is written. In a repository it also refreshes the code index and injects its area map, which needs no vault (see [the code graph](../cli/synapse-graph.md#how-agents-use-it)). It also spawns a detached vault pull (`synapse-hook vault-pull`), which does nothing unless the backend is `git`. |
| `synapse-hook stop-nudge` | `Stop`, every 25 turns | Asks whether anything in this stretch belongs in the vault and was not written down, because a periodic prompt is more reliable than recall. With a [brain](../user/the-brain.md) it asks about more, at more turns: see [what the hooks do](brain.md#what-the-hooks-do). |

## The standing instruction

`packages/synapse/synapse-instructions.md` holds the instructions on when to write notes. `synapse-hook session-start` injects it into every session's context, in Claude Code, Codex and OpenCode alike. The hook reads `$CLAUDE_PLUGIN_ROOT/synapse-instructions.md` when running as a Claude Code plugin, or `$SYNAPSE_CONTENT_ROOT/synapse-instructions.md` when installed via npm (`synapse-setup configure <harness>` sets it), falling back to a path resolved relative to its own binary. A package may ship the file as `synapse-claude.md`, which the hook reads when the first name is missing. A session with a brain gets `synapse-instructions-brain.md` from the same place instead. `~/.claude/CLAUDE.md` is never touched: nothing is shipped into the user's own file.

## The store

![An extended store wraps mandatory schema validation and DiskStore: read, list, search and the link graph pass straight through, while write and rename additionally commit under git](../diagrams/synapse-extended-store.png)

Notes are plain Markdown files, persisted by `DiskStore`, the one real backend behind `ports.Store`
(`SYNAPSE_VAULT_INTEGRATIONS` unset). It needs no external dependency. Its `search` ranks by rarity
(word document frequency measured against the vault, weighted by a distinctiveness score). Its link
graph (the `vault-backlinks` family of commands) resolves wikilinks case-insensitively and logs an
ambiguous match rather than guessing, and its rename (`vault-rename`) rewrites every referring
wikilink.

The hooks and the `synapse` CLI's `vault-*` subcommands, which the skills use to reach the vault, go
through `Store`, `LinkGraph`, `Renamer` and `Deleter`, so none of them depends on the configured
backend. `Adapters.Store_Resolve` is the one place that builds the stack.

An **extended store** is a decorator over `SchemaValidationStore -> DiskStore`: it overrides only the
operations it changes, passes the rest through, and is enabled by its name in
[`SYNAPSE_VAULT_INTEGRATIONS`](../cli/synapse-vault.md#version-control-synapse_vault_integrationsgit).
With `SYNAPSE_VAULT_ONLY_NOTE` set to a note, an outermost restriction refuses to change any other.

## SchemaValidationStore

The mandatory boundary — not something `SYNAPSE_VAULT_INTEGRATIONS` names, layers, or can disable.
Every resolved chain places it immediately outside `DiskStore`, so any configured integration wraps
it rather than the other way around: a rejected write never reaches disk, and never reaches an
outer integration's own side effects either (`GitStore` has nothing to commit if the write it
delegated to never landed). `read`/`list`/`search` are pure pass-throughs; only `write` does
anything.

A note with no `schema:` frontmatter field passes straight through unchanged — a legacy note.
Once a note declares one, every write to it goes through:

1. **Classify the write** as `create` (no existing note at this path), `migration` (the schema id
   changed from what's on disk), or `update` (unchanged) — the mode gates which checks run below.
   An `update` never lists or scans the vault at all; only `create`/`migration` do.
2. **Refresh `updated`** to the current local timestamp, at this boundary, before validation runs —
   so no caller above it has to pre-read a note just to own that timestamp.
3. **Resolve and parse the schema** (`${SYNAPSE_CONTENT_ROOT}/schema/{schema_id}.synapse`) — a resolve
   or parse failure rejects the write with the error named.
4. **Check for a duplicate identity value** elsewhere in the vault, `create`/`migration` only — the
   schema's own `unique` declaration names which frontmatter field has to be one-of-a-kind.
5. **Validate the candidate** against the schema: required frontmatter, filename/title/H1 equality,
   the note kind's Markdown outline, configured project/tag vocabularies, and immutable
   creation/identity fields.

Any failure returns a 422-shaped `WriteResult` (`accepted: false`, `status: 422`, the validation
message as `body`) — the candidate never reaches `inner.write()`. Only a fully validated write
proceeds to whatever the resolved chain's inner store actually is.

![SchemaValidationStore.write: classify create/update/migration, refresh the updated timestamp, resolve and validate against the schema, reject with a 422-shaped result on any failure, or delegate to the inner store on success](../diagrams/synapse-schema-validation-write.png)

## GitStore

The one shipped integration, `git`. It wraps `SchemaValidationStore` and owns the vault's git
lifecycle. `read`/`list`/`search` are delegations and the link graph is the disk store's; only
`write`, the renamer and the deleter do anything git-specific. A vault without `git` in its configured
integrations never touches git, even with a `.git` directory in the vault folder.

**The lock.** A command that changes a note takes the sync lock before it reads the note and gives it
back after the commit, so what is written is always what was read and the change to it. It waits up
to ten seconds. When it does not get the lock, it changes nothing, says so and exits with 1. The lock
is only ever held for work on this machine and never for the network, so the wait is short.

**`write`** delegates to `inner.write()` first. A rejection (from `SchemaValidationStore`, in
practice) comes back untouched — there is nothing to commit. On acceptance:

1. `ensureRepo` initializes a repo on the vault's first write — a vault with no `.git` yet gets one,
   and a vault with no remote configured just gets local-only versioned history.
2. The command holds the lock already, so the commit is made at once. A caller of the store that does
   not hold it tries once, without waiting, and leaves its commit to the next operation when somebody
   else has the lock.
3. `commitIfDirty` commits whatever changed. If enough local commits have then
   piled up ahead of upstream (`SYNAPSE_VAULT_PUSH_EVERY`, default 5, counted in commits), a
   detached Pusher process is spawned (`argv[0] vault-git-pusher {vault}`) — never inline, since a
   network push has no business sitting on a write's critical path.

**The renamer and the deleter (`GitRenamer`, `GitDeleter`)** delegate to `DiskRenamer` and
`DiskDeleter`, then commit under
the same lock as `write` — no separate push-threshold check here, since a rename
landing between two writes still gets swept up by whichever side's own commit count crosses the
threshold first.

**The detached Pusher (`runPusher`)** takes a second lock, which only pushers and the pull at the
start of a session use, so that one of them at a time is on the network and nobody who writes waits
for it. It fetches, which changes no file of the vault. Only when there is something new it takes the
sync lock, commits what is there and rebases, aborting on conflict. Then it pushes. It never uses
git's autostash: that resets files with uncommitted changes for a moment, and a write at that moment
would be lost.

![Commit under the sync lock on a write, then fetch, rebase and push from a detached process](../diagrams/synapse-vault-git-sync.png)

![GitStore.write: delegate to the inner store, then on acceptance ensure the repo, commit under the lock the command holds, and spawn a detached push once the commit threshold is crossed](../diagrams/synapse-gitstore-write.png)
