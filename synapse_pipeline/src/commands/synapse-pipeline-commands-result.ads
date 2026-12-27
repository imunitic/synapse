--  `synapse-pipeline result`: builds the result a step ends with.
--
--    result --outcome <word> --summary <text> [--data <json>|-]
--           [--pipeline <name> --step <step>]
--
--  Prints the object {"outcome", "summary", "data"} on one line. `data` is
--  empty without `--data`, and `-` reads it from standard input. With
--  `--pipeline` and `--step` the result is also checked against what that
--  step declares.
--
--  Input that cannot make a result, or that the step does not take, prints
--  nothing on standard output and returns 1, with an `error:` line for each
--  problem on standard error. The command sends nothing, writes nothing and
--  talks to no run.

package Synapse.Pipeline.Commands.Result is

   --  Runs `synapse-pipeline result` with the arguments after the subcommand
   --  and returns the exit code.
   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Pipeline.Commands.Result;
