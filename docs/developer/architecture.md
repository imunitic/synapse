# How Synapse is built

The programs, the files they share and the layers of the sources. Each part has a page of its own:
[the Vault](vault.md), [the Brain](brain.md), [the code index](code-index.md),
[Synapse Pipeline](pipeline.md), [Synapse Desktop](desktop.md) and
[the harness integration](harness-integration.md).
Building and testing them is in [Building and contributing](building.md).

## The programs

![The desktop app, the harnesses, synapse-pipeline, synapse-hook, synapse and the files they share](../diagrams/synapse-architecture-programs.png)

| Program | Started by | What it does |
|---|---|---|
| `synapse` | you, an agent through a skill, the desktop app, a hook | Every command on the Vault, the code index, the Brain and the settings. |
| `synapse-hook` | a harness, on a session event | Puts context into the session and keeps the index and the Brain current. |
| `synapse-pipeline` | you, the desktop app | Runs a pipeline, each step in a harness session of its own, and records the run. |
| Synapse Desktop | you | Shows and edits what the others keep, and hosts harness terminals. |

They share no server. A program that needs another starts it, and the state is in files: the Vault, the
work directory (code indexes and the Brain) and the run records. The one live channel is the socket of a
[running pipeline](pipeline.md#the-socket).

A hook never waits for long work. It starts `synapse` detached for a nap, a sleep or a first index,
and `synapse-hook vault-pull` to pull a git-backed Vault.

## The layers of the sources

![The layers: commands, hooks and pipeline on top, then the brain and the adapters, then ports and core](../diagrams/synapse-architecture-layers.png)

`core` holds file formats and rules and reaches the outside only through the interfaces in `ports`.
`adapters` implement those interfaces over the disk, git, processes and tree-sitter; `adapters/fakes`
implement them for tests. `synapse/src/brain` is the Brain. `synapse_cli` builds `synapse`,
`synapse-hook` and `synapse-fake`, and `synapse_pipeline` builds `synapse-pipeline`; both use the same
library. Operating system differences are in `adapters/posix`, `adapters/windows` and
`synapse_pipeline/src/platform`.
