--  What `synapse-pipeline` says about itself, one text for every entry point,
--  so that a table cannot describe a subcommand differently from the usage a
--  person reads. Each subcommand has a help text whose first line is its
--  synopsis; a usage error prints only that line and `--help` prints it all.

package Synapse.Pipeline.Commands.Usage is

   LF : constant Character := Character'Val (10);

   --  The subcommand listing.
   Text : constant String :=
     "usage: synapse-pipeline <subcommand> [args]" & LF & LF
     & "  check <pipeline> [--interactive] [--input <file>|-] "
     & "[--harness <claude|codex|opencode> [--model <text>] "
     & "[--effort <text>]]" & LF
     & "         validate a pipeline and show what it would run" & LF
     & "  show <name> [--format json|text] [--step <step> [--input <file>|-] "
     & "[--interactive]] [--harness <claude|codex|opencode> [--model <text>] "
     & "[--effort <text>]]" & LF
     & "         describe a pipeline (its steps, settings, edges and limits), "
     & "a system, an agent or a prompt" & LF
     & "  definitions [--format json|text]" & LF
     & "         every pipeline, system, agent and prompt there is, and what "
     & "is wrong with a file" & LF
     & "  export <pipeline> [--out <file>]" & LF
     & "         a pipeline and every definition it needs, as one JSON file "
     & "to share" & LF
     & "  import <file>|- [--dry-run] [--replace <name>...] [--json]" & LF
     & "         write the definitions of an exported pipeline that are not "
     & "here yet" & LF
     & "  next <pipeline> [--input <file>|-] | --state <file>|- (--result "
     & "<file>|- | --answer yes|no|take | --instructions <text>)" & LF
     & "         the state a run starts in, or the state after a step's "
     & "result or an answer" & LF
     & "  result --outcome <word> --summary <text> [--data <json>|-] "
     & "[--pipeline <name> --step <step>]" & LF
     & "         build a step's result, checked against the step when one is "
     & "named" & LF
     & "  run <pipeline> [--input <file>|- | --data <file>|-] "
     & "[--id <execution-id>] [--name <text>] [--interactive | "
     & "--unattended [--wait-for-quota] | --wait-limit <duration>] "
     & "[--parent <execution-id>/<step>/<visit>] [--depth <n>] "
     & "[--harness <claude|codex|opencode> [--model <text>] "
     & "[--effort <text>]]" & LF
     & "  run --continue <execution-id> [--unattended [--wait-for-quota] | "
     & "--interactive | --wait-limit <duration>]" & LF
     & "         run a pipeline to its end, or go on with a run that failed "
     & "or was interrupted" & LF
     & "  list [--all] [--top-level]" & LF
     & "         the pipelines running now, or all that were run" & LF
     & "  info <execution-id> [--format json|text] [--query <rule>] | "
     & "--events" & LF
     & "         what a pipeline says about itself, running or not" & LF
     & "  name <execution-id> [<text>]" & LF
     & "         name a run, or remove its name when no text is given" & LF
     & "  answer <execution-id> [--by <name>] [--] <text> | --take" & LF
     & "         answer a run that waits for a person, take the edge it "
     & "waits on, or" & LF
     & "         wait longer for a command" & LF
     & "  attach <execution-id>" & LF
     & "         open in this terminal the session of a run that waits for "
     & "a person" & LF
     & "  pause <execution-id> [--by <name>]" & LF
     & "         hold a run before its next step" & LF
     & "  resume <execution-id> [--by <name>]" & LF
     & "         let a paused run go on" & LF
     & "  wait <execution-id>... [--steps | --follow] [--after <sequence>] "
     & "[--timeout <duration>] [--format json|text]" & LF
     & "         wait until a run needs a person, is paused or is over" & LF
     & "  changes <execution-id> [--step <name>] [--format json|text]" & LF
     & "         what the steps of a run changed in the folder they worked in"
     & LF
     & "  cleanup [--older-than <duration>] [--dry-run] [--all] "
     & "[--format json|text]" & LF
     & "  cleanup [--dry-run] [--format json|text] <execution-id>..." & LF
     & "         remove the records of executions that are over" & LF
     & "  configure <claude|codex|opencode>" & LF
     & "         install the skills of this program for a harness" & LF & LF
     & "'synapse-pipeline <subcommand> --help' says more." & LF
     & "'synapse-pipeline --version' says which version this is." & LF;

   --  The three options that choose a run's harness, model and effort, as
   --  the help of `check`, `show` and `run` describe them.
   Selection_Help : constant String :=
     "  --harness <claude|codex|opencode>" & LF
     & "                   run every step with this harness instead of the "
     & "one its" & LF
     & "                   definition names" & LF
     & "  --model <text>   the model every step runs with; needs --harness. "
     & "Without it" & LF
     & "                   the harness chooses" & LF
     & "  --effort <text>  the effort every step runs with; needs --harness "
     & "and an" & LF
     & "                   effort that harness offers, and for opencode a "
     & "--model." & LF
     & "                   Without it the harness chooses" & LF;

   Check_Help : constant String :=
     "usage: synapse-pipeline check <pipeline> [--interactive] "
     & "[--input <file>|-] [--harness <claude|codex|opencode> "
     & "[--model <text>] [--effort <text>]]" & LF & LF
     & "Loads every definition, validates the pipeline and everything it "
     & "refers to," & LF
     & "and prints its file and each step with its harness, and the files its "
     & "system," & LF
     & "agent and prompt came from. Nothing is run and no harness is needed. "
     & "Every" & LF
     & "problem is reported on standard error with its file, line and "
     & "column, and the" & LF
     & "exit code is 1. A definition that is broken but not used by this "
     & "pipeline is" & LF
     & "only a warning." & LF & LF
     & "  --interactive   also check that every step's harness can run a step "
     & "interactively," & LF
     & "                  as 'run --interactive' needs" & LF
     & "  --input <file>  also check this JSON input against the "
     & "pipeline's Input;" & LF
     & "                  '-' reads it from standard input. Every problem is "
     & "an error," & LF
     & "                  and the exit code is 2" & LF
     & Selection_Help & LF
     & "Environment:" & LF
     & "  SYNAPSE_PIPELINE_PATH     directories of .synapse files besides "
     & "the default," & LF
     & "                            separated as the directories of a PATH "
     & "are" & LF
     & "  SYNAPSE_PIPELINE_HARNESS  the harness of a step that names none: "
     & "Claude, Codex" & LF
     & "                            or Opencode" & LF;

   Show_Help : constant String :=
     "usage: synapse-pipeline show <name> [--format json|text] "
     & "[--step <step> [--input <file>|-] [--interactive|--unattended]] "
     & "[--harness <claude|codex|opencode> [--model <text>] "
     & "[--effort <text>]]" & LF & LF
     & "Describes a pipeline that is not running the way a running one "
     & "describes itself:" & LF
     & "its steps with the settings each will run with, the edges between "
     & "them and" & LF
     & "the limits that apply. The pipeline is found and validated as "
     & "'check' does, and" & LF
     & "nothing is printed on standard output when it cannot be run." & LF & LF
     & "A system, an agent or a prompt is described by its attributes as "
     & "written, its" & LF
     & "file and the definitions that use it, a pipeline with the steps that "
     & "name it." & LF
     & LF
     & "  --format text   for a person (the default)" & LF
     & "  --format json   for a pipeline the document a running pipeline "
     & "answers its" & LF
     & "                  'pipeline' command with, format "
     & "synapse-pipeline-description/v1," & LF
     & "                  plus its kind, file and an empty used_by; for a "
     & "system, an" & LF
     & "                  agent or a prompt format "
     & "synapse-pipeline-definition/v1" & LF
     & "  --step <step>   print the prompt the step is started with: its "
     & "role, its" & LF
     & "                  assignment, what the run was started with and how "
     & "it is to" & LF
     & "                  report. After the first step" & LF
     & "                  what the step before reported is marked as a slot. "
     & "With" & LF
     & "                  --format json: format "
     & "synapse-pipeline-prompt/v1, which also gives" & LF
     & "                  the prompt as parts, each marked as written by the "
     & "author or" & LF
     & "                  added by the program. Without --interactive or "
     & "--unattended" & LF
     & "                  the prompt of a step run without a terminal, "
     & "which tells the" & LF
     & "                  agent to ask a person with a question when it "
     & "needs one" & LF
     & "  --input <file>  with --step, the JSON the run is started with, "
     & "or - for" & LF
     & "                  standard input" & LF
     & "  --interactive   with --step, the prompt of a step run by 'run "
     & "--interactive'," & LF
     & "                  which tells the agent that a person can answer" & LF
     & "  --unattended    with --step, the prompt of a step run by 'run "
     & "--unattended'," & LF
     & "                  which tells the agent that nobody can answer" & LF
     & Selection_Help & LF
     & "Environment:" & LF
     & "  SYNAPSE_PIPELINE_PATH     directories of .synapse files besides "
     & "the default" & LF
     & "  SYNAPSE_PIPELINE_HARNESS  the harness of a step that names none"
     & LF
     & "  SYNAPSE_PIPELINE_TIMEOUT, SYNAPSE_PIPELINE_IDLE_TIMEOUT," & LF
     & "  SYNAPSE_PIPELINE_COMMAND_TIMEOUT, SYNAPSE_PIPELINE_MAX_STEPS," & LF
     & "  SYNAPSE_PIPELINE_RUNNER" & LF
     & "                            the limits the description reports" & LF;

   Next_Help : constant String :=
     "usage: synapse-pipeline next <pipeline> [--input <file>|-] | --state "
     & "<file>|- (--result <file>|- | --answer yes|no|take | --instructions "
     & "<text> | --failure <file>|-)" & LF & LF
     & "One step of a run at a time, for a caller that runs the sessions "
     & "itself and" & LF
     & "keeps the state between them. Nothing is run and no harness is "
     & "needed." & LF & LF
     & "  next <pipeline> [--input <file>|-]" & LF
     & "      prints the state a run starts in: the first step to run, with "
     & "the input" & LF
     & "      (JSON; null without one) that step is given" & LF
     & "  next <pipeline> --state <file>|- --result <file>|-" & LF
     & "      takes the state last printed and the result of the step it "
     & "names, a JSON" & LF
     & "      object {""outcome"", ""summary"", ""data""}, and prints the "
     & "state that follows" & LF
     & "  next <pipeline> --state <file>|- --answer yes|no|take" & LF
     & "      takes a state that is asking and the answer to its question, "
     & "and prints" & LF
     & "      the state that follows" & LF
     & "  next <pipeline> --state <file>|- --instructions <text>" & LF
     & "      takes a state that asks whether to take an edge with Ask, and "
     & "prints the" & LF
     & "      state in which its step goes on with a person's instructions"
     & LF
     & "  next <pipeline> --state <file>|- --failure <file>|-" & LF
     & "      takes the state last printed and how the step it names "
     & "failed, a JSON" & LF
     & "      object {""kind"", ""message""} with an optional ""child"" (a "
     & "failed child run's" & LF
     & "      id), and prints the state that follows: running at the step's "
     & "handler, or" & LF
     & "      failed when no handler catches the failure" & LF & LF
     & "The edges, guards and their bounds are applied, and the step "
     & "ceiling is held to," & LF
     & "exactly as 'run' does. A state is the JSON document a running "
     & "pipeline answers" & LF
     & "'state' with; a run is over when its status is completed or failed. "
     & "Its status is" & LF
     & "asking when an edge with Max_Extensions that is past its own limit "
     & "may be taken" & LF
     & "once more, or before an edge with Ask is taken, as the state's "
     & "asking member" & LF
     & "names it; for an edge with Ask that member has ""ask"": true. This "
     & "command asks" & LF
     & "nobody: the caller gets the answer and passes it. An extension is "
     & "answered with" & LF
     & "--answer yes or no. An edge with Ask is answered with --answer take, "
     & "which takes" & LF
     & "it, or with --instructions: the state printed is running at the same "
     & "step, the" & LF
     & "caller gives the text to that step's session so it goes on, and "
     & "passes its next" & LF
     & "result with --result as for any step. Instructions count against "
     & "the step" & LF
     & "ceiling. The state printed may be asking again." & LF & LF
     & "A failed run is data in the state printed and the exit code is 0. A "
     & "state for" & LF
     & "another pipeline, a result or a failure for a run that is over or "
     & "asking, a result" & LF
     & "that is not valid, a failure of no known kind, an answer for a run "
     & "that is not" & LF
     & "asking, an answer its question does not take, or a question that "
     & "does not fit the" & LF
     & "pipeline prints nothing and exits 1." & LF & LF
     & "Environment:" & LF
     & "  SYNAPSE_PIPELINE_PATH      directories of .synapse files besides "
     & "the default" & LF
     & "  SYNAPSE_PIPELINE_HARNESS   the harness of a step that names none"
     & LF
     & "  SYNAPSE_PIPELINE_MAX_STEPS the most steps a run may take, for a "
     & "pipeline" & LF
     & "                             without Max_Steps (default: no limit)"
     & LF;

   Result_Help : constant String :=
     "usage: synapse-pipeline result (--stdin | --outcome <word> --summary "
     & "<text> [--data <json>|-]) [--pipeline <name> --step <step>]" & LF & LF
     & "Prints the result a step ends with, the JSON object {""outcome"", "
     & """summary""," & LF
     & """data""}, on one line of standard output. It only builds the object: "
     & "it sends" & LF
     & "nothing, writes nothing and talks to no run." & LF & LF
     & "  --stdin            read the whole object from standard input, as a "
     & "step replies" & LF
     & "                     with it: outcome, summary and data, and "
     & "nothing else" & LF
     & "  --outcome <word>   what happened; not empty" & LF
     & "  --summary <text>   what was done, for a person" & LF
     & "  --data <json>      the JSON object to hand on, or - to read it "
     & "from standard" & LF
     & "                     input; empty without this option" & LF
     & "  --pipeline <name>  with --step, also check the result against what "
     & "that step" & LF
     & "                     declares: its Outcomes and its Data" & LF
     & "  --step <step>      the step of the --pipeline" & LF & LF
     & "Input that is refused, or a pipeline or step that is not there, "
     & "prints nothing" & LF
     & "on standard output, 'error:' lines on standard error, and exits 1."
     & LF & LF
     & "Environment:" & LF
     & "  SYNAPSE_PIPELINE_PATH     with --pipeline, directories of "
     & ".synapse files" & LF
     & "                            besides the default" & LF
     & "  SYNAPSE_PIPELINE_HARNESS  with --pipeline, the harness of a step "
     & "that names" & LF
     & "                            none" & LF;

   Run_Help : constant String :=
     "usage: synapse-pipeline run <pipeline> [--input <file>|- | "
     & "--data <file>|-] [--id <execution-id>] [--name <text>] "
     & "[--interactive | --unattended [--wait-for-quota] | "
     & "--wait-limit <duration>] "
     & "[--parent <execution-id>/<step>/<visit>] "
     & "[--depth <n>] [--harness <claude|codex|opencode> [--model <text>] "
     & "[--effort <text>]]" & LF
     & "       synapse-pipeline run --continue <execution-id> "
     & "[--unattended [--wait-for-quota] | --interactive | "
     & "--wait-limit <duration>]" & LF & LF
     & "Runs the pipeline from its first step, one agent session per step, "
     & "and prints" & LF
     & "the last step's result as JSON on standard output. One line per step "
     & "goes to" & LF
     & "standard error as it finishes. The exit code is 0 when the run "
     & "completes and" & LF
     & "1 when a step fails or the pipeline cannot be run." & LF & LF
     & "There are three kinds of run. By default the steps run without a "
     & "terminal and" & LF
     & "a step that needs a person asks: the run waits, as long as it takes, "
     & "until" & LF
     & "'synapse-pipeline answer' or 'synapse-pipeline attach' reaches it "
     & "through its" & LF
     & "record (it needs a work directory; without one nobody can answer). "
     & "Its" & LF
     & "progress goes to standard error: the execution id, each step as it "
     & "starts, the" & LF
     & "question with the commands that answer it, and, when standard error "
     & "is a" & LF
     & "terminal, a status line with the time the step has taken and what its "
     & "agent did" & LF
     & "last. A command that runs very long is asked about too, while the "
     & "step goes on." & LF
     & "With --unattended nobody answers: a question is not a result, a "
     & "command that runs" & LF
     & "very long is stopped, and the run never waits. With --interactive "
     & "each step runs" & LF
     & "on this terminal." & LF
     & LF
     & "A session whose harness says that a usage limit is reached waits "
     & "until a minute" & LF
     & "after the limit resets, or 30 minutes when the harness does not "
     & "say when, and" & LF
     & "then goes on. This uses no Retries. 'synapse-pipeline resume' tries "
     & "at once. An" & LF
     & "unattended run fails as 'quota_exhausted' instead, unless it has" & LF
     & "--wait-for-quota." & LF & LF
     & "An edge with Max_Extensions that is past its own limit asks whether "
     & "it may be" & LF
     & "taken once more. A run without a terminal answers no at once and "
     & "never" & LF
     & "waits. An interactive run asks on its terminal, showing the step's "
     & "result, and" & LF
     & "waits, with no time limit: y or yes takes the edge; an empty answer, "
     & "n, no and" & LF
     & "the end of the input do not; anything else asks again." & LF & LF
     & "An edge with Ask asks before it is taken. An unattended run takes it "
     & "without" & LF
     & "asking. A run that asks waits for 'answer --take' to take it, or for "
     & "'answer'" & LF
     & "with instructions for the step's agent. An interactive run asks on "
     & "its" & LF
     & "terminal, showing the step's result, and waits, with no time limit: "
     & "Enter or" & LF
     & "the end of the input takes the edge; any text is instructions for "
     & "the step's" & LF
     & "agent, and the step goes on in the same visit, counted against the "
     & "step" & LF
     & "ceiling." & LF & LF
     & "A run takes as many steps as it needs unless its pipeline has "
     & "Max_Steps or" & LF
     & "SYNAPSE_PIPELINE_MAX_STEPS is set. One that has taken that many asks "
     & "whether it" & LF
     & "may take as many again: 'answer --take' allows it, and an "
     & "interactive run asks on" & LF
     & "its terminal, yes or no. An unattended run, a no and the end of the "
     & "wait limit" & LF
     & "fail the run as 'ceiling_reached'." & LF & LF
     & "A step with Pipeline first runs that pipeline as a child run: this "
     & "program" & LF
     & "started again, with its own execution id and record, in the same "
     & "working" & LF
     & "directory and, for an interactive run, on the same terminal. The run "
     & "waits for" & LF
     & "it; then the step's own session starts with the child's result. "
     & "'list' shows" & LF
     & "the child under its parent, and stopping the parent stops it. Runs "
     & "nest at most" & LF
     & "5 levels deep. A step whose Pipeline is a choice runs the first "
     & "pipeline whose" & LF
     & "condition is true, else the one under ""else""." & LF & LF
     & "With --continue a run that failed, or whose program is gone, goes on "
     & "from the" & LF
     & "step it was in, with its id, name and record and in its folder. "
     & "Finished steps" & LF
     & "are not repeated, and one that waited for a person asks them again. "
     & "The" & LF
     & "definitions are used as they are now, so a corrected prompt or time "
     & "limit takes" & LF
     & "effect; a run whose pipeline has other steps or edges since is "
     & "refused, and so" & LF
     & "is one that has completed or is still running." & LF
     & "A run that fails prints this command as its last line on standard "
     & "error, unless" & LF
     & "another run started it. A new run says when the newest run of the "
     & "same pipeline" & LF
     & "in the same directory with the same input can be continued, and "
     & "starts all the" & LF
     & "same." & LF & LF
     & "  --input <file>   JSON handed to the first step; '-' reads it from "
     & "standard" & LF
     & "                   input" & LF
     & "  --data <file>    a JSON object the input is taken from: the members "
     & "the" & LF
     & "                   pipeline's Input declares, or all of it without "
     & "one; '-'" & LF
     & "                   reads it from standard input. Not with --input" & LF
     & "  --id <id>        the id of the execution, 1 to 64 letters, digits, "
     & "'_' and" & LF
     & "                   '-', instead of one drawn; it needs a work "
     & "directory, and" & LF
     & "                   an id that is taken is an error" & LF
     & "  --continue <execution-id>" & LF
     & "                   go on with this run, in place of a pipeline's "
     & "name; only" & LF
     & "                   with --unattended, --interactive or --wait-limit. "
     & "Without one" & LF
     & "                   of them it is a run without a terminal, whatever "
     & "it was" & LF
     & "  --name <text>    a name for the run, one line of 1 to 120 "
     & "characters, shown" & LF
     & "                   by 'list' and 'info'; it needs a work directory "
     & "to be kept" & LF
     & "  --interactive    run each step's harness on this terminal, where a "
     & "person can" & LF
     & "                   watch it and answer it; the step ends when the "
     & "agent gives" & LF
     & "                   its result. Every step's harness must be able to "
     & "('check" & LF
     & "                   --interactive' says)" & LF
     & "  --unattended     nobody answers this run: a step is not offered a "
     & "question," & LF
     & "                   and an edge with Ask is taken at once" & LF
     & "  --wait-for-quota with --unattended, wait for a usage limit to "
     & "reset as every" & LF
     & "                   other run does, in place of failing" & LF
     & "  --wait-limit <duration>" & LF
     & "                   how long a wait for a person may last, such as "
     & "30m or 2h;" & LF
     & "                   a wait past it fails the run as 'unanswered'. No "
     & "limit by" & LF
     & "                   default" & LF
     & "  --parent <execution-id>/<step>/<visit>" & LF
     & "                   the run that started this one as a child run, its "
     & "step and" & LF
     & "                   that step's visit; kept in the record" & LF
     & "  --depth <n>      how deep this run is nested, 1 to 5 (default 1)"
     & LF
     & Selection_Help & LF
     & "While it runs, the run can be inspected with 'list' and 'info' when "
     & "a work" & LF
     & "directory is set." & LF & LF
     & "Environment:" & LF
     & "  SYNAPSE_PIPELINE_PATH      directories of .synapse files besides "
     & "the default" & LF
     & "  SYNAPSE_PIPELINE_HARNESS   the harness of a step that names none"
     & LF
     & "  SYNAPSE_PIPELINE_TIMEOUT   the time limit of a session whose step "
     & "has none," & LF
     & "                             such as 90s or 30m (default: no limit)"
     & LF
     & "  SYNAPSE_PIPELINE_IDLE_TIMEOUT" & LF
     & "                             how long a session without a terminal "
     & "may print nothing" & LF
     & "                             while no command runs, for a step without"
     & LF
     & "                             Idle_Timeout (default 15m)" & LF
     & "  SYNAPSE_PIPELINE_COMMAND_TIMEOUT" & LF
     & "                             the same while a command runs, for a "
     & "step without" & LF
     & "                             Command_Timeout (default 2h)" & LF
     & "  SYNAPSE_PIPELINE_MAX_STEPS the most steps a run may take, for a "
     & "pipeline" & LF
     & "                             without Max_Steps (default: no limit)"
     & LF
     & "  SYNAPSE_PIPELINE_RUNNER    process (default), or scripted to "
     & "answer from a file" & LF
     & "  SYNAPSE_PIPELINE_SCRIPT    the file a scripted run answers from"
     & LF
     & "  SYNAPSE_PIPELINE_CHANGES_FILE_LIMIT" & LF
     & "                             the most bytes of a new file a step's "
     & "recorded changes" & LF
     & "                             keep (default 1000000); past it only "
     & "its path and" & LF
     & "                             number of lines are kept" & LF
     & "  SYNAPSE_WORK_DIR           where Synapse keeps its working files; "
     & "runs are" & LF
     & "                             recorded in pipelines/ under it (default "
     & LF
     & "                             ~/.cache/synapse/work, also given to "
     & "every" & LF
     & "                             session)" & LF
     & "  SYNAPSE_PIPELINE_WORK_DIR  where runs are recorded instead of the work "
     & "directory," & LF
     & "                             and where list, info and the other "
     & "commands" & LF
     & "                             read them; only synapse-pipeline reads it "
     & "and" & LF
     & "                             it is also given to every session" & LF
     & "  SYNAPSE_VAULT_DIR, SYNAPSE_CONTENT_ROOT" & LF
     & "                             given to every session" & LF;

   Export_Help : constant String :=
     "usage: synapse-pipeline export <pipeline> [--out <file>]" & LF & LF
     & "Writes one JSON document that holds the pipeline and every "
     & "definition it needs:" & LF
     & "the systems, agents and prompts its steps use, the pipelines they "
     & "run, and what" & LF
     & "those need in turn. Each definition is the text of its file, "
     & "comments included." & LF
     & "The pipeline is checked first, as 'check' does it: one that does "
     & "not pass is not" & LF
     & "exported, its problems are on standard error, and the exit code is "
     & "1." & LF & LF
     & "  --out <file>  write to this file instead of standard output, "
     & "replacing one that" & LF
     & "                is there" & LF & LF
     & "Environment:" & LF
     & "  SYNAPSE_PIPELINE_PATH     directories of .synapse files besides "
     & "the default" & LF
     & "  SYNAPSE_PIPELINE_HARNESS  the harness of a step that names none: "
     & "Claude, Codex" & LF
     & "                            or Opencode" & LF;

   Import_Help : constant String :=
     "usage: synapse-pipeline import <file>|- [--dry-run] "
     & "[--replace <name>...] [--json]" & LF & LF
     & "Imports a pipeline that 'synapse-pipeline export' wrote, from a file "
     & "or, with -, from" & LF
     & "standard input. First it prints each definition of the export with "
     & "its state and its" & LF
     & "file, and what this machine lacks for the pipeline as warnings:" & LF
     & "  new        no definition has this name here; it is written to the "
     & "configuration" & LF
     & "             directory" & LF
     & "  same       it is here with the same text and is left as it is" & LF
     & "  different  it is here with another text; it is replaced only when "
     & "--replace names" & LF
     & "             it. Otherwise nothing is imported, and the exit code is "
     & "1." & LF
     & "Then it writes the definitions and checks the pipeline, as 'check' "
     & "does it. The exit" & LF
     & "code is 1 when the pipeline cannot run. An imported pipeline runs "
     & "agents that may" & LF
     & "change files, so read its prompts first." & LF & LF
     & "  --dry-run            print what would be imported and write nothing"
     & LF
     & "  --replace <name>...  replace these definitions when they are "
     & "different here; every" & LF
     & "                       argument up to the next one that starts with "
     & "-- is a name" & LF
     & "  --json               print one JSON document at the end instead, "
     & "with the text of" & LF
     & "                       each definition" & LF & LF
     & "Environment:" & LF
     & "  XDG_CONFIG_HOME           new definitions go to its "
     & "synapse-pipeline directory;" & LF
     & "                            ~/.config when not set" & LF
     & "  SYNAPSE_PIPELINE_PATH     directories of .synapse files besides "
     & "the default" & LF
     & "  SYNAPSE_PIPELINE_HARNESS  the harness of a step that names none: "
     & "Claude, Codex" & LF
     & "                            or Opencode" & LF;

   Definitions_Help : constant String :=
     "usage: synapse-pipeline definitions [--format json|text]" & LF & LF
     & "Lists every definition the search directories hold, in alphabetical "
     & "order of name:" & LF
     & "its kind (pipeline, system, agent or prompt), name and file. A file "
     & "that does not" & LF
     & "load is not a definition; it is a problem, with its file, line, "
     & "column and" & LF
     & "message." & LF
     & "Nothing is validated beyond loading, and the exit code is 0 "
     & "whatever is found." & LF & LF
     & "  --format text   for a person (the default)" & LF
     & "  --format json   format synapse-pipeline-definitions/v1: "
     & "`definitions`, each with" & LF
     & "                  kind, name, file and description (the text of "
     & "its Description," & LF
     & "                  or null when it has none), and `problems`, each "
     & "with file, line," & LF
     & "                  column and message" & LF & LF
     & "Environment:" & LF
     & "  SYNAPSE_PIPELINE_PATH     directories of .synapse files besides "
     & "the default" & LF;

   List_Help : constant String :=
     "usage: synapse-pipeline list [--all] [--top-level]" & LF & LF
     & "Lists the runs in progress that were started with the same work "
     & "directory, one" & LF
     & "line each: its execution id, name, pipeline, status, current step, "
     & "the steps it" & LF
     & "has run, the time since it started and its parent. For a run that is "
     & "over the" & LF
     & "time is how long it took, and an interrupted one has none." & LF
     & "The name is empty for a run that has none. The parent is "
     & "<execution-id>/<step>" & LF
     & "for a child run, one that a pipeline step started, and empty for "
     & "any other. A" & LF
     & "run that holds between two steps has the status paused, one that "
     & "needs a person" & LF
     & "waiting, one that waits for a usage limit to reset 'waiting for the "
     & "quota until" & LF
     & "<time>', and one that was asked to hold and still runs a step "
     & "'pausing after" & LF
     & "<step>'. A run that has ended, or that died without cleaning up, is "
     & "not listed." & LF
     & "Nothing is printed when there is none." & LF & LF
     & "  --all         also list the executions that are over and the ones "
     & "whose" & LF
     & "                record is kept, with the status they ended in: "
     & "completed," & LF
     & "                failed, or interrupted when the record says running "
     & "and" & LF
     & "                nothing answers; one that is paused, about to be, "
     & "or waits for" & LF
     & "                a usage limit, and whose program is still there is "
     & "shown as" & LF
     & "                that. Below the list is a line 'continue   "
     & "synapse-pipeline run" & LF
     & "                --continue <id>' for each run that can be continued"
     & LF
     & "  --top-level   leave child runs out" & LF & LF
     & "Environment:" & LF
     & "  SYNAPSE_WORK_DIR  the work directory runs are recorded under "
     & "(default" & LF
     & "                    ~/.cache/synapse/work)" & LF
     & "  SYNAPSE_PIPELINE_WORK_DIR" & LF
     & "                    where the runs are recorded instead, when set "
     & "(default:" & LF
     & "                    the work directory)" & LF;

   Info_Help : constant String :=
     "usage: synapse-pipeline info <execution-id> [--format json|text] "
     & "[--query <rule>] | --events" & LF & LF
     & "Asks a run in progress about itself, or reads the record of one that "
     & "is over." & LF
     & "Without --query it prints the "
     & "run in brief:" & LF
     & "execution id, name, pipeline, status, current step, steps run, the "
     & "time and the" & LF
     & "failure if there is one. The time is 'running for <time>' since the "
     & "start, 'took" & LF
     & "<time>' for a run that is over, and left out for an interrupted one; "
     & "the JSON has" & LF
     & "'started' and, once the run is over, 'ended'. A child run, one "
     & "that a pipeline" & LF
     & "step started, also has a line" & LF
     & "'parent <execution-id> step <step> visit <n>'. The name line is "
     & "left out for a" & LF
     & "run that has none, and --format json does not carry it. With --query "
     & "it prints" & LF
     & "the answer to a JsonLogic rule that the run evaluates over its brief, "
     & "its state" & LF
     & "under 'state' and its events under 'events'." & LF
     & "The status is paused while the run holds between two steps, waiting "
     & "while it needs" & LF
     & "a person, 'waiting for the quota until <time>' while it waits for a "
     & "usage limit to" & LF
     & "reset, and 'pausing after <step>' when it was asked to hold and "
     & "that step still" & LF
     & "runs. In the JSON the status is running meanwhile, and 'attention' "
     & "has the state" & LF
     & "paused, waiting or quota, which has the time the wait ends as "
     & "'until'." & LF
     & "A run that failed or was interrupted and can be continued has a "
     & "line" & LF
     & "'continue   synapse-pipeline run --continue <id>', and "
     & "'can_continue' is true in" & LF
     & "the JSON." & LF
     & "While the agent waits for a command or another call, the line "
     & "'command' says which" & LF
     & "and for how long. The lines 'processor' and 'files' then say for how "
     & "long the" & LF
     & "programs it started have used no processor time and no file in the "
     & "working folder" & LF
     & "has changed; each is left out when that is not known, and 'processor' "
     & "also while" & LF
     & "they use some. In the JSON 'command' has 'text', 'since' and "
     & "'cpu_idle_since'." & LF
     & "Nothing can be started, stopped or changed this way." & LF & LF
     & "  --format text   for a person (the default); a string answer is "
     & "printed bare" & LF
     & "  --format json   the answer as JSON" & LF
     & "  --query <rule>  a JsonLogic rule, such as '{""var"": "
     & """current_step""}'; needs a run that is listening" & LF
     & "  --events        the events recorded for the execution, one JSON "
     & "object a line," & LF
     & "                  from its record; for a run in progress or one that "
     & "is over" & LF & LF
     & "Environment:" & LF
     & "  SYNAPSE_WORK_DIR  the work directory the run was recorded under "
     & "(default" & LF
     & "                    ~/.cache/synapse/work)" & LF
     & "  SYNAPSE_PIPELINE_WORK_DIR" & LF
     & "                    where the runs are recorded instead, when set "
     & "(default:" & LF
     & "                    the work directory)" & LF;

   Name_Help : constant String :=
     "usage: synapse-pipeline name <execution-id> [<text>]" & LF & LF
     & "Names an execution, so that 'list' and 'info' show which run it is. "
     & "The name is" & LF
     & "one line of 1 to 120 characters, not only spaces; it replaces the "
     & "name the run" & LF
     & "had. With no text the name is removed. The run may be going on or "
     & "over: the" & LF
     & "name is kept in its record, and the run itself is not asked. Nothing "
     & "is printed" & LF
     & "when it succeeds; an execution the work directory does not hold is "
     & "an error." & LF & LF
     & "Environment:" & LF
     & "  SYNAPSE_WORK_DIR  the work directory the run was recorded under "
     & "(default" & LF
     & "                    ~/.cache/synapse/work)" & LF
     & "  SYNAPSE_PIPELINE_WORK_DIR" & LF
     & "                    where the runs are recorded instead, when set "
     & "(default:" & LF
     & "                    the work directory)" & LF;

   Answer_Help : constant String :=
     "usage: synapse-pipeline answer <execution-id> [--by <name>] [--] "
     & "<text> | --take" & LF
     & LF
     & "Answers a run without a terminal that waits for a person. A step's "
     & "agent asked" & LF
     & "a question: the text is the answer, and the step goes on with it. "
     & "The run waits" & LF
     & "on an edge with Ask: --take takes the edge, and a text is the "
     & "instructions the" & LF
     & "step goes on with instead. A command of the agent has run very "
     & "long and still" & LF
     & "runs: --take waits longer, and a text stops it and is what the agent "
     & "is told to" & LF
     & "do instead. A run has taken as many steps as it may: --take allows "
     & "it as many" & LF
     & "again, and a text is not possible. 'info' and 'list' show what a run "
     & "waits for." & LF & LF
     & "The answer is kept in the run's record, and the run itself is not "
     & "asked; it reads" & LF
     & "the answer and goes on, and this command does not wait for it. It "
     & "prints" & LF
     & "'answered <execution-id>; the step goes on'. A run that waits for "
     & "nothing, --take" & LF
     & "on a question, a text for more steps, and a run that already has an "
     & "answer or is" & LF
     & "attached are errors." & LF & LF
     & "  --by <name>  who answers, when it is not the person themselves, "
     & "such as an" & LF
     & "               agent: one line of 1 to 120 characters. It stands "
     & "before the text" & LF
     & "               or --take" & LF
     & "  --take       take the edge the run waits on, wait longer for the "
     & "command, or" & LF
     & "               allow more steps" & LF
     & "  --           what follows is the text, even one that is --take or "
     & "--by" & LF
     & LF
     & "Environment:" & LF
     & "  SYNAPSE_WORK_DIR  the work directory the run was recorded under "
     & "(default" & LF
     & "                    ~/.cache/synapse/work)" & LF
     & "  SYNAPSE_PIPELINE_WORK_DIR" & LF
     & "                    where the runs are recorded instead, when set "
     & "(default:" & LF
     & "                    the work directory)" & LF;

   Attach_Help : constant String :=
     "usage: synapse-pipeline attach <execution-id>" & LF
     & LF
     & "Opens in this terminal the session of a step whose agent asked a "
     & "question in a" & LF
     & "run without a terminal, or of the step before an edge with Ask that "
     & "the run" & LF
     & "waits on, for a person to carry it on. The run is not asked; it"
     & LF
     & "watches the session and takes the step's result from it. When the "
     & "step gives its" & LF
     & "result, the session is closed and this command prints 'the step "
     & "gave its result;" & LF
     & "the run goes on'. Leaving the session first prints 'left the "
     & "session; the run" & LF
     & "waits for an answer again', and the run waits as it did before." & LF
     & LF
     & "A run that waits for nothing, a wait with no session to open (a "
     & "step that kept" & LF
     & "none), a command that runs very long, whose session still runs, a "
     & "run that asks" & LF
     & "for more steps, and a run that already has an answer or is attached "
     & "are errors." & LF & LF
     & "Environment:" & LF
     & "  SYNAPSE_WORK_DIR  the work directory the run was recorded under "
     & "(default" & LF
     & "                    ~/.cache/synapse/work)" & LF
     & "  SYNAPSE_PIPELINE_WORK_DIR" & LF
     & "                    where the runs are recorded instead, when set "
     & "(default:" & LF
     & "                    the work directory)" & LF;

   Pause_Help : constant String :=
     "usage: synapse-pipeline pause <execution-id> [--by <name>]" & LF
     & LF
     & "Holds a run between two steps. The step that runs now is not "
     & "interrupted: it" & LF
     & "ends, its result is recorded and the next step is chosen. The run "
     & "then holds" & LF
     & "before that step starts, for as long as it takes, until "
     & "'synapse-pipeline" & LF
     & "resume' lets it go on. When the step turns out to be the last one, "
     & "the run" & LF
     & "completes as usual. A step that waits for a usage limit to reset "
     & "holds where" & LF
     & "it is, and tries again when the run is resumed." & LF & LF
     & "The request is kept in the run's record, and the run itself is not "
     & "asked; this" & LF
     & "command does not wait for the step to end. It prints "
     & "'<execution-id> holds" & LF
     & "after the step <Step>', or 'in the step' while that waits for a "
     & "limit. Only the" & LF
     & "run that is named holds: to pause a child run, name the child."
     & LF
     & "A run that is not recorded or not running, and one "
     & "that is" & LF
     & "paused already, are errors." & LF & LF
     & "  --by <name>  who asks, when it is not the person themselves, "
     & "such as an agent:" & LF
     & "               one line of 1 to 120 characters" & LF & LF
     & "Environment:" & LF
     & "  SYNAPSE_WORK_DIR  the work directory the run was recorded under "
     & "(default" & LF
     & "                    ~/.cache/synapse/work)" & LF
     & "  SYNAPSE_PIPELINE_WORK_DIR" & LF
     & "                    where the runs are recorded instead, when set "
     & "(default:" & LF
     & "                    the work directory)" & LF;

   Resume_Help : constant String :=
     "usage: synapse-pipeline resume <execution-id> [--by <name>]" & LF
     & LF
     & "Lets a run go on that 'synapse-pipeline pause' holds. When the run "
     & "does not hold" & LF
     & "yet, because the step before the pause still runs, the request is "
     & "taken back and" & LF
     & "the run does not hold at all. A step that waits for a usage limit to "
     & "reset tries" & LF
     & "again at once, also when nobody paused the run." & LF & LF
     & "This is kept in the run's record, and the run itself is not asked; "
     & "it goes on" & LF
     & "within about a second. It prints '<execution-id> goes on with the "
     & "step <Step>'," & LF
     & "or '<execution-id> no longer holds after the step <Step>'. A run "
     & "that is not" & LF
     & "recorded or not running, and one that is not paused and does not "
     & "wait for a" & LF
     & "usage limit, are errors." & LF & LF
     & "  --by <name>  who asks, when it is not the person themselves, "
     & "such as an agent:" & LF
     & "               one line of 1 to 120 characters" & LF & LF
     & "Environment:" & LF
     & "  SYNAPSE_WORK_DIR  the work directory the run was recorded under "
     & "(default" & LF
     & "                    ~/.cache/synapse/work)" & LF
     & "  SYNAPSE_PIPELINE_WORK_DIR" & LF
     & "                    where the runs are recorded instead, when set "
     & "(default:" & LF
     & "                    the work directory)" & LF;

   Wait_Help : constant String :=
     "usage: synapse-pipeline wait <execution-id>... [--steps | --follow] "
     & "[--after <sequence>] [--timeout <duration>] [--format json|text]" & LF
     & LF
     & "Waits until one of the runs needs a person, is paused or is "
     & "over, prints which" & LF
     & "run and why, and ends. When that is so already, it ends at "
     & "once. It reads the" & LF
     & "runs' records once a second and changes nothing." & LF & LF
     & "It prints the run's id, its name when it has one, what happened "
     & "and at which" & LF
     & "step: the question; the edge with the step's result; the "
     & "command that runs very" & LF
     & "long; that the run has taken as many steps as it may; the outcome "
     & "and summary of" & LF
     & "a completed run; or the failure. A run whose" & LF
     & "program is gone although its record says running is interrupted. "
     & "With several" & LF
     & "runs the first one that has something to report ends it. Child runs "
     & "are watched" & LF
     & "too: one that needs a person or is paused is reported with its own "
     & "id, which is" & LF
     & "what 'answer' and 'resume' take. One that is over is not reported; "
     & "its parent" & LF
     & "goes on. A step that waits for a usage limit to reset needs nobody, "
     & "so it is" & LF
     & "reported only with --steps or --follow, with the time the wait ends "
     & "and the" & LF
     & "command that tries at once." & LF & LF
     & "The last line is 'after: <execution-id>:<sequence>', with the "
     & "number of the" & LF
     & "last event seen of each run. Give it to the next call with "
     & "--after, so that" & LF
     & "nothing is reported twice, such as a question whose answer the "
     & "run has not" & LF
     & "read yet." & LF & LF
     & "  --steps               end also when a step has finished or waits "
     & "for a usage" & LF
     & "                        limit to reset. Steps that finished before "
     & "are" & LF
     & "                        reported too, one a call, unless --after "
     & "leaves them" & LF
     & "                        out" & LF
     & "  --follow              go on until every run is over, for a person "
     & "who keeps" & LF
     & "                        it open in a terminal beside the run. It "
     & "prints what" & LF
     & "                        each run waits for now, then each question, "
     & "pause, wait" & LF
     & "                        for a usage limit, finished step, resumed "
     & "pause and" & LF
     & "                        end as it happens, with the commands that go "
     & "on from it" & LF
     & "                        in place of the last line. A run started "
     & "with" & LF
     & "                        --interactive is answered in its own "
     & "terminal, so for" & LF
     & "                        what it asks it says that instead. On a "
     & "terminal" & LF
     & "                        everything a person is asked, a pause and a "
     & "failure" & LF
     & "                        ring the bell" & LF
     & "  --after <sequence>    leave out what happened up to this "
     & "event. With several" & LF
     & "                        runs, or child runs, give "
     & "<execution-id>:<sequence>" & LF
     & "                        for each, one after the other as the "
     & "last line has" & LF
     & "                        them. A run that is over is reported "
     & "all the same." & LF
     & "                        With --follow, a run given here is reported "
     & "from that" & LF
     & "                        event on, with the steps that finished since"
     & LF
     & "  --timeout <duration>  end after this time when nothing "
     & "happened, such as" & LF
     & "                        90s, 30m or 2h; 0s looks once" & LF
     & "  --format text         for a person (the default)" & LF
     & "  --format json         one object, format "
     & "synapse-pipeline-wait/v1; with" & LF
     & "                        --follow one for each report, on a line of "
     & "its own" & LF & LF
     & "The exit code is 0 when a run needs a person, is paused, "
     & "finished a step," & LF
     & "waits for a usage limit with --steps or completed, 1 when it failed "
     & "or was" & LF
     & "interrupted or an id is not recorded, 2 for a usage error "
     & "and 3 when" & LF
     & "the timeout passed and nothing happened. With" & LF
     & "--follow it is 0 when every run completed, 1 when one of them "
     & "failed or was" & LF
     & "interrupted, and 3 when the timeout passed before they were over."
     & LF & LF
     & "Environment:" & LF
     & "  SYNAPSE_WORK_DIR  the work directory the runs were recorded "
     & "under (default" & LF
     & "                    ~/.cache/synapse/work)" & LF
     & "  SYNAPSE_PIPELINE_WORK_DIR" & LF
     & "                    where the runs are recorded instead, when "
     & "set (default:" & LF
     & "                    the work directory)" & LF;

   Changes_Help : constant String :=
     "usage: synapse-pipeline changes <execution-id> [--step <name>] "
     & "[--format json|text]" & LF & LF
     & "Prints what the steps of a run changed in the folder they worked in, "
     & "from the" & LF
     & "run's record, as 'git diff' prints it: one patch for each session "
     & "that changed" & LF
     & "something, in the order the steps ran, each under a line that names "
     & "its step," & LF
     & "visit and attempt. The folder is a git repository's working tree; a "
     & "step that" & LF
     & "worked elsewhere, or changed nothing, has no patch. A file that is "
     & "new is kept" & LF
     & "with its content up to a limit for each file; past it the patch has "
     & "only its" & LF
     & "path and the number of its lines, and says the content was not kept."
     & LF & LF
     & "  --step <name>   only the patches of that step, and what the" & LF
     & "                  attempt of that step that is running has" & LF
     & "                  changed so far" & LF
     & "  --format text   for a person (the default)" & LF
     & "  --format json   format synapse-pipeline-changes/v1: "
     & "`execution_id`, the" & LF
     & "                  `directory` the steps worked in, or null, and "
     & "`steps`, each with" & LF
     & "                  step, visit, attempt and patch" & LF & LF
     & "Environment:" & LF
     & "  SYNAPSE_WORK_DIR  the work directory the run was recorded under "
     & "(default" & LF
     & "                    ~/.cache/synapse/work)" & LF
     & "  SYNAPSE_PIPELINE_WORK_DIR" & LF
     & "                    where the runs are recorded instead, when set "
     & "(default:" & LF
     & "                    the work directory)" & LF
     & "  SYNAPSE_PIPELINE_CHANGES_FILE_LIMIT" & LF
     & "                    the most bytes of a new file a run keeps, 1000000 "
     & "when not set;" & LF
     & "                    read when the run is made, not by this command"
     & LF;

   Cleanup_Help : constant String :=
     "usage: synapse-pipeline cleanup [--older-than <duration>] [--dry-run] "
     & "[--all] [--format json|text]" & LF
     & "       synapse-pipeline cleanup [--dry-run] [--format json|text] "
     & "<execution-id>..." & LF
     & LF
     & "Removes the records of executions that are over: each one's "
     & "directory, with its" & LF
     & "summary, events and transcripts. An execution that is running, "
     & "because its socket" & LF
     & "answers, is never removed. One that does not answer is removed once "
     & "its last" & LF
     & "write is older than the age given, 30 days when none is." & LF & LF
     & "Given execution ids, it removes those, whatever their age or "
     & "status. One that" & LF
     & "is running, or is not recorded, is kept and named on stderr, and "
     & "the exit code" & LF
     & "is 1." & LF & LF
     & "  --older-than <duration>  the age to keep, a number and d, h, m or "
     & "s, such as 90d" & LF
     & "  --dry-run                say what would be removed and remove "
     & "nothing" & LF
     & "  --all                    also remove the executions that completed "
     & "or failed," & LF
     & "                           whatever their age; one that was "
     & "interrupted is still" & LF
     & "                           kept until it is old enough" & LF
     & "  --format json|text       text (the default) prints a line per "
     & "execution; json" & LF
     & "                           prints one synapse-pipeline-cleanup/v1 "
     & "document instead," & LF
     & "                           with the executions removed and the ones "
     & "kept and why" & LF
     & "                           (running, too_recent, not_found, "
     & "cannot_remove)" & LF & LF
     & "Environment:" & LF
     & "  SYNAPSE_WORK_DIR  the work directory the runs were recorded under "
     & "(default" & LF
     & "                    ~/.cache/synapse/work)" & LF
     & "  SYNAPSE_PIPELINE_WORK_DIR" & LF
     & "                    where the runs are recorded instead, when set "
     & "(default:" & LF
     & "                    the work directory)" & LF;

   Configure_Help : constant String :=
     "usage: synapse-pipeline configure <claude|codex|opencode>" & LF & LF
     & "Installs the skills of this program for a harness: each skill is "
     & "copied, with" & LF
     & "everything beside its SKILL.md, into the harness's skills folder in "
     & "your home" & LF
     & "directory (~/.claude/skills, ~/.codex/skills or "
     & "~/.config/opencode/skill)," & LF
     & "replacing the copy that is there. A skill that an earlier run "
     & "installed and this" & LF
     & "one does not ship is removed; anything else in the folder is left "
     & "as it is." & LF & LF
     & "Environment:" & LF
     & "  SYNAPSE_CONTENT_ROOT  the folder that holds skills/" & LF;

   --  The first line of a help text, which is the subcommand's synopsis.
   function Synopsis (Help : String) return String;

end Synapse.Pipeline.Commands.Usage;
