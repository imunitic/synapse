with Ada.Strings.Unbounded;

--  The brain for AI agents: which programs they run in, how to read what
--  happened in their sessions, and the sleep run that learns from it with a
--  model. The rest of the brain does not know this package.

package Synapse.Brain.Agents with Preelaborate is

   package Unbounded renames Ada.Strings.Unbounded;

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

   function Harness_Of
     (Origin : Unbounded.Unbounded_String) return Harness_Kind is
     (Harness_Of (Unbounded.To_String (Origin)));

   --  H as an origin in the brain, "" for Unknown.
   function Origin_Of (H : Harness_Kind) return Unbounded.Unbounded_String is
     (if H = Unknown then Unbounded.Null_Unbounded_String
      else Unbounded.To_Unbounded_String (Image (H)));

   --  The line above the pinned fragment when it stops a command.
   Stop_Heading : constant String :=
     "The Synapse brain stopped this command once, because of a pinned "
     & "fragment:";

end Synapse.Brain.Agents;
