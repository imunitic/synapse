--  `synapse-pipeline answer <execution-id> <text>` and
--  `synapse-pipeline answer <execution-id> --take`: answers a run without a
--  terminal that waits for a person.
--
--  The answer goes through the execution's record, as `name` does; the run
--  itself is never asked. The command reads what the run waits for
--  (`waiting.json`) and writes the reply (`reply.json`) beside it: the text
--  answers a step's question, or on an edge with Ask is the instructions the
--  step goes on with, and `--take` takes the edge. The run reads the reply and
--  goes on; this command does not wait for it. A run that waits for nothing,
--  `--take` on a question, and a wait that already has a reply are errors;
--  an empty text, or a text and `--take` together, is a usage error.

package Synapse.Pipeline.Commands.Answer is

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Pipeline.Commands.Answer;
