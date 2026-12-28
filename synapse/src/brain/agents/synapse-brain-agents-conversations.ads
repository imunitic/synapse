with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

--  What happened in a session, in the same form whatever the harness.

package Synapse.Brain.Agents.Conversations is

   use Ada.Strings.Unbounded;

   --  Who or what a turn comes from.
   type Turn_Kind is
     (
      --  The person's own words.
      Person,

      --  An answer of the agent, without its reasoning.
      Agent,

      --  A shell command that ran.
      Command,

      --  What the command before it gave: an Error when it failed. A Result
      --  can be empty.
      Result, Error);

   --  One step of a session.
   type Turn is record
      Kind : Turn_Kind := Person;
      Text : Unbounded_String;

      --  UTC with milliseconds, as in `2026-01-31T09:30:00.000Z`, or "" when
      --  the transcript does not tell.
      At_Time : Unbounded_String;
   end record;

   --  The turns of a session, in their order.
   package Turn_Vectors is new Ada.Containers.Vectors (Positive, Turn);

   --  When T was, in whole seconds as every other time in the brain, or ""
   --  when the transcript does not tell.
   function Time_Of (T : Turn) return Unbounded_String;

   --  Whether something happened after the first Count of Turns: a prompt of
   --  the person or a command. An answer alone is only the end of what was
   --  read already.
   function Goes_On_After
     (Turns : Turn_Vectors.Vector; Count : Natural) return Boolean;

end Synapse.Brain.Agents.Conversations;
