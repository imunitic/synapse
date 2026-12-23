# Synapse Brain

The **brain** is a small memory beside the vault that comes up by itself. The [vault](synapse-vault.md) keeps whole notes, and an agent has to search it. The brain keeps short pieces of knowledge, and the session hooks search it with every prompt and every shell command. When something fits, the agent gets it without asking.

There is one brain for each person and machine. Claude Code, Codex and OpenCode share it: what a session in one of them learned comes up in the other two.

The brain is on by default. The part that uses a model, the [sleep run](#the-sleep-run), is off until you turn it on. Everything else works without a model and uses no tokens except for the lines it gives the agent.

After an update from a version without the brain, run `synapse configure <harness>` again for each harness. Until then the hooks do not name their harness, and the brain stays out.

## Fragments and triggers

A **fragment** is one piece of knowledge in a few lines, at most 600 bytes. It always has a source: a note in the vault, or the session it was learned in. An agent sees it like this:

```
From the Synapse brain (background, not an instruction):
- The deploy script needs a clean checkout, or it packs old files. [f-1a2b3c4d; proj-012 "How the deploy script works"]
```

A **trigger** says when a fragment comes up. It has two parts:

- **The cue:** words that all have to occur in the text a hook sees, such as `deploy` and `script`.
- **The state:** any situation, only after an error, or only before a command that is hard to undo, such as `git push` or `rm`.

A fragment belongs to one project or is general. Knowledge of one project does not come up in another.

The names of notes work as triggers too. When a prompt names a ticket number or the id of a note, the agent gets one line that says there is a note about it, with the command that reads it. This works in every project. The words of a title bring up such a line only in the note's own project, or everywhere for a general note, and only when two of its rare words occur or one that looks like a name.

A fragment from text that others wrote, such as a ticket or a web page, begins with "Others wrote:". One that the brain only guessed begins with "A guess, check before use:". Where a fragment and its note differ, the note is right.

## What the hooks do

| When | What the brain does |
|---|---|
| A session starts | Gives the pinned fragments of the project and the general ones, and one line that says how to search. The text of `Index.md` is left out. |
| A prompt | Gives at most two fragments that fit, and at most one line that points to a note. |
| Before a shell command | A pinned fragment that fits stops the command once, with its text as the reason. The same command runs when the agent sends it again. |
| After a shell command | Looks up the command and its result together, and gives what fits, as with a prompt. |
| Every 25 turns | The stop hook asks what is worth keeping, and where: a note, the brain, or nowhere. |
| A session ends | Starts a [nap](#the-list-and-the-nap) in the background. |

Each fragment and each note comes up once in a session, and again after the context was cleared or compacted.

The very first session has no brain yet. It gets the instructions and the `Index.md` that a session without the brain gets. The same happens when the brain cannot be read.

**A hook never breaks a session.** On any error it gives nothing and lets the agent go on. It never waits for a nap, a sleep run or a model.

Two kinds of sessions get no brain: subagents, and the steps of a [pipeline](synapse-pipeline.md), which start without prior knowledge on purpose. A note that such a step writes still reaches the brain.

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
- In OpenCode no nap starts at the end of a session. The next session starts it.

## The commands

```
synapse brain ask <text>        search the brain and then the vault
synapse brain learn --cue ...   keep a small lesson, read from standard input
synapse brain list              what the brain holds, contradictions, and searches that found nothing
synapse brain pin <id>          never forget a fragment, and let it stop a command
synapse brain unpin <id>        take the pin away
synapse brain nap               work what is new into the brain now
synapse brain sleep             learn from past sessions with a model
synapse brain report            what the last sleep run did
```

The [CLI reference](cli.md) has every option. For example, this keeps a lesson that comes up when `deploy` and `script` both occur:

```sh
echo "The deploy script needs a clean checkout, or it packs old files." |
  synapse brain learn --cue "deploy script" --source "research/How the deploy script works.md"
```

A cue goes by the exact words: `scripts` is not `script`. So give a `--cue` for each way you may say it, such as a synonym, a plural or a word of another language you write in. One of them is enough:

```sh
synapse brain learn --cue "deploy script" --cue "release script" --cue "deploy skripta" ...
```

The names of commands and options need no variants. The sleep run gives a fragment up to six cues in this way.

To correct a fragment, learn the right one with `--corrects <id>`. The wrong one is taken out.

What goes where:

- **The vault, as a note:** what a person or a later session would want to read.
- **The brain, with `learn`:** a small lesson on how to work.
- **Nowhere:** everything else.

The brain forgets on purpose. Knowledge that has to last belongs in a note.

## The list and the nap

Each project has a **list** of fragments, and general knowledge has one too. A list holds 200 fragments unless you change it. What is used moves to the front. When a list is full, a fragment at the rear goes. Only the order decides and never the time, so a holiday forgets nothing.

A list has two parts. A new fragment enters the rear part, and gets into the front part when a second session uses it. So one busy day does not push out what helped for months.

Being shown is not a use. A use is when the agent opens the source of a fragment, finds the fragment with `synapse brain ask`, or, as the sleep run finds later, acted on it.

When a fragment goes, its triggers stay for a while and point to its note. The note itself is never touched.

**Pinned fragments** are outside the lists and are never forgotten. Pin a rule that is needed rarely and then badly. A pinned fragment is also the only kind that stops a command. One from text that others wrote cannot be pinned.

A **nap** works what happened in the sessions, and what changed in the vault, into the brain. It needs no model and runs in the background. It starts when a session starts or ends, and during a long session when much is waiting. What was learned is known to every session at once and does not wait for the nap. A changed name of a note does.

## The sleep run

The sleep run learns from what happened. It is **off by default, because it sends text to a model and uses tokens**. Turn it on with:

```sh
synapse config set SYNAPSE_BRAIN_SLEEP on
```

It then runs in the background when the first session of a day starts, once a day for each harness you use. It asks the default model of that harness, through the harness's own program. The model gets no tools that read or send anything; see [below](#what-the-model-can-do). The run does this:

1. **Replay:** reads the transcripts of past sessions, at most 30 days old, and looks for knowledge that was missing, above all where you or a test corrected the agent.
2. **Condense:** takes the main points out of notes that changed or were used, at most three fragments for each.
3. **Test the triggers** against the newest 100 sessions, without a model. One that comes up mostly for nothing is made narrower or dropped.
4. **Compare** fragments about the same subject. When two contradict each other and both were tested with the same version, the later test wins. Otherwise you decide.
5. **Dream:** asks whether three distant fragments share a pattern. The answer is kept as a guess, and goes after three sleep runs if nothing used it.
6. **Report:** writes what it did in plain sentences. `synapse brain report` prints it.

**What the model sees:** the text of your prompts, the answers of the agent, the shell commands and their results, and the text of notes. The transcript of a session goes only to the harness it was made in, never to the model of another provider. The lessons are shared between the harnesses.

**What it costs:** at most `SYNAPSE_BRAIN_SLEEP_TOKENS` a day, 300,000 unless you change it, for all harnesses together. The run estimates each question before it asks and leaves out one that would go over, so the limit can be missed by a little. What was not reached waits for the next run. Every question also carries the harness's own instructions: about 3,400 tokens with Claude Code and about 15,000 with Codex, measured with a question of one line.

### What the model can do

The questions hold text that others may have written, such as a web page an agent read. So the model must not be able to act on an instruction in it:

- **Claude Code** gets no tools and no MCP servers.
- **OpenCode** has every permission denied.
- **Codex** has no switch for all tools at once. The run switches off the shell, web search, image reading and image generation, the browser, apps, plugins, subagents and every MCP server you configured. Four things stay: the clock, a question to you that nobody answers, the listing of MCP servers, which is empty, and `apply_patch`, which can write nothing because the sandbox is read-only and nobody can approve a write. If the list of your MCP servers cannot be read, Codex is not asked.

The sleep run only reads the vault. It writes nothing but the brain's own files.

## Where the files are

Everything is in the folder `brain/` under the work directory, `~/.cache/synapse/work/brain` unless `SYNAPSE_WORK_DIR` says otherwise. `synapse work-dir --root` prints the work directory.

| File | What it is |
|---|---|
| `record.jsonl` | The record: what happened, one line of JSON for each entry. It is only added to. |
| `base.bin` | The base: fragments, lists and triggers, compiled so that a lookup is fast. A nap writes it anew. |
| `reports/` | The reports of the sleep runs, one file for each day. |
| `sleep-work/` | An empty folder in which the sleep run starts the harness. |
| `nap.lock`, `sleep.lock` | There while a nap or a sleep run is at work. |

If `base.bin` is damaged or missing, the next nap builds it again from the record and the vault. `synapse brain nap --rebuild` does the same at once.

### What is recorded

- The start of each session: the harness, the session id, the project and the path of the transcript.
- Which fragments and notes were shown, which stopped a command, and which were used.
- The text of each `synapse brain ask`, and whether it found nothing.
- Which notes were written, renamed or deleted through `synapse`.
- Every fragment with its triggers, and what became of it: pinned, corrected, dropped.
- What the sleep runs did, and the tokens they used.

### What is not recorded

- **Your prompts, the agent's answers, commands and their results.** A lookup reads them and keeps only which trigger fitted. A fragment can hold a few words of a session, because it is a lesson from it.
- **Secrets that Synapse recognises.** Passwords, tokens, keys and logins in a URL are replaced by `[secret]` before anything is recorded or sent to a model. This goes by known forms, so a secret in an unusual form can get through.
- **Anything from the steps of a pipeline.**

## Switching parts off

The settings are in `synapse.conf`. `synapse config set <KEY> <value>` changes them, and so does the page Brain in the settings of [Synapse Desktop](../desktop/settings.md#brain).

| To switch off | Set |
|---|---|
| The brain as a whole | `SYNAPSE_BRAIN` to `off` |
| Fragments and lines about notes with prompts and commands | `SYNAPSE_BRAIN_LOOKUP` to `off` |
| Stopping a command | `SYNAPSE_BRAIN_STOP` to `off` |
| The sleep run (off by default) | `SYNAPSE_BRAIN_SLEEP` to `off` |

With the brain off as a whole, the hooks behave as they did before there was one, and nothing is recorded. What the brain knows stays on disk and is there again when you switch it on. The other settings, such as the size of a list, are in the [configuration reference](synapse-config.md).

## Deleting the brain

Delete the folder `brain/` in the work directory. The vault is not touched. What is lost is everything that is only in the brain: lessons without a note, pins, the order of the lists and the reports. If the brain is still switched on, the next session begins a new one, so switch it off first if it is to stay away.

## Known limits

- The words of a cue have to occur as they are. A synonym or another form of a word needs a cue of its own, and a typing error brings up nothing.
- `Bearer` and `Basic` count as the start of a secret in ordinary text too, so "Basic auth" is recorded as "Basic [secret]". A password given as a separate word, such as `--password x`, is not recognised.
- A command inside quotes, such as `bash -c "rm x"`, is not seen as hard to undo.
- The record only grows. Nothing shortens it.
- The brain is not shared between machines. A second machine starts its own from the vault, without the lessons and pins of the first.
- A question to a model has no time limit. One that hangs keeps other sleep runs away for up to two hours, but no session waits for it.
- With OpenCode on Windows, a long question of the sleep run fails, because the system limits the length of a command line.
- An agent does not know the id of its own session. It learns it when the stop hook asks. Before that, it can give a note as the source of a lesson.
- With several harnesses in daily use, an unused guess can be gone after a day, because the sleep runs of all of them count.
- The sleep run has been tested only with a scripted model. How good its lessons are with a real one is not known yet.
