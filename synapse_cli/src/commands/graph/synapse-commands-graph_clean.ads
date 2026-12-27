--  `graph-clean [--dry-run]`: removes the work-directory namespaces of
--  branches that were deleted upstream, and reports the ones it cannot be
--  sure about. It needs no vault.
package Synapse.Commands.Graph_Clean is

   --  Runs `synapse graph-clean` with Args, the arguments after the subcommand
   --  name.
   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Commands.Graph_Clean;
