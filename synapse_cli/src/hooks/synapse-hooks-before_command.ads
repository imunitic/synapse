with Synapse.Brain.Agents;

--  `before-command`: PreToolUse of the shell. A pinned fragment that the
--  command wakes stops it once in a session, with its text as the reason; the
--  same command sent again runs. `SYNAPSE_BRAIN_STOP=off` turns it off.
package Synapse.Hooks.Before_Command is

   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind);

end Synapse.Hooks.Before_Command;
