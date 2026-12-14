with Synapse.Core.Code_Index;

--  `synapse context`: what a session needs to find its way in this checkout:
--  the cluster map of its code index and the question to command map. Both
--  are what the session start hook injects, so what a person sees here is
--  what a session was told.

package Synapse.Commands.Show_Context is

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code;

   --  The cluster map of Index and then the command map.
   function Text (Index : Core.Code_Index.Index) return String;

end Synapse.Commands.Show_Context;
