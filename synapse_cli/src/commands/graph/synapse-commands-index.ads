--  `index`: the code index of a checkout, `_code_index.json` in its work
--  directory.
package Synapse.Commands.Index is

   --  `index refresh|lookup|map|describe`.
   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

end Synapse.Commands.Index;
