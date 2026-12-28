with Synapse.Brain.Agents;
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
--  With a brain that knows something, the pinned fragments, where the work on
--  the project stands, the due and the missed intentions of the project and a
--  line on how to search take the place of `Index.md`, which only the writing
--  of a note needs. The start of the session and what it was shown of the due
--  intentions go into the record of the brain, the missed ones are deleted,
--  and a nap and the sleep run are started detached when they are due.
--
--  The personality, when a person seeded one, comes before everything else:
--  Claude Code shows only the first two kilobytes of a long hook text, and the
--  character matters from the first sentence. It does not need a brain that
--  knows something.
--
--  The one network call is the vault pull, which `Run` starts detached. The
--  hook only reads the vault.
package Synapse.Hooks.Session_Start is

   --  Runs the `session-start` hook on the payload on standard input. Harness
   --  is the one that runs the hook.
   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind);

   --  The text to inject for the repository at Cwd, or none when there is
   --  nothing to say. Brain is what the brain has to say, none without one;
   --  it takes the place of the vault's index, and the instructions are then
   --  those for the brain. Character is the personality, put first.
   function Build
     (Env       : Environment;
      Cwd       : String;
      Brain     : Common.Maybe_Text := (Found => False);
      Character : Common.Maybe_Text := (Found => False))
      return Common.Maybe_Text;

end Synapse.Hooks.Session_Start;
