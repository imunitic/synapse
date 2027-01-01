with Synapse.Brain.Agents;
with Synapse.Hooks.Common;

--  `staleness`: PostToolUse on a write or an edit. It reports the tracked
--  declarations of the edited file whose docstring or declaration changed
--  since they were last checked, with the style rubric to judge them by.
--
--  The stored line range of each tracked declaration is hashed again, never a
--  fresh parse, since this program links no parser. A range whose lines only
--  moved is found where they went and is not reported.
--
--  The file has to lie under the repository its directory belongs to, and
--  that repository needs a work directory, which holds the docstring index.
--  No vault is needed. Everything else is silence: a delete, a file outside
--  any repository, no index, or nothing changed.
package Synapse.Hooks.Staleness is

   --  Runs the `staleness` hook on the payload on standard input. Harness is
   --  the one that runs the hook.
   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind);

   --  The context for an edit of Raw_File, or none when nothing should be
   --  said.
   function Build
     (Env : Environment; Raw_File : String) return Common.Maybe_Text;

end Synapse.Hooks.Staleness;
