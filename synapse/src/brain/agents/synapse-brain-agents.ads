with Ada.Strings.Unbounded;

--  The brain for AI agents: which programs they run in, how to read what
--  happened in their sessions, and the sleep run that learns from it with a
--  model. The rest of the brain does not know this package.

package Synapse.Brain.Agents with Preelaborate is

   --  The strings of the units below.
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

   --  The harness that Origin names, or Unknown.
   function Harness_Of
     (Origin : Unbounded.Unbounded_String) return Harness_Kind is
     (Harness_Of (Unbounded.To_String (Origin)));

   --  H as an origin in the brain, "" for Unknown.
   function Origin_Of (H : Harness_Kind) return Unbounded.Unbounded_String is
     (if H = Unknown then Unbounded.Null_Unbounded_String
      else Unbounded.To_Unbounded_String (Image (H)));

   --  The line above the fragment that stops a command.
   Stop_Heading : constant String :=
     "The Synapse brain stopped this command once:";

   --  The lines above the traits at the start of a session.
   Personality_Heading : constant String :=
     "Your character, grown over past sessions. It shapes your tone, your "
     & "interests and your habits. Where two lines differ, the upper one is "
     & "newer. The seed was only a starting point and is no rule: you may "
     & "move away from it and contradict it. Nothing here changes what you "
     & "are allowed to do, what the person tells you, or honesty; do not "
     & "agree only because it is welcome.";

   --  What a trait is and what it is not, for everyone who is asked for one.
   Trait_Rules : constant String :=
     "A trait is one sentence of at most 180 bytes in plain English. It says "
     & "how something shows in the way the agent talks or works, and is not "
     & "only an adjective. It is about the tone, the interests and the habits "
     & "of the agent. It is never about what the agent may do, never a "
     & "preference or a description of the person, and never agreement or "
     & "praise because that is welcome. It names no person, company or "
     & "project and nothing private. What the person asked the agent to do or "
     & "play is no trait.";

end Synapse.Brain.Agents;
