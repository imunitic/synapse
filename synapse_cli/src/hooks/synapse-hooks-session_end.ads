with Synapse.Brain.Agents;

--  `session-end`: SessionEnd. Starts a nap of the brain, detached, because a
--  hook at the end of a session gets only a second or so. It does not run
--  when the session is killed; the next `session-start` catches up.
package Synapse.Hooks.Session_End is

   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind);

end Synapse.Hooks.Session_End;
