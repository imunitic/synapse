with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Brain_Settings;
with Synapse.Brain.Fragments;
with Synapse.Core.Options;

--  Intentions: what is to be done, and when it matters. An intention is
--  something to do once and is open until it is done, dropped or missed. A
--  later one on the same matter of the same topic takes its place.

package Synapse.Brain.Intentions is

   use Ada.Strings.Unbounded;

   --  When an intention is due. A condition that is "" is not set.
   type Trigger is record
      --  Dates as in `2026-01-31`, both inclusive.
      First_Day, Last_Day : Unbounded_String;

      --  A command that is stopped before it runs.
      Command : Unbounded_String;
   end record;

   --  Something to do once, and when.
   type Intention is record
      --  Its Id is "i-" and 8 hex digits, its Title the matter, its Triggers
      --  the cues, and its Source the episode that wrote it last.
      What : Fragments.Fragment;

      --  RFC 3339.
      Made : Unbounded_String;

      When_Due : Trigger;
   end record;

   --  A list of intentions.
   package Intention_Vectors is new
     Ada.Containers.Vectors (Positive, Intention);

   --  An intention that may be missing.
   package Intention_Options is new Synapse.Core.Options (Intention);

   --  An intention, or nothing.
   subtype Maybe_Intention is Intention_Options.Option;

   --  Whether the last day of I is over on Today, a date as in `2026-01-31`.
   function Is_Missed (I : Intention; Today : String) return Boolean is
     (I.When_Due.Last_Day /= ""
      and then Today > To_String (I.When_Due.Last_Day));

   --  Whether every day I names allows Today. Its command is for who is about
   --  to run one.
   function Is_Due (I : Intention; Today : String) return Boolean is
     (not Is_Missed (I, Today)
      and then
        (I.When_Due.First_Day = ""
         or else Today >= To_String (I.When_Due.First_Day)));

   --  The conditions that are set, as in "from 2026-01-31, before git merge",
   --  or "" when none is.
   function Conditions (I : Intention) return String;

   --  I as one line of JSON, without a line feed. Secrets are taken out of
   --  the text, the matter, the terms of the cues and the command.
   function To_Line (I : Intention) return String;

   --  The intention in Line, or nothing when it is none. A member that is
   --  unknown is ignored.
   function From_Line (Line : String) return Maybe_Intention;

   --  Whether I is on Matter, by its words, of exactly Topic.
   function Is_About (I : Intention; Matter, Topic : String) return Boolean;

   --  Works New_One into Items. Its ids are not looked at. Why is "" when
   --  that was done, and Id is then the one it has; else Why says what is
   --  against it and Items stay as they are.
   --
   --  The intention on the same matter of the same topic is replaced and
   --  keeps its id. When it was private, the new one is too. One that was made
   --  later than New_One stays as it is.
   --
   --  A topic holds as many open ones as Settings say, those without a topic
   --  counting together. A missed one, on the day New_One was made, is not
   --  open.
   procedure Remember
     (Items    : in out Intention_Vectors.Vector;
      New_One  : Intention;
      Settings : Adapters.Brain_Settings.Settings;
      Id, Why  : out Unbounded_String);

end Synapse.Brain.Intentions;
