--  `synapse-pipeline import <file>|- [--dry-run] [--replace <name>...]
--  [--json]`: writes the definitions of an export that are not here yet.
--
--  What the import would do, and what this machine lacks for the pipeline,
--  is printed before anything is written; with `--dry-run` that is all. A
--  definition that is here with another text is written only when `--replace`
--  names it. Otherwise the import stops with the code 1 and writes nothing,
--  since the pipeline would run with a definition it was not written for.
--  Afterwards the pipeline is checked, and the code is 1 when it cannot run.
--
--  An export that is refused, and a file that cannot be written, are an error
--  on standard error with the code 1.
--
--  With `--json` standard output holds one JSON document and nothing else,
--  written at the end. There is one after a stop on a difference too, but
--  none after an error.

package Synapse.Pipeline.Commands.Import is

   --  Runs `synapse-pipeline import` with the arguments after the subcommand
   --  and returns the exit code.
   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Pipeline.Commands.Import;
