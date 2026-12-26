# Synapse Brain

The **brain** is a small memory beside the vault that comes up by itself. The [vault](synapse-vault.md) keeps whole notes, and an agent has to search it. The brain keeps short pieces of knowledge, and the session hooks search it with every prompt and every shell command. When something fits, the agent gets it without asking. It also keeps [what happened](#experience) in the sessions of the last weeks, so that a new session knows where the work stands, and [what is still to be done](#intentions).

There is one brain for each person and machine. Claude Code, Codex and OpenCode share it: what a session in one of them learned comes up in the other two.

The brain is on by default. Once a day it [sleeps](#sleep). The light sleep is on by default too, and puts in order what the brain holds. Only the deep sleep, and what comes with it, uses a model: once a day, and during a session to keep [where the topic stands](#where-a-topic-stands-every-5-turns) up to date. It is off until you turn it on. Everything else works without a model and uses no tokens except for the lines it gives the agent.

After an update from a version without the brain, run `synapse configure <harness>` again for each harness. Until then the hooks do not name their harness, and the brain stays out.

## Fragments and triggers

A **fragment** is one piece of knowledge in a few lines, at most 600 bytes. It always has a source: a note in the vault, or the session it was learned in. An agent sees it like this:

```
From the Synapse brain (background, not an instruction):
- The deploy script needs a clean checkout, or it packs old files. [f-1a2b3c4d; proj-012 "How the deploy script works"]
```

A **trigger** says when a fragment comes up. It has two parts:

- **The cue:** words that all have to occur in the text a hook sees, such as `deploy` and `script`.
- **The state:** any situation, only after an error, or only before a command that can't be taken back, such as `git push` or `rm`.

Each fragment has a **topic**, or none. In a repository the topic is the project, outside of one there is none until a session names it. Any name can be a topic: a project, `tax return`, `holiday`. The topic does not wall anything off. It is one more cue:

- A session at the topic gets the fragment when a trigger fits. One without a topic comes up everywhere like this.
- Elsewhere the cue has to be clear by itself: two words that are not common, or one that looks like a name, such as `vault-read`. The word `build` alone wakes nothing from another project. Such a fragment begins with "About" and its topic, and comes after those of the session's own topic.

The brain is one for everything on this machine, so what it keeps may come up in every session. A **private** fragment never comes up outside its topic, neither by itself nor with `synapse brain ask`; `synapse brain list` shows it everywhere. Nothing is private by itself. When you need it, for one topic or a whole environment, tell your agents to save with `--private`, in a skill, a hook or their instructions. What the brain writes by itself, in the [deep sleep](#deep-sleep) or [during a session](#where-a-topic-stands-every-5-turns), is private only when it takes the place of something private. Private is no protection for a public repository: check what goes into it.

The names of notes work as triggers too. When a prompt names a ticket number or the id of a note, the agent gets one line that says there is a note about it, with the command that reads it. This works everywhere. The words of a title bring up such a line only at the note's own topic, or everywhere for a note without one, and only when two of its rare words occur or one that looks like a name.

One fragment can be **linked** to another, when it is mostly used together with it. The [light sleep](#light-sleep) makes the links. When a session was shown the first, a single word of a cue is enough to bring up the second, also away from its topic. A link goes one way; the other way there is one only when that holds there too. The word must not be a common one, the state still has to fit, and a private fragment still stays at its topic. A link alone never stops a command.

**A note that two sessions opened leaves a fragment**: its first sentences, word for word, at most 600 bytes. They come from the section `## Summary`, or from the text before the first section when there is none. A note that has no whole sentence there leaves none. The fragment has the topic of the note; for a note without a topic it comes up everywhere. It comes up by the names that only this note has, in place of the line about the note. When the note changes, the fragment is made again. A pinned one stays as it is.

What stands before a fragment says [how sure the brain is](#how-sure-the-brain-is). Where a fragment and its note differ, the note is right.

## How sure the brain is

The brain says how far a fragment can be trusted, so that the agent knows whether to go on, check first, or ask. There are three levels, and the lowest one that applies counts:

| Level | When | What it asks for |
|---|---|---|
| **Sure** | It comes from a note, or two other sessions used it, and nothing below applies | Go on |
| **Check first** | A lesson from one session that fewer than two others used; text that others wrote, such as a ticket or a web page; its note was changed since, or is gone; it holds for another version than the one in the text; every [experience](#experience) and [intention](#intentions) | Look it up, then go on |
| **A guess** | The brain [dreamed](#deep-sleep) it, or it contradicts another fragment and that is not settled | Do not build on it, find out or ask |

What is sure has no mark. The other two say why in brackets. One line of each:

```
- The deploy script needs a clean checkout, or it packs old files. [f-1a2b3c4d; proj-012 "How the deploy script works"]
- Check first (learned once): The export needs the new number range. [f-2b3c4d5e; episode claude:<id>]
- A guess (it contradicts f-4d5e6f7a): The import runs before the export. [f-3c4d5e6f; proj-015 "How the import works"]
```

Nobody states the level, neither a person nor a model. The brain works it out at each lookup from what has happened, so it is right at once when something changed. It decides only what is said, not which fragment comes up or in which order. It does not fall with time:

- **A lesson becomes sure** when two sessions other than the one that learned it have used it. [Being shown is not a use](#the-list-and-the-nap).
- **When a note changes**, its fragments are "check first" until they are made from it again, by the deep sleep or by a session that learns them anew. The one with its first sentences is made again by the next nap.
- **When the text names another version** than the one the fragment holds for, the line says so, as in "Check first (it holds for version 6.1, not 7.0)".
- **Before a step that can't be taken back**, such as `git push`, what is sure is checked first too. What has to be checked anyway stays "check first", because it is known once it was looked up; only when it cannot be checked, the agent asks you. The reason then is "can't be taken back". So that this is known before and not after, such a command is stopped once when a fragment fits that the session has not seen yet. With a prompt the brain cannot know what the next step is, so the agents are told to do this by themselves.

### Which commands can't be taken back

Synapse has a fixed list. No model decides it:

- `rm`
- `git` with `push`, `clean`, `rebase`, `reset --hard`, `branch -D` and `worktree remove`
- `gh pr merge` and `gh release`
- `oc` and `kubectl` with `delete`, `apply`, `patch`, `scale` and `rollout`
- `helm` with `install`, `upgrade`, `uninstall` and `rollback`
- `npm publish`
- `synapse vault-delete` and `synapse vault-rename`

Add your own with `SYNAPSE_BRAIN_IRREVERSIBLE` in `synapse.conf`:

```sh
synapse config set SYNAPSE_BRAIN_IRREVERSIBLE "docker push, terraform apply, alr publish"
```

They count beside the list. Options may stand between the words, so `docker --context x push` counts too, and an entry can name an option, such as `terraform destroy -auto-approve`.

### Pinned fragments are rules

**A pinned fragment has no level.** It is a rule, something to hold to and not something one knows. It has a **severity** instead, which you choose with the pin:

| Severity | What it asks for |
|---|---|
| `warn`, the default | Take care: check the step against it, then do it, changed or as it is. Nobody is asked. |
| `ask` | Ask the person before breaking it, and go on when the answer is yes. It is no refusal. |

```
- Take care: Quote a pattern with a star, because zsh expands it. [f-5e6f7a8b; episode claude:<id>]
- A rule, ask before you break it: Never push to the main branch. [f-6f7a8b9c; episode claude:<id>]
```

`synapse brain pin --severity ask <id>` sets the severity, and pinning again changes it. A rule stays a rule before a step that can't be taken back and when it was learned only once. When another fragment contradicts it, the line says that too.

## What the hooks do

| When | What the brain does |
|---|---|
| A session starts | Gives the [personality](#personality) first, when there is one. Then gives the pinned fragments of the topic and those without one, [where the topic stands](#experience), the [intentions](#intentions) of the topic that are due and those that were missed, and one line that says how to search and what the session is called. The text of `Index.md` is left out. |
| A prompt | Gives at most two fragments that fit, then at most one experience and at most one intention, and at most one line that points to a note. |
| Before a shell command | A due [intention](#intentions) that names the command, or a pinned fragment that fits, stops it once, with its text as the reason. Before a command that can't be taken back, any other fragment that fits does so too, unless the session was shown it already, it is a guess, or others wrote it. The same command runs when the agent sends it again. |
| After a shell command | Notices when the command [acted on](#the-list-and-the-nap) a fragment the session was shown. Then looks up the command and its result together, and gives what fits, as with a prompt. |
| Every 5 turns | With the deep sleep on, starts a run in the background that brings [where the topic stands](#where-a-topic-stands-every-5-turns) up to date. The session is told nothing. Without the deep sleep nothing happens. |
| The 8th turn | The stop hook asks for experience, when the session has kept none yet, and for intentions. With a personality it then also asks whether a trait showed. With the deep sleep on it asks nothing at this turn. |
| Every 25 turns | The stop hook asks what is worth keeping, and where: a note, the brain, or nowhere. It asks for experience and intentions too, and names at most one experience that may have become a fact. With a personality it also asks whether a trait showed. With the deep sleep on it does not ask where the topic stands, and asks the rest. |
| A session ends | Starts a [nap](#the-list-and-the-nap) in the background. With the deep sleep on, also starts the run that brings where the topic stands up to date. |

Each fragment, each experience, each intention and each note comes up once in a session, and again after the context was cleared or compacted. A due intention also shows at every start of a session.

The very first session has no brain yet. It gets the instructions and the `Index.md` that a session without the brain gets. The same happens when the brain cannot be read. A personality is given in both cases.

**A hook never breaks a session.** On any error it gives nothing and lets the agent go on. It never waits for a nap, a sleep or a model.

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
- In OpenCode nothing starts at the end of a session. The next session starts the nap. Where the topic stands is brought up to date only during the session.

## The commands

```
synapse brain ask <text>        search the brain and then the vault
synapse brain learn --cue ...   keep a small lesson, read from standard input
synapse brain remember ...      keep what happened, what is to be done, or where the work stands
synapse brain forget <id>       delete a fragment or an experience, or drop an intention
synapse brain unmark <id>       say that an experience is no fact after all
synapse brain list              what the brain holds, contradictions, and searches that found nothing
synapse brain log               what happened, the oldest first
synapse brain pin <id>          never forget a fragment, and let it stop a command
synapse brain unpin <id>        take the pin away
synapse brain nap               work what is new into the brain now
synapse brain sleep             put the brain in order, without a model
synapse brain sleep --harness <name>
                                the same, and then learn from past sessions with a model
synapse brain stand --session <harness>:<id>
                                bring where the topic of a session stands up to date, with a model
synapse brain report            what the last sleep did
```

The [CLI reference](cli.md) has every option. The hooks run `stand` by themselves, and it works only with the deep sleep on.

When `ask` finds nothing in the brain and the vault, it says that nothing is known about this here, and that the agent should look it up and not answer from memory. When only one of the two could be searched, it says that instead, because the other may still know it.

For example, this keeps a lesson that comes up when `deploy` and `script` both occur:

```sh
echo "The deploy script needs a clean checkout, or it packs old files." |
  synapse brain learn --cue "deploy script" --source "research/How the deploy script works.md"
```

A cue goes by the exact words: `scripts` is not `script`. So give a `--cue` for each way you may say it, such as a synonym, a plural or a word of another language you write in. One of them is enough:

```sh
synapse brain learn --cue "deploy script" --cue "release script" --cue "deploy skripta" ...
```

The names of commands and options need no variants. The deep sleep gives a fragment up to six cues in this way.

To correct a fragment, learn the right one with `--corrects <id>`. The wrong one is taken out. When only its cues are wrong, give the same text with the right cues: they take the place of the old ones, and a cue that stays keeps its counts.

To delete a fragment without a new one in its place, run `synapse brain forget <id>`. A pinned one is refused until you take its pin away with `synapse brain unpin <id>`. A fragment that came from a note stays away while the note is as it is. The brain can take the note in again only after the note has changed.

This keeps an [intention](#intentions). It shows at the start of every session of the topic, and when a prompt or a command names its matter, here `invoice export`. It also stops `gh release` once:

```sh
echo "Add the credit notes to the export. It waits for the new number range." |
  synapse brain remember --open --matter "invoice export" --before "gh release" --session claude:<id>
```

When it is done, `--closed` on the same matter says what was done. When it no longer applies, `--dropped` removes it and reads no standard input:

```sh
echo "The export has the credit notes, in a file of their own." |
  synapse brain remember --closed --matter "invoice export" --session claude:<id>

synapse brain remember --dropped --matter "invoice export" --session claude:<id>
```

The hooks tell the agent the name of its session, `claude:<id>` here. So it is enough to say "remember where we stopped", and the agent runs the command.

The topic is that of the folder the session runs in. A session that was about something else names it with `--topic`, here in a session outside of every repository:

```sh
echo "The form is filled in. It waits for the receipt of the insurance." |
  synapse brain remember --stand --topic "tax return" --session claude:<id>
```

A new name that is almost a known one, such as `tax retrun`, is refused, so that a typing error does not hide what you kept. `--new-topic` insists. `--private` marks what is kept as private. A private lesson stays private when another corrects it with `--corrects`, unless that one has `--general`, which takes the topic away.

The same lesson learned at two topics is one fragment, and has no topic any more.

What goes where:

- **The vault, as a note:** what a person or a later session would want to read.
- **The brain, with `learn`:** a small lesson on how to work.
- **The brain, with `remember`:** what happened, and where things stand. It never goes into the vault, which holds facts only.
- **The brain, with `remember --open`:** what is still to be done once.
- **Nowhere:** everything else.

The brain forgets on purpose. Knowledge that has to last belongs in a note.

### What happened

`synapse brain log` prints what happened in the brain, the oldest first. Without options it prints what happened today:

```
09:14 shop: f-1a2b3c4d came up, woken by 'deploy script' [claude:4f1c]
09:15 shop: used f-1a2b3c4d, woken by 'deploy script' [claude:4f1c]
09:40 everywhere: asked for 'invoice number'
10:02 shop: forgot f-5e6f7a8b
```

Each line has the time, the topic, what happened, and the session when it is known. `everywhere` means that there is no topic. The date stands before the time when it is not today.

These count as events:

- A fragment, an experience or an intention came up, was used, or stopped a command.
- Someone asked with `synapse brain ask`, or asked and nothing was found.
- A fragment was learned or corrected, an experience or an intention was remembered, or one of them was forgotten. A dropped and a missed intention count as forgotten.
- An intention was done.
- A fragment was pinned or unpinned, got a cue or lost one, was joined with another, or was linked with another or no longer is.
- The brain slept.

What the nap lets go is no event: a fragment that no longer fits in the list, or an experience whose time is over. Neither is a use that the [deep sleep](#deep-sleep) finds later in a transcript, because it happened long before. It still counts as a use.

`--since` takes a day, such as `2026-01-31`, or a time, such as `2026-01-31T15:00:00+01:00`. `--topic` prints only the events of one topic.

`--format json` prints one object in each line. The second line above is then:

```json
{"at":"2026-01-31T09:15:20+01:00","topic":"shop","harness":"claude","session":"4f1c","event":"used","id":"f-1a2b3c4d","other":"","cue":"deploy script","query":""}
```

All members are always there, and `""` when there is nothing to say. `event` is one of `came_up`, `used`, `stopped`, `asked`, `found_nothing`, `learned`, `corrected`, `remembered`, `done`, `forgotten`, `pinned`, `unpinned`, `cue_added`, `cue_dropped`, `joined`, `linked`, `unlinked` and `slept`. `other` is the second entry: the new fragment of a correction, the one that is gone after a join, the other end of a link, or the experience that a done intention left. `query` is the text of a search.

With `--follow` the command does not end. It prints the events so far and then each new one as it happens, until you stop it with Ctrl+C. It only reads, so it changes nothing in the brain.

## The list and the nap

The fragments of all topics are in one **list**. It holds 1,000 fragments unless you change it. What is used moves to the front. When the list is full, a fragment at the rear goes. Only the order decides and never the time, so a holiday forgets nothing.

The list has two parts. A new fragment enters the rear part, and gets into the front part when a second session uses it. So one busy day does not push out what helped for months.

Being shown is not a use. A use is when the agent does one of these:

- It opens the source of the fragment.
- It finds the fragment with `synapse brain ask`.
- It **acts on** a fragment it was shown. The hook after a shell command notices this by the words: the command holds words of the fragment that were not yet in the text that brought it up. One that looks like a name or an option, such as `--force`, is enough, otherwise it takes two. Common words, and those that many fragments have, do not count, and neither does a command that failed. The deep sleep finds more of these uses later, in the transcripts.

When a fragment goes, its triggers stay for a while and point to its note. The note itself is never touched.

**Pinned fragments** are outside the list and are never forgotten. Pin a rule that is needed rarely and then badly. Only a pinned fragment stops commands of every kind; the others stop those that [can't be taken back](#how-sure-the-brain-is). One from text that others wrote cannot be pinned.

A **nap** works what happened in the sessions, and what changed in the vault, into the brain. It needs no model and runs in the background. It starts when a session starts or ends, and during a long session when much is waiting. What was learned is known to every session at once and does not wait for the nap. A changed name of a note does.

The nap also takes in the [first sentences of a note](#fragments-and-triggers) that two sessions opened, and makes that fragment again when the note changed. A note that was only found by `synapse brain ask` was not opened. When the note is gone or no longer begins with a whole sentence, the nap takes the fragment out.

## Experience

A fragment as described above is a **fact**: it says what is true, or how to work. An **experience** says what happened in a session: what was done, and why it was done that way. What is still to be done is an [intention](#intentions). The [deep sleep](#deep-sleep) can still keep what is open as an experience, not as an intention, and such a one is forgotten by time like the others, after 30 days.

| | Facts | Experience |
|---|---|---|
| Example | The deploy script needs a clean checkout | The review of the export is half done, because the new number range is missing |
| Kept in | The vault, and fragments of the brain | Only the brain |
| Forgotten | By the order of use | By time |
| Comes up | When a trigger fits | Where a topic stands: at the start of a session there, and elsewhere by its name. The others: when a trigger fits, after the facts. All of them: with `synapse brain ask` |
| How far to trust it | It has a source that can be checked | It is the memory of a day |

An agent sees an experience with its day. It is never sure, so the line begins with ["Check first"](#how-sure-the-brain-is). What the brain calls an *episode* is a session of an agent, here one of Claude Code:

```
- Check first (a memory of 2026-12-23): invoice export: Credit notes have a file of their own, because the old format has no field for them. [e-1a2b3c4d; episode claude:<id>]
```

Each experience has a **matter**, the few words that name what it is about. They are its first trigger. A later experience on the same matter of the same topic replaces the earlier one.

**Where a topic stands.** Each topic has one experience that says where it stands and what comes next. Every session there gets it at its start, in all three harnesses, so "let's go on" is enough. In a session outside of every repository the name of the topic is enough: "how far are we with the tax return?". The sessions share it: each changes what is different now and leaves the rest. It is replaced only with `--replaces` and its id, so that no session overwrites what another one wrote in the meantime.

**Who writes it.** The session itself, when the stop hook asks, or when you say so. With the [deep sleep](#deep-sleep) on, the brain writes where the topic stands by itself, [every 5 turns](#where-a-topic-stands-every-5-turns) and at the end of a session, and the stop hook asks only for the other experiences. When a session wrote none of those, the deep sleep does it later.

**How much, and for how long:**

| | At most | Forgotten after |
|---|---|---|
| Where a topic stands | One for each topic, 1,200 bytes | 30 days without a change |
| What was done, and what the deep sleep kept as open | 5 for each session, 600 bytes each | 30 days |
| Small things beside the work | One of the 5 | 7 days |
| Things that were done or closed, with `--closed` | Among the 5 | 7 days |

All topics together have at most 100 experiences, not counting those on where a topic stands. When there are more, the oldest goes. The nap does the forgetting. Being used does not make an experience last longer. The numbers of experiences and days are [settings](synapse-config.md).

**How one becomes a fact.** An experience may turn out to be true in general. The nap marks it as a candidate when its matter was written about on three different days, or when later sessions used it twice. A candidate is not forgotten for up to 30 days. The stop hook names one to a session at the topic, or to one outside of every repository unless it is private. The session checks it against the repository or the vault and then does one of three things:

- It writes a note, and deletes the experience with `synapse brain forget <id>`.
- It keeps a lesson with `synapse brain learn ... --from <id>`, which deletes the experience too.
- It takes the mark away with `synapse brain unmark <id>`, when it is neither. The time then runs on.

To see all experiences, run `synapse brain list`. You can delete any of them with `synapse brain forget <id>`.

## Intentions

A fact says what is true and an experience says what happened. An **intention** is something to do once, at a moment still to come, such as "after the next release, check the Windows wrappers". It does not repeat: what applies every time is a [pinned fragment](#pinned-fragments-are-rules), and what returns on a schedule belongs in a calendar.

An intention stays open until it is done, dropped or missed, however old it is and however long nobody used it. A nap neither forgets nor ages it. Like an experience it has a **matter**, the few words that name it, and a later intention on the same matter of the same topic replaces the earlier one. It is never sure, so an agent sees it with the day it was made:

```
- Check first (an intention of 2026-12-23): wrappers: Check the Windows wrappers after the release. (from 2027-01-04, before gh release) [i-1a2b3c4d; episode claude:<id>]
```

**Who writes it.** The agent, without being asked, above all for the next actions it states. It marks its intentions done or dropped by itself too.

### When it is due

An intention has one **trigger**, a set of conditions that all have to hold. Each may be left out:

| Condition | Option | Meaning |
|---|---|---|
| A first day | `--from 2026-01-31` | It is not due before this day |
| A last day | `--until 2026-01-31` | It is not due after this day |
| A command | `--before "git merge"` | The command is stopped before it runs |

So an intention without any condition is due from the start. One that would never be due is refused: its first day is after its last, or its last day is before today.

- **At the start of a session** every due intention of the session's topic shows, one line each, however often it has shown before.
- **Before its command** a due intention stops the command once in a session, with its text as the reason. The same command runs when the agent sends it again, also when several intentions or a fragment hold it at once. The command is matched like an entry of `SYNAPSE_BRAIN_IRREVERSIBLE` in [the list of commands](#which-commands-cant-be-taken-back), but naming it does not make it irreversible for fragments. A session that was shown the intention already is stopped too.
- **By its cues and when asked**, as other things in the brain do, whether it is due or not: with a prompt or the result of a command at most one comes up, once in a session, and not in the session that wrote it or was shown it as due. `synapse brain ask` finds it too.

The topic is matched exactly at the start of a session and before a command. An intention without a topic shows there, and stops its command, only in sessions without a topic.

### Done, dropped or missed

- **Done:** `synapse brain remember --closed` on the matter and topic of an open intention removes it, and keeps what you say was done as an [experience](#experience), which is forgotten by time like any other. The limit of experiences for one session does not refuse it. With experiences switched off no experience is left.
- **Dropped:** `synapse brain remember --dropped`, or `synapse brain forget <id>`, when it no longer applies. It leaves nothing.
- **Missed:** its last day is over, whether or not a session ran in between. It is not open any more. The next session of its topic names it once, in one line, and deletes it. It leaves no experience, and one that still matters is made anew. An intention without a last day is never missed, also when it names a command.

### How many

A topic holds at most 10 open intentions, those without a topic counting together. `SYNAPSE_BRAIN_INTENTION_SIZE` changes the number. One more is refused with the list of the open ones, and one of them has to be closed or dropped first.

## Sleep

Once a day the brain sleeps, in the background, when a session starts. There are two kinds, and `SYNAPSE_BRAIN_SLEEP` says which of them run:

| Value | What runs |
|---|---|
| `off` | Nothing |
| `light`, the default | The light sleep |
| `deep` | The light sleep, and then the deep one |

Only one sleep is at work at a time. `synapse brain report` prints what the last ones did.

### Light sleep

The light sleep puts in order what the brain holds. It works only with the brain's own files: it asks no model, reads no transcripts and no notes, uses no tokens, and **nothing leaves the machine**. It runs once a day, whichever harnesses you use, and `synapse brain sleep` runs it at once. It does four things:

1. **Join:** two fragments that say the same become one. The newer text stays, with the cues and the uses of both. When their topics differ, the joined one has none.
2. **Link:** a fragment is [linked](#fragments-and-triggers) to another when at least three sessions used both, and at least half of the sessions that used the first used the other too. [How strong a link is](#how-strong-a-link-is) says more. Two that come from the same note are not linked, because opening the note uses both. Being found by `synapse brain ask` does not count here.
3. **Learn cues from searches:** when a session found a fragment with `synapse brain ask` and then used it, the words of the search become a cue of it. A search with more than five such words teaches nothing, and neither does one for a fragment that has ten cues already. A cue that was dropped is not learned again this way.
4. **Let go of cues:** a cue that came up ten times and never helped is dropped. A fragment that has no cue left stays, and `synapse brain ask` still finds it.

**What is the same:** two texts with the same words in the same order. Upper and lower case, the punctuation around a word and a few filler words, such as "the", "is" or "very", make no difference. Every other word does, because a wrong join loses a lesson and a missed one only leaves a duplicate. So these two are joined:

```
The deploy script needs a clean checkout.
the deploy script needs a clean checkout
```

"Lock before you write" and "Write before you lock" are not the same, and neither are two texts that differ in a "not", a number, or `-D` and `-d`. The same lesson in other words stays there twice.

Some fragments are never joined even when they say the same: two that contradict each other when that is not settled, two that hold for different versions, and private ones of different topics. A pinned fragment is neither joined, linked nor changed.

The light sleep writes no text of its own. A day on which it did nothing has no report of it.

#### How strong a link is

The strength of a link from A to B is `R / (R + K * L)`. `R` is the number of sessions that used both, `L` the number of those that used A without B, and `K`, which is 1, says how much a session without B weighs. A session that was over before B was there does not count, because it could not have used B.

| | Both | A alone | B alone | A to B | B to A |
|---|---|---|---|---|---|
| They belong together | 3 | 1 | 1 | 75 % | 75 % |
| Both are used often and met by chance | 3 | 37 | 27 | 8 % | 10 % |
| A is rare, B is used often | 3 | 0 | 37 | 100 % | 8 % |

A link is made from 50 % on and goes when its strength falls below 30 %, so that it does not come and go. The third row gives a link one way only: A brings up B, and B does not bring up A.

### Deep sleep

The deep sleep learns from what happened. It is **off by default, because it sends text to a model and uses tokens**. Turn it on with:

```sh
synapse config set SYNAPSE_BRAIN_SLEEP deep
```

It then runs in the background when the first session of a day starts, once a day for each harness you use. It asks the default model of that harness, through the harness's own program. The model gets no tools that read or send anything; see [below](#what-the-model-can-do). The run does this:

1. **Replay:** reads the transcripts of past sessions, at most 30 days old, and looks for knowledge that was missing, above all where you or a test corrected the agent. For a session that kept no [experience](#experience), it also writes what happened or is still open, and where the work stood, with the day of that session. When there is a [personality](#personality), it also looks for traits that showed in the agent.
2. **Condense:** takes the main points out of notes that changed or were used, at most three fragments for each.
3. **Test the new triggers** against the newest 100 sessions in which something happened, without a model. One that comes up mostly for nothing is made narrower or dropped.
4. **Compare** fragments about the same subject. When two contradict each other and both were tested with the same version, the later test wins. Otherwise you decide.
5. **Look for facts among the experiences:** asks which experiences of a topic say the same in other words. When they are from three different days, the last one becomes a candidate for a fact. It asks only when a topic has enough of them and a new one.
6. **Dream:** asks whether three distant fragments share a pattern. The answer is kept as a guess, and goes after three deep sleeps if nothing used it.
7. **Report:** writes what it did in plain sentences. `synapse brain report` prints it.

**What the model sees:** the text of your prompts, the answers of the agent, the shell commands and their results, and the text of notes. The transcript of a session goes only to the harness it was made in, never to the model of another provider. The lessons, the experiences and where the work stands are shared between the harnesses, so the model of one gets to see what a session of another wrote there. The same goes for the personality: its seed, its traits and those that are only noted go to the model of each harness.

**What it costs:** at most `SYNAPSE_BRAIN_SLEEP_TOKENS` a day, 300,000 unless you change it, for all harnesses together. The run estimates each question before it asks and leaves out one that would go over, so the limit can be missed by a little. What was not reached waits for the next run. Every question also carries the harness's own instructions: about 3,400 tokens with Claude Code and about 15,000 with Codex, measured with a question of one line.

#### What the model can do

The questions hold text that others may have written, such as a web page an agent read. So the model must not be able to act on an instruction in it:

- **Claude Code** gets no tools and no MCP servers.
- **OpenCode** has every permission denied.
- **Codex** has no switch for all tools at once. The run switches off the shell, web search, image reading and image generation, the browser, apps, plugins, subagents and every MCP server you configured. Four things stay: the clock, a question to you that nobody answers, the listing of MCP servers, which is empty, and `apply_patch`, which can write nothing because the sandbox is read-only and nobody can approve a write. If the list of your MCP servers cannot be read, Codex is not asked.

The deep sleep only reads the vault. It writes nothing but the brain's own files.

### Where a topic stands, every 5 turns

[Where a topic stands](#experience) helps the next session only when it is right, and an agent at work forgets to write it down. So with `SYNAPSE_BRAIN_SLEEP` set to `deep`, the brain writes it itself while you work. Every 5 turns, and when a session ends, a hook starts a run in the background. The session does not wait for it and is told nothing. The run does this:

1. It reads what is new in the transcript of the session since the last time.
2. It asks the default model of the harness the session runs in what is different now. The model carries on what is there, changes what is no longer true and leaves the rest. It is asked for what a repository cannot tell: what is being done, why, what was decided and what comes next. When another session wrote it after some of the new steps, the model only adds what is missing from those, and carries it on with the later ones.
3. It writes the answer. When what is there is still right, or the new part is about something other than the topic, it stays as it is.

When nothing new happened, nobody is asked. When another session wrote where the topic stands while the model was asked, that text stays, and the next run starts from it. Only one run at a time works on a topic; another one waits for it, up to 5 minutes. When a run fails, everything stays as it was, and the next one makes up for it.

You or the agent can still write it with `synapse brain remember --stand`. When that is about the topic of the folder, the 5 turns begin again. It is private only when the one before was.

**What the model sees:** the new part of the transcript, a few steps before it and where the topic stood. As in the deep sleep, the transcript goes only to the harness it was made in, secrets that Synapse recognises are taken out, and the model [cannot act](#what-the-model-can-do) on what it reads. Where the topic stood may have been written by a session of another harness.

**What it costs:** an estimated 5,000 to 10,000 tokens for each run with Claude Code, and 20,000 or more with Codex, because its own instructions are longer. There is no limit for a day, and these tokens do not count against `SYNAPSE_BRAIN_SLEEP_TOKENS`. To have fewer runs, set `SYNAPSE_BRAIN_STAND_TURNS` to a higher number. With 0 there are none, and the stop hook asks the agent again.

**Check before acting on it.** The text may name the state of a branch or a pull request, but git and the host know it better. A session looks it up there before it acts on it.

## Personality

Every session starts as the same standard agent. With a **personality** it starts with a character of its own: how it talks, what it finds interesting, how it goes about its work. All sessions of Claude Code, Codex and OpenCode share one, and each gets it at its start.

It is the character of the agent. It is not a copy of you and not a list of your preferences. It does not change what the agent may do, what you tell it, or its honesty, and the agent is told not to agree only because that is welcome.

**The seed.** There is no personality until you begin one with a seed, a text of at most 2,000 bytes:

```sh
synapse personality seed "Curious and dry. Likes to know why something was built that way."
```

The seed is a starting point and no rule. The personality may move away from it, contradict it, and in the end keep nothing of it. The agents are told so.

**How a trait enters.** A **trait** is one sentence that says how something shows, such as "Explains a hard problem with a comparison from the kitchen." The agents notice traits and are told not to invent any. There are two ways, and both count together:

- **The session itself**, when the stop hook asks. It gets the traits that are known, so that it names the same one again and not a similar one. This works without the deep sleep.
- **The [deep sleep](#deep-sleep)**, when it is on. It looks for traits in the transcripts.

A trait enters when it has shown in three sessions on three different days, so one silly afternoon does not become a character. Until then it is only noted. At most 24 are noted at a time; when there are more, the one that has not shown for the longest time goes.

**How a trait leaves.** The personality has twelve traits at most, and the seed counts as one of them. When it is full and another trait enters, one has to go: the one that has not shown for the longest time, or a random one with `SYNAPSE_PERSONALITY_EVICT` set to `random`. The seed can go like any other.

**When sessions differ**, the last one wins. All of them are written, one after the other, and none is refused. Where two traits contradict each other, the newer one counts.

There are five commands:

```
synapse personality seed "<prompt>"     begin one, also with --file <path> or from standard input
synapse personality notice "<trait>" --session <harness>:<id>
                                        say that a trait showed in this session
synapse personality show                the seed and the traits
synapse personality log                 what changed, when and from which sessions
synapse personality reset [--to <date>] go back to the seed, or to the end of a day
```

`notice` is for the agents; the stop hook gives them the whole command. The report of the deep sleep says which traits entered and left in that run, and `synapse personality log` says it for all of them. A reset deletes nothing: the log keeps what was there before, and `--to` can bring it back.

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

## Switching parts off

The settings are in `synapse.conf`. `synapse config set <KEY> <value>` changes them, and so does the page Brain in the settings of [Synapse Desktop](../desktop/settings.md#brain).

| To switch off | Set |
|---|---|
| The brain as a whole | `SYNAPSE_BRAIN` to `off` |
| Fragments and lines about notes with prompts and commands | `SYNAPSE_BRAIN_LOOKUP` to `off` |
| Stopping a command, also by an intention | `SYNAPSE_BRAIN_STOP` to `off` |
| Experience: it neither comes up nor is written. Intentions stay, and a done one leaves no experience | `SYNAPSE_BRAIN_EXPERIENCE` to `off` |
| The personality: it is neither loaded nor changed | `SYNAPSE_PERSONALITY` to `off` |
| Both sleeps | `SYNAPSE_BRAIN_SLEEP` to `off` |
| Everything that asks a model: the deep sleep and the runs every 5 turns (off by default) | `SYNAPSE_BRAIN_SLEEP` to `light` |
| Only the runs every 5 turns and at the end of a session | `SYNAPSE_BRAIN_STAND_TURNS` to `0` |

With `SYNAPSE_BRAIN_SLEEP` set to `deep`, both sleeps run, and the brain writes where a topic stands. Any other value counts as `light`.

With the brain off as a whole, the hooks behave as they did before there was one, and nothing is recorded. What the brain knows stays on disk and is there again when you switch it on. The other settings, such as the size of a list, are in the [configuration reference](synapse-config.md).

## Deleting the brain

Delete the folder `brain/` in the work directory. The vault is not touched. What is lost is everything that is only in the brain: lessons without a note, all experiences and intentions, the personality with its seed, pins, the order of the lists and the reports. If the brain is still switched on, the next session begins a new one, so switch it off first if it is to stay away.

To delete only the personality, delete `personality.jsonl`. The rest of the brain stays, and you can begin another personality with a new seed.

## Known limits

- That an agent acted on a fragment is noticed only in shell commands, and only by the words. When an edit of a file or an answer follows from a fragment, nothing notices it at that moment.
- Three sessions and 50 % for a link, 30 % to keep it, and two sessions for the fragment of a note are a first guess. Real use has yet to show whether they are right.
- Another version is noticed only next to the name of the tool, as in `hurl 6.1` or `hurl --version`.
- The words of a cue have to occur as they are. A synonym or another form of a word needs a cue of its own, and a typing error brings up nothing.
- `Bearer` and `Basic` count as the start of a secret in ordinary text too, so "Basic auth" is recorded as "Basic [secret]". A password given as a separate word, such as `--password x`, is not recognised.
- A command inside quotes, such as `bash -c "rm x"`, is not seen as one that can't be taken back.
- The record only grows. Nothing shortens it.
- The brain is not shared between machines. A second machine starts its own from the vault, without the lessons, pins and experiences of the first.
- A question to a model has no time limit. One that hangs keeps other sleeps away for up to two hours, but no session waits for it.
- With OpenCode on Windows, a long question of the deep sleep fails, because the system limits the length of a command line.
- A session of fewer than 8 turns is not asked for experience, and with the deep sleep on none is asked before the 25th turn. A short session leaves some only when you say so, or when the deep sleep is on.
- OpenCode does not tell when a session ends. What happened after the last run is missing from where the topic stands until the session goes on. The deep sleep makes up for it only when the session kept no experience itself.
- A run that brings where a topic stands up to date reads at most 60 KB of new steps. When there are more, it reads only the newest.
- A trait that the model words in a new way counts as a new one, unless it sees that it is one of those it was given.
- The deep sleep does not go back to what it has read. Sessions it read before there was a seed do not count for the personality.
- The agents are told to keep private things and praise for agreeing out of the personality. Whether they do depends on the model. Synapse checks only the length of a trait and refuses one with a secret it recognises.
- With several harnesses in daily use, an unused guess can be gone after a day, because the deep sleeps of all of them count.
- The deep sleep has been tested only with a scripted model. How good its lessons are with a real one is not known yet.
