with Synapse.Brain.Agents.Conversations;

--  Reading the transcript of a session, as each harness writes it, as the
--  same list of turns.

package Synapse.Brain.Agents.Transcripts is

   --  The most bytes of a turn's text.
   Longest_Turn : constant := 2_000;

   --  The turns in Text, in their order:
   --
   --  - Claude: the session's file, one JSON object a line;
   --  - Codex: the rollout, one JSON object a line;
   --  - Opencode: the one JSON object `opencode session export` prints;
   --  - Unknown: no turns.
   --
   --  A line or an item that is unknown, damaged or cut off is skipped. A
   --  command is there only with its outcome, so a longer transcript of the
   --  same session starts with the same turns. Other tools than the shell
   --  give no turn, and neither does a command that a pinned fragment
   --  stopped, since it did not run.
   --
   --  What a hook or the harness added to a text is left out, secrets are
   --  taken out, and then a long text is cut at the end of a character.
   function Read
     (Harness : Harness_Kind; Text : String)
      return Conversations.Turn_Vectors.Vector;

end Synapse.Brain.Agents.Transcripts;
