--  The brain: a small store of fragments beside the vault that hooks search
--  by themselves, so that knowledge reaches an agent without a search. This
--  package holds the types its units share.

package Synapse.Brain with Pure is

   --  The program a session runs in. Unknown is any other one, and none.
   type Harness_Kind is (Unknown, Claude, Codex, Opencode);

   --  The harness in lower case, as the record and the command line write it.
   function Image (H : Harness_Kind) return String is
     (case H is
         when Unknown  => "unknown",
         when Claude   => "claude",
         when Codex    => "codex",
         when Opencode => "opencode");

   --  The harness whose Image is Text, or Unknown.
   function Harness_Of (Text : String) return Harness_Kind is
     (if Text = Image (Claude) then Claude
      elsif Text = Image (Codex) then Codex
      elsif Text = Image (Opencode) then Opencode
      else Unknown);

   --  What a hook can tell about the moment of a lookup.
   type Situation is (Neither, After_Error, Before_Undoable);

   --  The project of general knowledge.
   General : constant String := "";

end Synapse.Brain;
