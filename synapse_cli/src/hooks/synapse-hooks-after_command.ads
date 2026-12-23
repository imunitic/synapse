with Synapse.Brain.Agents;
with Synapse.Core.Text_Lists;
with Synapse.Hooks.Common;

--  `after-command`: PostToolUse and PostToolUseFailure of the shell. It gives
--  what the brain has to say to a command and its result, and records which
--  fragments and notes the command opened. `SYNAPSE_BRAIN_LOOKUP=off` turns
--  only the first of these off, and a call of `synapse brain` gets none.
package Synapse.Hooks.After_Command is

   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind);

   --  The fragment ids and locators that a command opened, each once: the
   --  note of `synapse vault-read <path>`, and what `synapse brain ask`
   --  printed. None when the command failed, and no path that holds a
   --  variable, because its value is not known here.
   function Opened_By
     (Result : Common.Tool_Result) return Synapse.Core.Text_Lists.Vector;

end Synapse.Hooks.After_Command;
