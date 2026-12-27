# Synapse documentation

Synapse gives Claude Code, Codex CLI and OpenCode a memory that outlives a session, a map of each repository's code, and pipelines of agent steps. Synapse Desktop is the app for all of it.

## Where to read

- [User guide](user/README.md): using Synapse Desktop, and what its parts are for.
- [CLI](cli/README.md): using the programs from a terminal or an agent.
- [Developer](developer/README.md): how Synapse is built, and how to build it and contribute.

## The parts

- **[The Vault](user/the-vault.md)** is the durable knowledge base, across projects: notes that outlive any one session or repository.
- **[The code index](user/the-code-index.md)** is a map of a repository, kept for each checkout: its areas and which files belong to them. An agent gets the map at session start instead of exploring the code again.
- **[The Brain](user/the-brain.md)** is what Synapse remembers by itself and brings up when it fits.
- **[Pipelines](user/the-pipelines.md)** run work as a chain of agent steps.

The Vault and the code index do not require each other. The index is built in any repository with no vault configured, and the Vault works in a session outside any repository.

## What a session gets

![Three equally-weighted pillars -- permanent memory, the design-to-task workflow and the code index; the first two share one Synapse Vault underneath](diagrams/synapse-overview.png)

- **Permanent memory**: notes that survive past the session that wrote them, surfaced without being asked for.
- **A design to task workflow**: [free-form discussion](user/design-task-workflow.md) that becomes a tracked checklist once it is ready to build.
- **A code index**: the map of the repository's areas at session start, and caller lookup for each symbol, both kept current with no tokens spent except on short descriptions.
