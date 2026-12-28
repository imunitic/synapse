---
name: synapse-pipeline
description: "Craft, check and run synapse-pipeline pipelines: declarative multi-step agent workflows. Use when asked to design, write, fix or run a pipeline, or to turn a described workflow into pipeline, system, agent and prompt definition files."
---

# synapse-pipeline

`synapse-pipeline` runs a **pipeline**: a set of steps, each one a non-interactive Claude Code, Codex CLI or OpenCode session, where a step's result decides which step runs next. A pipeline is written as small declarative definition files. Crafting one means turning a described workflow into those files, checking them, and handing them over.

Requires `synapse-pipeline` on `PATH`. Run `synapse-pipeline --help` first; if it is missing, say so and stop.

## Crafting a pipeline

1. **Pin down the workflow.** Ask only for what is missing: the steps and what each one does, which step loops back and on what condition, what the first step is given, and what the run should end with. Do not invent requirements the user did not state.
2. **Look at what exists.** Run `synapse-pipeline definitions`. Pipelines, systems, agents and prompts share one namespace, so reuse an existing agent, system or prompt where it fits and never write a name that is taken. If a file you would write already exists, show it to the user and ask before replacing it.
3. **Write the definitions** into `${XDG_CONFIG_HOME:-$HOME/.config}/synapse-pipeline/`, one definition per file (see "Definitions"). By default write a single `Pipeline` file with each step's instructions in its own `Prompt`. Write an `Agent`, `System` or `Prompt` file only when the user says it will be reused or an existing one already fits. Declare `Outcomes` on every step an edge tests and `Data` on every step that hands data on (see "Results and routing" and "Declaring data").
4. **Check**: `synapse-pipeline check <Pipeline>`. It reports every problem with file, line and column. Fix them all and run it again until it exits 0. A warning that a step has edges testing its outcome but declares no `Outcomes` must be fixed too: add the `Outcomes`.
5. **Review**: `synapse-pipeline show <Pipeline>` prints each step with the settings it will run with and the edges. Compare it with the workflow you were given and correct any difference. `show <Pipeline> --step <Step>` prints the full prompt a step gets.
6. **Try it without cost** when the user wants confidence before a real run (see "Trying a pipeline without agents").
7. **Hand it over**: name the files written, summarise the steps and loops in a few lines, and give the command to run it. **Do not run a real pipeline unless asked**: every step is a real agent session that costs money and can change files. When asked to run it, follow "Running and monitoring".

## Definitions

A definition file has the extension `.synapse` and holds exactly one definition. Its first word is the kind, and the file name without the extension equals the name it declares (`Reviewer.synapse` declares `Agent Reviewer`). Comments run from `--` to the end of the line. Names are a letter followed by letters, digits and underscores, in `Pascal_Case` by convention. `Pipeline`, `System`, `Agent`, `Prompt`, `End` and `Continue` are reserved.

| Kind | What it is |
|---|---|
| `Pipeline` | Steps and the edges between them. |
| `System` | A named, reusable partial step: the setup a session runs with. |
| `Agent` | A role: a `Prompt` saying who the session is. Independent of any harness. |
| `Prompt` | A named, reusable text of instructions, used with `Prompt => Name` on a step, a system or an agent. |

Every kind can have a `Description`: a short text for a person, shown in lists. It is never part of a session's prompt. A pipeline takes its attributes in an optional list before its body: `Pipeline Name [Description => "..."] { ... }`.

A pipeline that stands alone is one file, with the role at the start of each step's prompt:

```
-- Develop_Feature.synapse
Pipeline Develop_Feature {
   Develop [Harness => Claude, Prompt => "You are a careful engineer. Implement the supplied task and change nothing else."];
   Review  [Harness => Codex, Prompt => "You are a reviewer. Find what is wrong with the change; do not fix it.",
            Outcomes => {"Approved": "Every requirement is met and the tests pass. Choose this only if you found nothing to fix.",
                         "Changes_Requested": {"description": "At least one requirement is unmet or a test fails.",
                                               "data": {"problems": {"type": "list", "items": "string", "required": true, "min_length": 1, "description": "Each problem found, one per item."}}}}];
   Review -> Develop [When => Changes_Requested, Max_Iterations => 5];
}
```

A pipeline that should stop when a condition is not met routes to `End`:

```
-- Ready_Gate.synapse
Pipeline Ready_Gate {
   Check [Harness => Claude, Prompt => "Look at the design note and say whether it is ready to build.",
          Outcomes => {"Ready": "The note's status is Ready and its Open Questions section is empty.", "Discussing": "The status is anything other than Ready, or a question is still open."}];
   Build [Harness => Claude, Prompt => "Implement the design note."];
   Check -> End [When => Discussing];
}
```

An `Agent` or `System` is worth a file when other pipelines will use it. Here a reviewer is defined once and a pipeline uses it:

```
-- Reviewer.synapse
Agent Reviewer [Prompt => "You are a reviewer. Find what is wrong with the change; do not fix it."];
```

```
-- Strict_Reviewer.synapse
System Strict_Reviewer [Agent => Reviewer, Harness => Codex, Prompt => "Review the change.",
                       Outcomes => {"Approved": "You found nothing to fix.",
                                    "Changes_Requested": {"description": "You found at least one problem.",
                                                          "data": {"problems": {"type": "list", "items": "string", "required": true, "min_length": 1, "description": "Each problem found, one per item."}}}}];
```

```
-- Review_Change.synapse
Pipeline Review_Change {
   Review [System => Strict_Reviewer];
}
```

- A pipeline body holds steps (`Name [attributes];`) and edges (`From -> To [attributes];`). `A -> B -> C` is one edge per pair. Steps run in declared order unless an edge redirects control. An edge to an undeclared step is an error.
- Attributes are comma-separated `Name => value` pairs, and the list may be left out. Strings are double-quoted with JSON escapes. `"""..."""` takes everything up to the closing triple quote as it is, for a prompt of several paragraphs. A `{` or `[` after `=>` starts a JSON value.
- Everything is referred to by name; there are no inline definitions. `Agent =>` takes an agent, `System =>` a system and `Prompt =>` a string or a prompt. A system cannot name another system.

| Attribute | On | Value |
|---|---|---|
| `Agent` | step, system | agent name |
| `System` | step | system name |
| `Prompt` | step, system, agent | string (the instructions), or the name of a `Prompt` definition |
| `Prompt` | prompt | string: the prompt's text |
| `Description` | pipeline, system, agent, prompt | string, for a person; never part of a prompt |
| `Input` | pipeline | JSON object declaring the input's fields (see "Declaring the input") |
| `Harness` | step, system | `Claude`, `Codex` or `Opencode` |
| `Model` | step, system | name or string |
| `Effort` | step, system | name or string. Claude: `low`, `medium`, `high`, `xhigh`, `max`. Codex: `none`, `minimal`, `low`, `medium`, `high`, `xhigh`, `max`, `ultra`, `persistent`. OpenCode: a variant of the model, which needs `Model`. `check` refuses an effort the harness does not offer |
| `Permissions` | step, system | `Read_Only`, `Workspace_Write` (default) or `Full_Access` |
| `Timeout` | step, system | quoted duration: `"90s"`, `"30m"`, `"2h"`: the most one session may take, however busy it is; without it `SYNAPSE_PIPELINE_TIMEOUT`, else no limit |
| `Idle_Timeout` | step, system | quoted duration: how long a session may print nothing while no command runs, before it is stopped; without it `SYNAPSE_PIPELINE_IDLE_TIMEOUT`, else 15 minutes |
| `Command_Timeout` | step, system | quoted duration: how long a session may print nothing while a command or another call runs, before the run asks whether to wait longer; without it `SYNAPSE_PIPELINE_COMMAND_TIMEOUT`, else 2 hours |
| `Retries` | step, system | integer: extra tries after an execution error or a result that breaks the contract |
| `Pipeline` | step | pipeline name, or a JSON object of cases that choose one by a condition: the step first runs that pipeline as a child run (see "Reusing a pipeline") |
| `On_Fail` | step, pipeline | the name of a handler step (see "When a step fails"), or `Continue` on a step with `Pipeline` (see "Reusing a pipeline") |
| `Outcomes` | step, system | JSON object from each outcome word to a one-line meaning, or to `{"description": <meaning>, "data": <fields>}` for an outcome that hands on data of its own |
| `Data` | pipeline, step, system | on a pipeline, `{"fields": {...}}` declaring once the fields its steps hand on; on a step or system, the fields the step puts in `data` whatever its outcome, inline or as a list of names the pipeline declares (see "Declaring data") |
| `Max_Steps` | pipeline | integer, 1 to 10000: the most steps a run may take before it asks for more; without it `SYNAPSE_PIPELINE_MAX_STEPS`, else no limit |
| `When` | edge | outcome name, a list of patterns, or a JsonLogic rule (the older form) |
| `Max_Iterations` | edge | integer, at least 1 |
| `While_Decreasing` | edge from a step to itself | name of a required `integer` data field of the step (or of the tested outcome's `data`) |
| `Max_Extensions` | edge with `Max_Iterations` or `While_Decreasing` | integer, 1 to 100: how many more times the edge may fire past its limit, each time on a person's yes |
| `Ask` | edge without `Max_Extensions` | `True`: the run asks a person before it takes the edge |

How a step is built: its own attributes override its system's. A `Prompt` on the step replaces the system's, whether each is a text or a name. The agent's `Prompt` is the **role** (who the session is) and the step's is the **assignment** (what to do). The harness comes from the step, else its system, else `SYNAPSE_PIPELINE_HARNESS`; a step that ends up with none is an error, so always give a harness on the step or its system.

## Declaring the input

When a pipeline needs input, declare it with `Input` in the pipeline's attribute list. The input is then checked before anything runs, and every step's prompt explains each field. The value uses Synapse's schema language, the same one vault note schemas use:

```
-- Implement_Task_Note.synapse
Pipeline Implement_Task_Note [Input => {
  "fields": {
    "task_id": {"type": "string", "required": true,
                "pattern": "^[a-z][a-z0-9-]*-[0-9]{3,}$",
                "description": "The id of the Synapse Vault task note to implement, such as synapse-067."},
    "instructions": {"type": "string",
                     "description": "Extra requirements for this run only, in plain words."}
  }
}] {
   Implement [Harness => Claude, Prompt => "Implement the task note named by task_id, following the synapse-task skill. Treat instructions, when given, as part of the task."];
}
```

- `fields` maps each field name (lowercase letters, digits and underscores, starting with a letter) to its rules: `type` (`string`, `integer`, `boolean`, `timestamp` or `list`), `required`, `min_length`, `const`, `pattern`, `enum`, and a `description`, which every field must have. `mutable`, `format`, `timezone`, `update_on` and the type `any` are refused.
- A `list` gives its items with `items`: a type name, or `{"fields": {...}}` written with the same rules.
- `checks` (optional) is a list of JsonLogic rules over the fields, each with an optional `message`. `{"var": "task_id"}` reads a field.
- The input is closed: a field not declared is an error. An optional field given as `""` or `[]` counts as not given. With exactly one required `string` field, a plain JSON string fills it.

A bad input is refused with exit code 2 and every problem listed, by `run`, `next --input`, `check --input` and `show --step --input`. Check a sample input with `synapse-pipeline check <Pipeline> --input -`. The program writes the input into each step's prompt, each field with its value and its description. So **a prompt names a field ("the task note named by task_id") and does not explain it**: the description is the one place that says what a field means.

## Results and routing

Every step ends with one result: `{"outcome": "<Word>", "summary": "<text>", "data": {...}}`. `outcome` is one word naming what happened, `summary` is for a person, and `data` is an object (empty when nothing is handed on). Any other member makes the result invalid. The next step is given the pipeline's input and the previous step's result. The last step's result is the run's result.

The program ends every step's prompt with the result format and the instruction to build the result with `synapse-pipeline result`. Never write the result format into a `Prompt`.

**The agent never picks the next step; the guards on its outcome do.** Give every step whose outcome an edge tests `Outcomes`: a JSON object from each word to a line saying when to choose it. The program then puts the words and meanings into the step's prompt, `check` rejects a guard that tests an undeclared word, and an answer with another word is a contract failure, tried again as `Retries` says. Never write the outcome words into a `Prompt`; the program adds them, and a second copy can drift. Write each meaning as the condition for choosing the word (not `Done: It is done.`). A word is a letter, then letters, digits and underscores. A step takes its own `Outcomes`, else its system's; an agent has none. A step without `Outcomes` may report any word, and its prompt must then name the exact words, spelled as in the `When` guards.

- `When => Changes_Requested` is shorthand for `[[:result, outcome, "Changes_Requested"]]`.
- `When => [[:result, "failing", :count], [gt, :count, 0]]` is a list of patterns over the step's result; the guard holds when all of them fit. A pattern is `[thing, name, value]` or `[operator, value, value]`. The names without quotes are `outcome` and `summary`; a name in quotes is a field of `data`. `:count` is a variable: it gets its value in the last place of one pattern and is used in those below. A list as the value means one of these. The operators are `eq`, `ne`, `lt`, `lte`, `gt`, `gte`, `contains`, `starts_with`, `matches`, `glob` and `not` (`[not, [:result, "failing", 0]]`). A field the result does not have fits nothing.
- `When => {">": [{"var": "data.failing"}, 0]}` is a JsonLogic rule, the older form, over `outcome`, `summary` and `data` only. Use it only for an `or` across different things or a field inside a field. A missing field reads as `null`. A `var` path follows object members, not list positions. The rule must give true or false.
- After a step, the edges leaving it are tried in written order and the first whose guard holds is taken. An edge with no `When` is always taken when reached. An edge that has fired `Max_Iterations` times is skipped, unless it has extensions left. When no edge is taken, the next declared step runs; after the last step, the run is complete.
- **To stop a run early, route to `End`**: `Check -> End [When => Discussing]` completes the run at once, successfully (exit code 0), and the run's result is the result of the step the edge leaves. `End` is not a step and nothing can leave it.
- **Every back-edge** (to an earlier step or to itself) **must have `Max_Iterations`.** The number of steps in the whole run has no limit unless the pipeline declares `Max_Steps` or `SYNAPSE_PIPELINE_MAX_STEPS` is set.
- **A step that repeats once for each item of a list** takes `While_Decreasing` instead of a guessed number: `Implement -> Implement [When => More_Remaining, While_Decreasing => remaining];`. The edge fires while the field is zero or more and lower than the last time. The comparison starts afresh when the step is reached from another step. The rounds it starts on its own do not count against `Max_Steps`.
- **A loop a person may let go on past its limit** takes `Max_Extensions` beside `Max_Iterations` or `While_Decreasing`: `Review -> Implement [When => Changes_Requested, Max_Iterations => 5, Max_Extensions => 3];` followed by `Review -> End [When => Changes_Requested];`. When the guard holds but the limit is reached, the run asks whether the edge may fire once more, one question per extension. A yes takes the edge. A no goes on with the edges written after it, over the same result: here `Review -> End` is the no path. Only an interactive run asks; any other run answers no at once.
- **An edge out of an outcome a person can often clear**, such as `Blocked`, takes `Ask => True`: `Implement -> End [When => Blocked, Ask => True];`. Before the edge is taken, the run asks a person. Taking it needs no text. Any text is an instruction to the agent: the step's session goes on with it in the same visit, and its new result is routed again. Each set of instructions counts once against `Max_Steps`. An unattended run takes the edge at once. `Ask` takes only `True` and is not allowed with `Max_Extensions`.
- **A session is stopped for silence, not for its length.** When it prints nothing for its `Idle_Timeout` and no command runs, the step fails with `execution_error`. When a command runs, the limit is `Command_Timeout`, and the run then asks a person whether to wait longer; an unattended run stops the session and the step fails. An OpenCode session has the `Command_Timeout` for every silence, because OpenCode prints a command only when it has ended. An interactive session has neither limit.
- **A run that has taken `Max_Steps` steps asks whether it may take as many again.** An unattended run, or a no, fails it as `ceiling_reached`.
- A failed step fails the run unless a handler catches it (see "When a step fails"). Use `Retries` for steps that may be stopped or answer badly.

## Declaring data

**A step's data is the next step's input.** The next step is given the previous step's result and nothing else; no field is kept for the rest of the run. So on every step that hands data on, declare the fields it puts in `data` with `Data`, in the shape of `Input` (`fields` with rules and a `description` each, and optional `checks`):

```
Implement [Harness => Claude, Prompt => "Implement the next unchecked item of the task note named by task_note, following the synapse-task skill.",
   Data => {"fields": {
     "task_note": {"type": "string", "required": true, "description": "The task note's vault note name."},
     "remaining": {"type": "integer", "required": true, "description": "The number of unchecked items left."}
   }},
   Outcomes => {"Done": "Every item is ticked.",
                "More_Remaining": "At least one unchecked item remains.",
                "Blocked": {"description": "You could not finish the item.",
                            "data": {"blocker": {"type": "string", "required": true, "description": "What stopped you."}}}}];
```

- `Data` holds whatever the outcome; an outcome's `data` holds only with that outcome. The step's data is the two merged. A field is declared once per step, not in both.
- A value later steps need, such as `task_note`, must be in the `Data` of every step that hands it on. Never write "carry data.x forward" or a list of `data` fields into a prompt: the program writes the declared fields into the prompt itself.
- The answer's `data` is checked. A missing required field, an undeclared field or a value that breaks a rule is a contract failure, tried again under `Retries` with a prompt that names each problem. A step with no `Data` and no outcome `data` is not checked.
- A guard leaving a step that declares data may read only the fields that step declares.
- A step takes its own `Data`, else its system's.

**Declare a field several steps hand on once, on the pipeline, and name it in each step.** A pipeline's `Data` is `{"fields": {...}}` with the same field rules, no `checks` and no values. A step's `Data` or an outcome's `data` is then a list of names:

```
Pipeline Build_Task [Data => {"fields": {
   "task_note": {"type": "string", "required": true, "description": "The task note's vault note name."},
   "remaining": {"type": "integer", "required": true, "description": "The number of unchecked items left."}
}}] {
   Implement [Harness => Claude, Prompt => "Implement the next unchecked item of the task note named by task_note, following the synapse-task skill.",
      Data => ["task_note", "remaining"]];
   Review [Harness => Claude, Prompt => "Review the change against the task note named by task_note.",
      Data => ["task_note"]];
   Implement -> Implement [When => [[:result, "remaining", :left], [gt, :left, 0]], Max_Iterations => 100];
}
```

- A step's `Data` is either a list of names or inline, never both; an outcome's `data` likewise. A step that needs fields of its own as well declares them on the pipeline too, or writes all its `Data` inline.
- A name means one thing in the whole pipeline. A field written inline under a name the pipeline declares is an error, and so is a name the pipeline does not declare. `check` warns about a declared field no step names.
- Checks across fields stay on the step: a step that needs them writes its `Data` inline.

## Choosing settings

- **Every step is an agent session**: a harness run with a prompt. To run a command, put it in the step's prompt for the agent to run.
- **Leave `Permissions` out** so the step gets `Workspace_Write`, the default. Use `Read_Only` only for a step that must leave the working tree as it found it; `run` fails it as `repository_changed` when the working tree or `HEAD` changed. Use `Full_Access` only when the user asks for it.
- **A prompt names the skill to follow** ("following the synapse-task skill") and does not restate the skill's steps or hardcode file paths, folders or project names.
- Keep a setup inline in the step unless other pipelines will share it. Steps of one pipeline that need the same settings repeat the attributes; a `System` or `Agent` is for what other pipelines share.
- **Leave `Timeout` and `Max_Steps` out** unless the user wants a limit. A step may then work for as long as it is busy, and every loop has its own end. Set `Idle_Timeout` or `Command_Timeout` only when the defaults do not fit, such as a longer `Command_Timeout` for a step whose commands are known to take more than 2 hours.
- Set `Retries` for steps that can fail by chance. Leave it out otherwise.
- Prefer a short inline `Prompt`. For a long or reusable instruction, write a `Prompt` definition.

## Reusing a pipeline

- When part of a workflow is already a pipeline, run it from a step with `Pipeline => Name` instead of copying its steps. The named pipeline runs as a child run with its own record and execution id. Its input is taken from the `data` the step is given (or the run's input for a first step). It can still be run on its own.
- The step keeps its own contract: give it a harness, a short prompt and `Outcomes` (and `Data` when it hands data on) that map the child's result to what this pipeline routes on. Its session starts once the child has ended, with the child's result and execution id in place of the previous step's result. The edges test the step's outcomes, never the child's words.
- A failed child fails the step by default. To route a failed child instead, add `On_Fail => Continue` and an outcome for it, such as `Child_Failed` (the step then needs at least two outcomes). Route that outcome back to the step with `Max_Iterations` to try again, or to `End` with `Ask => True` so a person decides.
- To choose the child by a condition, give cases in place of the name: `Pipeline => {"cases": [{"when": {"==": [{"var": "data.kind"}, "docs"]}, "pipeline": "Docs_Change"}], "else": "Full_Feature"}`. The run tries the cases in order, without a session, and runs the pipeline of the first whose `when` is true, else the one under `else`, which is required. A `when` is a JsonLogic rule, not patterns, over the `outcome`, `summary` and `data` the step is given (for a first step, `data` is the run's input) and must give true or false. Declare the fields the rules read, and the input the pipelines require, on every step that leads here.
  - Use a choice when the cases share one prompt and one set of outcomes. Use several steps joined by edges when they do not.
  - When the choice needs judgement, let the step before decide and hand on the field the cases test.

## When a step fails

- Give a long pipeline a handler: `Pipeline P [On_Fail => Diagnose] { ... }`, with a `Diagnose` step that finds out why the step failed and fixes the cause if it can. Its prompt gets the failure and the result the failed step was given. Lead it back into the run with `Max_Iterations`, such as `Diagnose -> Implement [When => Fixed, Max_Iterations => 2];`, or to `End` with `Ask => True`.
- A handler runs only on a failure: the declared step order skips it, and no edge may lead into it. A handler that takes none of its edges fails the run with the original failure. A handler that fails fails the run.
- A step's own `On_Fail` comes before the pipeline's. `Retries` comes first: only the last try's failure goes to the handler. Handlers catch `execution_error`, `result_contract_failure` and `repository_changed`; `quota_exhausted`, `ceiling_reached` and `unanswered` are never caught.

## Running with another harness or model

To run a pipeline with another harness, model or effort without editing it, give `run`, `check` or `show` `--harness <claude|codex|opencode>`, with `--model <text>` and `--effort <text>` when wanted. They replace the harness, model and effort of every step, child runs included. `--model` and `--effort` need `--harness`; a value left out is left to the harness's default.

## Reusable prompts

A step, a system or an agent can use `Prompt => Name` to take its instructions from a `Prompt` definition, a file of its own in the same directory:

```
-- Review_Code.synapse
Prompt Review_Code [Description => "Review a change against its task.", Prompt => """
Read the change and the task it was made for, and find every problem in it.
"""];
```

Its text becomes part of the step's prompt, as an inline string would. A prompt is text only: files next to it are not part of it. `check` fails if a named prompt does not exist or is another kind.

## Trying a pipeline without agents

The scripted runner answers each step from a JSON file that maps a step name to its answers, used in order across tries and loop rounds:

```json
{
  "Develop": [{"outcome": "Done", "summary": "built it", "data": {}},
              {"outcome": "Done", "summary": "fixed the issue", "data": {}}],
  "Review":  [{"outcome": "Changes_Requested", "summary": "one issue", "data": {"problems": ["The flag is not documented."]}},
              {"outcome": "Approved", "summary": "looks good", "data": {}}]
}
```

```sh
SYNAPSE_PIPELINE_RUNNER=scripted SYNAPSE_PIPELINE_SCRIPT=answers.json synapse-pipeline run Develop_Feature
```

An answer may instead be a failure: `{"fail": "timeout"}`, or `execution_error`, `result_contract_failure`, `quota_exhausted`, `repository_changed`. A step with no answer left fails the run. This tests the routing, not the prompts.

## Running and monitoring

`synapse-pipeline run <Pipeline> [--input <file>|-]` runs the pipeline from its first step in the current directory. It prints one line per finished step to standard error and the last step's result as JSON to standard output. The exit code is 0 when the run completes and 1 when it fails; the line `error: step <name> failed: <kind>: <message>` says why. A `repository_changed` failure is never retried and names the changed files. They are left as they are; `synapse-pipeline changes <id>` prints what each step changed. Show them to the user and do not undo them unasked.

There are three kinds of run:

- **Without a terminal** (the default). A step that needs a person answers `{"question": "<text>"}` instead of a result, and the run waits for as long as it takes (`--wait-limit <duration>` fails the run as `unanswered` past it). An edge with `Ask` waits the same way, and so do the two questions below, about a long command and about more steps. The run prints its execution id, and each question with the commands that answer it, on standard error. A person answers with `synapse-pipeline answer <id> <text>` (or `answer <id> --take` to take an `Ask` edge), or opens the step's session with `synapse-pipeline attach <id>`. **The answer belongs to the person: tell the user the question and the commands, and do not answer it for them.** The one exception is a user who asked you to watch the run and to answer: then follow "Watching a run for the user", and always answer with `--by`.
- **Unattended** (`--unattended`). Nobody answers: steps are not offered a question, an `Ask` edge is taken at once, a command that runs past its `Command_Timeout` is stopped, a run that has taken `Max_Steps` steps fails, and so does one that meets a used-up quota. The run never waits, except for a quota when it also has `--wait-for-quota`. Use it for scripts, CI and any run nobody will watch.
- **Interactive** (`--interactive`). Each step's harness runs on the command's terminal, for a person who wants to watch and answer it. Not for a background job. `synapse-pipeline check <Pipeline> --interactive` says whether every step's harness can do this.

A run without a terminal also asks two questions of its own:

- **A command has run for its `Command_Timeout`.** The command goes on while the question is open, and the question goes away by itself when the session prints something again or ends. `answer <id> --take` waits for another `Command_Timeout`. `answer <id> <text>` stops the command and gives the agent the text as what to do instead. The question comes with clues: for how long the programs the command started have used no processor time, and for how long no file in the working folder has changed. A clue that is not known is left out, and so is the first one while the programs use some.
- **The run has taken `Max_Steps` steps.** `answer <id> --take` allows as many again; a text is refused. When nobody answers within `--wait-limit`, the run fails as `ceiling_reached`.

`attach` is refused for both.

**A used-up quota makes the run wait, not fail.** When a harness says that its usage limit is reached, the run waits until a minute after the limit resets, or 30 minutes when the harness does not say when, and then goes on in the same session. This uses no `Retries` and needs nobody. `list` and `info` show `waiting for the quota until <time>`. `synapse-pipeline resume <id>` tries at once, for example when the user has changed their plan. An unattended run fails as `quota_exhausted` instead, unless it has `--wait-for-quota`. Give it that when it may take hours and nobody watches it.

**Who starts the run decides how long it lives.** A run you start with `synapse-pipeline run` is a child of your session and stops with it. A run the person starts in Synapse Desktop belongs to the app and goes on when your session ends. So when the person asks you to start a pipeline and `synapse-open` is on the `PATH`, use it:

```bash
echo '<input as JSON>' | synapse-open run <Pipeline> --input - --name <text> --folder .
```

Add `--without-terminal` when the user wants you to watch the run and to answer: the dialog then starts with "Without a terminal". The questions of a run in a terminal go to that terminal, and `answer` does not reach them. If `synapse-open` does not know the option, tell the user to choose it, before you open the dialog.

It opens the app's run dialog, filled in, and starts nothing. Say that the dialog is open and that the person has to start the run; `synapse-pipeline list` then shows its id. Start the run yourself with `synapse-pipeline run` when the person says so, when `synapse-open` is not there or refuses the input as too long, and for a run nobody is there to start.

`synapse-open execution <id>` and `synapse-open pipeline <Pipeline>` show a run or a pipeline in the app when the person asks to see it. Use `synapse-open` only for what the person asked: it takes the focus from what they are doing.

A run takes as long as its sessions, often many minutes, so **run it as a background job** and watch it instead of blocking on it. Use the host's facility for a background command (in Claude Code, a Bash call with `run_in_background`).

1. **Where runs are recorded.** Runs are recorded under `pipelines/` in the work directory: `SYNAPSE_PIPELINE_WORK_DIR` if set, else `SYNAPSE_WORK_DIR`, else `~/.cache/synapse/work`. The monitoring commands must see the same setting as the run. `--name <text>` (or `synapse-pipeline name <id> <text>` later) gives a run a name that `list` and `info` show.
2. **Find the run**: `synapse-pipeline list` prints one line per run in progress: execution id, name, pipeline, status, current step, steps run, the time since it started and parent (for a child run). `list --all` adds runs that are over; `--top-level` leaves child runs out. `synapse-pipeline cleanup` removes records of runs that are over and older than 30 days (`--older-than`, `--dry-run`, `--all`, or execution ids).
3. **Ask it questions.** These only read; nothing here can start, stop or change a run.
   - `synapse-pipeline info <id>` is the brief: status, current step, steps run, how long it has been running, the failure if there is one. While a command runs, it also says which, for how long, and the clues described above. It also reads the record of a run that is over. `info <id> --events` prints the recorded events.
   - `synapse-pipeline info <id> --query '<rule>'` evaluates a JsonLogic rule over a running run (`--format json` for JSON). A rule can read the brief's members (`status`, `current_step`, `steps_run`, `started`, `failure`, `attention` while a person is needed, the run is paused or it waits for a quota, and `command` while a command runs), `state`, `events` and `pipeline`.

| To learn | Query |
|---|---|
| which step is running | `{"var": "current_step"}` |
| whether it waits for a person, and why | `{"var": "attention"}`: `state` is `waiting` with the question or problem as `reason` and, in a run without a terminal, the `kind` (`question`, `edge`, `command` or `steps`), `paused` while the run holds, `quota` while it waits for a used-up quota, with the time the wait ends as `until`, else `running` |
| which command runs, and since when | `{"var": "command"}`: `text`, `since`, and `cpu_idle_since`, the time since when its programs have used no processor time, or null |
| what the last step reported | `{"var": "state.previous_output.outcome"}` and `{"var": "state.previous_output.summary"}` |
| what it handed on | `{"var": "state.previous_output.data"}` |
| how often each edge has fired | `{"var": "state.fired"}`: entry *i* belongs to `pipeline.edges[i]`; a missing entry is 0 |
| the history | `{"var": "events"}`: the last 200 events, each with `sequence`, `kind` (such as `step.started`, `step.finished`, `session.waiting`, `edge.asked`, `failure.caught`, `run.completed`, `run.failed`), `step` and `detail` |
| what the pipeline is | `{"var": "pipeline"}`: the steps with their settings and the edges, as `show --format json` prints them |

4. **Report as it moves.** Run `synapse-pipeline wait <id>` as a second background job instead of checking again and again. It ends when the run needs a person, is paused or is over, and says which; with `--steps` also when a step has finished or waits for a quota. Its last line, `after: <id>:<sequence>`, has the number for the next call: `wait <id> --after <sequence>`. Tell the user in one sentence when a step has finished, when a loop goes round again, and when the run waits for a person. A user who wants to follow the run in a terminal of their own can keep `synapse-pipeline wait <id> --follow` open there.
5. **Read the end from the job.** A run that has ended stops answering queries. Its result is on the job's standard output, the per-step lines on its standard error, and the exit code says whether it completed. Report the final outcome and summary, or the failure line.

Stopping the background job stops the run, in the middle of a session if one is going.

**Continue a run instead of starting it over.** A run that failed, or was interrupted because its program is gone, goes on with `synapse-pipeline run --continue <id>`, as a background job like any run. It starts at the step it was in and keeps its id, its record and its finished steps. `info <id>` and `list --all` print the command for every run that can be continued.

- **Continue a run only on the user's word**, or as "Watching a run for the user" says. Otherwise tell the user why the run ended and give them the command.
- **Correct the cause first.** The definitions are used as they are now, so a longer `Timeout` or a better prompt takes effect. The steps must keep their names and order, and the edges their ends and their `While_Decreasing`; otherwise the run is refused with the differences.
- **The working folder is left as it is.** What the failed or interrupted try changed is still there, and the step is told so. Do not undo it unasked.
- **Without an option it runs without a terminal**, whatever it was before. Give `--unattended` (with `--wait-for-quota` when it should wait for a quota) or `--interactive` for another kind. The pipeline, the input, the folder and the harness come from the record.
- **A run that waited for an answer asks again**, and a step that was running a child run continues the child first.

To run a pipeline inside the current session instead, with each step a subagent, use the `synapse-pipeline-execute` skill. That mode does not enforce `Permissions` or the time limits; `run` does.

## Watching a run for the user

Do this only when the user asked you to watch the run **and** to answer its questions. Otherwise every answer stays on the user's word. You can do it because you know what the steps do not: the reasons behind the design, what was tried and what the user decided. If you do not know these, say so and bring the questions to the user.

### Before the run starts: does the task fit the pipeline?

Read the pipeline (`synapse-pipeline show <Pipeline>`) and what it will be given, and tell the user what does not fit:

- The task is too large for one run, for example because the review comes only at the end.
- The branch or the repository is not the one the pipeline works on.
- The task has items the pipeline cannot do, such as opening a pull request or changing another repository.
- Something the pipeline looks for is missing, such as a section with the final checks.

### While it runs

1. Run `synapse-pipeline wait <id>` as a background job. It costs nothing while it waits.
2. When it ends, read what it reports. Answer a question, an edge with `Ask` or a request for more steps yourself or bring it to the user, as the table says. Judge a long command as described below. Tell the user about a pause you did not ask for and leave `resume` to them.
3. Wait again with the number from the last line: `synapse-pipeline wait <id> --after <sequence>`. Without `--after`, a question you have just answered, or a pause you have just ended, can be reported again. With several runs or child runs, give each `<id>:<sequence>` of that line, and leave out a run that is over.

| You answer | You bring it to the user |
|---|---|
| what the design, the task or the user's own words already settle | a change to what is built, how it behaves or what is tested |
| technical details: names, files, which of two equal ways | anything on a shared or remote system |
| a correction to how something is done, which you also write into the task | commits, pushes and pull requests, unless the user has allowed them |
| | anything that deletes data, or that you are not sure about |

- **Always answer with `--by <name>`**, your own name: `synapse-pipeline answer <id> --by <name> <text>`, or `--by <name> --take` for an edge, a long command or more steps. The record and the step then know that the answer is not the user's. Leave `--by` out only when you pass on what the user told you to answer. Give `--by` to `pause` and `resume` in the same way.
- **Say what the answer is based on**, such as "the design says so under Constraints", so that the step and a later reader can check it.
- **When you bring a question to the user**, give the question, your own suggestion and the reason. The run waits meanwhile.
- **A question that comes again after it was answered goes to the user.** This does not hold for a long command, which is asked about again after each `--take`; judge it anew each time.

**A command that runs very long.** Judge it by its clues, which are in the question and, as they are now, in `synapse-pipeline info <id>`.

- **The clues show work** when its programs use processor time or files in the working folder change. Wait longer with `synapse-pipeline answer <id> --by <name> --take`.
- **The clues show no work** when neither has happened for a long time. That alone does not prove that the command hangs: one that waits for another machine uses no processor time either. Look at what the command is. Stop it with a text that says what to do instead only when you are sure that it hangs; otherwise bring it to the user with the clues.
- **A missing clue about the processor** means that the programs use some, or that it is not known. A missing clue about files means that it is not known.

**Continuing the run.** When the user asked you to watch the run and to drive it, and it fails or is interrupted, you may continue it yourself with `synapse-pipeline run --continue <id>`.

- Read why it ended with `synapse-pipeline info <id>` first. The table also decides whether a correction the run needs is yours to make or the user's.
- Tell the user that you continued it, after which failure, and what you corrected.
- **When the same step fails again for the same reason, do not continue it again.** Bring it to the user with the failure and your suggestion.
- Then wait again with the last number you have: `synapse-pipeline wait <id> --after <sequence>`. The numbers go on. Start the wait only when the continued run has printed its id on standard error; before that, `wait` still reports the old end.
- A run nobody watches is continued by the user, not by you.

**Checking the work as it goes.** When the user wants this, wait with `--steps`, which also ends when a step has finished. After each step, look at what it changed with `synapse-pipeline changes <id> --step <name>` and run the project's quick checks in full, since a step often runs only the tests next to its own change. Bring a problem you find to the user, and pause the run when the next step would build on it.

**Pausing.** `synapse-pipeline pause <id> --by <name>` holds the run before its next step. The running step goes on to its end, so wait until `wait` reports `paused` before you rely on it. `synapse-pipeline resume <id> --by <name>` lets the run go on. Do not forget a run you paused: it holds until someone resumes it.

**Changing the task during the run.** A late change reaches the run through the task, when the steps read it from there. The table also decides whether the change is yours to make or the user's.

- Change only the text of an item that has not started. An item that is being worked on may already have been read.
- Do not add an item. A loop with `While_Decreasing` ends when the number of open items does not go down. Put the change into an item that is still open, or leave it for after the run. Taking items out is safe.
- Pause the run first when the change touches the next item, and resume it afterwards.

### When it is over

Give the user one summary: what was built, which questions came up, who answered them and how, and what is left for the user. `synapse-pipeline info <id> --events` has the questions and the answers, with `by` for those that were not the user's.

## Commands

- `synapse-pipeline check <pipeline> [--interactive] [--input <file>|-] [--harness <h> [--model <m>] [--effort <e>]]`: validate; nothing is run. `--interactive` also checks that every step's harness can run interactively. `--input` also checks that input (exit code 2 when refused).
- `synapse-pipeline show <name> [--format json|text] [--step <step> [--input <file>|-] [--interactive|--unattended]] [--harness <h> [--model <m>] [--effort <e>]]`: describe a pipeline's steps, settings and edges, or a system, agent or prompt with the definitions that use it. `--step` prints the prompt that step starts with, for the kind of run given (without a terminal by default).
- `synapse-pipeline definitions [--format json|text]`: every pipeline, system, agent and prompt, with its file and description, and the files that did not load.
- `synapse-pipeline export <pipeline> [--out <file>]`: write the pipeline and every definition it needs as one JSON document, to share it. The pipeline must pass `check`.
- `synapse-pipeline import <file>|- [--dry-run] [--replace <name>...] [--json]`: import such a document. Each definition is `new`, `same` or `different` here; one that is `different` stops the import unless `--replace` names it. Always run it with `--dry-run` first and show the user the result, warnings included. Tell them to read the prompts, because the pipeline runs agents that may change files. Import only when they agree, and use `--replace` only for the names they say to replace.
- `synapse-pipeline next <pipeline> [--input <file>|-] | --state <file>|- (--result <file>|- | --answer yes|no|take | --instructions <text> | --failure <file>|-)`: the state a run starts in, or the state after a step's result, an answer, or a failure. Used by `synapse-pipeline-execute`.
- `synapse-pipeline result (--stdin | --outcome <word> --summary <text> [--data <json>|-]) [--pipeline <name> --step <step>]`: print the result object a step ends with. With `--pipeline` and `--step`, also check it against that step's `Outcomes` and `Data`; a refused result prints the problems on standard error and exits 1.
- `synapse-pipeline run <pipeline> [--input <file>|- | --data <file>|-] [--id <execution-id>] [--name <text>] [--interactive | --unattended [--wait-for-quota] | --wait-limit <duration>] [--harness <h> [--model <m>] [--effort <e>]]`: run it. `--wait-for-quota` lets an unattended run wait for a used-up quota instead of failing; every other run waits anyway. `--data` takes the input from the members of a JSON object that the pipeline's `Input` declares. `--id` names the execution instead of drawing an id.
- `synapse-pipeline run --continue <execution-id> [--interactive | --unattended [--wait-for-quota] | --wait-limit <duration>]`: go on with a run that failed or was interrupted, from the step it was in. It takes no other option. A run that has completed, is still running or cannot be continued is an error. Only on the user's word, or as "Watching a run for the user" says.
- `synapse-pipeline answer <execution-id> [--by <name>] [--] <text> | --take` and `synapse-pipeline attach <execution-id>`: answer a run that waits for a person, or open the waiting step's session on this terminal. `--take` takes an `Ask` edge, waits longer for a command or allows more steps. A text answers a question, instructs the agent at an edge, or stops a long command and says what to do instead; for more steps it is refused. `attach` works only for a question and an edge. `--by` says who answered when it was not the user. Only on the user's word, or as "Watching a run for the user" says.
- `synapse-pipeline wait <execution-id>... [--steps | --follow] [--after <sequence>] [--timeout <duration>] [--format json|text]`: wait until one of the runs needs a person, is paused or is over. `--steps` also ends it when a step has finished or waits for a quota; `--follow` prints everything as it happens until every run is over. Exit code 0 when a run needs a person, is paused, finished a step, waits for a quota with `--steps` or completed, 1 when it failed or was interrupted or an id is not known, 3 when the timeout passed.
- `synapse-pipeline pause <execution-id> [--by <name>]` and `synapse-pipeline resume <execution-id> [--by <name>]`: hold a run before its next step, and let it go on. No session is interrupted. `resume` also makes a run that waits for a quota try at once. Only on the user's word, or as "Watching a run for the user" says.
- `synapse-pipeline list [--all] [--top-level]`, `synapse-pipeline info <execution-id> [--format json|text] [--query <rule>] | --events`, `synapse-pipeline changes <execution-id> [--step <name>] [--format json|text]`: inspect runs.
- `synapse-pipeline name <execution-id> [<text>]`, `synapse-pipeline cleanup [...]`: name a run; remove old records.
- `synapse-pipeline configure <claude|codex|opencode>`: install this program's skills for a harness.
