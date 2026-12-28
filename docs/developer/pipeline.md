# How Synapse Pipeline works

What `synapse-pipeline` does underneath [the commands](../cli/synapse-pipeline.md): the engine that decides what
runs next, the harness sessions it starts, the record each run leaves and the protocol a running one answers.
[Pipelines](../user/the-pipelines.md) says what they are for.

## The engine

![A run: the definitions are resolved into one pipeline, the engine asks a chain of runners for one session at a time, and the recorder keeps the record and answers the socket](../diagrams/synapse-pipeline-run.png)

The sources are in `synapse_pipeline/src/`:

| Folder | What it holds |
|---|---|
| `language/syntax` | The lexer and parser of `.synapse` files. |
| `language/definitions` | Validation, and the resolution of a pipeline with its systems, agents and prompts into the one thing a run works from. |
| `runtime/engine` | The state machine: a step, its result, the edge that leaves it. |
| `runtime/sessions` | The runners, and what each harness is asked and answers. |
| `runtime/inspection` | The record of a run, the socket, continuing a run. |
| `commands` | One unit for each subcommand. |
| `adapters`, `platform` | The disk, git, processes and terminals, and the fakes the tests use. |

A step is resolved once, before the first session, and the configuration is settled once too: a definition,
a variable or a setting that changes afterwards reaches no run that has begun.

### The state of a run

![The states of a run: running, asking, completed and failed](../diagrams/synapse-pipeline-states.png)

Everything a run needs to go on is in one `synapse-pipeline-state/v1` document: the step to run, what the
last step gave, how often each edge has fired and what failed. It holds nothing that lives only in a
process. So `run` drives the engine in a loop, while [`next`](../cli/synapse-pipeline.md#running-in-a-session)
prints the state after one step and lets the caller keep it, and both apply the same edges, guards, bounds
and step ceiling.

The engine takes a running state and runs its current step:

1. It fails the run when it has taken as many steps as it may.
2. It asks the runner for the step's session, again up to the step's `Retries` more times after an
   execution error or a result that fails its checks.
3. It checks the result: the envelope `{"outcome", "summary", "data"}`, a declared outcome and the
   declared data.
4. It tries the edges that leave the step in the order written. The first that fires takes the run along
   it, the first that needs a yes leaves it asking, and with neither the run goes on to the next step
   declared.

A step with `Pipeline` first runs that pipeline as a child run, a `synapse-pipeline run` of its own with its
own record, and then its session is told how the child ended. A step that fails after its retries goes on at
its handler when it has one. A failure never advances a pipeline.

### Runners

The engine asks a `Session_Runner` for one session and gets back a checked result or a failure. It cannot
tell how the session was run.

| Runner | What it does |
|---|---|
| `Process_Runner` | Runs the harness without a terminal, under the step's time limits. |
| `Interactive_Runner` | Runs the harness on the terminal of the run and reads the transcript the harness writes. |
| `Scripted_Runner` | Answers from a file, so that a pipeline runs without a harness. |
| `Quota_Runner` | Wraps one of these and waits out a used-up quota. |
| `Recording_Runner` | Wraps that, and keeps the session's events, transcript and patch in the record. |

The record is written on a best effort: the registry tries a write again, then leaves it out with a warning,
and the run goes on. [The command lines the runners start](harness-integration.md#headless-sessions) are one
for each harness.

## Harness sessions

In a run that can ask (see [Runs without a terminal](../cli/synapse-pipeline.md#runs-without-a-terminal)), the harness keeps the
step's session, so that it can be carried on. Claude is started with `--session-id <uuid>` and without
`--no-session-persistence`, and its result schema also allows a question. Codex is started without
`--ephemeral`. OpenCode keeps its sessions anyway. An answer resumes the session headless, with the
answer as its next message: `claude -p --resume <id>`, `codex exec resume <id>` or
`opencode run --standalone --session <id>`, each with the step's permissions, model and effort. `attach`
opens the session on a terminal instead: `claude --resume <id>`, `codex resume <id>` or
`opencode --standalone --session <id>`. A kept session stays with the harness after the run, so a step's
Claude session shows up in Claude's own `/resume` list. An unattended run keeps no session, unless
it has [`--wait-for-quota`](../cli/synapse-pipeline.md#quota).

## The record of a run

The directory of an execution's record holds:

```
execution.sock      only while the run is going, and only when its path is short enough
run.lock            held by the program that runs it, for as long as that program lives
execution.json      the summary, replaced as the run goes on
name                the run's name, only when it has one
events.jsonl        one event a line, as the socket gives them
description.json    the pipeline the run was last started with, as the socket answers `pipeline`
definitions/        the definition files of that start, laid out as a configuration directory
  synapse-pipeline/
    Develop_Feature.synapse    the pipeline, and every system, agent and prompt a step was built from
transcripts/
  1-Develop-1.jsonl   what a harness printed for one step attempt, as it printed it
  2-Review-1.jsonl
patches/
  1-Develop-1.patch   what that attempt changed in the folder it worked in, as `git diff` prints it
outputs/
  1-Develop-1.json    the result that step visit reported, as the run read it when it chose the route
waiting.json        what a run without a terminal waits for, only while it waits
reply.json          the reply `answer` or `attach` gives it, until the run has read it
pause.json          what `pause` or `resume` asks of it, until the run has read that it may go on
```

`run.lock` says whether a program has the run. The operating system lets go of the lock when the program ends,
however it ends, so a run whose program was killed is not taken for a running one, also when another program has
its process id by then. The file itself stays. For a record without one, which an older version wrote, the
process id decides.

`name` holds the run's name as it was given, with no line break after it. `run --name` writes it when the run
begins, and `name <execution-id> <text>` replaces it at any time, whether the run is going on or over; it does not
ask the run. `name <execution-id>` with no text removes the file. The file is replaced whole, so a reader sees the
old name or the new one. The name is kept apart from `execution.json` because the run rewrites that file as it
goes, and a rename there could be lost. A run that was never named has no `name` file.

`execution.json` has `format` `synapse-pipeline-execution/v1`, the execution's `id` and `pipeline`, the
`directory` the steps worked in, when it `started` and `ended`, its `status` (`running`, `completed` or `failed`), its `current_step` and the run's
`state`, `attention` while a run that a person can answer goes on (an interactive run or a run without a
terminal) and while any run is paused or waits for a quota, `command` while a call of the agent is open in a headless session, as
[`info` gives it](../cli/synapse-pipeline.md#inspecting-a-run), and `selection` when the run was started with
`--harness`: an object with the `harness` (`Claude`, `Codex` or `Opencode`) and, when chosen, the `model` and
`effort`. It also has `pid`, the process id of the `synapse-pipeline run` that records it, so a program can stop
that run, and, for a child run, `parent`: an object with the parent's `execution` id, the `step` that started
the child and that step's `visit`. While the run asks whether an edge may be taken, it has `asked` as well: an
object with the `state` that asks and, as `before`, the state the finished step was run from. It stays when the
run fails as `unanswered` at that edge, and is gone once the run goes on. [`run --continue`](../cli/synapse-pipeline.md#continuing-a-run)
needs it to ask again. Each try of a step has a transcript of its own, named for the run's step count, the step and the try, and a
`session.started` event, recorded before the session runs, and a `session.finished` event that say where it is.
A transcript is what the harness printed, one JSON event per
line: Claude's session events ending with its `result`, Codex's `--json` events and OpenCode's `--format json`
events. They hold the tool calls and file changes as well as the messages. A process runner writes the
transcript while the step runs, so the file grows. An interactive runner also writes it while the step
runs, from the harness's transcript as far as it is read, and replaces it with the whole transcript when
the session ends; a runner that writes none leaves it missing until the session ends, or for good. `session.started` has the `attempt`, the `visit`, the `transcript` path and the
`before` tree id, or null when no snapshot was made.

A step's `outputs/` entry is the result of a step visit the run routed on, as the runtime read it: its
`outcome`, `summary` and `data`. It is named for the run's step count, the step and the try that was accepted,
so a try whose answer was refused and retried leaves no output of its own. A visit that failed leaves none, and
a run recorded before outputs were kept has no `outputs/` folder. A pipeline step also keeps the input it
gave its child run there, as `<visit>-<step>-<attempt>-child-input.json`; the child is started with that file.

While an interactive run [asks about an edge](../cli/synapse-pipeline.md#interactive-runs), the `state` in `execution.json` has `status`
`asking` and names the edge, the summary's own `status` stays `running` with the step that has just finished as
`current_step`, and `attention` is `waiting` with the question as its reason. That step's output is written before
the first question, so it can be read while the run waits, and it stays if the run then fails or is stopped.

While a run without a terminal [waits for a person](../cli/synapse-pipeline.md#runs-without-a-terminal), its `attention` is `waiting`
with the question as its reason and `kind`: `question` for a step's question, `edge` for an edge with
`Ask`, `command` for a command that runs very long and `steps` for a run that asks for more steps. While it is
`command`, the step's session still runs. An interactive run's attention has no `kind`. The run also writes
`waiting.json`, whose `kind` is the same word:

```json
{"kind": "question", "step": "Implement", "visit": 2, "attempt": 1,
 "question": "Which branch should the fix go to?", "harness": "Claude",
 "permissions": "Workspace_Write", "model": null, "effort": null,
 "session": "4f1c...", "directory": "/home/me/project", "home": "/home/me",
 "day": "2026/12/12", "since": "2026-12-12T10:04:31+01:00"}
```

`permissions`, `model` and `effort` are the step's, and `session` is the harness's id of the step's
session (null when there is none, as in a scripted run), so `attach` can open it as the step ran it.
`answer` and `attach` write `reply.json`: `{"answer": "<text>"}`, `{"take": true}`,
`{"attached": <process id>}` or `{"detached": true}`. A question takes no `take`, `steps` takes no `answer`, and
only `question` and `edge` can be attached to; the run removes a reply that does not fit. The first two also have `"by": "<name>"` when `answer`
was given `--by`. The run writes `{"done": true}` there when an
attached session gave the step's result, so that `attach` lets go. `answer` and `attach` write the reply
only when there is none, so of two people answering at once one is refused, and `{"attached": ...}` stays
while the session is open, so a second `answer` or `attach` is refused. The run stops watching an
attached session when `attach` ends, or when its process is gone, and waits again. The run removes both
files when the wait is over, also when a question about a command goes away by itself, and a new wait removes a reply left from an earlier one. Only a
[continued](../cli/synapse-pipeline.md#continuing-a-run) run that asks again takes an answer that is already there. A session resumed with an answer writes into the same transcript, after a line
`{"type": "synapse.answer", "text": "<answer>"}`. For an answer given with `--by`, that line also has `by`, and
its `text` is the whole message the session got, with the line that names who answered. A session resumed
after a used-up [quota](../cli/synapse-pipeline.md#quota) gets its message from the run and not from a person, so its line is
`{"type": "synapse.message", "text": "<message>"}`.

`pause` and `resume` write `pause.json`, for every kind of run:

```json
{"paused": true, "by": "claude", "since": "2026-12-17T13:50:00+01:00"}
```

`paused` is `false` once `resume` was called and until the run has read it. `by` is left out when the person
asked. The run reads the file before it starts a step, and once a second while it holds. It removes the file
when it goes on and when it is over. While it holds, its `attention` has the state `paused` and no reason, and
its `current_step` is the step that comes next. A file that is not such a request counts as none.

While a run waits for a used-up [quota](../cli/synapse-pipeline.md#quota), its `attention` has the state `quota`, what the harness said as the
reason, and the time the wait ends as `until`:

```json
{"state": "quota", "reason": "You've hit your limit · resets 3pm (Europe/Zurich)",
 "since": "2026-12-17T13:50:00+01:00", "until": "2026-12-17T15:01:00+01:00"}
```

Its `current_step` is the step that waits. It reads `pause.json` once a second then too. When `pause` holds it there,
the state is `paused` and the `current_step` stays that step.

`description.json` is the `synapse-pipeline-description/v1` document that `show --format json` prints, as the
run resolved it when it began: its steps and edges with the harness, permissions and timeouts each step runs with,
and the limits. `definitions/` holds the files as they were when the run began, so editing or removing a
definition afterwards does not change what the record says. `run --continue` writes both again, so after it the
record has the definitions of the last start and not those of the earlier ones. A file that cannot be read when the
run begins is left out. `XDG_CONFIG_HOME=<record>/definitions synapse-pipeline check <pipeline>`, with `SYNAPSE_PIPELINE_PATH`
unset, resolves the pipeline from those files; what comes from the environment, such as the default harness and
the limits, is the environment's of the moment, and `description.json` is what the run had.

These copies are history. Nothing runs from them: `run` resolves a pipeline from the definition directories as
they are when it starts, and so does `run --continue`, so running a pipeline again runs the files as they are then, not the ones an earlier
record kept.

## The socket

The run listens on a Unix domain socket at `$SYNAPSE_WORK_DIR/pipelines/<execution-id>/execution.sock`, in
the directory of its record, which only the user can enter, and removes the socket when it ends. A socket that cannot
be made is reported with one warning line when the run starts. A Unix socket's path is limited to about 100 bytes. When the path in the record directory would be longer, as with a long
home directory, a long `SYNAPSE_WORK_DIR` or a long execution id, the run listens at `/tmp/synapse-pipeline-<uid>/<hash>.sock`
instead: `<uid>` is the user's numeric id and `<hash>` the 64-bit FNV-1a hash of the record directory's real path, in 16 hex digits.
That directory is made with mode 0700, and the run does not listen there if it is a symbolic link, belongs to another user or others
may use it. `list`, `info`, `cleanup` and Synapse Desktop find the socket by the same rule.

On Windows a run listens on a named pipe, `\\.\pipe\synapse-pipeline-<execution-id>`, in place of a socket.
`list`, `info` and `cleanup` find and ask it as they do a socket. The pipe refuses clients on other machines but has
the default access of a pipe.

## The protocol

Another program can speak to a run directly. It sends one JSON request ended by a line feed (or by the
end of what it sends) and reads one JSON answer: `{"ok": true, "result": ...}` or
`{"ok": false, "error": "..."}`.

| Request | Answer |
|---|---|
| `{"command": "info"}` | execution id, pipeline, status, current step, steps run, `started`, `ended`, failure, and `command` while a call of the agent is open |
| `{"command": "state"}` | the run's state |
| `{"command": "pipeline"}` | the pipeline the run executes: its steps, edges and limits |
| `{"command": "events", "after": 12}` | the events after sequence number 12 (all, without `after`) |
| `{"command": "query", "expression": <rule>}` | the rule evaluated as [`info --query`](../cli/synapse-pipeline.md#inspecting-a-run) does |

The pipeline is described by one document, `synapse-pipeline-description/v1`, which is what the run
resolved when it started, so it is right even if a definition file is edited later. Its members are
fixed names, and a change to them is a new format.

| Member | Content |
|---|---|
| `format` | `synapse-pipeline-description/v1` |
| `name` | the pipeline's name |
| `input` | the pipeline's `Input`, or null when it has none: `fields` in the order declared, each with `name`, `type`, `required`, `description`, and `min_length`, `const`, `pattern`, `enum` and `items` when written (`items` is a type name or `{"fields": [...]}` in the same shape); `checks` as written; and `single_text_field`, the field a plain string fills, or null |
| `data` | the pipeline's `Data`, or null when it has none: `fields` in the order declared, in the shape of `input`'s fields |
| `steps` | in the order declared: `name`, `harness`, `model`, `effort`, `permissions` (the level in effect), `timeout_seconds` (the limit in effect, or null without one), `idle_timeout_seconds` and `command_timeout_seconds` (how long a headless session may print nothing without and with a running command), `retries`, `pipeline`, `choice`, `data`, `outcomes`, `role`, `assignment`, `origins` |
| `edges` | in the order declared: `index`, `from`, `to`, `guard` (an array for a list of patterns, an object for a JsonLogic rule; null when unconditional), `max_iterations` (null when no number bounds it), `while_decreasing` (the data field named, or null), `max_extensions` (null when the edge has none) |
| `limits` | `default_timeout_seconds` (null without one), `default_idle_timeout_seconds`, `default_command_timeout_seconds`, `step_ceiling` (null without one), `runner` |

`pipeline` is the one pipeline the step runs as a child run, or null. `choice` is the pipelines the step
[chooses from](../cli/synapse-pipeline-language.md#choosing-the-pipeline-by-a-condition), as
`{"cases": [{"when": <rule>, "pipeline": <name>}], "else": <name>}`, or null. A step with a `choice` has
`pipeline` null.
`data` is the step's `Data`, or null when it has none: `fields` in the order declared, in the shape
of `input`'s fields, and `checks` as written. `outcomes` is null when the step declares none, or a list
of `{"word", "meaning", "data"}`, where `data` is that outcome's fields in the same shape, or null.
Names are already replaced by the pipeline's declarations, and each field of a step's or an outcome's
`data` has `from`: `pipeline` when the step named it, `step` when it is written inline.
`role` and `assignment` are `{"kind": "prompt", "text": ...}` or null; a named prompt is described by
its text. `origins` lists the system, the agent and the prompts a step was built from, each with
`kind` (`system`, `agent` or `prompt`), `name` and `file`. An edge's `index` counts from 0 and is its position in `state.fired`.
The configuration's environment values are not part of it.

Events are `run.started`, `step.started`, `session.started`, `session.finished`, `session.waiting`,
`session.resumed`, `session.answered`, `session.withdrawn`, `session.attached`, `session.detached`, `edge.asked`,
`edge.answered`,
`quota.waiting`, `quota.over`, `child.started`, `child.finished`, `failure.caught`, `step.finished`, `run.paused`, `run.resumed`, `run.continued`,
`run.completed` and `run.failed`, each with a sequence number,
the step and a detail object; the last 200 are kept.
`child.started` is recorded when a pipeline step starts its child run, and `child.finished` when the child has
ended. The detail of both has the `pipeline` the child runs, its execution id as `child`, and the step's `visit`
and `attempt`. That of `child.started` also has `case` when the step chose the pipeline: the position of the case
that was true, counted from 1, or `"else"`, and `continued: true` when the child is an earlier one that is
[continued](../cli/synapse-pipeline.md#continuing-a-run). A child that had completed before its parent was continued is not started again, so
only `child.finished` is recorded for it then. That of `child.finished` also has `status`: `completed` with the child's `outcome`, or `failed`
with the failure's `kind`, the `step` it failed at (empty when it failed before its first step) and the
`message`. A child that is refused before it would start, such as one whose input is refused or that would be nested too
deep, records neither.
`failure.caught` is recorded in place of `step.finished` when a step fails and a handler catches the failure. Its
step is the step that failed, and its detail has the failure's `kind` and `message`, the `handler` the run goes on at,
the failed `visit`, and `child`, the failed child run's id or null. The failed visit keeps its failure in the record,
and the run's status stays `running`.
`edge.asked` is a question about taking an edge past its limit and `edge.answered` its answer. The detail of both has the
`edge` (counted from 0, as an edge's `index`), `from`, `to`, `extension` and `max_extensions`, and that of the answer
also `answer`, `yes` or `no`. For an edge with `Ask`, the detail of both has `edge`, `from`, `to` and `ask: true`
instead, and the answer is `take`, or `instructions` with the text in `instructions`. The session that instructions
open is recorded as any session, and its `session.started` has `continued: true`. Both questions' events come before the step's `step.finished`, `run.completed` or `run.failed`. In an
interactive run, a question about an edge records no `session.waiting` or `session.resumed`, since no
session is open while it is asked. In a run without a terminal, an edge with `Ask` records
`session.waiting` with `kind` `edge`, and `edge.answered` is `take`, `instructions`, or `attached` when an
attached session gave the step's new result. `take` and `instructions` also have `by` when the answer was
given with `--by`; `instructions` is the text as it was given.
`session.waiting` is recorded when a run starts to wait for a person, with the reason and, in a run without
a terminal, the `kind`. `session.answered` is recorded when a run without a terminal reads an answer, with
`answer` (the text) or `take: true` in its detail, and `by` when the answer was given with `--by`.
`session.withdrawn` is recorded when a question about a command goes away without an answer, because the session
printed something again or ended; its detail is null. `session.attached` is recorded when `attach` opens the
session, with the `pid` of the `attach` process, and `session.detached` when the person left it without a
result.
`run.paused` is recorded when a run begins to hold before a step, and `run.resumed` when it goes on. The step of
both is the one that comes next, or the one that waits for a quota, and their detail has `by` when `pause` or
`resume` was given `--by`, and is null otherwise. A pause that was taken back before the run held records neither.
`quota.waiting` is recorded when a run begins to wait for a used-up quota. Its detail has `reset`, the time as the
harness said it or null, and `until`, when the wait ends. `quota.over` is recorded when that time has come or
`resume` ended the wait, and its detail has `by` when `resume` ended a wait nobody had paused and was given `--by`,
and is null otherwise. A wait that
`pause` held records `run.paused` and `run.resumed` before its `quota.over`. Both come between the step's `session.started` and
`session.finished`, which are recorded once however often the run waits.
`run.continued` is recorded when `run --continue` goes on with a run. Its step is the one the run goes on at, and its
detail has `after`, `interrupted` or `failed`, and `failure`, the failure as `<kind>: <message>` or null. The sequence
numbers go on after the last recorded event, and no second `run.started` is recorded:

```json
{"after": "failed", "failure": "execution_error: stopped after 15 minutes without output and without a running command"}
```

Any other command is an error.
A request over 4 KiB is refused and an answer over 1 MiB is replaced by an error. A client that
connects and says nothing is dropped after two seconds. A client that misbehaves, or an error in
serving one, never affects the run.
