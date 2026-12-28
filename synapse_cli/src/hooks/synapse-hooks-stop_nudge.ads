with Ada.Strings.Unbounded;

with Synapse.Brain.Agents;
with Synapse.Hooks.Brain_Support;

--  `stop-nudge`: Stop. Every 25 turns, a check-in on whether the session
--  produced something worth keeping in the vault. It is context and not a
--  block, which Claude Code labels as feedback and not as an error. With a
--  brain it asks for the kind of knowledge, which decides between a note, a
--  lesson for the brain and nothing, and it asks for experience and intentions
--  too. A session that has written no experience is asked for these two alone
--  at its 8th turn already, because where the work stands matters most after a
--  short session. When a person seeded a personality, each of these check-ins
--  also asks whether a trait of it showed.
--
--  With the deep sleep on, the brain writes by itself where the topic of the
--  session stands: every few turns this hook starts a run for it, detached,
--  and says nothing about it. The check-ins then do not ask for the stand,
--  and the 8th turn asks nothing.
--
--  Vault sync is not driven from here: a git-backed vault commits from
--  inside its store's write and pushes on its own threshold. `Pull` runs once
--  per session, started detached by `session-start`.
package Synapse.Hooks.Stop_Nudge is

   --  Runs the `stop-nudge` hook on the payload on standard input. Harness is
   --  the one that runs the hook.
   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind);

   --  What a turn that Tick counted calls for.
   type Tick_Result is record
      --  The nudge, when this call just re-armed it.
      Nudge : Ada.Strings.Unbounded.Unbounded_String;
      Due   : Boolean := False;
      --  The turns counted so far in this session.
      Total : Natural := 0;
      --  The stand of the topic is to be written now, in the background.
      Stand_Due : Boolean := False;
   end record;

   --  Counts a turn of the session Sid in the home's state directory and says
   --  whether a check-in is due. Session is the same session for the brain,
   --  none when it has no part in it.
   function Tick
     (Env       : Environment;
      Home, Sid : String;
      Session   : Brain_Support.Maybe_Session := (Found => False))
      return Tick_Result;

   --  `synapse-hook vault-pull`: brings a git-backed vault up to date. Not
   --  registered as a hook: `session-start` runs it detached, so a turn never
   --  waits on the network. Nothing when the vault is not git-backed, even
   --  with a stray `.git` in its folder: the choice of backend is the
   --  opt-in. It shares the git store's lock for a short bounded wait, so a
   --  write in flight is not raced; that round is skipped instead.
   procedure Pull (Env : Environment);

   --  Starts `Pull` as a detached copy of this program.
   procedure Spawn_Pull (Env : Environment);

end Synapse.Hooks.Stop_Nudge;
