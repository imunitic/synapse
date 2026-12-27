# How the Brain is built

What the hooks do with [the Brain](../user/the-brain.md), what a model can do when it is asked, and what is on disk. The commands and settings are in [Synapse Brain](../cli/synapse-brain.md).

## The parts

![The record, the base and the memory files, and which part writes each](../diagrams/synapse-brain-data.png)

The sources are in `synapse/src/brain`. `Store` is the one unit that reaches the files, `Base` says
what each entry of the record does, `Lookups` decides what comes up, `Naps` and `Light_Sleeps` work
on this machine alone, and the units under `agents/` read transcripts and ask a model. The brain reads
notes only through the `Source` interface, which `Vault_Source` implements.

## What the hooks do

![A session: what each hook event gets from the brain and which runs it starts](../diagrams/synapse-brain-session.png)

| When | What the brain does |
|---|---|
| A session starts | Gives the [personality](../cli/synapse-brain.md#personality) first, when there is one. Then gives the pinned fragments of the topic and those without one, [where the topic stands](../cli/synapse-brain.md#experience), the [intentions](../cli/synapse-brain.md#intentions) of the topic that are due and those that were missed, and one line that says how to search and what the session is called. The text of `Index.md` is left out. |
| A prompt | Gives at most two fragments that fit, then at most one experience and at most one intention, and at most one line that points to a note. |
| Before a shell command | A due [intention](../cli/synapse-brain.md#intentions) that names the command, or a pinned fragment that fits, stops it once, with its text as the reason. Before a command that can't be taken back, any other fragment that fits does so too, unless the session was shown it already, it is a guess, or others wrote it. The same command runs when the agent sends it again. |
| After a shell command | Notices when the command [acted on](../cli/synapse-brain.md#the-list-and-the-nap) a fragment the session was shown. Then looks up the command and its result together, and gives what fits, as with a prompt. |
| Every 5 turns | With the deep sleep on, starts a run in the background that brings [where the topic stands](../cli/synapse-brain.md#where-a-topic-stands-every-5-turns) up to date. The session is told nothing. Without the deep sleep nothing happens. |
| The 8th turn | The stop hook asks for experience, when the session has kept none yet, and for intentions. With a personality it then also asks whether a trait showed. With the deep sleep on it asks nothing at this turn. |
| Every 25 turns | The stop hook asks what is worth keeping, and where: a note, the brain, or nowhere. It asks for experience and intentions too, and names at most one experience that may have become a fact. With a personality it also asks whether a trait showed. With the deep sleep on it does not ask where the topic stands, and asks the rest. |
| A session ends | Starts a [nap](../cli/synapse-brain.md#the-list-and-the-nap) in the background. With the deep sleep on, also starts the run that brings where the topic stands up to date. |

Each fragment, each experience, each intention and each note comes up once in a session, and again after the context was cleared or compacted. A due intention also shows at every start of a session.

The very first session has no brain yet. It gets the instructions and the `Index.md` that a session without the brain gets. The same happens when the brain cannot be read. A personality is given in both cases.

**A hook never breaks a session.** On any error it gives nothing and lets the agent go on. It never waits for a nap, a sleep or a model.

Two kinds of sessions get no brain: subagents, and the steps of a [pipeline](../cli/synapse-pipeline.md), which start without prior knowledge on purpose. A note that such a step writes still reaches the brain.

### Differences between the harnesses

This was measured with Claude Code 2.1.357, Codex 0.177.1 and OpenCode 2.5.1. In all three, text reaches the agent with a prompt and with the result of a command, and a command can be stopped once.

| | Claude Code | Codex | OpenCode |
|---|---|---|---|
| With a prompt | `UserPromptSubmit` | `UserPromptSubmit` | `prompt` hook, added to the text of the prompt |
| Before a command | `PreToolUse` | `PreToolUse` | `execute.before`, which fails with the reason |
| After a command | `PostToolUse` | `PostToolUse` | `execute.after`, added to the result |
| After a failed command | `PostToolUseFailure` | `PostToolUse`, which does not say that the command failed | `execute.after`, with the exit code |
| End of a session | `SessionEnd` | `SessionEnd` | no event |

Two things follow from this:

- In Codex a fragment for the state "after an error" does not come up, because the hook cannot tell that the command failed.
- In OpenCode nothing starts at the end of a session. The next session starts the nap. Where the topic stands is brought up to date only during the session.

## Naps and sleeps

A nap works the newer part of the record into the base and brings the names of the notes up to date.
A sleep puts in order what the brain holds, and the deep one also learns from transcripts. The
[commands page](../cli/synapse-brain.md#light-sleep) says what each step does.

![The steps of the light sleep and the deep sleep, followed by a nap and the report](../diagrams/synapse-brain-sleep.png)

## How strong a link is

The strength of a link from A to B is `R / (R + K * L)`. `R` is the number of sessions that used both, `L` the number of those that used A without B, and `K`, which is 1, says how much a session without B weighs. A session that was over before B was there does not count, because it could not have used B.

| | Both | A alone | B alone | A to B | B to A |
|---|---|---|---|---|---|
| They belong together | 3 | 1 | 1 | 75 % | 75 % |
| Both are used often and met by chance | 3 | 37 | 27 | 8 % | 10 % |
| A is rare, B is used often | 3 | 0 | 37 | 100 % | 8 % |

A link is made from 50 % on and goes when its strength falls below 30 %, so that it does not come and go. The third row gives a link one way only: A brings up B, and B does not bring up A.

## What the model can do

The questions hold text that others may have written, such as a web page an agent read. So the model must not be able to act on an instruction in it:

- **Claude Code** gets no tools and no MCP servers.
- **OpenCode** has every permission denied.
- **Codex** has no switch for all tools at once. The run switches off the shell, web search, image reading and image generation, the browser, apps, plugins, subagents and every MCP server you configured. Four things stay: the clock, a question to you that nobody answers, the listing of MCP servers, which is empty, and `apply_patch`, which can write nothing because the sandbox is read-only and nobody can approve a write. If the list of your MCP servers cannot be read, Codex is not asked.

The deep sleep only reads the vault. It writes nothing but the brain's own files.

## Where the files are

Everything is in the folder `brain/` under the work directory, `~/.cache/synapse/work/brain` unless `SYNAPSE_WORK_DIR` says otherwise. `synapse work-dir --root` prints the work directory.

| File | What it is |
|---|---|
| `record.jsonl` | The record: what happened, one line of JSON for each entry. It is only added to. |
| `base.bin` | The base: fragments, the list and triggers, compiled so that a lookup is fast. A nap writes it anew. |
| `experience.jsonl` | The experiences, one line of JSON for each. What is forgotten or deleted is taken out of it. |
| `intention.jsonl` | The open intentions, and those missed that no session has named yet, one line of JSON for each. What is done, dropped or named as missed is taken out of it. |
| `personality.jsonl` | The personality, one line of JSON for each change. It is only added to. |
| `reports/` | The reports of both sleeps, one file for each day. |
| `sleep-work/` | An empty folder in which the harness is started when its model is asked, by the deep sleep and by the run that writes where a topic stands. |
| `nap.lock`, `sleep.lock` | There while a nap or a sleep is at work. |
| `stand-<hash>.lock` | There while a run brings where a topic stands up to date, one for each topic. |
| `experience.lock` | There while the experiences are written. |
| `intention.lock` | There while the intentions are written. |
| `personality.lock` | There while the personality is written. |

If `base.bin` is damaged or missing, the next nap builds it again from the record and the vault. `synapse brain nap --rebuild` does the same at once. The experiences, the intentions and the personality cannot be built again: they are only in `experience.jsonl`, `intention.jsonl` and `personality.jsonl`.

### What is recorded

- The start of each session: the harness, the session id, the topic and the path of the transcript.
- Which fragments and notes were shown, which stopped a command, and which were used. For a fragment that was shown or stopped a command, also which words of it stood in the prompt, the command or the result already.
- The text of each `synapse brain ask`, which fragments it found, and whether it found nothing.
- Which notes were written, renamed or deleted through `synapse`.
- Every fragment with its triggers, and what became of it: pinned, corrected, joined, linked, no longer linked, dropped.
- That a session remembered something, with the id of the experience.
- That an intention was made, done, dropped or missed, with its id, and for a done one the id of the experience it left.
- That a fragment or an experience was forgotten with a command, by its id, and for a fragment of a note also which note.
- That a run in the background wrote where a topic stands, with the id of the experience.
- What the sleeps did, and the tokens the deep one used.
- How far a session was read to bring where its topic stands up to date.
- In `personality.jsonl`: the seed, each trait that was noticed with its session and time, what entered and left, and each reset. The text of a trait that left stays there.

### What is not recorded

- **Your prompts, the agent's answers, commands and their results.** A lookup reads them and keeps only which trigger fitted, and which words of the fragment were there already. A fragment can hold a few words of a session, because it is a lesson from it.
- **The text of an experience.** It is only in `experience.jsonl`, so deleting it there really deletes it. The reports of the deep sleep name an experience only by its id, kind, day, topic and session.
- **The text of an intention.** It is only in `intention.jsonl`.
- **Secrets that Synapse recognises.** Passwords, tokens, keys and logins in a URL are replaced by `[secret]` before anything is recorded or sent to a model. This goes by known forms, so a secret in an unusual form can get through.
- **Anything from the steps of a pipeline.**
