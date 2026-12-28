--  `synapse-pipeline resume <execution-id> [--by <name>]`: lets a run go on
--  that `pause` holds, or takes the request back when the run does not hold
--  yet. A run that waits for a used-up quota tries again at once, whether or
--  not it was paused.
--
--  It writes into the execution's record (`pause.json`) that the run may go
--  on; the run reads it there and removes it, and this command does not wait
--  for that. `--by` says who asks when it is not the person themselves. A run
--  that is not recorded or not running, and one that nobody paused and that
--  does not wait for a quota, are errors.

package Synapse.Pipeline.Commands.Resume is

   --  Runs `synapse-pipeline resume` with the arguments after the subcommand
   --  and returns the exit code.
   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Pipeline.Commands.Resume;
