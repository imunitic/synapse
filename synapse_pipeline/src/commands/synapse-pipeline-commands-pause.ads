--  `synapse-pipeline pause <execution-id> [--by <name>]`: asks a run to hold
--  before its next step.
--
--  The request goes through the execution's record (`pause.json`), as an
--  answer does; the run itself is never asked. The step that runs is not
--  interrupted: the run reads the request when that step is over, and holds
--  until `resume` takes it back. A step that waits for a used-up quota does
--  not go on when that resets, but when `resume` says so. This command does
--  not wait for that. `--by` says who asks when it is not the person
--  themselves. It holds only the run it names: a parent whose child run is
--  going on holds after the step that started the child.
--
--  A run that is not recorded or not running, and one that is paused or is
--  already to be, are errors.

package Synapse.Pipeline.Commands.Pause is

   --  Runs `synapse-pipeline pause` with the arguments after the subcommand
   --  and returns the exit code.
   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Pipeline.Commands.Pause;
