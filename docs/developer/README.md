# Developer documentation

How Synapse is built, for a person who changes it. Start with [How Synapse is built](architecture.md): the programs, how they talk and the layers of the sources. [Building and contributing](building.md) is how to build from source, run the tests and send a change.

## Architecture

- [The Vault](vault.md): the hooks and the storage, and [how note schemas are enforced](note-schemas.md).
- [The Brain](brain.md): what the hooks do with it and what is on disk.
- [The code index](code-index.md): how a refresh computes it, the [code cache format](synapse-code-cache-format.md) and [docstring staleness detection](synapse-docstring-staleness.md).
- [Synapse Pipeline](pipeline.md): the engine, the harness sessions and the record of a run.
- [Synapse Desktop](desktop.md): the web app and its two hosts, and [the protocol](desktop-protocol.md) between them.
- [Harness integration](harness-integration.md): what each harness gets and how it calls out.
- [Configuration](configuration.md): which part of the programs reads each setting.

## Reference

- [API reference](api.md): the declarations in the sources and their doc comments.
