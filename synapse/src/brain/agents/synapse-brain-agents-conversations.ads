with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

--  What happened in a session, in the same form whatever the harness.

package Synapse.Brain.Agents.Conversations is

   use Ada.Strings.Unbounded;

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

   type Turn is record
      Kind : Turn_Kind := Person;
      Text : Unbounded_String;

      --  UTC with milliseconds, as in `2026-01-31T09:30:00.000Z`, or "" when
      --  the transcript does not tell.
      At_Time : Unbounded_String;
   end record;

   package Turn_Vectors is new Ada.Containers.Vectors (Positive, Turn);

end Synapse.Brain.Agents.Conversations;
