# Synapse Desktop

Synapse Desktop is the app for all of Synapse. It installs Synapse into Claude Code, Codex and OpenCode, and keeps them on the app's version. It shows the Vault, and lets you read, write and edit its notes. It runs pipelines and shows each run as it goes, and it lets you review what a run changed. It also hosts the harness terminals, so an agent session can run inside the app.

The app brings its own `synapse`, `synapse-hook` and `synapse-pipeline`. You do not need Node, Rust or Synapse installed to run it.

These pages are for a person who uses the app. They say what each area of the app is for and how to do the common tasks there. They do not list every button and setting.

## Reading this in the app

The documentation button on the rail opens these pages in one tab, with the chapters in the side panel. A link between pages loads in that tab, and back, forward and the first-page button move through what you read. The search box finds text in the pages, the Wide switch uses the full width, and the tab opens again where you left it.

## Concepts

- [The Vault](the-vault.md): the notes that outlive a session.
- [The Brain](the-brain.md): what Synapse remembers by itself.
- [The code index](the-code-index.md): the layout of a repository, given to an agent when it starts.
- [Pipelines](the-pipelines.md): work done as a chain of agent steps.

## Pages

- [Getting started](getting-started.md): install the app, choose a vault, install Synapse into your harnesses, write a first note and run a first pipeline.
- [Home page](home.md): what needs your attention, what is running, and the cards you choose.
- [Terminals](terminals.md): start Claude Code, Codex, OpenCode or a shell inside the app.
- [Definitions](definitions.md): find, open, edit and run pipeline definitions.
- [Executions](executions.md): follow a run, answer it when it needs you and review what it changed.
- [Links into the app](links.md): open a note, a run, a pipeline or a filled-in run dialog from a link or a terminal.
- [Vault and notes](vault.md): browse the vault, read and edit notes, and make new ones.
- [Brain](brain.md): see what Synapse remembers by itself and what of it is in use, in a list and on a map, and pin or forget an entry.
- [Settings](settings.md): the work directory, the vault, projects and conventions, the code index, the environment, terminals, and the Integrations page.

## Other readers

- You use Synapse from the command line: start with the [command line pages](../cli/README.md) and the [command reference](../cli/cli.md).
- You want to change the app itself: start with the [developer documentation](../developer/README.md), then read [how to build it](../developer/building.md) and [how it is built](../developer/desktop.md).
