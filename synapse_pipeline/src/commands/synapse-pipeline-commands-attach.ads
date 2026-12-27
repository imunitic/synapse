--  `synapse-pipeline attach <execution-id>`: opens in this terminal the
--  session of a step whose agent asked a question in a run without a
--  terminal, so that a person carries the step on there.
--
--  As `answer`, it goes through the execution's record and never asks the
--  run. It reads what the run waits for (`waiting.json`), writes
--  `{"attached": <its process id>}` as the reply (`reply.json`), and reopens
--  the step's session in the harness, as the step ran it. The run watches
--  that session's transcript and, once the step has given its result, writes
--  `{"done": true}` there: this command then stops the harness and removes
--  the reply. A person who leaves the harness first leaves the run waiting
--  again, which this command tells the run with `{"detached": true}`.
--
--  A run that asks about a command that runs very long still has its session
--  going, so it is refused.

package Synapse.Pipeline.Commands.Attach is

   --  Runs `synapse-pipeline attach` with the arguments after the subcommand
   --  and returns the exit code.
   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Pipeline.Commands.Attach;
