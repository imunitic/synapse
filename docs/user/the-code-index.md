# The code index

An agent that starts work in a repository does not know its layout, and what it learns by searching is gone at the end of the session. The code index gives it the layout up front: a short list of the areas of the repository, which files belong to each, and the words and symbols that tell them apart.

Synapse computes it from the code. No model is called to build it or keep it current, so it costs no tokens. It is kept for each checkout and branch, outside [the Vault](the-vault.md), and a session hook brings it up to date. There is nothing in it for you to maintain.

You ask your question in a session, and the agent goes from the map to the files it needs. It can also look up every call site of a name, which needs no index.

- In Synapse Desktop, the [Code tab](terminals.md) of a terminal session shows what the index knows of a repository.
- [Synapse code index](../cli/synapse-graph.md) has the commands and settings.
- [How the code index is built](../developer/code-index.md) covers how files are grouped, and the [code cache](../developer/code-index.md#the-code-cache) underneath.
