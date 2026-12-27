with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Brain.Agents.Conversations;
with Synapse.Brain.Entries;
with Synapse.Brain.Fragments;
with Synapse.Core.Text_Lists;

--  Testing triggers against what happened in recorded sessions, without a
--  model: how often one would have fired, and how often that was needed.

package Synapse.Brain.Agents.Trigger_Tests is

   use Ada.Strings.Unbounded;

   --  A session as it was recorded.
   type Session is record
      Harness : Harness_Kind := Unknown;
      Topic   : Unbounded_String;
      Turns   : Conversations.Turn_Vectors.Vector;

      --  The turns in which the person corrected the agent.
      Corrections : Entries.Step_Numbers.Vector;
   end record;

   --  The most examples a probe keeps, and the most bytes of each.
   Most_Examples   : constant := 3;
   Longest_Example : constant := 500;

   --  A trigger under test, and what came out so far.
   type Probe is record
      --  The fragment it belongs to.
      Fragment_Id : Unbounded_String;
      Topic       : Unbounded_String;
      Is_Private  : Boolean := False;
      Source      : Unbounded_String;

      Trigger : Fragments.Trigger;

      Fired  : Natural := 0;
      Needed : Natural := 0;

      --  Texts it fired at for nothing.
      Examples : Core.Text_Lists.Vector;

      --  In how many sessions it fits a command that failed.
      Failed_In : Natural := 0;
   end record;

   --  The probes of one test.
   package Probe_Vectors is new Ada.Containers.Vectors (Positive, Probe);

   --  Tries every probe on every prompt and every command of Over, the
   --  command together with its result, as the hooks look them up; so not on
   --  a command that calls the brain. A firing was needed when
   --
   --  - the result of the command is an error,
   --  - the source of the fragment was opened later in the session, or
   --  - the person's next turn is a correction.
   --
   --  Examples are only taken from sessions of Examples_From, because they
   --  go into a prompt, and a conversation goes to no other provider. Own is
   --  that of Situations.Is_Irreversible.
   procedure Try
     (Probes        : in out Probe_Vectors.Vector;
      Over          : Session;
      Examples_From : Harness_Kind;
      Own           : Core.Text_Lists.Vector :=
        Core.Text_Lists.Vectors.Empty_Vector);

   --  Adds to Failed_In of every probe that fits a failed command of Over,
   --  once for the session. A command that calls the brain does not count.
   procedure Count_Failures
     (Probes : in out Probe_Vectors.Vector; Over : Session);

   --  Whether P fired at least five times and less than one in five of them
   --  was needed.
   function Is_Too_Broad (P : Probe) return Boolean is
     (P.Fired >= 5
      and then
        Long_Long_Integer (P.Needed) * 5 < Long_Long_Integer (P.Fired));

   --  Whether T has no word but those in Common, so that it cannot tell
   --  anything.
   function Has_Only_Common_Words
     (T : Fragments.Trigger; Common : Core.Text_Lists.Set) return Boolean;

end Synapse.Brain.Agents.Trigger_Tests;
