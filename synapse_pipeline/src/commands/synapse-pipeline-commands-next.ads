--  `synapse-pipeline next`: one step of a run at a time, for a caller that
--  runs the sessions itself and keeps the state between them.
--
--    next <pipeline> [--input <file>|-]
--    next <pipeline> --state <file>|- --result <file>|-
--    next <pipeline> --state <file>|- --answer yes|no
--    next <pipeline> --state <file>|- --failure <file>|-
--
--  The first form prints the state a run of the pipeline starts in, with the
--  input handed to its first step (null without one). The second takes the
--  state a caller was last given and the result of the step that state names,
--  and prints the state that follows. That state may be asking whether an
--  edge past its own limit may be taken once more; the third form takes it
--  with the answer and prints the state that follows, which may be asking
--  again. The fourth takes a running state and how the step it names
--  failed, the JSON object {"kind", "message"} with an optional "child", the
--  id of a failed child run, and prints the state that follows: running at
--  the step's handler, holding the failure caught, or failed when no handler
--  catches it (see Engine.Catch). Nothing is asked of anyone here. The
--  edges, guards, their bounds and the step ceiling are applied exactly as
--  `run` applies them. A state is the `synapse-pipeline-state/v1` document
--  that a running pipeline answers `state` with.
--
--  A run that failed, a guard that cannot be evaluated or a ceiling that has
--  been reached is data in the state printed, and the code is 0. These print
--  nothing on standard output and return 1 with the reason on standard
--  error: a state that cannot be read or is of another pipeline; a result
--  or a failure for a run that is over or asking, a result that breaks the
--  contract, a failure that is not one of a known kind; an answer for a run
--  that is not asking, or to a question that does not fit the pipeline (see
--  Engine.Question_Problem).

package Synapse.Pipeline.Commands.Next is

   --  Runs `synapse-pipeline next` with the arguments after the subcommand and
   --  returns the exit code.
   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Pipeline.Commands.Next;
