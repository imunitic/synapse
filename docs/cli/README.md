# Command line

Using Synapse from a terminal or an agent: the commands, the settings and the languages of the files you write. What the parts are for is in the [user guide](../user/README.md), and how they are built in the [developer documentation](../developer/README.md).

## Install with npm

The programs install without the desktop app. You need Node with npm, and the harness you want to use
them in.

```sh
npm install -g @imunitic/synapse
synapse-setup configure claude       # or: codex / opencode
```

npm also installs the compiled `synapse` and `synapse-hook` for your platform, so there is nothing to
build. `configure` installs the skills and the hooks, keeps what you already have in the harness's hooks
file, and writes a `synapse.conf` if you have none. Run it once per harness, and again after an update.

1. Set `SYNAPSE_VAULT_DIR` in [`synapse.conf`](synapse-config.md#synapseconf--the-one-hand-edited-file)
   to the folder of your notes. A plain folder is enough; to keep it under git, see
   [version control](synapse-vault.md#version-control-synapse_vault_integrationsgit).
2. Start a new session in the harness. Codex asks you to trust the new hooks; approve them.
3. Run `synapse doctor`. It prints one line per precondition and exits non-zero when one is broken.
   Hooks stay silent when something is wrong, so run it even when all seems well.

`synapse-pipeline` is a package of its own, described in [Synapse Pipeline](synapse-pipeline.md).

## Pages

- [Synapse Vault](synapse-vault.md): the settings and the `git` integration, the commands on notes and links, note schemas, `vault-check` and search.
  - [Views and reports](synapse-vault-views.md): saved questions about the notes, and named sets of them.
  - [Note schemas](synapse-note-schema.md): the schema language, vault overrides and how a write is checked.
  - [Schema rule language](synapse-schema-rules.md): the rules of `Check` and `Lint`.
- [Synapse Brain](synapse-brain.md): fragments and triggers, the commands, sleeps, the personality, and how to switch it off or delete it.
- [Code index](synapse-graph.md): `synapse index refresh` and the commands that read the map, `callers`, settings and grammars.
  - [Docstring staleness](synapse-docstring-staleness.md): an opt-in check that a docstring and its declaration still agree.
- [Synapse Pipeline](synapse-pipeline.md): running agent pipelines, the configuration, permissions and inspecting a run.
  - [Pipeline definition language](synapse-pipeline-language.md): the files `synapse-pipeline` reads.
- [CLI reference](cli.md): every subcommand of `synapse` and every hook of `synapse-hook`, generated from their `--help`.
- [Configuration](synapse-config.md): every conf file and `SYNAPSE_*` environment variable.
