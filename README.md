# <img src="docs/logo.svg" width="28" height="28" alt=""> Synapse

[![tests](https://github.com/imunitic/synapse/actions/workflows/tests.yml/badge.svg)](https://github.com/imunitic/synapse/actions/workflows/tests.yml)

Memory for Claude Code, Codex CLI, and OpenCode: durable notes that outlive a session, a per-repo
code index so a codebase does not get re-explored from scratch every time, and a desktop app to work
with both. Four components. The app is the way in for most people; the other three are independent
enough that you can use one without the others:

- **Synapse Desktop** — the desktop app for macOS, Linux and Windows. It installs Synapse into
  Claude Code, Codex CLI and OpenCode, shows and edits the Vault, runs and inspects pipelines, and
  hosts the harness terminals. The app itself runs without anything else installed; installing
  Synapse into the harnesses needs Node and npm, and the harnesses themselves.
  See the [Synapse Desktop docs](docs/desktop/README.md).
- **Synapse Vault** — a folder of plain Markdown notes (frontmatter + wikilinks) holding research,
  decisions, project logs, design discussions. Cross-project by default. Synapse reads and writes it
  directly, with mandatory validation for notes that declare a shipped v1 schema and real
  search/graph/rename of its own — no extended store required (see
  [extended store](docs/synapse/synapse-extended-store.md) for the optional `git`-owned version
  control on top).
- **Code index** — a map of each checkout's areas: clusters of files, what each does, and its main
  symbols. One data file per `repo@branch` in the work directory, not in the Vault, kept current by
  the session hooks with no tokens spent except on short descriptions. Underneath it is the **Code
  Cache** — tags, refs and callers, no vault involved (`synapse callers` needs nothing else). See
  [`docs/synapse/synapse-graph.md`](docs/synapse/synapse-graph.md) and
  [`docs/synapse/synapse-code-cache.md`](docs/synapse/synapse-code-cache.md).
- **Synapse Tools** — the scripts, skills and hooks that build and maintain both.

Separately, **Synapse Pipeline** (`npm install -g @imunitic/synapse-pipeline`) is a program that
runs declarative agent pipelines — one non-interactive Claude Code, Codex CLI or OpenCode session
per step, with each result deciding the next step. It does not use the Vault or the code index and is
installed on its own; see [`docs/synapse/synapse-pipeline.md`](docs/synapse/synapse-pipeline.md).

This repository packages the **Tools**, plus the templates and config they need. It does not contain
your notes: the Vault's content is a separate sync concern (git, iCloud, Dropbox, manual copy —
your call).

## New machine setup

The easiest start is the app. Download Synapse Desktop for your platform from the
[GitHub Releases page](https://github.com/imunitic/synapse/releases), choose your vault on first
launch, and install Synapse into your harnesses from Settings, Integrations. That install runs
`npm install -g`, so it needs Node and npm, and the harnesses must already be installed.
[Getting started](docs/desktop/getting-started.md) walks through each step and the prerequisites.

To use the CLI alone, without the app, install it with npm instead — one package
(`@imunitic/synapse`), one setup command, three harnesses (Claude Code, Codex CLI, OpenCode):

```sh
npm install -g @imunitic/synapse
synapse-setup configure claude       # or: codex / opencode
```

`npm install` alone already puts the right compiled binaries (`synapse`, `synapse-hook`) on disk —
`@imunitic/synapse` depends on a per-platform package (`@imunitic/synapse-darwin-arm64` etc.) that
npm resolves automatically for the machine it's running on, so there's nothing to fetch or build
afterward. Building from source is only for contributing to Synapse itself; see [Dependencies](#dependencies).

> To run from a checkout instead of the published package (for contributing, or to test an
> unreleased change):
> ```sh
> git clone https://github.com/imunitic/synapse
> cd synapse/packages/synapse
> node bin/synapse-setup.cjs configure claude   # or: codex / opencode
> ```
> This needs the platform binaries built locally first (`just build`) and copied
> into `platforms/{platform}-{arch}/bin/` — see [Dependencies](#dependencies).

The default (no `SYNAPSE_VAULT_INTEGRATIONS` set at all) needs just a plain folder of
Markdown — nothing else installed anywhere.

1. Point Synapse at the vault — `synapse-setup configure claude` above already wrote a `synapse.conf`
   for you if none existed yet (`$XDG_CONFIG_HOME/synapse/synapse.conf` if you've adopted XDG config
   directories, else `~/.config/synapse/synapse.conf` if that directory already exists, else
   `~/.claude/synapse.conf`), with `SYNAPSE_VAULT_DIR` still pointing at a placeholder path. Edit that
   one line for your machine:
   ```sh
   SYNAPSE_VAULT_DIR="$HOME/path/to/your/vault"
   ```
   If a `synapse.conf` already existed anywhere in that same lookup order, it was left alone.
2. Restart Claude Code, or start a fresh session — `synapse-setup configure claude` already wired up
   the hooks, no script to re-run by hand.
3. Check the result:
   ```sh
   synapse doctor
   ```
   One line per precondition, and it exits non-zero if any of them is broken. Worth running
   even when everything seems fine, because almost every guard in the system is *silent* by
   design — a hook that errors is worse than one that quietly does nothing, so a half-installed
   machine looks exactly like a working one with nothing to say. `doctor` is the one place that
   speaks: a namespace whose recorded remote no longer matches, a hook registered twice (which makes
   it fire twice), and which of Claude Code, Codex and OpenCode are installed and have Synapse in
   them. `synapse doctor --format json` gives the same findings to a program.

Giving the vault its own git lifecycle — commit on every write, push/pull in the background — is
optional too; see [extended store](docs/synapse/synapse-extended-store.md).

**Using it:** the code index needs no command. The `SessionStart` hook builds or refreshes it and
injects its map; the first build in a repository runs in the background. The `synapse` binary
underneath isn't something you're expected to run by hand; its subcommands are documented in
[`docs/synapse/cli.md`](docs/synapse/cli.md) for whoever goes looking.

### Codex CLI and OpenCode

Synapse also runs under [Codex CLI](https://github.com/openai/codex) and
[OpenCode](https://opencode.ai) — same compiled `synapse`/`synapse-hook` binaries, same Vault, same
code index, adapted per harness rather than reimplemented, and the same `synapse-setup configure
<harness>` command shown above:

```sh
synapse-setup configure codex       # or: opencode
```

- **Hooks** — equivalents of `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `Stop`
  and `SessionEnd`, as far as the harness has them, registered in each harness's own hook
  mechanism (Codex: the global `~/.codex/hooks.json`; OpenCode: a plugin file copied to
  `~/.config/opencode/plugin/`). Merges into anything already there rather than overwriting it.
- **Skills** — the shared `packages/synapse/skills/` copied into each harness's own skill directory
  (`~/.codex/skills/`, `~/.config/opencode/skill/`), the same files Claude Code gets. A skill reads
  the request in plain words, so it takes no arguments or flags.

No manual step for either harness — both resolve the installed binary's path directly. Codex
additionally prompts to trust the newly-written hooks on its next session, approve that
interactively. Re-run `configure <harness>` any time to pick up a newer Synapse release or repair a
broken install; it's idempotent and safe to run repeatedly.

## Synapse Vault — the notes

- `packages/synapse/synapse-instructions.md` — the global memory-system instructions: when to write a note, where it
  goes, and the linking rules. Injected directly by the `SessionStart` hook every session (the same
  mechanism that injects `Index.md`), not via a `CLAUDE.md` `@import` line — `~/.claude/CLAUDE.md`
  stays entirely yours, untouched.
- `packages/synapse/synapse.conf.template` — path config; set `SYNAPSE_VAULT_DIR` per machine.
- `SYNAPSE_VAULT_INTEGRATIONS=git` — an optional integration (the default is plain `disk` alone) that
  Vault's own git lifecycle: commits every write, and pushes/pulls in the background once enough
  local commits pile up (`SYNAPSE_VAULT_PUSH_EVERY`, default 5). Choosing it is the opt-in; a Vault
  with no `.git` yet gets one initialized on first write.
- `synapse-hook session-start` — `SessionStart`: injects the Vault's index, or with a brain its
  pinned fragments instead, and, in a repository, refreshes the code index and injects its cluster map.
- `synapse-hook stop-nudge` — a turn-count-based `Stop` hook that nudges a "worth
  capturing?" check-in every 25 turns.
- `packages/synapse/skills/synapse-note/` — creates a plain or task note, lists tracked tasks and
  searches notes.
- `packages/synapse/skills/synapse-design-note/`, `packages/synapse/skills/synapse-task-note/` — a
  design-discussion → compiled-checklist pipeline, cross-project by default (lives in the Vault, not
  a repo's gitignored `docs/notes/`).
- `packages/synapse/skills/synapse-vault-tidy/` — one on-demand tidy pass over the Vault.
- `packages/synapse/skills/synapse-task/` — proactive task-status tracking.
- `packages/synapse/skills/synapse-vault/` — loadable knowledge rather than procedure: the
  vault-editing rules (pull-only apart from `Index.md`).

## Synapse Brain — what comes up by itself

A small memory beside the Vault, shared by all three harnesses. It holds short pieces of knowledge
with their source, and the hooks search it with every prompt and shell command, so that knowledge
reaches the agent without a search. A daily run that learns from past sessions with a model is off
until you turn it on, because it sends transcripts to the model and uses tokens. Turned on, it also
keeps where a topic stands up to date during a session. With
`synapse personality seed` you can also give the agents a character, which all sessions share and
which changes with what shows in them. See
[`docs/synapse/synapse-brain.md`](docs/synapse/synapse-brain.md) for what it does, what it records
and how to switch it off.

## Extended store

`DiskStore` — the default backend above — already has real search, link graph, and rename of its
own. An **extended store** is an optional decorator over it that layers its own behavior around the
operations it actually cares about, leaving the rest as plain delegation. `git` is the only one
shipped today: it owns the vault's own version control, committing on every write and pushing/
pulling in the background. See
[`docs/synapse/synapse-extended-store.md`](docs/synapse/synapse-extended-store.md) for setup and
what other extended stores would look like.

## Code index

A list of clusters per checkout, kept in `_code_index.json` in the work directory. A cluster is a
group of 8 to 40 files cut from the code by folder, with a name, its distinctive words, its entry
symbols and its related clusters, all computed from the code with no model. See
[`docs/synapse/synapse-graph.md`](docs/synapse/synapse-graph.md).

- `synapse index refresh` — brings the index up to date, in seconds and with no model.
- `synapse index show <cluster>` — what one cluster holds: its words, entry symbols, the clusters it
  uses, the files to read first, and its files.
- `synapse-hook session-start` — runs the refresh and injects the cluster map.
- `synapse-hook prompt-context` — starts a refresh in the background when the branch or `HEAD`
  moved; it injects nothing about the code.
- `synapse index lookup <path>`, `synapse index map`, `synapse callers <name>` — for when the map is
  not enough.
- `packages/synapse/skills/synapse-grammar/` — adds a tree-sitter grammar, namespace rule or
  dependency rule for a new language, run only when someone asks.

## Testing

```sh
just build                               # the three programs, into bin/
just test                                # AUnit: format round-trips, parsing, every unit
just prove                               # GNATprove on the SPARK units
just test-one "Synapse.Core.Arith"       # AUnit: one test, one package or a family of packages, by name
just acceptance                          # the CLI contract: real subprocesses, real git, and the shipped-text checks
just acceptance-one "<name>"             # the acceptance suite, narrowed the same way
just check                               # the full gate -- before pushing
```

**What to run when.** `just check` is the pre-push gate, not a per-commit ritual — running it
reflexively is a way of not thinking about what a change can break, and the thinking is the part that
catches things. Per commit, `just build && just test` covers a changed `.adb`/`.ads` file in a few
seconds; `just acceptance` is the honest answer whenever a change touches a command's output or is
broad enough that you are unsure. A change to prose in `docs/` or this README has no test to fail and
needs neither.

**One test, or a few.** `just test-one` and `just acceptance-one` take a filter. It is matched from
the start of a test's full name, `{test case name} : {routine name}`. So
`"Synapse.Core.Arith : Saturates at the top"` runs one test, `"Synapse.Core.Arith"` runs that
package's tests, and `"Synapse.Core.Note"` runs every package whose name starts with it. Acceptance
test cases have names like `Acceptance: usage and exit codes`. `just test-one --list` (or
`just acceptance-one --list`) prints every full name and runs nothing. Quote the filter, because
routine names contain spaces. A filter that runs no test fails, so a typo cannot pass as green. With
no argument, the runners read the filter from `SYNAPSE_TEST_FILTER`. A task note's checklist item
names its Ada tests as such a filter, for `just test-one` (or `just acceptance-one`).

Two traps in that. Shipped instructions under `packages/synapse/` **look** like documentation and are
not: they install into the harnesses, and `Acceptance.Legacy_Commands_Tests` and `Acceptance.Lint_Tests` cover them — that is how a skill
telling Claude to run a nonexistent command got caught. And `docs/synapse/`'s `cli.md` plus the diagrams are *generated*, so a change
upstream of them needs `just fix`, not `just docs-check`.

The AUnit suite lives in `tests/unit` and runs on Linux and macOS in CI. The acceptance suite spawns
the built programs against a throwaway `$HOME`, git repo and Vault built fresh per test — nothing
touches your real `~/.claude` or Vault, and tests share no state. It lives in `tests/acceptance`, an
Alire crate of its own, and runs on Linux in CI (`.github/workflows/tests.yml`).

The generated artefacts (each project's `cli.md`, the Mermaid diagrams under `docs/synapse/diagrams/`)
are each verified by running their generator's `--check` mode, so an edit that was never regenerated fails a
test instead of shipping something confidently wrong.

`packages/synapse/skills/*/SKILL.md` files are natural-language procedures, so no test
executes them — but `Acceptance.Legacy_Commands_Tests` does check the one thing about them
that is mechanically true or false: **every command they tell Claude to run has to exist.** It
cross-checks each `` `synapse <sub>` `` against the binary's own `--help`, and applies the same rule
to the text the hooks inject. That guard exists because an earlier rewrite left three deleted
wrappers in the per-turn nudge and a never-existing command in a skill's table, with the whole suite
green.

The shape of every shipped skill is checked by `just npm-check`, which runs the
[Agent Skills](https://agentskills.io/specification) reference validator
(`ci/validate-skills.sh`) and a check that the frontmatter values are valid YAML.

## Dependencies

For using it day to day: npm itself (the compiled binaries ship as ordinary per-platform
optionalDependencies, `npm install` fetches and verifies them the same way it does any other
package, no separate fetch script or `tar` step involved) and whichever harness's own CLI (`claude`,
`codex`, or `opencode`). The default backend (no `SYNAPSE_VAULT_INTEGRATIONS`, or unset) needs nothing
else at all. Opting into the [`git` extended store](docs/synapse/synapse-extended-store.md) needs
`git` on `PATH` — never a hard requirement, since it's opt-in. Node itself is assumed, the same way
it already is for every harness here — `synapse-setup` and the shipped hooks
(`resolve-binaries.cjs`) run on it directly, no `jq` of its own. Nothing to build, nothing to
install by hand — see "New machine setup".

For contributing to Synapse itself: [Alire](https://alire.ada.dev) (`alr`), which fetches GNAT,
gprbuild, AUnit and GNATprove on first use; [just](https://just.systems) as the task runner; a C compiler for the
code index's tree-sitter acceleration (grammars are native libraries, built on first use); Node (for
`npx`) to re-render the diagrams; and Python 3.11 or later for the skill validator, which
`just npm-check` downloads on its first run. Everything except Alire and just degrades gracefully if
missing, apart from the checks that run on it.

The `tree-sitter` CLI is not needed: libtree-sitter is vendored and linked into the binary, and the
grammar's own `queries/tags.scm` is run in-process.

## License

MIT — see [LICENSE](LICENSE).
