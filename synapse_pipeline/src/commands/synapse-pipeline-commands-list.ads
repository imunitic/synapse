--  `synapse-pipeline list`: the runs there are, each asked for its brief.
--
--  The endpoints of the work directory are found and each is asked; one that
--  does not answer, a file left behind by a run that did not get to clean up,
--  is not a run and is left out. A line is an execution, its pipeline, its
--  status and the step it is at; the status says when it is paused or about to
--  be. With no run there is nothing to print. With `--all` the recorded runs
--  are listed too, and after them, for each that can be continued, the
--  command that does it.

package Synapse.Pipeline.Commands.List is

   --  Runs `synapse-pipeline list` with the arguments after the subcommand and
   --  returns the exit code.
   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Pipeline.Commands.List;
