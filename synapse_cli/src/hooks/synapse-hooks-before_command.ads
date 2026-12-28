with Synapse.Brain.Agents;

--  `before-command`: PreToolUse of the shell. A pinned fragment that the
--  command wakes stops it once in a session, with its text as the reason. One
--  that is not pinned does so only before a command that cannot be taken back,
--  and only when the session was not shown it yet. A due intention of the
--  session's topic stops the command it names once, also when the session was
--  shown it. The same command sent again runs. `SYNAPSE_BRAIN_STOP=off` turns
--  it off.
package Synapse.Hooks.Before_Command is

   --  Runs the `before-command` hook on the payload on standard input. Harness
   --  is the one that runs the hook.
   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind);

end Synapse.Hooks.Before_Command;
