with Synapse.Hooks.Common;

--  `session-start`: SessionStart. Injects the vault's `Index.md`, so a session
--  begins with the map of notes in context, and the code part: this
--  checkout's code index map followed by the question-to-command map, the
--  same two parts `synapse context` prints.
--
--  An index that exists is refreshed first, `synapse index refresh` run and
--  waited for: its deterministic layer needs no model and takes seconds. A
--  checkout with no index yet has one started detached, and the hook says it
--  is being built, so a large repository's first tagging never holds up the
--  session. Outside a repository or on a detached head there is no code
--  part, and the code part does not need a vault.
--
--  The one network call is the vault pull, which `Run` starts detached. The
--  hook only reads the vault.
package Synapse.Hooks.Session_Start is

   procedure Run (Env : Environment);

   --  The text to inject for the repository at Cwd, or none when there is
   --  nothing to say.
   function Build (Env : Environment; Cwd : String) return Common.Maybe_Text;

end Synapse.Hooks.Session_Start;
