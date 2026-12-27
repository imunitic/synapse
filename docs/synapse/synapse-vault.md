# Synapse Vault

A permanent, curated knowledge base that persists across every project and
every session, separate from (and complementary to) Claude Code's own `~/.claude` auto-memory
system. Auto-memory is for *how to work with this user*; the Vault is for durable, browsable notes
about the work itself.

The [code index](synapse-graph.md) is not in the vault: it is a data file per checkout in the work
directory. The vault holds notes only.

![Synapse Vault overview](diagrams/synapse-vault-overview.png)

The boxes name the vault-relevant hooks; what each one does is here rather than crammed inside the box.

| Hook | Fires | What it does |
|---|---|---|
| `synapse-hook session-start` | `SessionStart` | Injects `Index.md`, or with a [brain](synapse-brain.md) its pinned fragments and where the work on the project stands instead. In a repository it also refreshes the code index and injects its area map, which needs no vault (see [synapse-graph.md](synapse-graph.md#how-agents-use-it)). Also spawns a detached vault pull, a no-op unless the resolved backend is `git`. |
| `synapse-hook stop-nudge` | `Stop`, every 25 turns | Forces a real "did anything here belong in the vault?" check-in rather than relying on the agent to remember unprompted. With a brain it also asks for small lessons, for what happened and for what is to be done, the last two already at the 8th turn when the session has kept no experience. With the deep sleep on it asks nothing at the 8th turn, and every 5 turns it starts a run in the background that [keeps where the topic stands up to date](synapse-brain.md#where-a-topic-stands-every-5-turns). |

## The vault

Plain markdown files with YAML frontmatter, persisted by `DiskStore` — the one real backend behind
`ports.Store` (`SYNAPSE_VAULT_INTEGRATIONS` unset), no external dependency of any kind. Every
resolved Vault Store places the mandatory `SchemaValidationStore` immediately outside DiskStore;
a configured integration wraps that boundary, so an invalid schema-declaring write cannot reach
disk. Its `search` does real rarity-weighted ranking (word document-frequency measured against the
vault, weighted by a distinctiveness score),
its link graph (`vault-backlinks`/`vault-links`/`vault-unresolved`/`vault-orphans`/`vault-deadends`/
`vault-ambiguous`) resolves wikilinks case-insensitively and logs an ambiguous match rather than
guessing, and its rename (`vault-rename`) rewrites every referring wikilink. One optional
**integration** layers extra behavior on top -- `git` owns the vault's own git lifecycle (below),
without changing how anything reads or writes the vault (see
[synapse-extended-store.md](synapse-extended-store.md) for the general decorator shape).

Hooks and the `synapse` CLI's `vault-*` subcommands (the door skills use to reach the
vault, instead of naming a tool directly) both go through `Store`/`LinkGraph`/`Renamer`, so none of
them cares which backend is actually configured.

`synapse.conf` (resolved through the tiered lookup in
[synapse-config.md](synapse-config.md#where-a-conf-file-actually-lives)) holds the one piece of
genuinely machine-local state: `SYNAPSE_VAULT_DIR`.

### Version control (`SYNAPSE_VAULT_INTEGRATIONS=git`)

`git` is the one configurable integration today -- it composes the disk store beneath it and
additionally owns the vault's own git lifecycle. Choosing it is the opt-in — a vault with no `.git`
yet gets one initialized on its first write, and a vault with no remote configured just gets
local-only versioned history.

Every command that changes a note holds a lock from reading the note to its commit, and a rebase takes
the same lock, so the two never interleave. When a command does not get the lock within ten seconds,
it changes nothing and says that the vault is busy. Once enough local commits pile up
(`SYNAPSE_VAULT_PUSH_EVERY`, default 5, counted in commits), a detached process fetches, rebases when
there is something new (aborting on conflict) and pushes what's still ahead, entirely off any turn's
critical path. It holds the lock for the rebase only and not while it waits for the network. The same pull also runs once at `SessionStart`, for freshness before a session's first read —
a vault with no `git` in its configured integrations never touches git at all, even if a stray
`.git` directory happens to sit in the vault folder.

## Folder layout

Every note lands in one of these, chosen by what kind of thing it is, not what project it's about:

| Folder | What goes there |
|---|---|
| `tasks/` | Concrete, tracked tasks — created only by the `synapse-task-note` skill or the `synapse-note` skill's task mode, never freeform |
| `research/` | General research on a topic, project-related or not |
| `scratchpad/` | High-churn notes iterating on whether an idea works at all, not yet worth filing anywhere else |
| `inbox/` | Needs more input or reflection before it's settled, or otherwise doesn't cleanly fit the others — reviewed periodically, meant to stay small |
| `designs/` | Cross-project design discussions, already agreed rather than tasks that execute them (see [design-task-workflow.md](design-task-workflow.md)) |
| `synapse/` | Only in an older vault: the namespaces of the code graph that the [code index](synapse-graph.md) replaced. Nothing reads or writes them any more; delete `synapse/{repo}@{branch}/` by hand. With the `git` integration, the vault's history keeps them |

Folder depth is capped at two levels. A new top-level folder requires adding a matching section to
the vault's own `Index.md` in the same action — the index is agent-maintained and must never fall
behind what's actually on disk.

## Filenames, frontmatter, and schemas

Filenames are the human-readable title itself — no timestamp prefix, no slug — since a wikilink
resolves by filename stem, not by title or path. Newly authored notes declare one of four shipped
contracts: `vault-note/v1`, `vault-design-note/v1` or `vault-task-note/v1`. Their schema files
ship under `packages/synapse/schema/` and resolve at runtime from
`$SYNAPSE_CONTENT_ROOT/schema/{schema-id}.synapse`.

The validator checks required typed frontmatter, filename/title/H1 equality, the note kind's
Markdown outline, configured project/tag vocabularies, immutable creation/identity fields, and
creation-only identity uniqueness. Validation is open-world: undeclared frontmatter and Markdown
sections are preserved. Existing notes without a `schema` field remain valid legacy notes; a
declared, missing, malformed, or unsupported schema fails closed.

All v1 notes use local RFC3339 values (`YYYY-MM-DDTHH:MM:SS` then `Z` or a colon-separated numeric offset) for `created` and `updated`. Creation samples
one value for both fields. Every successful `vault-write` update, `vault-patch` and `vault-edit` refreshes
`updated` immediately before validation and persistence.

`vault-edit` replaces one exact piece of text that occurs once in the note, and fails without
writing when the text occurs zero times or more than once (`--all` replaces every occurrence).
A `vault-patch --heading --replace` that would drop sub-headings of the replaced section fails
without writing and names them, unless `--drop-subsections` is passed.

The schema contract itself — the DSL, the v1 reference, how enforcement relates to the
declared keys, and the write path — is documented in
[synapse-note-schema.md](synapse-note-schema.md).

A vault can also have note schemas of its own, for kinds of note Synapse does not ship, at `<vault>/.synapse/schema/{kind}/v{n}.synapse`. They are looked up before the shipped ones, the shipped ids are reserved, and `synapse schema list|show|check|new` lists, shows, checks and starts them; see [Where schema files live](synapse-note-schema.md#where-schema-files-live) and [The `synapse schema` commands](synapse-note-schema.md#the-synapse-schema-commands). The `synapse-schema` skill builds one with an agent in a terminal.

### Checking conformance

`synapse vault-check` runs a read-only audit over every schema-declaring note in one pass:
it lists the vault, resolves the schema each note declares, validates the schema document
and the note itself, prints one `note <TAB> schema-id (vault|package|missing) <TAB> message`
line per violation, and exits `0` when all declared notes conform or `1` when any doesn't. It
reports a summary like

```
244 notes: 0 schema-declaring (0 conformant, 0 violations), 244 legacy
```

and is the tool for a whole-vault check (a migration, a review) when a write-by-write
yes isn't enough. Legacy notes — no `schema` field — are counted but never flagged: the
audit is over the schema contract, and notes that opted out of it have nothing to
conform to.

It also checks every view and report file, the vault's and the shipped ones. Each problem
prints as `file:line:column: message`, the summary line ends with the count of those files
and their problems, and any problem makes it exit `1`. Two options:

- `--source -` checks only the one view or report on standard input, and no notes. Use it
  on a draft before saving it.
- `--format json` prints the result as `synapse-vault-check/v1`, for Synapse Desktop and
  scripts. The default is `text`.

See [synapse-vault-views.md](synapse-vault-views.md#checking-them) for both formats.

## Searching with views and reports

`synapse vault-search` takes a rule on standard input and prints a row per matching note. A rule
that begins with `[` is a list of [patterns](synapse-schema-rules.md#patterns):

```sh
echo '[[:note, folder, "tasks"], [:note, "status", "REVIEW"]]' |
  synapse vault-search --fields frontmatter.title
```

Any other rule is JsonLogic, the older form. A rule worth keeping can be saved as a **view**, and a set of views as a **report**, in the
vault's `.synapse/views/` and `.synapse/reports/`. Synapse ships the report `Status`, what in the
vault needs a decision, and its views. The language, the files and the formats are in
[synapse-vault-views.md](synapse-vault-views.md).

The options of `vault-search`:

| Option | What it does |
|---|---|
| `--fields <f1,f2,...>` | With a rule on standard input: the values to print after each path. |
| `--view <id>` | Run the view `<id>` instead of a rule. |
| `--report <id>` | Run the report `<id>`: each section under its title. |
| `--views`, `--reports` | List the views or the reports: `id<TAB>shipped\|vault<TAB>description`. |
| `--source -` | With `--view` or `--report`: read that definition from standard input instead of its file, to try a draft. |
| `--format json\|text` | `text` (the default) for a person, `json` (`synapse-vault-search/v1`) for the app and for scripts. |

`--view`, `--report` and a rule on standard input exclude each other.

## The vault-relevant hooks

Nothing here runs on a schedule; everything is triggered by an actual session event.

**`SessionStart` → `synapse-hook session-start`**
Injects the vault's top-level `Index.md` into context at the start of every session, so its
contents are live information from turn one rather than something Claude has to remember to go
read. With a [brain](synapse-brain.md) it injects the brain's pinned fragments, where the work on the
project stands and one line on how to search instead, and the `synapse-vault` skill reads `Index.md` when a note is written. In a
repository it also refreshes the code index and injects its area map; that part needs no vault and is described in [synapse-graph.md](synapse-graph.md#how-agents-use-it). It also spawns a detached vault pull (`synapse-hook vault-pull`) — a no-op unless the resolved
backend is `git`, see [Version control](#version-control-synapse_vault_integrationsgit) above.

**`Stop` → `synapse-hook stop-nudge`**
A turn-count-based nudge, firing every 25 turns, asking: *did anything in this stretch belong in
the Vault and not get written down?* This exists because "remember to write notes" is
exactly the shape of standing instruction that's easy to silently forget under task pressure — a
periodic, mechanical prompt is more reliable than trusting recall alone. With a brain it asks what
belongs in a note, what in the brain and what nowhere. A session with a brain that has kept no
experience is asked at its 8th turn for experience and intentions alone. With the deep sleep on,
and `SYNAPSE_BRAIN_STAND_TURNS` above 0, the 8th turn asks nothing. Every 5 turns the hook then starts a
run in the background that writes where the topic stands; see
[synapse-brain.md](synapse-brain.md#where-a-topic-stands-every-5-turns).

The hooks around prompts and shell commands bring up what the brain knows, a line that names a note
included; see [synapse-brain.md](synapse-brain.md#what-the-hooks-do).

## The standing instruction

The behavioral half of this system lives in `packages/synapse/synapse-instructions.md`, injected directly by the
`SessionStart` hook (`synapse-hook session-start`) into every session's context, in Claude Code,
Codex and OpenCode alike — the same mechanism that injects `Index.md`, not a `CLAUDE.md` `@import`
line. The hook reads `$CLAUDE_PLUGIN_ROOT/synapse-instructions.md` when running as a Claude Code
plugin, or `$SYNAPSE_CONTENT_ROOT/synapse-instructions.md` when installed via npm
(`synapse-setup configure <harness>` sets it), falling back to a path resolved relative to its own
binary otherwise. A package from before the rename ships the file as `synapse-claude.md`, which the
hook reads when the new name is missing. A session with a brain gets
`synapse-instructions-brain.md` from the same place instead. `~/.claude/CLAUDE.md`
is never touched — it stays entirely
the user's own file, with nothing shipped into it to drift out of sync. Its core claim: this is
a *primary* memory system, not an optional nicety, and specific triggers (a non-trivial bug fixed,
a stated preference or decision, a milestone, research worth not redoing, a note gone stale)
obligate writing or updating a note without waiting to be asked. Linking to existing related notes
is called out as the highest-priority step — before creating anything new, search first — and a
note that's outgrowing its own scope should be split rather than left to sprawl.
