# Synapse Pipeline

`synapse-pipeline` runs **agent pipelines**: a set of steps, written in a small declarative language,
where every step is one session of a coding agent (Claude Code, Codex CLI or OpenCode), without a
terminal unless the run is interactive, and a step's result decides which step runs next. A review that sends work back to development is a
pipeline; so is a chain of "write it, test it, document it".

It is a separate program from `synapse` and does not use the Vault or the code index. Definitions are
plain files, a run keeps its state in memory while it goes, and nothing is written to disk.

The language is described in [synapse-pipeline-language.md](synapse-pipeline-language.md) and every
command's options in [cli.md](cli.md).

## Install

```sh
npm install -g @imunitic/synapse-pipeline
```

The package depends on a package per platform (`@imunitic/synapse-pipeline-darwin-arm64` and so on)
that npm picks for the machine, so there is nothing to build or download afterwards. The harnesses a
pipeline uses are installed separately and must be on `PATH` when it runs. `synapse-pipeline --version`
says which version is installed; a release sets it from its tag, and a build from a checkout says
`0.0.0-dev`.

### The skill for writing pipelines

The package also carries a skill that teaches an agent the definition language and the workflow of
writing a pipeline: ask for what is missing, write the pipeline, system and agent files into
`~/.config/synapse-pipeline/`, run `check` and `show`, and hand them over without running anything.
Install it for a harness with

```sh
synapse-pipeline-setup configure claude     # or codex, or opencode
```

and then ask the agent to craft a pipeline for a workflow. The skill goes to the harness's skills
directory (`~/.claude/skills`, `~/.codex/skills`, `~/.config/opencode/skill`) and only ever replaces or
removes what an earlier install put there. The work is done by the program itself,
`synapse-pipeline configure <harness>`, which installs the skills found under `skills/` in the folder
`SYNAPSE_CONTENT_ROOT` names; `synapse-pipeline-setup` runs it with the folder of its own package.

## A first run

Put the definitions in `~/.config/synapse-pipeline/` (or any directory listed in
`SYNAPSE_PIPELINE_PATH`). `Develop_Feature.synapse`:

```
Pipeline Develop_Feature {
   Develop [Harness => Claude, Prompt => "Implement the supplied task."];
   Review  [Harness => Codex, Permissions => Read_Only, Prompt => "Review the change."];
   Review -> Develop [When => Changes_Requested, Max_Iterations => 5];
}
```

```sh
synapse-pipeline check Develop_Feature      # validate it; nothing is run
synapse-pipeline show Develop_Feature       # describe its steps, settings and edges
echo '{"task": "add a --verbose flag"}' | synapse-pipeline run Develop_Feature --input -
```

`run` prints one line per step to standard error as it finishes, and the last step's result as JSON to
standard output. `--id <execution-id>` gives the run its id, of 1 to 64 letters, digits, `_` and `-`, instead of
one drawn, so a caller knows it before the run begins: `info <execution-id>` and the record's directory are
named by it. It needs a work directory, which there is unless there is no home directory either, and an id that is taken is an error, not replaced by another. `--name <text>` gives the run a name for people, shown by `list` and `info`: one line of 1 to 120 characters, not only spaces. A name that does not fit is a usage error, and nothing runs. A name that cannot be written is reported with one warning line, and the run goes on:

```
step Develop: Done -> Review
step Review: Changes_Requested -> Develop
step Develop: Done -> Review
step Review: Approved -> done
{"outcome":"Approved","summary":"Looks good.","data":{}}
```

The exit code is 0 when the run completes, 1 when a step fails or the pipeline cannot be run, and 2
for a usage error.

A pipeline that declares its `Input` (see [the language reference](synapse-pipeline-language.md#input))
holds the input to it before anything else happens. An input that breaks it is refused before any
session starts and before any record is made: every problem is written to standard error as
`error: <problem>`, and the exit code is 2. `check <pipeline> --input <file>|-` checks an input the same
way without running anything, and exits 0 when it is accepted. A pipeline without `Input` takes any
input, or none.

`--data <file>|-` gives the input another way: a JSON object the input is taken from, as a
[pipeline step](synapse-pipeline-language.md#running-another-pipeline) takes its child's input from
the `data` it is given. Only the members the pipeline's `Input` declares are kept, and a pipeline
without `Input` gets the whole object. Data that is not a JSON object, such as a list or a string, is
refused with exit code 2. It cannot be given together with `--input`.
`--parent <execution-id>/<step>/<visit>` and `--depth <n>` are what a pipeline step passes when it
starts its child run: the run, step and visit that started it, kept in the child's record, and how
deep the child is nested, 1 to 5 (1 without it). A depth above 5 is refused with exit code 1.

## Sharing a pipeline

`export` writes a pipeline and every definition it needs as one JSON document, and `import` brings
that document into another machine's definitions:

```sh
synapse-pipeline export Develop_Feature --out Develop_Feature.json   # standard output without --out
synapse-pipeline import Develop_Feature.json --dry-run               # show what it would do
synapse-pipeline import Develop_Feature.json                         # do it
```

**Read the prompts before you import.** An imported pipeline runs agents that may change files in your
repositories. `import` without `--dry-run` does not ask for confirmation.

### What an export holds

The systems, agents and prompts the pipeline's steps use, the pipelines they run, and what those need
in turn. For a step that [chooses its pipeline](synapse-pipeline-language.md#choosing-the-pipeline-by-a-condition),
the pipelines of every case and the one under `else` are included. A definition the pipeline does not
reach stays out. The pipeline is checked first, as `check` does it. One that does not pass is not
exported: its problems are on standard error and the exit code is 1.

```json
{
  "format": "synapse-pipeline-export/v1",
  "pipeline": "Develop_Feature",
  "exported_by": "synapse-pipeline 0.42.0",
  "harnesses": ["claude", "codex"],
  "models": [],
  "definitions": [
    {"kind": "pipeline", "name": "Develop_Feature", "text": "Pipeline Develop_Feature {\n ..."},
    {"kind": "agent", "name": "Reviewer", "text": "Agent Reviewer ..."}
  ]
}
```

- `format` names the version of the format. `import` refuses one it does not know.
- `definitions` starts with the pipeline itself. Each `text` is the whole text of the definition's
  file, comments and layout included.
- `harnesses` and `models` are those the definitions name. A default harness from the environment is
  not one of them.

### Importing

`import <file>` reads a file and `import -` reads standard input. It first prints one line per
definition, with its state, kind, name and file:

```
new pipeline Develop_Feature  /home/a/.config/synapse-pipeline/Develop_Feature.synapse
different agent Reviewer  /home/a/.config/synapse-pipeline/Reviewer.synapse
warning: codex is not installed here, and the pipeline uses it
warning: prompts may rely on skills that have to be installed here; they cannot be found reliably, so read the prompts
error: agent Reviewer is different here; nothing was imported (replace it with --replace Reviewer)
```

| State | Meaning | What `import` does |
|---|---|---|
| `new` | No definition has this name here. | Writes it to `~/.config/synapse-pipeline/` (under `XDG_CONFIG_HOME` when that is set). |
| `same` | It is here with exactly the same text. | Leaves it as it is. |
| `different` | It is here with another text, or as another kind of definition. | Replaces it in its own file when `--replace` names it. Otherwise nothing at all is imported, and the exit code is 1. |

- `--replace <name>...` names the definitions to replace. It takes every argument up to the next one
  that starts with `--`, so put the file before it: `import Develop_Feature.json --replace Reviewer`.
- `--dry-run` stops after this preview and writes nothing.
- `--json` prints one document at the end instead of the preview. It holds the same states and
  warnings, each definition's text, and the text that is here now, so the two can be compared.

The warnings say what this machine lacks for the pipeline. They never stop an import:

- a harness the pipeline uses whose program is not on `PATH`
- an OpenCode model that `opencode models` does not list
- the models that could not be checked. Claude Code and Codex accept model names their lists do not
  show, so their models are always among these.
- a reminder that prompts may rely on skills. It is always there, because `import` cannot find out
  which skills a prompt needs.

After writing the definitions, `import` checks the pipeline as `check` does. When the check fails, the
definitions stay written, the problems are on standard error and the exit code is 1.

## What a run does

1. **Resolve.** The configuration and the pipeline, with every system, agent and prompt it names, are
   resolved once, before the first session. The run uses that for its whole life, so editing a
   definition, a configuration or the vault directory while it goes changes nothing for it.
2. **Run the first step.** A session of the step's harness is started with a prompt made of the
   agent's role, the step's instructions, the pipeline's input, the previous step's result, and the
   contract for the answer. When the pipeline declares `Input`, the input is written as a list, each
   declared field with its value and its description; otherwise it is the raw JSON. See
   [Harnesses](#harnesses).
3. **Check the answer.** It must be one JSON object `{"outcome", "summary", "data"}`, and when the
   step declares `Outcomes` its outcome must be one of them. When the step declares `Data`, or the
   outcome it reports declares `data`, its `data` must hold those fields and no others, each by its
   rules. An answer that is not is a `result_contract_failure`. In a run that can ask, the answer may
   instead be a question, `{"question": "<text>"}`: the run then waits for a person (see
   [Runs without a terminal](#runs-without-a-terminal)). A session that met a used-up quota is
   [waited for](#quota) and then goes on.
4. **Choose the next step.** The edges leaving the step are tried in the order they were written; the
   first whose guard holds is taken. When none is, the next declared step runs, and after the last the
   run is complete, as it is when an edge leads to `End`. The agent never decides this: it reports what
   happened, and the guards route. An edge with `Max_Extensions` that is past its own limit
   [asks whether it may be taken once more](synapse-pipeline-language.md#results-and-guards). A run
   without a terminal answers no at once and never waits;
   [an interactive run](#interactive-runs) asks on its terminal and waits for the answer. An edge with
   [`Ask`](synapse-pipeline-language.md#asking-before-an-edge) asks before it is taken: an unattended
   run takes it at once, a run without a terminal [waits](#runs-without-a-terminal) for `answer`, and
   an interactive run asks on its terminal.
5. **Repeat** until the run completes or a step fails.

A step that fails ends the run, except that `Retries` gives an `execution_error` or a
`result_contract_failure` more tries. The prompt of a try after a `result_contract_failure` starts its
contract with "Your last answer was refused:" and one line per problem, such as
`- data.remaining: required field is missing`, so the session knows what to fix. When an earlier try of the
same visit asked questions that were answered, the next try is told each question with its answer, and who
gave it when that was not the person themselves, so it does not ask again. A text given for a command that
ran very long is told in the same way. A
`quota_exhausted` and a [`repository_changed`](#read_only) are never retried. The failures are
listed in [the language reference](synapse-pipeline-language.md#failures). A step with a
[handler](synapse-pipeline-language.md#when-a-step-fails-handlers) does not end the run when it fails:
the run goes on at the handler, and prints `step <name> failed: <kind>: <message> -> <handler>`.

**Silence.** A headless session is stopped when nobody is at work in it, and not for its length. The program
reads the session's output as it comes and measures how long it has printed nothing:

- **No command runs.** After the step's `Idle_Timeout`, 15 minutes unless it is set, the session is stopped
  and the step fails with `execution_error`.
- **A command or another call of the agent has begun and has no result.** The limit is then the step's
  `Command_Timeout`, 2 hours unless it is set. A run without a terminal
  [asks a person](#a-command-that-runs-very-long) whether to wait longer, while the command goes on. An
  unattended run stops the session, and the step fails with `execution_error`.
- **OpenCode** prints a command only when it has ended, so a running command cannot be told from silence. Its
  sessions get the `Command_Timeout` for every silence.

The message says which limit it was and what the agent did: `stopped after 15 minutes without output and without
a running command; last action: editing a.adb`, or `stopped because the command "just test" ran for more than 2
hours`. The lines Claude prints every 30 seconds only to say that a command still runs do not count as output.
Time in which the machine slept does not count either. A session has a limit on its whole length only when the
step has a `Timeout` or `SYNAPSE_PIPELINE_TIMEOUT` is set. An interactive session has only that limit.

**Steps.** A run takes as many steps as it needs, unless the pipeline has `Max_Steps` or
`SYNAPSE_PIPELINE_MAX_STEPS` is set. The rounds a `While_Decreasing` edge starts on its own are not counted. A
run that has taken that many steps asks whether it may take as many again: a run without a terminal
[waits for `answer --take`](#more-steps), and an interactive run asks on its terminal. An unattended run fails as
`ceiling_reached`.

A failed run prints
`error: step <name> failed: <kind>: <message>` and, for a quota, when the harness says it resets. A run that
has a record and was not started by another run then prints the command that
[continues it](#continuing-a-run) as its last line.
Steps run one at a time, and a run uses the working directory it was started in.

A step with [`Pipeline`](synapse-pipeline-language.md#running-another-pipeline) first runs that
pipeline as a child run: `synapse-pipeline run` started again, with its own execution id and record,
in the same working directory and, for an interactive run, on the same terminal. The parent waits
for it, then starts the step's own session with the child's result. Stopping the parent stops the
child too, and the child's record ends as interrupted. [Continuing](#continuing-a-run) the parent
continues the child first.

## Configuration

Everything is read from the environment when a run starts.

| Variable | Meaning | Default |
|---|---|---|
| `SYNAPSE_PIPELINE_PATH` | Directories of `.synapse` files, besides the default directory. | |
| `SYNAPSE_PIPELINE_HARNESS` | The harness of a step that names none: `Claude`, `Codex` or `Opencode`. | |
| `SYNAPSE_PIPELINE_TIMEOUT` | The time limit of a session whose step has no `Timeout`, such as `90s` or `30m`. | no limit |
| `SYNAPSE_PIPELINE_IDLE_TIMEOUT` | How long a headless session may print nothing while no command runs, for a step without `Idle_Timeout`. | `15m` |
| `SYNAPSE_PIPELINE_COMMAND_TIMEOUT` | The same while a command runs, for a step without `Command_Timeout`. | `2h` |
| `SYNAPSE_PIPELINE_MAX_STEPS` | The most steps one run may take, for a pipeline without `Max_Steps`. | no limit |
| `SYNAPSE_PIPELINE_RUNNER` | `process` runs the harnesses; `scripted` answers from a file. | `process` |
| `SYNAPSE_PIPELINE_SCRIPT` | The file a scripted run answers from. | |
| `SYNAPSE_PIPELINE_CHANGES_FILE_LIMIT` | The most bytes of a new file that a step's recorded changes keep. | `1000000` |
| `SYNAPSE_WORK_DIR` | The root of Synapse's working files: runs are recorded in `pipelines/` under it unless `SYNAPSE_PIPELINE_WORK_DIR` names another place, and the code graph keeps a folder in it for each namespace. Also given to every session. | `~/.cache/synapse/work` |
| `SYNAPSE_PIPELINE_WORK_DIR` | Where runs are recorded, in `pipelines/` under it, and where `list`, `info`, `changes`, `cleanup` and `name` read them from. Only `synapse-pipeline` reads it. Also given to every session, so a pipeline a step starts records in the same place; the session's own `SYNAPSE_WORK_DIR` is unchanged. | the work directory |
| `SYNAPSE_VAULT_DIR`, `SYNAPSE_CONTENT_ROOT` | Given to every session, so that it works in the same vault. | |

`run` rejects a value that is wrong before it does anything, and says which variable it came from. Each of
the three `SYNAPSE_*` settings given to sessions is the variable of that name, else the setting
Synapse's own configuration files give (see [synapse-config.md](synapse-config.md)).

Every session of a step also gets `SYNAPSE_BRAIN=off`, whatever is configured, so its hooks bring up
nothing from the brain and record nothing in it. A note a step writes still reaches the brain later.

## Harnesses

A session is the harness's own program, run headless in the working directory the run was started in,
with the variables above added to its environment and held to the session's limits (see
[What a run does](#what-a-run-does)). When one
passes the program and everything it started are stopped. The program is looked up on `PATH` when its
step starts, so a harness that is not installed fails that step and names the harness.

| Harness | Program | The answer is |
|---|---|---|
| `Claude` | `claude -p`, given the result schema | the structured output Claude returns |
| `Codex` | `codex exec --json` | the last message the agent wrote |
| `Opencode` | `opencode run --standalone --format json` | the text of the last message |

In a run that can ask (see [Runs without a terminal](#runs-without-a-terminal)), the harness keeps the
step's session, so that it can be carried on. Claude is started with `--session-id <uuid>` and without
`--no-session-persistence`, and its result schema also allows a question. Codex is started without
`--ephemeral`. OpenCode keeps its sessions anyway. An answer resumes the session headless, with the
answer as its next message: `claude -p --resume <id>`, `codex exec resume <id>` or
`opencode run --standalone --session <id>`, each with the step's permissions, model and effort. `attach`
opens the session on a terminal instead: `claude --resume <id>`, `codex resume <id>` or
`opencode --standalone --session <id>`. A kept session stays with the harness after the run, so a step's
Claude session shows up in Claude's own `/resume` list. An unattended run keeps no session, unless
it has [`--wait-for-quota`](#quota).

Every answer is checked against the result schema here as well, whatever the harness checked. An
answer wrapped in a code fence is accepted with the fence removed.

### Choosing a run's harness, model and effort

`run`, `check` and `show <pipeline>` take `--harness <claude|codex|opencode>`, `--model <text>` and
`--effort <text>`, each at most once:

```
synapse-pipeline run Design_To_Implementation --harness codex --model gpt-5 --effort high --input input.json
```

- A selection replaces the harness, model and effort of every step for that run and for its
  restarts, whatever the step or its system declares, even a step that declares the same harness.
  Nothing is merged: a step's own model and effort are dropped.
- `--model` and `--effort` need `--harness`. A field left out is left to the harness, which uses its
  own default; no model or effort is passed to it.
- An effort the chosen harness does not offer is refused, and an OpenCode effort needs a model.
- With a selection, a step needs no harness of its own, and its own `Model` and `Effort` are not
  checked.
- `check` and `show` print each step with the harness, model and effort it will run with, `-` for
  none.
- The run record keeps the selection as the `selection` member of `execution.json` (see [the record of a run](#the-record-of-a-run)).

### Permissions

`Permissions` has three levels. A step with none is `Workspace_Write`. The harness holds a session to
`Workspace_Write` and `Full_Access`. It starts a `Read_Only` session as it starts a `Workspace_Write`
one, and [this program checks](#read_only) that the session left the repository as it was.

| Level | Claude | Codex | OpenCode |
|---|---|---|---|
| `Read_Only` | as `Workspace_Write` | as `Workspace_Write` | as `Workspace_Write` |
| `Workspace_Write` | Claude's `auto` mode: edits and ordinary commands go ahead and what it refuses is for Claude to decide | `workspace-write` sandbox | files outside the working directory denied |
| `Full_Access` | no permission checks | `danger-full-access` sandbox | no restriction |

A headless session cannot ask anyone to approve anything, so a tool the level does not allow is
refused rather than waited for. In a run that can ask, the step's agent is told to put a refused
command to a person as a question. OpenCode's restrictions apply to its file tools; a command it runs is not
confined to the working directory.

#### Read_Only

A `Read_Only` step edits no file of the repository it works in. It has a shell, and may write
temporary files and run whatever leaves the repository's files and `HEAD` alone. The program takes a
snapshot of the working tree (see [recorded changes](#inspecting-a-run)) and reads `HEAD` before and
after each of the step's sessions, with or without a run record. When either differs, the step fails
as `repository_changed`, whatever the session answered. It is not tried again under `Retries`, so the
run fails, naming every changed file and, when `HEAD` differs, what it was and what it is:

```
error: step Review failed: repository_changed: the repository changed during a Read_Only session
changed files:
notes.txt
HEAD was branch main at commit <id> and is now branch main at commit <id>
```

- `HEAD` is the branch and the commit, so a commit, a reset and a switch of branch each count.
- Files that `.gitignore` names, such as build output, do not count. Neither does what is staged,
  except staging a file `.gitignore` names, as `git add -f` does, which makes it count.
- An edit inside a submodule that leaves its checked-out commit as it was does not count, and
  neither does a new commit in a submodule that `.gitmodules` marks `ignore = all`.
- A change is reported after it is made. The files and `HEAD` are left as the session left them.
- Anything else that changes the repository during the session, such as a person's edit or a pull,
  counts as the session's. So do the run's own records when the work directory is inside the
  repository and not ignored.
- All three kinds of run, interactive, without a terminal and unattended, behave the same, as does a
  scripted one.
- Where the tree or `HEAD` cannot be read both before and after a session, as outside a git
  repository or when git fails or is not installed, the step runs and its answer stands unless what
  could be compared differs. A line on standard error then says so:
  `warning: step <name> is Read_Only, but nothing checks that its session left the files as they were: the working tree and HEAD could not be read both before and after it`.

### Quota

When a harness reports that a limit or quota was reached, the run waits until it resets and then goes on:

- **How long it waits.** Until a minute after the time the harness says the limit resets, in the time zone the
  harness names. When the harness gives no time, or one that cannot be read, it is 30 minutes. When the quota is
  still used up then, the run waits again, as often as it takes.
- **How it goes on.** The session is resumed with the message
  `The usage limit has reset. Go on where you stopped.` When there is no session to resume, a new one is started. All
  of it is one try of the step and uses none of its `Retries`.
- **Going on at once.** [`resume <execution-id>`](#pausing-a-run) ends the wait, for example after the plan was
  changed. `pause` holds the run until `resume`, also past the time the limit resets.
- **No limit of the run counts the wait**: not the step's `Timeout`, and not `--wait-limit`, which is for waits
  for a person. The end is a time of day, so it stays the same when the machine sleeps meanwhile.
- **An unattended run** does not wait. The step fails as `quota_exhausted`, with the time the limit resets when the
  harness says it. With `run --unattended --wait-for-quota` it waits as the other runs do.
- **An interactive session** stays open on its terminal, where the person sees the limit, so the run has nothing to
  wait for.

While it waits, [`list` and `info`](#inspecting-a-run) show until when, and a run without a terminal or an
unattended one prints one line on standard error:

```
step Implement is waiting for the quota until 15:01; try at once: synapse-pipeline resume exec-13a7d7cb
```

A used-up quota is recognised from the wording the harness uses ("usage limit", "rate limit", "hit your limit",
"quota", "too many requests"); a harness that words it differently is reported as an `execution_error`.

## Running without a harness

`SYNAPSE_PIPELINE_RUNNER=scripted` answers every session from a JSON file instead of starting a
harness, so a pipeline can be tried with no agent installed and no cost. The file maps a step name to
its answers, used in order across the step's tries and its trips round a loop:

```json
{
  "Develop": [{"outcome": "Done", "summary": "built it", "data": {}},
              {"outcome": "Done", "summary": "fixed it", "data": {}}],
  "Review":  [{"outcome": "Changes_Requested", "summary": "one issue", "data": {}},
              {"outcome": "Approved", "summary": "looks good", "data": {}}]
}
```

An answer is a result, checked as every result is, or a failure: `{"fail": "timeout"}` (also
`execution_error`, `result_contract_failure`, `quota_exhausted` and `repository_changed`), with an optional `"message"` and,
for a quota, `"reset"`, such as `"3pm"`. A run that [waits for a quota](#quota) takes the step's next answer after
the wait. Any answer may have `"delay_seconds"`, from 0 to 3600, which is how long the
session takes before it answers; it lets a run be watched from outside. A step with no answer left
fails the run.

The definitions are the same ones, with the same checks, whichever runner runs them.

## Running in a session

`run` starts a session of a harness for every step, headless or on its terminal. A pipeline can instead be run by an
agent that is already in a session, with each step a subagent of that agent and no session of the
binary at all. `synapse-pipeline next` is what keeps the routing the same: it holds no process, takes
the run's state and a step's result, and prints the state that follows.

```sh
synapse-pipeline next Develop_Feature --input input.json > state.json     # a run's first state
synapse-pipeline next Develop_Feature --state state.json --result result.json > next.json
synapse-pipeline next Develop_Feature --state next.json --answer yes > after.json   # next.json is asking
synapse-pipeline next Develop_Feature --state next.json --answer take > after.json  # asking about an Ask edge
synapse-pipeline next Develop_Feature --state next.json --instructions "use the branch" > after.json
synapse-pipeline next Develop_Feature --state state.json --failure failure.json > next.json  # the step failed
```

The state is the document `state` answers with over the socket (`synapse-pipeline-state/v1`), and
`status` says whether the run is going, asking, completed or failed. The result is the object
`{"outcome", "summary", "data"}` a step ends with. `next` checks the result as `run` does, applies the
edges, guards, `Max_Iterations`, `While_Decreasing`, `Max_Extensions` and the step ceiling exactly as
`run` does, and exits 0 whenever it prints a state, so a failed run is a state with `status` `failed`.
A result that is not valid, including an outcome the step does not declare, a state of another
pipeline, or a result for a run that is over or asking, prints nothing and exits 1. So does a result
whose `data` breaks the step's declared data, with `error: --result is not a valid result: ` and every
problem, joined by `; `, on standard error.
An input that breaks the pipeline's `Input` is refused as `run` refuses it: nothing
on standard output, every problem on standard error, and exit code 2.

A state with `status` `asking` is a question: an edge with `Max_Extensions` that is past its own limit
[may be taken once more](synapse-pipeline-language.md#results-and-guards). `current_step` is the step
that has just finished, `previous_output` its result, and the `asking` member names the edge:

```json
{"edge": 0, "from": "Review", "to": "Implement", "extension": 1, "max_extensions": 3}
```

`edge` counts the pipeline's edges from 0, as `show` does. `next` never asks anyone: the caller gets
the answer and passes it as `--answer yes` or `--answer no`, which goes with `--state` alone. A yes
takes the edge. A no goes on with the edges written after it, over the same result. Either way the
state printed is held to the step ceiling, and it may be asking again. When a guard fails after a no,
the failed state keeps the step's result as `previous_output` and counts the step in `steps_run`,
unlike a step that `run` fails, since an asking state no longer has what the step was given. To run the
step again, start from the state its result was given to. An answer for a run that is not
asking, or to a question that does not fit the pipeline (its edge, ends, extension number or
`max_extensions`), prints nothing and exits 1. A value other than `yes`, `no` or `take` is a usage error.

A state can also ask before an edge with [`Ask`](synapse-pipeline-language.md#asking-before-an-edge)
is taken. Its `asking` names the edge and has `"ask": true` instead of the extension members:

```json
{"edge": 2, "from": "Implement", "to": "End", "ask": true}
```

Such a question is answered with `--answer take`, which takes the edge, or with
`--instructions <text>`, which goes with `--state` alone. Instructions print a `running` state at the
same step, with `steps_run` one lower, so the step's next result counts as the same visit. The caller
gives the text to the step's agent, and passes the step's new result with `--result` as usual. The
state counts the instructions given in `instructed`, which is written only when it is above 0; they
count against the step ceiling. `yes` or `no` on an `Ask` question, and `take` or `--instructions`
on an extension question, print an error that names what the question accepts and exit 1.

A step that fails is reported with `--failure <file>|-`, which goes with `--state` alone and takes a
JSON object `{"kind", "message"}`, with an optional `"child"`, the id of a failed child run. `kind` is
one of the [failures](synapse-pipeline-language.md#failures). The state printed is `running` at the
step's [handler](synapse-pipeline-language.md#when-a-step-fails-handlers) when one catches the
failure, and `failed` otherwise. A state at a handler has a `caught` member, the failure it caught:

```json
{"kind": "execution_error", "step": "Implement", "visit": 3, "message": "...", "child": null}
```

`visit` is the failed step's visit, counted as `steps_run` counts, and `child` the failed child run's
id or null. `previous_output` is still the result the failed step was given, and the handler's prompt
holds both. A failure that is not valid, such as one of no known kind, prints nothing and exits 1, with
`error: --failure is not a failure: ` and what is wrong on standard error. So does a failure for a run
that is over or asking.

The `synapse-pipeline-execute` skill, installed by `synapse-pipeline-setup configure <harness>` with
the skill for writing pipelines, tells the agent to do this: one fresh subagent per step, with the
role, the assignment, the input and the previous result in its prompt, and `next` between steps. In
that mode `Harness` is ignored and `Permissions`, `Timeout` and `Retries` are advice to the subagent
and not enforced: a `Read_Only` step is only told to change nothing. `run` is the way to hold a
pipeline to its restrictions.

## Building a result

`synapse-pipeline result` builds the object a step ends with and prints it on one line:

```sh
synapse-pipeline result --outcome Done --summary 'Added the flag.' --data '{"branch": "feature/verbose"}'
synapse-pipeline result --pipeline Develop_Feature --step Develop --stdin <<'RESULT'
{"outcome": "Done", "summary": "Added the flag; it's off by default.", "data": {"branch": "feature/verbose"}}
RESULT
```

`--stdin` reads the whole object from standard input, in place of the other three options: through a here-document
the shell leaves its text as written, so only JSON's quoting applies. It holds `outcome`, `summary` and `data` and
nothing else. With the separate options, `--data` is a JSON object, or `-` to read it from standard input, and is
`{}` when left out.
`--pipeline` and `--step`, which go together, check the result as `run` does: the outcome against the step's
`Outcomes` and the data against its declared data. A result that is refused, or a pipeline or step that is not
there, prints nothing on standard output, `error:` lines on standard error, and exits 1; a usage error exits 2.
The command only builds the object: it sends nothing, writes nothing and talks to no run.

The program ends every step's prompt, headless or interactive, with the instruction to build the reply with
this command, the pipeline and the step filled in, and to reply with exactly what it prints. A session that
cannot run commands replies with the object directly, and the answer is checked either way.
`show <pipeline> --step <step>` prints the instruction as the step is given it.
Before the instruction, the prompt says who can answer: a person reached by a question (a run without a
terminal, the default), a person on the terminal (`--interactive`) or nobody (`--unattended`). `show`
takes the same two flags with `--step`.

## Inspecting a run

While a run goes, it can be asked about itself from another process. It is read-only: nothing can be
started, stopped or changed this way. `answer` and `attach` reach a run that waits for a person through
its record, not through its socket (see [Runs without a terminal](#runs-without-a-terminal)), and so do
[`pause` and `resume`](#pausing-a-run). [`wait`](#watching-a-run) ends when a run needs a person, is paused
or is over.

```sh
$ synapse-pipeline list
EXECUTION      NAME       PIPELINE         STATUS   STEP    STEPS  TIME   PARENT
exec-13a7d7cb  Fix login  Develop_Feature  running  Review  1      1h24m

$ synapse-pipeline info exec-13a7d7cb
execution  exec-13a7d7cb
name       Fix login
pipeline   Develop_Feature
status     running
step       Review
steps run  1
running for 1h24m
command    running just test, for 1h15m
processor  not used by its programs for 1h12m
files      none changed in the working folder for 1h15m

$ synapse-pipeline info exec-13a7d7cb --query '{"var": "current_step"}'
Review
```

`show` describes a pipeline that is not running, with the document a run answers `pipeline` with:
`show Develop_Feature --format json` prints it as JSON, and without `--format` the same information is
laid out for a person. The pipeline is found and validated as `check` does, and one that cannot run
prints nothing on standard output. Each step reports the `outcomes` it declares, a step that declares
`Data` has a `data:` block with one line per field, an outcome with `data` has its field lines under
it, and a pipeline that
declares `Input` ends with an `input:` block, one line per field with its type, whether it is required
and its description. A pipeline that declares `Data` has a `data:` block after it, in the same shape,
and a step's or outcome's field line that came from the pipeline's `Data` ends with `(pipeline)`. `show <system>` and
`show <agent>` describe that definition and the definitions that use it, and `show <pipeline> --step
<step>` prints the prompt the step is started with, a marked slot standing for the result of the step
before. With `--input`, that prompt shows the input as `run` would write it, and an input `run` would
refuse is refused the same way, with exit code 2. `definitions` lists every definition with its file and the files that did not load.

`info` prints how long the run has been going, `running for 1h24m`, or how long it took once it is over,
`took       5m00s`. The STEPS and TIME columns of `list` hold the steps run and this time. The time of a run that was
continued counts from its first start. An interrupted run has no time, since nobody knows when it stopped. The
JSON form has `started` and, once the run is over, `ended`.

While the agent of a headless session waits for a command or another call, `info` prints what it is and for how
long, with up to two clues about whether it still works:

- `processor` says for how long the programs the call started have used no processor time. It is left out while
  they use some, and when that is not known.
- `files` says for how long no file in the working folder has changed, `.git` left out. It is left out when the
  folder is too large to look through in 3 seconds.

The clues are only for judging the command. They never stop anything. In the JSON form, `command` is
`{"text": "running just test", "since": <time>, "cpu_idle_since": <time or null>}`; the clue about files is not
in it.

`list` shows the runs that are going. A run that has ended, or that died without cleaning up, is not
shown. The NAME column holds the run's name, and is empty for a run that has none. The PARENT column is
`<execution-id>/<step>` for a child run, one that a pipeline step started, and empty for any other.
`list --top-level` leaves child runs out, with or without `--all`. The STATUS of a run that holds between
two steps is `paused`, that of a run that needs a person is `waiting`, and it is `pausing after <step>` while
the step before a pause still runs. A run that waits for a used-up [quota](#quota) has the status
`waiting for the quota until 15:01`, with the date before the time when it is not today. `info` prints the same.
In the JSON form `status` stays `running`, and `attention` has the state `paused`, `waiting` or `quota`. `info` prints a line
`parent <execution-id> step <step> visit <n>` for a child run, and its JSON form has `parent`: an
object with `execution`, `step` and `visit`, or null. `info` prints a `name`
line after the `execution` line when the run has a name, and none when it has not; the JSON form does not
carry the name. For a run that failed or was interrupted and that can be [continued](#continuing-a-run), `info`
prints the line `continue   synapse-pipeline run --continue <execution-id>`, and its JSON form has `can_continue`,
which is true and is left out for any other run. `list --all` prints one such line below the list for each of
these runs. `info --format json` gives the answer as JSON, and `--query` takes a
[JsonLogic](https://jsonlogic.com) rule that the run evaluates over its brief (the members `info`
shows), its state under `state` and its events under `events`. A `var` path goes through objects only,
not into a list.

The run listens on a Unix domain socket at `$SYNAPSE_WORK_DIR/pipelines/<execution-id>/execution.sock`, in
the directory of its record, which only the user can enter, and removes the socket when it ends. A run with no
work directory, which only happens with no home directory to hold the default, or whose socket cannot be made, is not
inspectable and goes on exactly as it would have; the second case is reported with one warning line when it
starts. A Unix socket's path is limited to about 100 bytes. When the path in the record directory would be longer, as with a long
home directory, a long `SYNAPSE_WORK_DIR` or a long execution id, the run listens at `/tmp/synapse-pipeline-<uid>/<hash>.sock`
instead: `<uid>` is the user's numeric id and `<hash>` the 64-bit FNV-1a hash of the record directory's real path, in 16 hex digits.
That directory is made with mode 0700, and the run does not listen there if it is a symbolic link, belongs to another user or others
may use it. `list`, `info`, `cleanup` and Synapse Desktop find the socket by the same rule. On Windows the run listens on a named pipe
instead; see Platforms.

### Runs without a terminal

There are three kinds of run:

| Kind | Started with | Who answers a step |
|---|---|---|
| Without a terminal | `run <pipeline>` | a person, with `answer` or `attach`, when the step asks |
| Unattended | `run <pipeline> --unattended` | nobody |
| Interactive | `run <pipeline> --interactive` | a person on the run's terminal; see [Interactive runs](#interactive-runs) |

A run without a terminal is the default. Its steps run headless. Each step's prompt tells the agent to
answer `{"question": "<text>"}` instead of a result when it needs a person: for a decision only a person
can make, for an answer, or for a command the permission system denied.

- **A step asks.** The run keeps the step's session and writes what it waits for to `waiting.json` in its
  record. Its `attention` becomes `waiting`, with the question as the reason and `kind` `question`. The
  run waits as long as it takes. A question is not a refused result, and it does not use `Retries`.
- **`answer <execution-id> <text>`** answers the question. The session is resumed headless with the text
  as its next message, and the step goes on. It may ask again. `answer <execution-id> -- <text>` is the
  same, and the text after `--` is always a text, even `--take` or `--by`.
- **`--by <name>`**, before the text or `--take`, says who answers when it is not the person themselves, such
  as an agent that watches the run: `answer <execution-id> --by claude "use the main branch"`. The name is one
  line of 1 to 120 characters. The run's events keep it, and the step's agent is told: the answer it gets
  starts with `Answered by claude, an agent that watches this run for the person:`. The name is what the
  caller says of itself. It is there for reading the run later and protects nothing.
- **`attach <execution-id>`** opens the session on the terminal `attach` was run in, and the person
  carries the step on there. The run watches the session's transcript. The first turn that ends with a
  valid result ends the step: `attach` closes the session and prints
  `the step gave its result; the run goes on`. A turn that ends with anything else is not a result: the
  run keeps waiting, with the reason as its `attention`. Leaving the session before that prints
  `left the session; the run waits for an answer again`, and the run waits for `answer` or another
  `attach`.
- **An edge with `Ask`** waits the same way, with `kind` `edge` and the step's result as the question.
  `answer <execution-id> --take` takes the edge. `answer <execution-id> <text>` gives the text to the
  step's agent as instructions: its session is resumed with them, and the step goes on in the same visit,
  as with an interactive run's instructions. `attach` opens the session the step kept, and a valid
  result the person gets there is the step's new result (`edge.answered` is then `attached`).
- **A command that runs very long** and **a run that has taken all its steps** are questions too; see
  [below](#a-command-that-runs-very-long).
- **An edge with `Max_Extensions`** that is past its own limit does not wait: the run answers no at once.
- **The wait has no limit**, unless `--wait-limit <duration>` gives one, such as `30m` or `2h`. A wait
  past the limit fails the run as `unanswered`. The time spent waiting does not count against the step's
  `Timeout`, and the `Timeout` starts over with each answer, so a step that asks late has time to use it. Only a
  [command that runs very long](#a-command-that-runs-very-long) goes on while the run waits, so there the `Timeout`
  counts on. The time of a [pause](#pausing-a-run) counts against neither of the two limits.
- **Who can answer.** `answer` and `attach` read and write the run's record, not its socket, so they work
  from any terminal of the same user with the same work directory. Neither waits for the run: the run
  reads the reply. `list` and `info` show the run as `waiting`, and
  `info <execution-id> --query '{"var": "attention"}'` shows what it waits for. A run without a work
  directory has no record, so nobody can answer it, and it runs as an unattended one.
- **A child run** asks the same way. It is unattended when its parent is unattended, with `--wait-for-quota` when
  its parent has it, and interactive when its parent is interactive.

A run without a terminal prints its progress on standard error: its execution id when it starts, a line
for each step as it starts and as it finishes, and each question with the commands that answer it. When
standard error is a terminal, a status line under the step also shows how long the step has taken and
what its agent did last, read from the step's transcript, and is redrawn every second.

```
run exec-13a7d7cb
step Implement (Claude, default model)
  2m05s  running npm test
Which branch should the fix go to?
answer with: synapse-pipeline answer exec-13a7d7cb "<text>"
or open it: synapse-pipeline attach exec-13a7d7cb
step Implement: Done -> Review
```

An edge's wait also prints `take the edge: synapse-pipeline answer <execution-id> --take`.

An unattended run, `run --unattended`, asks nobody. Its prompts tell the agent that nobody can answer, a
question is not a valid result, and an edge with `Ask` is taken at once. A command that runs past its limit is
stopped, and a run that has taken all its steps fails. A used-up [quota](#quota) fails it too, unless it has
`--wait-for-quota`: it then waits until the quota resets, which is the only wait an unattended run can have. It keeps
no harness session, except with `--wait-for-quota`, which has to resume one. It
is the kind of run for a script or a CI job, where nobody would see a question.

```sh
synapse-pipeline run Develop_Feature --input input.json      # asks when a step needs a person
synapse-pipeline answer <execution-id> "use the main branch"  # from another terminal
synapse-pipeline attach <execution-id>                        # or carry the step on yourself
synapse-pipeline run Develop_Feature --unattended --input input.json
synapse-pipeline run Develop_Feature --unattended --wait-for-quota --input input.json
```

#### A command that runs very long

When a command has run for the step's `Command_Timeout` without any output of the session, the run asks whether to
wait longer. The session is not stopped, and the command goes on while the question is open:

```
The command "just test" has run for 2h00m. Wait longer, or stop it and tell the agent what to do instead?
The programs it started have used no processor time for 1h12m.
No file in the working folder has changed for 1h15m.
wait longer: synapse-pipeline answer exec-13a7d7cb --take
or stop it: synapse-pipeline answer exec-13a7d7cb "<what to do instead>"
```

The lines about processor time and files are the clues [`info` prints](#inspecting-a-run), each left out when it is
not known.

- **`answer <execution-id> --take`** waits for another `Command_Timeout`, and then the run asks again. A `Timeout`
  of the step starts over.
- **`answer <execution-id> <text>`** stops the command and the session, and resumes the session with the text as its
  next message. When the harness had not given the session an id yet, it cannot be resumed and the step fails with
  `execution_error`.
- **The question goes away by itself** when the session prints something again, when it ends and when its `Timeout`
  passes. Nobody has to answer it then.
- **`attach` is refused**, with `the session is still running; use answer`.
- **`--wait-limit`** applies. When it passes, the session is stopped and the run fails as `unanswered`.
- **An unattended run** does not ask. The session is stopped and the step fails with `execution_error`.

The same question is asked about a call that is no command, such as a subagent, and about every long silence of an
OpenCode session.

#### More steps

A run with a limit on its steps, from `Max_Steps` or `SYNAPSE_PIPELINE_MAX_STEPS`, asks when it has taken that many:

```
The run has taken 100 steps, the most it may. May it take 100 more?
allow more steps: synapse-pipeline answer exec-13a7d7cb --take
```

`--take` is the only answer; a text and `attach` are refused. After as many steps again the run asks once more. To
leave it at that, stop the run. When the `--wait-limit` passes, the run fails as `ceiling_reached`. What was allowed
stays allowed when the run is [continued](#continuing-a-run).

### Watching a run

`wait <execution-id>...` blocks until one of the runs needs a person, is paused or is over, prints which run
and why, and ends. When that is so already, it ends at once. It reads the runs' records once a second and
changes nothing, so it works for every kind of run that has a record.

```
$ synapse-pipeline wait exec-13a7d7cb
execution  exec-13a7d7cb
name       Fix login
status     question
step       Implement
Which branch should the fix go to?
after: exec-13a7d7cb:4
```

- **What it reports.** The status is `question`, `edge` (an edge with `Ask`, with the step's result),
  `command` ([a command that runs very long](#a-command-that-runs-very-long), with its clues), `steps` (the run
  [asks for more steps](#more-steps)), `paused`, `completed` with the outcome and summary, `failed` with the failure, or `interrupted` when the
  run's program is gone although its record says `running`.
- **`--after <sequence>`** leaves out what happened up to that event. The last line of each report has the
  number for the next call. Without it, a `wait` right after `answer` or `resume` can report the same question
  or pause again, because the run has not read the reply yet. With several runs, or with child runs, it takes
  `<execution-id>:<sequence>` for each, as the last line has them. A run that is over is reported all the same,
  so leave it out of the next call.
- **`--steps`** also ends it when a step has finished, one step a call. Without `--after`, the steps that
  finished before are reported too.
- **A wait for a [quota](#quota)** needs nobody, so `wait` does not end for it. With `--steps` it does, and
  `--follow` prints it: the status is `waiting for the quota until 15:01`, with the line
  `try at once: synapse-pipeline resume <execution-id>`. It rings no bell.
- **Several runs and child runs.** The first run with something to report ends it. The child runs of a run are
  watched as well: one that needs a person or is paused is reported with its own id, which is what `answer` and
  `resume` take. One that is over is not reported, since its parent goes on from there.
- **`--timeout <duration>`**, such as `90s`, `30m` or `2h`, ends it when nothing happened in that time. `0s`
  looks once.
- **The exit code** is 0 when a run needs a person, is paused, finished a step, waits for a quota with `--steps`
  or completed, 1 when it failed or was interrupted or an id is not recorded, 2 for a usage error and 3 when the timeout passed.
- **`--format json`** prints one object:

  ```json
  {"format": "synapse-pipeline-wait/v1", "kind": "question", "execution_id": "exec-13a7d7cb",
   "name": "Fix login", "step": "Implement", "text": "Which branch should the fix go to?",
   "sequence": 4, "after": ["exec-13a7d7cb:4"]}
  ```

  `kind` is the status above, or `step_finished`, `quota` with the time the wait ends as `text`, `resumed` (only
  with `--follow`) or `timeout`, which has only `format`, `kind` and `after`. `name` is null for a run without one.

`wait --follow` does not end at the first report. It prints what each run waits for now, then every question,
pause, resumed pause, wait for a quota and finished step as it happens, and ends when every run it was given is over, with exit
code 1 when one of them failed or was interrupted. Everything a person is asked, and a pause, is printed with the
commands that go on from it, in place of the `after:` line. A run started with `--interactive` is answered in its own
terminal, and `answer` and `attach` do not work for it, so for what it asks `wait` says that instead.
On a terminal everything a person is asked, a pause, a failure and an interrupted run also ring the bell. `--follow`
cannot be given together with `--steps`.

This makes it possible to run a pipeline in a split terminal and be called when it needs you. The run goes in
one pane, with an id you choose:

```sh
synapse-pipeline run Develop_Feature --id fix-login --input input.json
```

`wait` stays open in the second pane:

```sh
synapse-pipeline wait fix-login --follow
```

The third pane is for the answers:

```sh
synapse-pipeline answer fix-login "use the main branch"
```

### Pausing a run

`pause <execution-id>` holds a run between two steps, for example to change the task before the next step reads
it. `resume <execution-id>` lets it go on. Both work for every kind of run that has a record.

```
$ synapse-pipeline pause exec-13a7d7cb
exec-13a7d7cb holds after the step Implement
$ synapse-pipeline resume exec-13a7d7cb
exec-13a7d7cb goes on with the step Review
```

- **No session is interrupted.** The running step goes on to its end, with its retries, its questions and the
  answer to an edge with `Ask`. Its result is recorded and the next step is chosen. The run then holds before
  that step starts, for as long as it takes. When the step was the last one, the run completes as usual.
- **`pause` does not wait** for the step to end. `wait` ends when the run holds.
- **`resume` before the step has ended** takes the request back, and the run does not hold at all.
- **A run that waits for a [quota](#quota)** holds in the step it is in, as soon as it is asked to. `resume` lets it
  try again at once, also when nobody had paused it.
- **Only the run that is named holds.** A parent that is paused while its child runs holds after the step that
  started the child. To pause the child, give its own id.
- **`--by <name>`** says who asks when it is not the person themselves, as for `answer`.
- **Errors**, with exit code 1: a run that is not recorded or not running, `pause` for a run that is paused or
  about to be, and `resume` for one that is not and does not wait for a quota.

### Continuing a run

`run --continue <execution-id>` goes on with a run that is over without having completed: it failed, or it was
interrupted because its program is gone, for example after a restart of the machine.

```
$ synapse-pipeline run --continue exec-13a7d7cb
```

The run goes on from the step it was in and keeps its id, its name and its record. Finished steps are not
repeated, and each edge keeps the count of how often it was taken. The step starts with all its `Retries`.

- **Finding the command.** A run that fails prints it as its last line on standard error. `info` and `list --all`
  print it for every run that can be continued. When the newest run of the same pipeline in the same folder with
  the same input can be continued, a new run says so in one line and starts all the same.
- **Options.** Only `--unattended`, with or without `--wait-for-quota`, `--interactive` or `--wait-limit <duration>`
  can be given with it. Without
  `--unattended` and `--interactive` the run goes on [without a terminal](#runs-without-a-terminal), whatever it
  was before. The pipeline, the input, the folder and a harness chosen with `--harness` come from the record, so
  the command can be called from any folder.
- **The pipeline may have been corrected.** The definitions are used as they are now, so a longer `Timeout` or a
  better prompt takes effect. The steps must have the same names in the same order, and each edge the same two
  ends and the same `While_Decreasing`, because the run counts its edges by position. Otherwise the run is
  refused, with one line for each difference.
- **The working folder is left as it is.** Nothing is undone, committed or stashed, so what the interrupted or
  failed try changed is still there. The step's prompt says that an earlier try was interrupted and that its
  changes may be in the folder. `changes <execution-id> --step <step>` prints what the sessions that ended
  changed; a session that was cut off has no patch.
- **A run that waited for an answer** asks again. A question goes on in the session that asked it, and an edge
  with `Ask` is asked about without repeating the step that finished. An `answer` given while no program was
  there is taken. After a question, the step is tried again instead when its session cannot go on: the run is
  continued with `--unattended` or `--interactive`, the step has another harness now, or the record has no
  session. With `--unattended`, an edge with `Ask` is taken at once.
- **A run that asked about a long command** tries the step again. One that asked for more steps asks again.
- **An edge that was answered with instructions** is not asked about or taken again when the program was gone
  before the instructed session ended. The step is tried again, and its prompt has the instructions. When that
  session itself waited for an answer, its question is asked again instead, as above.
- **A step that was running a child run** continues the child first. A child that has completed is taken with its
  result. When the child cannot be continued, a new one starts. That is also so when the child's own program is
  still running because only the parent's was stopped, so stop the child first: both would work in the same folder.
  When the step's own session waited for an answer, the child had ended by then and is not run again.
- **Only one program holds a run.** Of two `run --continue` for the same run, one is refused with
  `another program holds <execution-id>`.
- **Errors**, with exit code 1: a run that is not recorded, has completed or is still running, one whose folder
  is gone, one whose steps or edges are different now, and one whose record lacks what is needed, such as the
  state. The message says which. The run is not started over, and what its record says stays as it was.

### Interactive runs

`run <pipeline> --interactive` starts each step's harness on the terminal the command was given, with the step's
prompt as its first message, instead of as a background process. A person can watch it and type to it whenever
they like, and nothing requires them to. The prompt tells the agent that a person can answer, and asks for the
same result as in a headless run.

- **A step ends** when the agent finishes a turn with a message that is a valid result: its three members and
  nothing else, an outcome the step declares, and `data` as the step declares it. The harness is then stopped and
  the next step starts a new harness. The result is read from the transcript the harness writes
  (`~/.claude/projects` for Claude, `~/.codex/sessions` for Codex, `opencode session export` for OpenCode), not
  from what it prints on the terminal.
- **A person is needed** when the agent finishes a turn with anything else, such as a question. The run's
  `attention` is then `waiting`, with what the agent said as the reason, until the next turn begins. A harness that
  stops on its own permission prompt inside a turn does not end a turn, so that wait shows as `running`; a step's
  `Permissions` are applied to the harness as in a headless run, which keeps such prompts rare.
- **A result is refused** when a message that starts with `{`, inside a code fence or not, is not a valid result.
  The session stays open and the reason is `the result was refused: ` followed by every problem, so that a person
  can ask the agent to correct it.
- **A step fails** when the harness exits without a valid result, or runs past the step's `Timeout` when it has one.
  The limits for silence do not apply.
- **More steps.** A run that has taken as many steps as it may asks on its terminal whether it may take as many
  again. `y` or `yes` allows them. An empty answer, `n`, `no` and the end of the input fail the run as
  `ceiling_reached`.
- **An edge asks.** When an edge with `Max_Extensions` is past its own limit, the run asks on its terminal, after
  the step's harness has stopped, whether the edge may be taken once more. The question names the step, the edge
  (`Review -> Implement`) and the extension (`extension 1 of 3`) and shows the step's outcome, summary and data,
  with a `?` for each control character other than a line feed or a tab. `y` or `yes` takes the edge; an empty
  answer, `n`, `no` and the end of the input do not, and the run goes on with the edges written after it. Case
  and blanks around the word do not matter, and anything else asks again. Before each read the terminal gets back
  the mode it had before the first harness was started, and input that is waiting is discarded, so only what is
  typed at the question answers it. The question has no time limit. The run's `attention` is `waiting`, with the
  question as the reason, until it is answered. Synapse Desktop has no buttons for the answer: it is typed in the
  run's terminal. To stop the run instead, press Ctrl+C there, or use "Stop run" in the app.
- **An `Ask` edge asks first.** Before it takes an edge with
  [`Ask`](synapse-pipeline-language.md#asking-before-an-edge), the run asks on its terminal, after the step's
  harness has stopped: `Step <step> ended and would take the edge <from> -> <to>.`, the step's outcome, summary
  and data as above, then `Press Enter to take it, or type instructions for the agent: `. Enter with nothing
  typed, a blank line and the end of the input take the edge. Any other text is an instruction: the step's
  harness session is opened again with the text as its next message, and the step goes on in the same visit. Its
  new result is routed again, so it may ask again. A harness that cannot open a session again starts a new one
  whose prompt has the step's last result and the instructions. The question has no time limit, and the run's
  `attention` is `waiting` until it is answered, as for an extension.
- **Requirements:** every step's harness must be able to run a step interactively, which `check --interactive`
  reports, and the process runner, not a scripted one.
- **On Windows** the harness runs in the console of the command, and the home directory is the one `USERPROFILE`
  names. A console program has no gentler signal than being ended, so a step that ends stops its harness at
  once. A prompt of more than about 32,000 characters is refused, since Windows limits a command line to that.
  This is tested in CI with `cmd.exe`; no Claude, Codex or OpenCode session has been run through it on Windows
  yet.

```sh
synapse-pipeline check Develop_Feature --interactive
synapse-pipeline run Develop_Feature --interactive
synapse-pipeline info <execution-id> --query '{"var": "attention.state"}'    # running or waiting
```

### The record of a run

Each execution keeps a record in a directory of its own, `$SYNAPSE_WORK_DIR/pipelines/<execution-id>/` (under `$SYNAPSE_PIPELINE_WORK_DIR` instead when it is set),
which only the user can enter and which stays after the run has ended:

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
[`info` gives it](#inspecting-a-run), and `selection` when the run was started with
`--harness`: an object with the `harness` (`Claude`, `Codex` or `Opencode`) and, when chosen, the `model` and
`effort`. It also has `pid`, the process id of the `synapse-pipeline run` that records it, so a program can stop
that run, and, for a child run, `parent`: an object with the parent's `execution` id, the `step` that started
the child and that step's `visit`. While the run asks whether an edge may be taken, it has `asked` as well: an
object with the `state` that asks and, as `before`, the state the finished step was run from. It stays when the
run fails as `unanswered` at that edge, and is gone once the run goes on. [`run --continue`](#continuing-a-run)
needs it to ask again. Each try of a step has a transcript of its own, named for the run's step count, the step and the try, and a
`session.started` event, recorded before the session runs, and a `session.finished` event that say where it is.
A transcript is what the harness printed, one JSON event per
line: Claude's session events ending with its `result`, Codex's `--json` events and OpenCode's `--format json`
events. They hold the tool calls and file changes as well as the messages. A process runner writes the
transcript while the step runs, so the file grows. An interactive runner also writes it while the step
runs, from the harness's transcript as far as it is read, and replaces it with the whole transcript when
the session ends; a runner that writes none leaves it missing until the session ends, or for good. `session.started` has the `attempt`, the `visit`, the `transcript` path and the
`before` tree id, or null when no snapshot was made.

A step's `patches/` entry is what its session changed in the working tree of the folder the run worked in,
which is the folder `synapse-pipeline` was started in. The program takes a snapshot of that tree before the
session and another after it, and keeps the difference: a snapshot is the tree object git makes from a
temporary index, so nothing is committed, staged or stashed, and files that `.gitignore` leaves out are never
in it. A tree that was already changed when the run began is the starting point, so a patch holds only what the
session did. A session that changed nothing, a folder that is not in a git repository and a snapshot git could
not make leave no patch, and neither does a run that has no record. Taking a snapshot reads every file of the
tree, twice for each session.

When a run ends, completed or failed, it also keeps `patches/run.patch`: what changed in that folder from before
its first session to then, committed or not, with the same limit for new files. The file is empty when the run
changed nothing. A run that is killed has none. When a run is [continued](#continuing-a-run), the file still
covers everything from before its first session.

A file that already existed is kept whole in its patch. The content of a new file is kept only up to
`SYNAPSE_PIPELINE_CHANGES_FILE_LIMIT` bytes (1 MB when it is not set); past it the patch has the file's header
and a hunk with its number of lines that says `Content not kept`, since a generated or vendored file can be
larger than everything else a run changed. `synapse-pipeline changes <execution-id> [--step <name>]
[--format json|text]` prints the patches in the order the steps ran, each under a line with its step, visit and
attempt, or as `synapse-pipeline-changes/v1` JSON with the `directory`. With `--step`, a try of that step
that is still running is included last: the difference between its before snapshot and the working folder now.
Without `--step` no live snapshot is taken.

A step's `outputs/` entry is the result of a step visit the run routed on, as the runtime read it: its
`outcome`, `summary` and `data`. It is named for the run's step count, the step and the try that was accepted,
so a try whose answer was refused and retried leaves no output of its own. A visit that failed leaves none, and
a run recorded before outputs were kept has no `outputs/` folder. A pipeline step also keeps the input it
gave its child run there, as `<visit>-<step>-<attempt>-child-input.json`; the child is started with that file.

While an interactive run [asks about an edge](#interactive-runs), the `state` in `execution.json` has `status`
`asking` and names the edge, the summary's own `status` stays `running` with the step that has just finished as
`current_step`, and `attention` is `waiting` with the question as its reason. That step's output is written before
the first question, so it can be read while the run waits, and it stays if the run then fails or is stopped.

While a run without a terminal [waits for a person](#runs-without-a-terminal), its `attention` is `waiting`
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
[continued](#continuing-a-run) run that asks again takes an answer that is already there. A session resumed with an answer writes into the same transcript, after a line
`{"type": "synapse.answer", "text": "<answer>"}`. For an answer given with `--by`, that line also has `by`, and
its `text` is the whole message the session got, with the line that names who answered. A session resumed
after a used-up [quota](#quota) gets its message from the run and not from a person, so its line is
`{"type": "synapse.message", "text": "<message>"}`.

`pause` and `resume` write `pause.json`, for every kind of run:

```json
{"paused": true, "by": "claude", "since": "2026-12-17T13:50:00+01:00"}
```

`paused` is `false` once `resume` was called and until the run has read it. `by` is left out when the person
asked. The run reads the file before it starts a step, and once a second while it holds. It removes the file
when it goes on and when it is over. While it holds, its `attention` has the state `paused` and no reason, and
its `current_step` is the step that comes next. A file that is not such a request counts as none.

While a run waits for a used-up [quota](#quota), its `attention` has the state `quota`, what the harness said as the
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

- `list --all` lists the executions that are over as well, with the status they ended in. One whose record
  says `running` while nothing answers on its socket is shown as `interrupted`, unless it is paused, about to
  be or waits for a quota and its program is still there; it is then shown as that. One with no summary is shown as
  `incomplete`.
- `changes <execution-id>` prints what the steps of a run changed, from its record.
- `info <execution-id>` reads the record when nothing answers, and `info <execution-id> --events` prints the
  events recorded for it. A `--query` needs a run that is listening.
- `cleanup` removes the records of executions that are not running and were last written more than 30 days
  ago; `--older-than 90d` (a number and `d`, `h`, `m` or `s`) changes the age, `--dry-run` says what would
  go, and `--all` also removes every execution that completed or failed, whatever its age. An execution that
  answers on its socket is never removed, and one with no summary to date it by is kept.
- `cleanup <execution-id>...` removes the records of the executions given, whatever their age or status, and
  works with `--dry-run`. Ids cannot be given together with `--older-than` or `--all`. An id that is running
  or not recorded, or whose record cannot be removed, is kept and named on standard error, and the exit code
  is then 1. The others are still removed.
- `cleanup --format json` prints nothing for each execution and instead one document at the end, for a
  program to read. It works with every form of `cleanup`, and the exit code is the same as with
  `--format text`, the default:

  ```json
  {"format":"synapse-pipeline-cleanup/v1","dry_run":false,
   "removed":["exec-13a7d7cb"],
   "kept":[{"id":"exec-5c0e91aa","reason":"running"},{"id":"exec-77b2f004","reason":"too_recent"}]}
  ```

  `removed` holds the ids that were removed, or that would be with `--dry-run`. `kept` holds the executions
  that were not removed, each with its reason: `running` when its socket answers, `too_recent` when it is not
  old enough for the age given, `not_found` for a given id that is not recorded, and `cannot_remove` when its
  record could not be removed.

The record is best effort. A write that fails is tried again up to five times with a short pause, and then
given up with one warning line for the execution; the run goes on, and its outcome and exit code are the
same as when everything is written. A record can therefore be incomplete, and every command that reads one
says so and does not fail.

### The protocol

Another program can speak to a run directly. It sends one JSON request ended by a line feed (or by the
end of what it sends) and reads one JSON answer: `{"ok": true, "result": ...}` or
`{"ok": false, "error": "..."}`.

| Request | Answer |
|---|---|
| `{"command": "info"}` | execution id, pipeline, status, current step, steps run, `started`, `ended`, failure, and `command` while a call of the agent is open |
| `{"command": "state"}` | the run's state |
| `{"command": "pipeline"}` | the pipeline the run executes: its steps, edges and limits |
| `{"command": "events", "after": 12}` | the events after sequence number 12 (all, without `after`) |
| `{"command": "query", "expression": <rule>}` | the rule evaluated as described above |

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
[chooses from](synapse-pipeline-language.md#choosing-the-pipeline-by-a-condition), as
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
[continued](#continuing-a-run). A child that had completed before its parent was continued is not started again, so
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

## Platforms

What differs on Windows:

- A session's program is looked up on `PATH` with the extensions in `PATHEXT`, and a `.cmd` or `.bat` file is
  run through `cmd.exe` with its arguments quoted. A program and everything it starts are one job, which is
  stopped as a whole when a limit passes.
- A run listens on a named pipe, `\\.\pipe\synapse-pipeline-<execution-id>`, in place of a socket. `list`,
  `info` and `cleanup` find and ask it as they do a socket. The pipe refuses clients on other machines but has
  the default access of a pipe, so another user of the same machine can ask a run what it is doing.
- Every execution directory is made, but the access mode of a directory is not changed.
