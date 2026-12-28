# Pipelines

Some work is a chain of steps: build a change, have it reviewed, fix what the review found. In one long session an
agent reviews its own work and carries everything it has read into each step. A pipeline writes the chain down, and
Synapse runs it.

Each step is its own session of a coding agent (Claude Code, Codex or OpenCode), so a reviewer starts without what
the builder thought, and different steps can use different agents and models. A step ends with a result, and the
result decides which step runs next, so a review that asks for changes sends the work back. The agent reports what
happened; the pipeline decides where to go.

A run asks you when a step needs a person, such as for a decision or a command it may not run. It waits for a used-up
usage limit to reset, and it keeps a record of what each step did and changed. A run that failed can be continued.

Pipelines are plain files of their own, apart from [the Vault](the-vault.md). You can share one as a single file.

- In Synapse Desktop, [Definitions](definitions.md) is where you find, edit and start pipelines, and
  [Executions](executions.md) is where you follow a run and answer it.
- [Synapse Pipeline](../cli/synapse-pipeline.md) has the commands and settings, and
  [the pipeline language](../cli/synapse-pipeline-language.md) says how the files are written.
- [How Synapse Pipeline works](../developer/pipeline.md) covers the harness sessions, the record of a run and the
  protocol.
