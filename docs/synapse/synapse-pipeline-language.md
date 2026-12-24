# Synapse Pipeline definition language

The format of the files `synapse-pipeline` reads: how to write a pipeline, the systems, agents and
prompts it refers to, and the rules that decide what runs when. For running a pipeline, the commands and the
environment, see [synapse-pipeline.md](synapse-pipeline.md).

A definition is a small declarative text, limited to declarations and references. There is no
expression language and no inline definition: a pipeline says which steps there are, what each one
is, and how control moves between them. Variables exist only inside the patterns of a
[guard](#results-and-guards).

## An example

`Develop_Feature.synapse`:

```
-- Build a change, then have it reviewed until it is approved.
Pipeline Develop_Feature [Description => "Build a change and have it reviewed."] {
   Develop [Agent => Developer, Harness => Claude, Prompt => "Implement the supplied task."];
   Test    [Agent => Tester, Harness => Claude, Prompt => Test_Feature];
   Review  [System => Strict_Reviewer, Harness => Codex];
   Review -> Develop [When => Changes_Requested, Max_Iterations => 5];
}
```

`Strict_Reviewer.synapse`:

```
System Strict_Reviewer [Agent => Reviewer, Harness => Claude, Permissions => Read_Only, Prompt => Review_Code];
```

`Review_Code.synapse`:

```
Prompt Review_Code [Description => "Review a change against its task.", Prompt => """
Read the change and the task it was made for. Report every problem you find in data.problems.
"""];
```

`Reviewer.synapse`:

```
Agent Reviewer [Prompt => "You are a reviewer. Find what is wrong with the change; do not fix it."];
```

## Files and names

- A definition file has the extension `.synapse` and holds exactly one definition. Its first word says
  which kind: `Pipeline`, `System`, `Agent` or `Prompt`.
- The file's name, without the extension, is the name the definition declares: `Reviewer.synapse`
  declares `Agent Reviewer`. A file whose name differs from its declaration is an error.
- Definitions are found in the directories listed in `SYNAPSE_PIPELINE_PATH` (separated as the
  directories of a `PATH` are) and in `$XDG_CONFIG_HOME/synapse-pipeline/`, or
  `~/.config/synapse-pipeline/` when that variable is unset. A directory that does not exist is
  skipped, and one named in `SYNAPSE_PIPELINE_PATH` is reported as a warning.
- There is no import. Every file in those directories is loaded before any pipeline is checked, into
  one namespace: a name belongs to exactly one definition whatever its kind. A name claimed by two
  files belongs to neither.
- A file that does not load does not stop the others. What is wrong with it is reported as a warning,
  and a pipeline that needs it fails at once, before any session starts, saying why.

## Lexical rules

| | |
|---|---|
| Source | UTF-8. Whitespace is insignificant outside strings. |
| Comment | From `--` to the end of the line. |
| Identifier | A letter followed by letters, digits and underscores. Case-sensitive. |
| String | Double-quoted, with JSON escapes. A triple-quoted block `"""..."""` takes everything up to the closing triple quote as it is, for a prompt of several paragraphs. |
| Integer | Plain decimal. |
| Duration | A quoted string with a number and a unit of `s`, `m` or `h`: `"90s"`, `"30m"`, `"2h"`. |
| JSON value | After `=>`, a `{` or `[` begins a JSON value that runs to its matching close. |
| Patterns | After `When =>`, a `[` begins a list of [patterns](synapse-schema-rules.md#patterns) instead: lists in brackets of variables, names, strings, integers, `True` and `False`. It may span lines and hold comments. |
| Variable | A colon and a name, such as `:count`: a letter or underscore, then letters, digits and underscores. Only inside patterns. |
| Reserved | `Pipeline`, `System`, `Agent`, `Prompt`, `End` and `Continue`. Attribute names have a namespace of their own, so a step may be called `Test`. |

## The four kinds

| Kind | What it is |
|---|---|
| `Pipeline` | A set of steps and the edges between them. |
| `System` | A named, reusable partial step: the setup a session runs with. |
| `Agent` | A role: a `Prompt` that says who the session is, such as "You are a tester." It is independent of any harness. |
| `Prompt` | A named, reusable text of instructions. A step, a system or an agent uses it with `Prompt => Name`. |

Every kind can have a `Description`: a short text for a person, such as a list of definitions shows.
It is never part of a session's prompt.

A step is a system and a system is a step: a step either gives its whole setup itself or names a
system with `System =>` and overrides what it likes. An agent says who the session is, and the step's
own prompt says what to do.

Everything is referred to by name. `Agent =>` and `System =>` take the name of a definition, and
`Prompt =>` takes either a string or the name of a `Prompt` definition; there are
no inline or anonymous definitions. A reference is checked for the kind its attribute expects, so
`System => Reviewer` is an error if `Reviewer` is an agent.

## Pipelines

A pipeline body holds steps and edges. An attribute list between the name and the body is optional,
and takes `Description`, `Input`, `Data`, `Max_Steps` and `On_Fail`.

```
Pipeline Name [Description => "..."] {
   Step_Name [attribute list];
   From_Step -> To_Step [attribute list];
   A -> B -> C [attribute list];
}
```

- A step is `Step_Name [attributes];`. The steps run in the order they are declared unless an edge
  redirects control.
- An edge is `From -> To [attributes];`. A chain `A -> B -> C` is one edge for each pair, each with the
  attributes given. An edge to a step that is not declared is an error.
- An attribute list is comma-separated `Name => value` pairs. The list can be left out.

## Attributes

| Attribute | On | Value | Meaning |
|---|---|---|---|
| `Agent` | step, system | name | The agent that sets the role. |
| `System` | step | name | The system the step is built from. |
| `Prompt` | step, system, agent | string, or the name of a Prompt definition | Instructions: the text itself, or the text of that definition. |
| `Prompt` | prompt | string | The prompt's text. |
| `Description` | pipeline, system, agent, prompt | string | A short text for a person. Not part of any prompt. |
| `Input` | pipeline | JSON object | The fields the pipeline's input has, each with what it means. Optional; see [Input](#input). |
| `Harness` | step, system | `Claude`, `Codex` or `Opencode` | What runs the session. |
| `Model` | step, system | name or string | The model the harness is asked to use. |
| `Effort` | step, system | name or string | How much effort the model is asked to put in. Claude: low, medium, high, xhigh, max. Codex: none, minimal, low, medium, high, xhigh, max, ultra, persistent. OpenCode: a variant of the model, which needs a Model. |
| `Permissions` | step, system | `Read_Only`, `Workspace_Write` or `Full_Access` | What the session may do. A `Read_Only` step edits no file of the repository it works in and may run what it needs; [`run` fails it](synapse-pipeline.md#read_only) when the tree or `HEAD` differs after its session. Default `Workspace_Write`. |
| `Timeout` | step, system | duration | The most one session may take, however busy it is. Without it, `SYNAPSE_PIPELINE_TIMEOUT`, else no limit. It starts over when a person answers the session's question. |
| `Idle_Timeout` | step, system | duration | How long a headless session may print nothing while no command runs, before it is stopped. Without it, `SYNAPSE_PIPELINE_IDLE_TIMEOUT`, else 15 minutes. |
| `Command_Timeout` | step, system | duration | How long a headless session may print nothing while a command or another call of the agent runs. After it, the run [asks a person](synapse-pipeline.md#a-command-that-runs-very-long) whether to wait longer; an unattended run stops the session. Without it, `SYNAPSE_PIPELINE_COMMAND_TIMEOUT`, else 2 hours. |
| `Retries` | step, system | integer | Extra tries after an execution error or a result that breaks the contract. |
| `Outcomes` | step, system | JSON object | The outcomes the step may end with, each with what it means and, optionally, the data it hands on. Optional; see [Declaring outcomes](#declaring-outcomes). |
| `Data` | pipeline, step, system | JSON object; on a step or system also a list of names | On a pipeline, the shapes of the fields its steps hand on, declared once. On a step, the fields it puts in `data` whatever its outcome, each with what it means, or the names of fields the pipeline declares. Optional; see [Declaring data](#declaring-data). |
| `Pipeline` | step | name of a pipeline, or a JSON object of cases | The step first runs this pipeline as a child run of its own and waits for it; its session then gets the child's result and ends with one of the step's own outcomes. With cases, a condition picks the pipeline; see [Choosing the pipeline by a condition](#choosing-the-pipeline-by-a-condition). |
| `On_Fail` | step, pipeline | name of a step, or `Continue` on a step with `Pipeline` | A step name: a failure of the step, or on the pipeline of any step without its own, goes to that handler step instead of failing the run. `Continue`: with `Pipeline`, a failed child run goes to the step's session to report, instead of failing the step; needs two or more declared outcomes. |
| `Max_Steps` | pipeline | integer, 1 to 10000 | The most steps a run may take before it [asks for more](synapse-pipeline.md#more-steps); an unattended run fails then. Without it, `SYNAPSE_PIPELINE_MAX_STEPS`, else no limit. |
| `When` | edge | outcome name, a list of patterns or a JSON object | The guard. See [Results and guards](#results-and-guards). |
| `Max_Iterations` | edge | integer, at least 1 | How many times the edge may fire. |
| `While_Decreasing` | edge | name of a data field | On an edge from a step to itself, the field that has to be lower each time. See [Loops bounded by progress](#loops-bounded-by-progress). |
| `Max_Extensions` | edge | integer, 1 to 100 | How many more times the edge may fire on a person's yes, past its own limit. Only on an edge with `Max_Iterations` or `While_Decreasing`. |
| `Ask` | edge | `True` | The run asks a person before it takes the edge; an unattended run takes it at once. See [Asking before an edge](#asking-before-an-edge). |

- An unknown attribute, an attribute that is not allowed where it is written, and an attribute written
  twice on one node are errors.
- A string `Prompt` must not be empty.
- Every back-edge, an edge to a step that is declared earlier than its own or to itself, must have
  `Max_Iterations`. An edge from a step to itself may have `While_Decreasing` instead.
- Step names are written in `Pascal_Case` by convention.

### How a step is built

The values a session runs with come from the step, its system and its agent:

- A step's own attributes override the system's.
- `Prompt` written on the step replaces the system's `Prompt`, whether each is a text or a name.
- The agent's `Prompt` is the role. It is kept separate from the step's own instruction,
  which is the assignment.
- A system cannot name another system.
- The harness comes from the step, else its system, else `SYNAPSE_PIPELINE_HARNESS`. A step that ends
  up with none is an error.
- A session's time limit is the step's `Timeout`, else its system's, else `SYNAPSE_PIPELINE_TIMEOUT`, else
  there is none. The time a run waits for an answer to the agent's question does not count, and the limit starts over with the answer.
- How long a headless session may print nothing is the step's `Idle_Timeout`, else its system's, else
  `SYNAPSE_PIPELINE_IDLE_TIMEOUT`, else 15 minutes. While a command runs it is `Command_Timeout`, found the
  same way with `SYNAPSE_PIPELINE_COMMAND_TIMEOUT`, else 2 hours. An OpenCode session has the
  `Command_Timeout` for every silence, because OpenCode prints a command only when it has ended. An
  interactive session has neither limit. See [What a run does](synapse-pipeline.md#what-a-run-does).
- The effort comes from the step's `Effort`, else its system's. A step with neither passes none, and
  the harness uses its own default. `check` refuses an effort the step's harness does not offer.
- A run started with `--harness`, `--model` and `--effort` replaces the harness, model and effort of
  every step, so the step's, its system's and `SYNAPSE_PIPELINE_HARNESS` are not used and a step needs
  no harness of its own. See [Choosing a run's harness, model and effort](synapse-pipeline.md#choosing-a-runs-harness-model-and-effort).

## Prompts

A `Prompt` definition is text only: `Prompt Name [Description => "...", Prompt => """..."""];`. When a
step runs, the text of each prompt it names becomes part of its prompt, as an inline string would.

Files next to a prompt have no place in it. A step that needs files names their location in its
prompt, and gets access to them through its `Permissions`.

## Input

A pipeline may say what input it takes with `Input`. Its value is a JSON object in Synapse's schema
language: rules for each field, and JsonLogic `checks` for rules across fields. Vault note schemas
use the same language, so [Vault note schemas](synapse-note-schema.md) describes each rule in full:

```
Pipeline Implement_Task_Note [Input => {
  "fields": {
    "task_id": {"type": "string", "required": true,
                "pattern": "^[a-z][a-z0-9-]*-[0-9]{3,}$",
                "description": "The id of the Synapse Vault task note to implement, such as synapse-067."},
    "instructions": {"type": "string",
                     "description": "Extra requirements for this run only, in plain words."}
  }
}] {
   Implement [Harness => Claude, Prompt => "Implement the task note named by task_id."];
}
```

- `fields` is required and names at least one field. A field name is lowercase letters, digits and
  underscores, starting with a letter.
- Each field takes the schema language's field rules: `type` (`string`, `integer`, `boolean`,
  `timestamp` or `list`), `required`, `min_length`, `const`, `pattern` and `enum`. The rules that
  only make sense for a stored note, `mutable`, `format`, `timezone` and `update_on`, and the type
  `any`, are refused in an input.
- `description` is required on every field. It says what the field means, and the prompt shows it.
- A `list` says what its items are with `items`: a type name (`"items": "string"`), or
  `"items": {"fields": {...}}`, a set of fields written with exactly the same rules, lists included.
  There is no other way to give an input structure.
- `checks` is optional. It is a list of JsonLogic rules, each with an optional `message`. A rule reads
  the input's fields directly, as `{"var": "task_id"}`, and may use only the built-in operators. The
  checks run only when every field is right.

The input is closed: a field the declaration does not name is an error. An optional field given as
`""` or `[]` counts as not given, and is left out of the input the steps see. When the declaration has
exactly one required field and it is a `string`, a plain JSON string is accepted as that field, so
`echo '"synapse-067"' | synapse-pipeline run Implement_Task_Note --input -` works.

An input that breaks the declaration is refused before anything runs. `run`, `next --input`,
`check --input` and `show --step --input` report every problem, one `error:` line each, and exit
with code 2. A pipeline without `Input` accepts any input, or none, as it is.

With `Input`, each step's prompt shows the input as a list instead of raw JSON: every declared field in
order, its value, and its description on the next line. A field that was not given reads
`(not given)`. A string is written as it is, an integer or a boolean as JSON, and a list puts each item
on its own line, an item with fields as compact JSON. For the example above, started with
`{"task_id": "synapse-067"}`:

```
The pipeline was started with this input:
- task_id: synapse-067
  The id of the Synapse Vault task note to implement, such as synapse-067.
- instructions: (not given)
  Extra requirements for this run only, in plain words.
```

So a prompt refers to a field by its name ("the task note named by task_id") and need not explain it.
`show` reports the declaration, and `show --format json` gives it as `input`.

## Results and guards

Every step ends with one result, in a fixed shape:

```json
{"outcome": "Changes_Requested", "summary": "Two tests fail.", "data": {"failing": 2}}
```

- `outcome` is a non-empty string: one word naming what happened. Guards route on it.
- `summary` is a string, for a person.
- `data` is an object, empty if there is nothing to hand on. The step's `Data` and its outcomes'
  `data` say which fields it holds; see [Declaring data](#declaring-data).
- Any other member makes the result invalid, so a guard has exactly these three things to read.

The next step is given the pipeline's initial input and the previous step's result. The last step's
result is the result of the run.

A guard is the `When` of an edge:

- A bare name is a test of the outcome: `When => Changes_Requested` means the same as
  `When => [[:result, outcome, "Changes_Requested"]]`.
- A list of patterns is about the result that has just been produced, `:result`. The guard holds when
  all of them fit. Here the edge is taken when the field `failing` of the result's `data` is more than
  zero:

  ```
  Test -> Develop [When => [[:result, "failing", :count], [gt, :count, 0]], Max_Iterations => 3];
  ```

  The names without quotes are `outcome` and `summary`; a name in quotes is a field of `data`. A field
  the result does not have fits nothing, so the guard does not hold.
  [Patterns](synapse-schema-rules.md#patterns) describes the operators and the rest.
- A JSON object is a [JsonLogic](https://jsonlogic.com) rule, the older form:
  `When => {">": [{"var": "data.failing"}, 0]}`. It sees `outcome`, `summary` and `data` and nothing
  else; a missing field reads as `null`. A `var` path follows object members only, not positions in a
  list. It is needed for an `or` across different things and for a field inside a field of `data`.
  It has to give true or false: a rule that gives anything else fails the step as an execution error.
- A wrong name, operator or variable in patterns, and an operator the JsonLogic evaluator does not
  have, are errors in the definition.
- An edge with no `When` is taken whenever it is reached.

After a step finishes, the edges that leave it are tried in the order they were written and the first
whose guard holds is taken. An edge that has already fired `Max_Iterations` times is passed over
without its guard being evaluated, unless it has extensions left. When no edge is taken, control moves
to the next declared step, and from the last step the run is complete.

`Max_Extensions` lets an edge fire that many more times past its own limit, each time on a person's
yes:

```
Review -> Implement [When => Changes_Requested, Max_Iterations => 5, Max_Extensions => 3];
Review -> End [When => Changes_Requested];
```

- The edge fires on its own `Max_Iterations` times. After that, when its guard holds, the run asks
  whether it may fire once more, one extension at a time.
- A yes takes the edge and counts it as fired. A no passes it over, and the edges written after it are
  tried on the same result: here `Review -> End` is the "no" path. Without such an edge, the run goes
  on as when no edge is taken.
- An edge that has reached its `Max_Iterations` and used all its extensions is passed over without
  its guard being evaluated, and nothing is asked.
- A later visit to the same step asks again while extensions are left.
- A run without a terminal, unattended or not, answers no at once. It takes the route the same pipeline without
  `Max_Extensions` takes, and never waits. The one difference is the guard of a spent edge with
  extensions left: it is evaluated, so one that fails there, such as a rule that does not give true or
  false, fails the step.
- [An interactive run](synapse-pipeline.md#interactive-runs) asks the person at its terminal and
  waits for the answer.

### Asking before an edge

`Ask => True` makes a run stop before it takes the edge and ask a person: an interactive run asks at
its terminal, and a run without a terminal waits for an answer:

```
Implement -> End [When => Blocked, Ask => True];
```

- `Ask` can be on any edge. Its guard is evaluated as on any other edge, and the run asks only when
  the edge would be taken.
- In an interactive run, Enter with nothing typed takes the edge, exactly as without `Ask`.
- In a run without a terminal, the run waits as it does for a step's question (see
  [Runs without a terminal](synapse-pipeline.md#runs-without-a-terminal)), and
  `synapse-pipeline answer <execution-id> --take` takes the edge.
- Any text, typed at the terminal or given as `answer <execution-id> <text>`, is an instruction to the
  agent. The step's session is opened again with the text as its next message, and the step goes on in
  the same visit. Its new result is routed again, so a second `Blocked` here asks again.
- Each time a person gives instructions, the step counts once more against the run's step ceiling,
  `Max_Steps`, when it has one.
- An unattended run, `run --unattended`, takes the edge without asking.
- `Ask` and `Max_Extensions` are not allowed on the same edge.
- `Ask` takes only `True`. To have no question, leave it out.

### Loops bounded by progress

A step that works through a list one piece a session needs as many rounds as the list is long, which
no number written in the pipeline knows. `While_Decreasing` bounds such a loop by its progress:

```
Implement [Harness => Claude, Prompt => Implement_Task_Item, Data => {"fields": {
  "remaining": {"type": "integer", "required": true, "description": "The number of unchecked items left."}
}}];
Implement -> Implement [When => More_Remaining, While_Decreasing => remaining];
Implement -> End [When => More_Remaining];
```

- It names a data field of the step the edge leaves: one of its `Data`, or of the `data` of the outcome
  the edge's guard tests. The field is a required `integer`.
- It is only for an edge from a step to itself.
- The edge fires while its guard holds and the value is zero or more and lower than it was when the
  edge last fired. The first time there is nothing to compare with. Otherwise the edge is passed over,
  and the edges after it are tried, unless it has an extension left.
- The comparison starts afresh when the step is reached from another step.
- A step run that the edge starts on its own does not count against the run's step ceiling.
- `Max_Iterations` may be written beside it, and then both hold.
- With `Max_Extensions`, with or without `Max_Iterations`, the run also asks when the guard holds and
  the value does not let the edge fire. After a yes the next value is compared with the one just
  reported, and the step run the yes starts counts against the step ceiling. An extension does not
  count toward `Max_Iterations`. An edge that has used all its extensions still fires on its own while
  the value falls and any `Max_Iterations` is not reached.

### Declaring outcomes

A step may say which outcomes it can end with:

```
Review [System => Reviewer, Outcomes => {
  "Approved": "Every requirement is met and the tests pass. Choose this only if you found nothing to fix.",
  "Changes_Requested": "At least one requirement is unmet or a test fails."
}];
Review -> Develop [When => Changes_Requested, Max_Iterations => 5];
```

`Outcomes` is optional. A step without it ends with any word, and a guard can test any word. Declaring
them is strongly suggested wherever an edge tests the outcome, because then:

- the prompt lists the words and what each means, so a prompt need not name them and one prompt
  can serve pipelines that use different words;
- an edge whose guard tests a word the step does not declare is an error in the definition, so a
  misspelt outcome cannot make an edge that never fires;
- an answer with any other word is a `result_contract_failure`, tried again as `Retries` says.

A word is written like a name: a letter, then letters, digits and underscores, and not a keyword. Each
meaning is one line of text, and it is all the guidance the session gets on when to choose the word, so
it should state the condition for choosing it. What `data` holds with the word is declared, not
described; see the object form below and [Declaring data](#declaring-data). A step takes its own `Outcomes`, else its system's; an agent has none, so a
role can be used in pipelines that choose different words. Only a guard that tests nothing but the
outcome counts: a bare name, the one pattern `[[:result, outcome, "Word"]]` or
`{"==": [{"var": "outcome"}, "Word"]}`. A rule over `data` is not checked
against the words.

`check` warns, and still succeeds, when a step has edges that test its outcome and declares no
`Outcomes`. `show` reports them as `outcomes` on each step.

A meaning may also be written as an object, when the outcome hands on data of its own:

```
Implement [Agent => Developer, Harness => Claude, Prompt => Implement_Task_Item, Outcomes => {
  "Done": "The item is implemented and its tests pass.",
  "Blocked": {"description": "You could not finish the item.",
              "data": {"blocker": {"type": "string", "required": true,
                                   "description": "What stopped you, and what a person has to decide."}}}
}];
```

The object has only the keys `description`, the one-line meaning as above, and `data`, a mapping from
field names to field rules, as in `fields` of [Declaring data](#declaring-data), or a list of names
the pipeline declares, as in [Naming the pipeline's data](#naming-the-pipelines-data). Both forms can be
mixed in one `Outcomes`. The prompt shows the `description` as the meaning.

### Declaring data

A step may say which fields it puts in `data` with `Data`. Its value has the shape of a pipeline's
[Input](#input): `fields`, each with its rules and a `description`, and optional JsonLogic `checks`.
The field rules are the same, and so is the rule that every field has a `description`:

```
Implement [Harness => Claude, Prompt => Implement_Task_Item, Data => {"fields": {
  "task_note": {"type": "string", "required": true, "description": "The task note's vault note name."},
  "remaining": {"type": "integer", "required": true, "description": "The number of unchecked items left."}
}}];
```

- A step's data is the next step's input. The next step is given the previous step's result, `data`
  included, and nothing else: no field is kept for the rest of the run. A value that several later
  steps need, such as the name of a task note, is in the `Data` of every step that hands it on. The
  pipeline declares it once and each step names it; see
  [Naming the pipeline's data](#naming-the-pipelines-data).
- A step's data is its `Data` fields and the `data` fields of the outcome it ends with, merged.
  `Data` holds whatever the outcome; an outcome's `data` holds only with that outcome. A field another
  outcome declares is not part of it.
- A field is declared once per step: a name in both the step's `Data` and an outcome's `data` is an
  error.
- A step takes its own `Data`, else its system's, as it does `Outcomes`.
- The program writes the fields into the step's prompt, after the outcome words: "Put these fields in
  data:" with one line per field (its name, type, whether it is required, and its description), then
  "With <Word>, also put:" for each outcome that has `data`. So a prompt does not list what goes in
  `data` or tell the session to hand a field on.
- The answer's `data` is checked against the merged declaration. It is closed: a field the step does
  not declare is a problem, as is a missing required field or a value that breaks a rule. An answer
  with a problem is a `result_contract_failure` and is tried again as `Retries` says. The prompt of
  the next try starts its contract with "Your last answer was refused:" and one line per problem,
  such as `- data.remaining: required field is missing`.
- A step with neither `Data` nor an outcome with `data` has its `data` unchecked, as before.
- A guard of an edge that leaves a step that declares data may read only fields that step declares,
  in its `Data` or in one of its outcomes' `data`. `[:result, "blocker", :blocker]` or
  `{"var": "data.blocker"}` on an edge from a step that declares no `blocker` is an error in the
  definition. A step that declares no data is not
  checked, and the prose of a prompt is never read for fields.

`show` reports a step's `Data` as `data`, and each outcome's fields with the outcome.

### Naming the pipeline's data

A field that several steps hand on is declared once, in the pipeline's `Data`, and each step names it.
A pipeline's `Data` is a field mapping, `{"fields": {...}}` with the same field rules and a
`description` for every field. It declares shapes only: it has no `checks` and holds no values.

```
Pipeline Build_Task [Data => {"fields": {
  "task_note": {"type": "string", "required": true, "description": "The task note's vault note name."}
}}] {
   Implement [Harness => Claude, Prompt => Implement_Task_Item, Data => ["task_note"]];
   ...
}
```

- A step's `Data` (or its system's) is either a list of names the pipeline declares,
  `["task_note", "remaining"]`, or the inline form above, never both. An outcome's `data` is either
  a list of names or an inline field mapping. A list is not empty and names no field twice.
- Names are replaced by the pipeline's declarations when the pipeline loads. After that a step that
  names its data is checked, prompted and run exactly like one that writes the same fields inline.
- A name means one thing in the whole pipeline. A step cannot change a named field's rules, and a
  field written inline under a name the pipeline declares is an error: name it instead.
- Checks across fields belong to the step whose data they constrain, so a step that needs them writes
  its `Data` inline.
- A system that names fields can be used only by pipelines that declare them, since each pipeline has
  its own declarations.

`check` reports, at the step, a name the pipeline does not declare and an inline field under a name it
declares. It warns, and still succeeds, about a field the pipeline declares that no step's `Data` and
no outcome's `data` names. `show` prints the pipeline's shapes as `data:` after the input, and marks a
step's field that came from the pipeline with `(pipeline)`.

This is a whole pipeline written with `Data`. `task_note`, `design_note` and `problems` are declared
once on the pipeline. Every step that hands `task_note` and `design_note` on names them, and Review's
`Changes_Requested` and Finalize's `Checks_Failed` name `problems`. Compile's `tasks` and Implement's
`remaining` are declared on the pipeline as well, since a step's `Data` is either a list of names or
inline. The fields only one
outcome hands on, Implement's `blocker` and Not_Ready's `reason` and `candidates`, stay inline:

```
-- Turn a Ready design note into a task note, then implement, review and finalize it.
Pipeline Build_Task [Description => "Compile a Ready design note, then implement, review and finalize it.",
   Data => {"fields": {
     "task_note": {"type": "string", "required": true, "description": "The task note's vault note name."},
     "design_note": {"type": "string", "required": true, "description": "The design note's vault note name."},
     "tasks": {"type": "integer", "required": true, "description": "The number of checklist items."},
     "remaining": {"type": "integer", "required": true, "description": "The number of unchecked items left."},
     "problems": {"type": "list", "required": true, "min_length": 1,
                  "description": "Each problem found.",
                  "items": {"fields": {
                    "file": {"type": "string", "required": true, "description": "The file the problem is in."},
                    "location": {"type": "string", "description": "Where in the file, such as a line or a test name."},
                    "issue": {"type": "string", "required": true, "description": "What is wrong."}
                  }}}
   }}] {
   Check_Ready [Harness => Claude, Permissions => Read_Only,
      Prompt => "Find the design note the input names, and say whether it is ready to build.",
      Outcomes => {
        "Ready": {"description": "Exactly one design note matches the input and its status is Ready.",
                  "data": ["design_note"]},
        "Not_Ready": {"description": "No design note matches, more than one does, or its status is not Ready.",
                      "data": {"reason": {"type": "string", "required": true,
                                          "description": "Which of these it is."},
                               "candidates": {"type": "list", "items": "string",
                                              "description": "The vault note names of near matches."}}}
      }];

   Compile [Harness => Claude, Prompt => "Compile the task note for the design note named by design_note.",
      Data => ["task_note", "design_note", "tasks"]];

   Implement [Harness => Claude, Retries => 1,
      Prompt => "Implement the next unchecked item of the task note named by task_note. Fix every problem in problems first.",
      Data => ["task_note", "design_note", "remaining"],
      Outcomes => {
        "More_Remaining": "The item is implemented, its tests pass and it is ticked, and at least one unchecked item remains.",
        "All_Implemented": "Every item is ticked and all the tests you ran pass.",
        "Blocked": {"description": "You could not finish the item. Nothing unverified was ticked.",
                    "data": {"blocker": {"type": "string", "required": true,
                                         "description": "What stopped you, and what a person has to decide."}}}
      }];

   Review [Harness => Claude, Permissions => Read_Only,
      Prompt => "Review the change against the task note named by task_note and its design note.",
      Data => ["task_note", "design_note"],
      Outcomes => {
        "Approved": "Every item is implemented, tested and ticked, and you found nothing to fix.",
        "Changes_Requested": {"description": "At least one item is missing, wrong, untested or outside the plan.",
                              "data": ["problems"]}
      }];

   Finalize [Harness => Claude, Prompt => "Run the final checks of the task note named by task_note.",
      Data => ["task_note", "design_note"],
      Outcomes => {
        "In_Review": "Every final check passed and the task note's status is REVIEW.",
        "Checks_Failed": {"description": "At least one final check failed.",
                          "data": ["problems"]}
      }];

   Check_Ready -> End [When => Not_Ready];
   Implement -> Implement [When => More_Remaining, Max_Iterations => 100];
   Implement -> End [When => More_Remaining];
   Implement -> End [When => Blocked];
   Review -> Implement [When => Changes_Requested, Max_Iterations => 5];
   Review -> End [When => Changes_Requested];
   Finalize -> Implement [When => Checks_Failed, Max_Iterations => 3];
   Finalize -> End [When => Checks_Failed];
}
```

The prompts name fields ("the task note named by task_note") and do not explain them or say what to
put in `data`: the declarations do both. Implement is given whichever result came before it: from
Compile on the first visit, from itself, from Review with `problems`, or from Finalize with
`problems`. Each of those names `task_note` and `design_note`, so the fields Implement needs are
always there.

### Ending a run early

`End` is not a step but a place an edge can lead to: `Check -> End [When => Discussing]`. Taking that
edge completes the run at once, with no session, and the run's result is the result of the step the
edge leaves, as it is when the last step finishes. The run is a successful completion like any other,
so the exit code is 0 and a caller reads the outcome in the result. The edge is otherwise an ordinary
one: it has a guard, it is tried in the order written with the other edges leaving the step, it is
counted, and it can have `Max_Iterations`. `End` cannot be the name of a step or of a definition, and
nothing can leave it, so `A -> End -> B` is an error.

```
Pipeline Build_Ready_Note {
   Check [Harness => Claude, Prompt => "Report Ready if the design note is Ready, otherwise Discussing."];
   Build [Harness => Claude, Prompt => "Implement the note."];
   Check -> End [When => Discussing];
}
```

## Running another pipeline

A step with `Pipeline` runs another pipeline as one of its steps. That other pipeline runs as a child
run: a run of its own, with its own execution id and its own record, that the step starts and waits
for.

```
Build [Pipeline => Build_Task, Harness => Claude,
       Prompt => "Report whether the task was built.",
       Outcomes => {"Built": "...", "Blocked": {...}}];
```

- **Any pipeline.** Any pipeline can be named. It needs no marking and declares no outcomes of its
  own, and it can still be run on its own as before.
- **The step's contract.** The step is an ordinary agent step otherwise: it has a harness, model,
  effort, permissions, prompt, `Outcomes`, `Data` and `Retries`. The edges route on the step's own
  `Outcomes` and `Data`, checked as for any step, not on the words the child returns.
- **Two phases.** First the child run, with no session of the step open. When the child has
  completed, the step's own session starts. Its prompt holds the child's result and execution id
  where a step normally gets the previous step's result. The agent can read the child's record with
  `synapse-pipeline info` when the result is not enough, and ends with one of the step's outcomes.
- **The child's input.** It is taken from the `data` of the result the step is given, matched by
  field name, or from the run's input for a first step. Fields the child's `Input` does not declare
  are left out. A required field that is missing fails the step before the child starts, with the
  errors `run` gives for a wrong input. A pipeline without `Input` gets the whole `data` object.
- **A failed child.** Without `On_Fail => Continue`, the step fails with `execution_error`, and the
  message names the child run and its failure. No session of the step starts. A
  [handler](#when-a-step-fails-handlers) can catch that failure as any other.
- **Retries.** After a failed child, each try that `Retries` gives starts a new child run. A
  `result_contract_failure` of the step's session retries only the session, not the child.
- **Quota.** A child that meets a used-up quota [waits for it](synapse-pipeline.md#quota) as any run does. An
  unattended child without `--wait-for-quota` stops on `quota_exhausted` instead, and the step then fails with
  `quota_exhausted`, which is never retried.
- **What the child shares with its parent.** It works in the parent's working directory. An
  interactive parent starts an interactive child on its own terminal, and takes the terminal back
  for the step's session. An unattended parent starts an unattended child, with `--wait-for-quota` when it has that
  itself, and any other parent a child that runs without a terminal and can ask. A run's `--harness`, `--model` and `--effort` apply to the child too.
- **Steps.** The child counts its steps against its own `Max_Steps`. In the parent, the step counts
  once.
- **Nesting.** A run started from the command line or the app is level 1, and runs nest at most 5
  levels deep. A step whose child would be level 6 fails with `execution_error` before the child
  starts. This stops a cycle that `check` cannot see.
- **The work directory.** A child run needs a work directory to keep its record in, and a step with
  `Pipeline` in a run without one fails. There is one unless there is no home directory either.

### Choosing the pipeline by a condition

A step can choose its child's pipeline from several. `Pipeline` then takes a JSON object of cases in
place of a name:

```
Build [Pipeline => {
         "cases": [
           {"when": {"==": [{"var": "data.kind"}, "docs"]}, "pipeline": "Docs_Change"},
           {"when": {"<": [{"var": "data.size"}, 3]}, "pipeline": "Small_Fix"}
         ],
         "else": "Full_Feature"
       },
       Harness => Claude,
       Prompt => "Report whether the change was built.",
       Outcomes => {"Built": "The child run built the change.",
                    "Not_Built": {"description": "The child run did not build it.",
                                  "data": {"reason": {"type": "string", "required": true, "description": "Why not."}}}}];
```

- **Order.** The cases are tried in the order they are written. The first whose `when` is true names
  the pipeline to run. When none is true, the pipeline under `else` runs.
- **What `when` reads.** It is a JsonLogic rule, as the `When` of an edge can be; it is inside a JSON
  value, so it cannot be patterns. It reads the
  `outcome`, `summary` and `data` of the result the step is given, and has to give true or false. For
  a first step there is no such result: `data` is the run's input, and `outcome` and `summary` read as
  empty text (`""`), not as `null`.
- **What a case holds.** A case has `when` and `pipeline` and nothing else. The step keeps one harness,
  prompt, `Outcomes` and `Data` for all of them. Two cases may name the same pipeline.
- **`else` is required**, and `cases` has at least one case. When running nothing is one of the
  possibilities, route around the step with an edge.
- **No session is spent.** The run chooses by itself, before the child starts.
- **One choice per visit.** The tries that `Retries` gives run the same pipeline again. A later visit to
  the step chooses again, on the result it is given then.
- **A condition that cannot be evaluated**, or that gives something other than true or false, fails the
  step with `execution_error` before any child run or session starts. A
  [handler](#when-a-step-fails-handlers) can catch that failure. `On_Fail => Continue` does not cover
  it, since no child run failed.

Everything after the choice is as for a step that names one pipeline.

Use several steps joined by edges instead when the cases need different prompts, outcomes or settings.
When the choice needs judgement, let the step before make it and hand on the field the cases test.

### When the child fails: `On_Fail => Continue`

`On_Fail => Continue` turns a failed child run into an outcome of the step, instead of a failure of
the step:

```
Build [Pipeline => Build_Task, On_Fail => Continue, Harness => Claude,
       Prompt => "Report whether the task was built.",
       Outcomes => {"Built": "...", "Child_Failed": {...}}];
Build -> Build [When => Child_Failed, Max_Iterations => 2];
Build -> End [When => Child_Failed, Ask => True];
```

- When the child fails, the step's session still starts. Its prompt holds the child's failure (its
  kind, the step it failed at and the message) and the child's execution id, in place of a result.
  The agent ends with one of the step's own outcomes, which the edges route as any other.
- An edge back to the same step starts a new child run. An `Ask => True` edge asks a person in any run
  that is not unattended, as described in [Asking before an edge](#asking-before-an-edge).
- It covers a child that failed with `execution_error`, `result_contract_failure` or
  `ceiling_reached`, a child that was stopped, and a child that would be nested deeper than the
  limit. A child that failed with `quota_exhausted` still fails the step, since the step's session
  would most likely reach the same limit.
- `Retries` comes first: each try starts a new child run, and only the failure of the last one goes
  to the session.
- `Continue` needs `Pipeline` on the same step, and the step must declare at least two outcomes, so
  the agent has one to report the failure with. The other value of `On_Fail` is the name of a
  [handler](#when-a-step-fails-handlers).

## When a step fails: handlers

`On_Fail` with the name of a step makes that step a handler. When a step fails, the run goes to its
handler instead of failing. `On_Fail` can be on a step, for that step's failures, or on the pipeline,
for the failures of every step that has no `On_Fail` of its own:

```
Pipeline Build_Feature [On_Fail => Diagnose] {
   Implement [Agent => Developer, Harness => Claude, Prompt => "..."];
   Build [Pipeline => Build_Task, On_Fail => Continue, Harness => Claude, Prompt => "...",
          Outcomes => {"Built": "...", "Child_Failed": {...}}];
   Diagnose [Harness => Claude, Prompt => "Find out why the step failed, and fix the cause if you can.",
             Outcomes => {"Fixed": "...", "Gave_Up": "..."}];

   Diagnose -> Implement [When => Fixed, Max_Iterations => 2];
   Diagnose -> End [When => Gave_Up, Ask => True];
}
```

Here a failure of `Implement` goes to `Diagnose`. `Build` hands a failed child run to its own session
with `Continue`, and a failure of its session goes to `Diagnose` too.

- **A step's own `On_Fail` comes first.** The pipeline's `On_Fail` applies only to a step without one.
- **Handlers leave the step order.** A handler runs only when a failure is sent to it. When control
  moves to the next declared step, handlers are skipped, and when the last step that is not a handler
  finishes, the run is complete. A handler can be declared anywhere in the body.
- **No edge leads into a handler.** A handler is reached only by a failure.
- **Edges out of a handler.** A handler routes with its own edges, as any step does. An edge back into
  the run, such as `Diagnose -> Implement`, tries again, and needs `Max_Iterations`, so that a step
  that fails again cannot loop for ever. An edge to `End` completes the run with the handler's result.
  An `Ask => True` edge asks the person first, as in
  [Asking before an edge](#asking-before-an-edge).
- **A handler that takes no edge fails the run** with the original failure. A run recovers only
  through an edge the author wrote.
- **A handler that fails fails the run.** A handler cannot have `On_Fail`, and the pipeline's
  `On_Fail` does not apply to it.
- **Which failures are caught.** `execution_error`, `result_contract_failure` and
  `repository_changed`, which includes a failed child run of a pipeline step without
  `On_Fail => Continue`. `quota_exhausted` and `ceiling_reached` are not caught: a handler would most
  likely reach the same limit. A run stopped by a person has not failed, and is not caught.
- **`Retries` comes first.** Only the failure of the last try goes to the handler.
- **What the handler is given.** Its prompt holds, where a step gets the previous step's result, the
  failure (its kind, the step that failed, the visit and the message, and for a pipeline step the
  child's execution id), and the result the failed step was given, so that the handler can hand its
  fields on when it leads back into the run.
- **Otherwise an ordinary step.** A handler can be an agent step or a pipeline step, declares its own
  `Outcomes` and `Data`, and its visits count against the step ceiling.

## Failures

A step that cannot produce a result fails the run at that step. A failed run does not move on by itself;
[`run --continue`](synapse-pipeline.md#continuing-a-run) goes on with it from that step, also after its
`Timeout`, prompts or other attributes were corrected. A
[handler](#when-a-step-fails-handlers) can catch an `execution_error`, a `result_contract_failure`
or a `repository_changed`, and [`On_Fail => Continue`](#when-the-child-fails-on_fail--continue)
a failed child run.

| Failure | Meaning |
|---|---|
| `execution_error` | The session could not be run, ran past its `Timeout`, printed nothing for its `Idle_Timeout`, ran a command for longer than its `Command_Timeout` with nobody to ask, or failed. Retried as many times as `Retries` says. |
| `result_contract_failure` | The session ended but its answer is not a valid result, its outcome is not one the step declares, or its `data` breaks the step's declared data. Retried as many times as `Retries` says, each try told what was wrong with the last. |
| `quota_exhausted` | The harness said a limit was reached, in an unattended run without `--wait-for-quota`. Every other run [waits until the quota resets](synapse-pipeline.md#quota) and does not fail. Never retried; the harness's reset time is reported when it gives one. |
| `repository_changed` | The working tree or `HEAD` differs after the session of a `Read_Only` step. Never retried; the message names the changed files, which are left as they are. See [Read_Only](synapse-pipeline.md#read_only). |
| `ceiling_reached` | The run took as many steps as it may, the pipeline's `Max_Steps`, else `SYNAPSE_PIPELINE_MAX_STEPS`, without completing, and no more were allowed: the run is unattended, the person said no, or nobody answered within `run --wait-limit`. A run without either limit never fails this way. |
| `unanswered` | A run without a terminal waited for a person longer than `run --wait-limit` allows, other than for more steps. Never retried, and not caught by a handler. See [Runs without a terminal](synapse-pipeline.md#runs-without-a-terminal). |

## What is checked before anything runs

`synapse-pipeline check` and `synapse-pipeline run` check, before the first session starts:

- the grammar, with the file, line and column of every error;
- that every step, edge, system, agent and prompt that is named exists, and is of the right kind (an edge may also lead to `End`);
- that every pipeline a step's `Pipeline` names exists and passes these checks itself, and that no pipeline runs itself through its steps, directly or through others; the error names the whole cycle, such as `pipeline 'A' runs itself: A -> B -> A`. For a step that [chooses its pipeline](#choosing-the-pipeline-by-a-condition), this goes for the pipeline of every case and the one under `else`;
- that a step that chooses its pipeline is given what the choice needs: every data field its conditions read, and every required `Input` field of each pipeline it can run. Each step that can lead to it has to declare them, and for the first step the pipeline's `Input`. A step or a pipeline that declares no data is not checked, and neither is a handler that chooses;
- that `On_Fail => Continue` is only on a step with `Pipeline`, and only on a step that declares at least two outcomes;
- that every other `On_Fail` names a step of the pipeline, that a handler has no `On_Fail` of its own, that no edge leads into a handler, that every edge from a handler to a step has `Max_Iterations`, and that a pipeline has at least one step that is not a handler;
- that every step has a harness, a known permission level and a well-formed duration;
- that a system does not name a system;
- that every guard is a rule the evaluator can run, and every back-edge is bounded;
- that `While_Decreasing` is on an edge from a step to itself and names a required integer field of it;
- that `Max_Extensions` is on an edge with `Max_Iterations` or `While_Decreasing`;
- that `Ask` and `Max_Extensions` are not on the same edge;
- that a step that declares `Outcomes` declares well (words and one-line meanings) and has no edge testing a word it does not declare;
- that a step's `Data` and its outcomes' `data` use only the known rules, give every field a `description`, and declare no field twice, and that a guard reads no data field the step it leaves does not declare;
- that a pipeline's `Data` is a field mapping with no `checks`, that a list of names is not empty and names no field twice, that every name a step's `Data` or an outcome's `data` gives is declared by the pipeline, and that no field is written inline under a name the pipeline declares;
- that a pipeline's `Input` uses only the known rules, gives every field a `description`, has well-formed patterns, and has checks the evaluator can run.

All the problems found are reported together.

A case that can never run is a warning, which does not stop a run: when a case before the last one is
always true, whatever the result, the cases after it are never tried.
