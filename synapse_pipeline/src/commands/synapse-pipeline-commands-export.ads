--  `synapse-pipeline export <pipeline> [--out <file>]`: a pipeline and every
--  definition it needs as one JSON document, for someone else to import.
--
--  The pipeline is loaded and validated as `check` does it. One that does not
--  pass is not exported: its problems are on standard error, the code is 1
--  and nothing is written. The document goes to standard output, or with
--  `--out` to that file, replacing one that is there, and then nothing is on
--  standard output.

package Synapse.Pipeline.Commands.Export is

   --  Runs `synapse-pipeline export` with the arguments after the subcommand
   --  and returns the exit code.
   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Pipeline.Commands.Export;
