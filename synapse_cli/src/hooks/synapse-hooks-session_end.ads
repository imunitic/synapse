with Synapse.Brain.Agents;

--  `session-end`: SessionEnd. Starts a nap of the brain, detached, because a
--  hook at the end of a session gets only a second or so. It does not run
--  when the session is killed; the next `session-start` catches up.
--
--  When the brain writes the stand of the topic by itself, that run is
--  started too, whatever the stop hook has counted: the run finds out whether
--  something came after the last write, and asks nobody when nothing did.
package Synapse.Hooks.Session_End is

   --  Runs the `session-end` hook on the payload on standard input. Harness is
   --  the one that runs the hook.
   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind);

end Synapse.Hooks.Session_End;
