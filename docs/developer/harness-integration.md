# How Synapse fits into a harness

Claude Code, Codex and OpenCode each get the same skills and call the same `synapse-hook` program. What
differs is where a harness keeps them and how it calls out.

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

Claude Code and Codex name their events in a hooks file (`packages/synapse/harness/`). OpenCode has no such
file, so its plugin turns its callbacks into the same payloads:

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
resumed. Which program a harness is, and how its output reads, is one implementation per harness in
`synapse-pipeline-harness_commands`; an interactive step has a second one, which reads the harness's
transcript.

## The desktop app's sessions

The app installs Synapse from its Integrations page, which runs the commands above. A harness without it
still gets Synapse in the app's terminals, for that session only, with nothing written into the harness's own
configuration:

| Harness | How the app points it at its own folders |
|---|---|
| Claude Code | `--add-dir` for the skills, `--settings` for the hooks |
| Codex | `CODEX_HOME`, with the person's settings and login |
| OpenCode | `OPENCODE_CONFIG_DIR` |

A shell tab has `synapse-wrap` under each harness's name first on its `PATH`, so a harness typed there is
started the same way and its conversation is followed.
