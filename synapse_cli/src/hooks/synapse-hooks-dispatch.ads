with Synapse.Brain.Agents;
with Synapse.Commands;

--  `synapse-hook <hook>`: the hooks, and the pull `session-start` starts
--  detached. A hook that fails is not allowed to be seen to: whatever goes
--  wrong inside one, the exit code is 0. Only a name that is not a hook is an
--  error.
package Synapse.Hooks.Dispatch is

   --  The harness that `--harness <name>` after the hook's name gives.
   --  Unknown without it or with another word, as in a setup from before the
   --  brain: that is no error, and the brain stays out.
   function Harness_In
     (Args : Synapse.Commands.Lists.Vector)
      return Synapse.Brain.Agents.Harness_Kind;

   --  Runs the hook that the first of Args names. 2 without a name or for one
   --  that is not a hook, otherwise 0.
   function Run
     (Env : Environment; Args : Synapse.Commands.Lists.Vector)
      return Synapse.Commands.Exit_Code;

end Synapse.Hooks.Dispatch;
