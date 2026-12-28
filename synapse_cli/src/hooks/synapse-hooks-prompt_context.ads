with Synapse.Brain.Agents;

--  `prompt-context`: UserPromptSubmit. It gives what the brain has to say to
--  the prompt, and starts a nap when one is due. It also keeps this
--  checkout's code index current between sessions: when the index is
--  missing, cannot be read, was built for another branch or at a commit other
--  than the one `HEAD` is on now, it starts `synapse index refresh` detached
--  and returns at once, so a prompt never waits for it. The commit is read
--  from the git files and not from a process, as this runs on every prompt.
--  Outside a repository, on a detached `HEAD` and without a work directory it
--  leaves the index alone. `SYNAPSE_DISABLE_PROMPT_INJECTION`, set to
--  anything, turns all of it off.
--
--  The `synapse` it runs is the one beside `synapse-hook`, else the one on
--  `PATH`, as for the SessionStart hook. The refresh runs in the hook's own
--  working directory, the project directory Claude Code starts hooks in.
package Synapse.Hooks.Prompt_Context is

   --  Runs the `prompt-context` hook on the payload on standard input. Harness
   --  is the one that runs the hook.
   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind);

   --  Whether the code index of the checkout at Cwd should be refreshed.
   function Needs_Refresh (Env : Environment; Cwd : String) return Boolean;

end Synapse.Hooks.Prompt_Context;
