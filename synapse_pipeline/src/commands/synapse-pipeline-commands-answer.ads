--  `synapse-pipeline answer <execution-id> [--by <name>] <text>` and
--  `synapse-pipeline answer <execution-id> [--by <name>] --take`: answers a
--  run without a terminal that waits for a person.
--
--  The answer goes through the execution's record, as `name` does; the run
--  itself is never asked. The command reads what the run waits for
--  (`waiting.json`) and writes the reply (`reply.json`) beside it: the text
--  answers a step's question, or on an edge with Ask is the instructions the
--  step goes on with, and `--take` takes the edge. For a command that runs
--  very long, `--take` waits longer and the text stops it and is what the
--  agent is told to do instead. For a run that has taken as many steps as it
--  may, `--take` allows it as many again, and a text is an error. The run
--  reads the reply and goes on; this command does not wait for it. A run that
--  waits for nothing, `--take` on a question, and a wait that already has a
--  reply are errors; an empty text, or a text and `--take` together, is a
--  usage error.
--
--  `--by` says who answers when it is not the person themselves, and the reply
--  keeps it. It stands before the text or `--take`, and its name follows the
--  rule of a run's name; another name is a usage error. After `--` everything
--  is text, also `--by`.

package Synapse.Pipeline.Commands.Answer is

   --  Runs `synapse-pipeline answer` with the arguments after the subcommand
   --  and returns the exit code.
   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Pipeline.Commands.Answer;
