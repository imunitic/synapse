# The Brain

The brain is a small memory beside [the Vault](the-vault.md) that comes up by itself. The Vault keeps whole notes, and an agent has to search it. The brain keeps short pieces of knowledge, and Synapse searches it with every prompt and every shell command of an agent. When something fits, the agent gets it without asking.

It is there so that an agent does not learn the same lesson twice, and a new session knows where the work stands. There is one brain for each person and machine. Claude Code, Codex and OpenCode share it: what a session in one of them learned comes up in the other two.

It keeps three kinds of memory:

- [Fragments](../cli/synapse-brain.md#fragments-and-triggers): what is true, or how to work.
- [Experiences](../cli/synapse-brain.md#experience): what happened in the sessions of the last weeks, and why.
- [Intentions](../cli/synapse-brain.md#intentions): what is still to be done once.

It can also give every session a [personality](../cli/synapse-brain.md#personality) of its own.

The brain is on by default and forgets on purpose, so knowledge that has to last belongs in a note. Once a day it [sleeps](../cli/synapse-brain.md#sleep) and puts in order what it holds. That works without a model and uses no tokens. The [deep sleep](../cli/synapse-brain.md#deep-sleep) sends text to a model, and it is off until you turn it on.

- In Synapse Desktop, the [Brain area](brain.md) shows what it holds.
- [Synapse Brain](../cli/synapse-brain.md) has the commands, rules and settings.
- [How the Brain is built](../developer/brain.md) covers the hooks, what is recorded and the files.
