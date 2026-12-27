# The Vault

The Vault is a permanent, curated knowledge base that stays across every project and every session. It is a folder of Markdown notes with YAML frontmatter, so you can read it without Synapse. You can also have Synapse [keep it in git](../cli/synapse-vault.md#version-control-synapse_vault_integrationsgit).

It is separate from the memory an agent's harness keeps of its own, and complements it. That memory is for how to work with you; the Vault is for durable notes about the work itself. Agents write and update notes without being asked, after a fixed bug, a stated decision, a milestone or research worth not doing twice. They search first and link to related notes.

The [code index](the-code-index.md) is not in the vault. The vault holds notes only.

## Where notes go

A note's folder says what kind of thing it is, not what project it is about:

| Folder | What goes there |
|---|---|
| `tasks/` | Concrete, tracked tasks, created only by the `synapse-task-note` skill or the `synapse-note` skill's task mode |
| `research/` | General research on a topic, project-related or not |
| `scratchpad/` | High-churn notes that try out whether an idea works at all |
| `inbox/` | Notes that need more thought or fit nowhere else. It is reviewed from time to time and meant to stay small |
| `designs/` | Design discussions, agreed before the tasks that carry them out (see [from design to task](design-task-workflow.md)) |
| `synapse/` | Only in an older vault: notes about the code, which the code index replaces. Nothing reads or writes them; delete `synapse/{repo}@{branch}/` by hand. With the `git` integration, the vault's history keeps them |

Folders go at most two levels deep. A new top-level folder gets a section in the vault's `Index.md` at the same time, so the index does not fall behind what is on disk.

The filename of a note is its title, without a timestamp or a slug, because a wikilink finds a note by its filename.

## More

- In Synapse Desktop, the [Vault area](vault.md) lets you browse and read the notes.
- [Synapse Vault](../cli/synapse-vault.md) has the commands, settings, views and schemas.
- [How the Vault is built](../developer/vault.md) covers the hooks and how notes are stored.
