# How Synapse fits into a harness

Claude Code, Codex and OpenCode each get the same skills and call the same `synapse-hook` program. What
differs is where a harness keeps them and how it calls out.

What is particular to one harness is in a folder of its own: `harness/<name>/`, and `harness/<name>/` inside
`synapse_desktop/server/` and `synapse_desktop/src-tauri/src/`. Only the registry names a concrete harness:
`harness/registry/`, `server/harness/registry.ts` and `src/harness/mod.rs`. `ci/check-harness-boundaries.cjs`,
run by `just npm-check`, refuses a reference from anywhere else, tests aside, and from one harness to another.

## Installing

![synapse configure writes the skills and the hooks or the plugin into the folders of each harness](../diagrams/synapse-harness-install.png)

`synapse-setup configure <harness>` of the npm package runs `synapse configure <harness>`, which copies from
the package:

| Harness | Skills | Hooks |
|---|---|---|
| Claude Code | `~/.claude/skills` | `~/.claude/settings.json`, with `SYNAPSE_CONTENT_ROOT` |
| Codex | `~/.codex/skills` | `~/.codex/hooks.json` |
| OpenCode | `~/.config/opencode/skill` | the plugin `~/.config/opencode/plugin/synapse.js` |

A hooks file that holds more than Synapse's own is merged into, and a copy is kept beside it as `.bak`. A
manifest in each skills folder records what was written, so a skill that is no longer shipped is removed and
nothing else is touched. `synapse-pipeline configure <harness>` installs the skills of `synapse-pipeline` the
same way, and no hooks.

Each harness has an installer in `harness/<name>/core/`, picked by `harness/registry/`. It installs, says
whether Synapse is installed and which hook program is set up, and reports to `synapse doctor` a hook setup that is only half there, which is
checked for Claude Code. The copying and merging they share is in `synapse-adapters-installations`.

`synapse harness list` shows each harness: its program when that is on `PATH`, whether Synapse is installed in
it and the hook program its configuration names, which the installer reads. `--json` gives the same for a
program to read.

## Transcripts

Each harness has a transcript reader in `harness/<name>/core/`, picked by `harness/registry/`. It says where
a session's transcript is, the session's file or for OpenCode what `opencode session export` prints, and
parses it into turns. What every turn goes through, removing secrets and added text and cutting it to size,
is in `Synapse.Brain.Agents.Transcripts`.

## The Brain's model calls

The sleep and stand runs ask a model one question through the harness. Each harness has a caller in
`harness/<name>/core/`, picked by `harness/registry/`. It gives the command and its input, the variables the
session's environment needs, a command to run first (Codex lists its MCP servers, to switch each one off)
and what the output says. Building the reply, telling a quota from other failures and running the processes
are in `Synapse.Brain.Agents.Models`.

## Hooks

![A harness event runs synapse-hook, which reads the payload on standard input, reads the vault, the code index and the brain, and answers with context or a refusal](../diagrams/synapse-harness-hooks.png)

| `synapse-hook` | When | What it does |
|---|---|---|
| `session-start` | a session starts | Gives the vault's index, or what the Brain pins, and the code index map. |
| `prompt-context` | a prompt is sent | Gives what the Brain knows about it and refreshes a code index that fell behind. |
| `before-command` | before a shell command | Stops a command once when the Brain holds something about it. |
| `after-command` | after a shell command | Gives what the Brain knows about the result and records what was opened. |
| `staleness` | after an edit | Lists declarations whose docstring or declaration changed. |
| `stop-nudge` | a turn ends | Every 25 turns asks whether something belongs in the vault. |
| `session-end` | a session ends | Starts a nap of the Brain. |

A hook reads a JSON payload on standard input, `--harness` says who calls, and the answer is a
`hookSpecificOutput` object. Its exit code is 0 whatever goes wrong inside it, so a hook that fails never
interrupts a turn; only an unknown hook name is an error. `synapse-hook` links no parser, so that it starts
fast enough to run on every turn.

Each harness has a dialect in `harness/<name>/core/` that turns its payload into one record and writes the
answer. The hooks see only that record. The dialect is picked by `harness/registry/`, and a hook registered
without `--harness` reads the shapes of every harness.

Claude Code and Codex name their events in a hooks file, and OpenCode has no such file, so its plugin turns its
callbacks into the payloads below. The hooks files and the plugin are in `harness/<name>/assets/`;
`ci/copy-harness-assets.cjs` copies them into the npm package, as `packages/synapse/harness/<name>/`:

| OpenCode | Hook |
|---|---|
| a prompt is admitted | `session-start` once for a session, `prompt-context` |
| before a shell tool runs | `before-command`; a refusal is thrown as the tool's error |
| after a shell or edit tool | `after-command`, `staleness`; the text is added to the tool's result |
| a turn ended | `stop-nudge`; the text goes with the next prompt |
| the session was compacted | `session-start`; the text goes with the next prompt |

A subagent's payloads carry an `agent_id`, and the Brain stays out of it.

## Headless sessions

A step of a [pipeline](pipeline.md#runners) runs as one harness session, asked for like this:

| Harness | Command | Permissions | Result |
|---|---|---|---|
| Claude Code | `claude -p --output-format stream-json`, prompt on standard input | `--permission-mode auto`, or `bypassPermissions` | held to a schema with `--json-schema` |
| Codex | `codex exec --json`, prompt on standard input | `-s workspace-write`, or `danger-full-access` | checked by the engine |
| OpenCode | `opencode run --standalone --format json --auto`, prompt as an argument | `OPENCODE_CONFIG_CONTENT` denies folders outside | checked by the engine |

The step's `Model` and `Effort` become each harness's own flags. [Permissions](../cli/synapse-pipeline.md#permissions)
says what a level allows, and [Harness sessions](pipeline.md#harness-sessions) how a session is kept and
resumed. Each harness has a headless runner, an interactive runner and a declaration of the efforts it takes
in `harness/<name>/pipeline/`, picked by `harness/registry/`. The headless runner gives the command and reads
what the process came to; what those runners share is in `synapse-pipeline-harness_commands`. The interactive
runner, for an interactive step, gives the commands that start and reopen a session in a terminal and reads the
harness's transcript; its interface is in `synapse-pipeline-interactive_harnesses`.

Each harness also has a reader of the lines it writes there, behind `synapse-pipeline-activity_readers`: which
calls are still open, for the time limits of a running step, and what the agent did last. OpenCode's also
lists its models (`synapse-pipeline-model_lists`), which `synapse-pipeline import` checks a pipeline against.

## The desktop app's sessions

The app installs Synapse from its Integrations page, which runs the commands above. A harness without it
still gets Synapse in the app's terminals, for that session only, with nothing written into the harness's own
configuration:

`synapse harness session <name> --dir <folder>` makes such a session for any caller: the harness's installer
writes what it needs into `<folder>/<name>`, and the command prints the program, its arguments, the environment
and a note. `--json` gives the same for a program to read. A harness with Synapse installed gets no arguments
and `loaded` false, and nothing is made. The hooks run the `synapse-hook` on `PATH`, else the one beside
`synapse`. The command takes no lock, so a caller that starts several sessions over one folder makes them one at
a time.

| Harness | How the app points it at its own folders |
|---|---|
| Claude Code | `--add-dir` for the skills, `--settings` for the hooks |
| Codex | `CODEX_HOME`, with the person's settings and login |
| OpenCode | `OPENCODE_CONFIG_DIR` |

A shell tab has `synapse-wrap` under each harness's name first on its `PATH`, so a harness typed there is
started the same way and its conversation is followed.
