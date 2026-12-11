--  `synapse-pipeline run <pipeline> [--input <file>] [--id <id>]`: runs a
--  pipeline from its first step to its end.
--
--  Everything the run depends on is settled before its first session: the
--  configuration from the variables, and the pipeline with the systems and
--  agents it names, loaded, checked and resolved. The run then keeps that and
--  its own state in memory and looks nothing up again, so editing a
--  definition, changing a setting or switching the vault directory reaches no
--  run that has begun. With a work directory the run also keeps its record
--  there.
--
--  The input is the JSON in the file, or on standard input for `-`, and is
--  null when none is given. The execution has the id given with `--id`, or
--  one that is drawn. An id that was asked for needs a work directory, and is
--  refused when it is taken, never replaced by another. A definition that did
--  not load is a warning; a pipeline that cannot run is reported, with every
--  problem, before any session is started.
--
--  With `--data` the input is taken from a JSON object instead: the members
--  the pipeline's Input declares, or the object whole without one, then
--  checked as any input is. A pipeline step's child run is started so, by
--  Commands.Children, with `--parent <execution-id>/<step>/<visit>`, which its
--  record keeps, and `--depth`, its level: 1 for a run started from the
--  command line or the app, at most 5. Every run's record keeps its process
--  id. A pipeline step's child is otherwise an ordinary run; its parent runs
--  the step's conversion session with how it ended.
--
--  Each question whether an edge may be taken again is recorded as an
--  `edge.asked` event, and its answer as `edge.answered`, whose detail is that
--  of the first with the `answer`. A run that is not interactive answers no at
--  once, reads nothing and never waits. An interactive one puts the question
--  to the person at its terminal (see Questions) and waits for the answer;
--  meanwhile its record holds the asking state and the step's output, and its
--  attention is `waiting` with the question as the reason.
--
--  A `Read_Only` session that nothing can check (see Recording_Runners) is a
--  warning on standard error.
--
--  When the run completes, its result, the last step's, is written to
--  standard output and the code is 0. Each step as it finishes is one line on
--  standard error. When the run fails, the step, the kind of failure and the
--  reason go to standard error and the code is 1.

package Synapse.Pipeline.Commands.Run is

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Pipeline.Commands.Run;
