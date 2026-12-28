with Ada.Strings.Unbounded;

with Synapse.Brain.Base;
with Synapse.Brain.Entries;
with Synapse.Brain.Experiences;
with Synapse.Brain.Fragments;
with Synapse.Brain.Personalities;
with Synapse.Core.Text_Lists;

--  The report of a sleep run, for the person: what it added, remembered,
--  contradicted, guessed and dropped, how the personality changed, and what is
--  left to do. That of a light sleep says what it joined, linked, learned and
--  dropped. It is written without a model, from what the run did.
--
--  Reports are kept, so they name an experience only by its id, kind, day,
--  topic and episode. Its matter and text would stay here after it was
--  deleted.

package Synapse.Brain.Reports is

   use Ada.Strings.Unbounded;

   --  The parts of a report, in the order they are written.
   type Section is
     (Joined,
      Linked,
      Learned,
      Added,
      Remembered,
      Contradicted,
      Guessed,
      Dropped,
      Not_Found,
      To_Correct,
      Mistakes,
      Could_Be_Facts,
      Character,
      Used);

   --  The heading of S, without the `## ` before it.
   function Heading (S : Section) return String is
     (case S is
         when Joined         => "Joined",
         when Linked         => "Linked",
         when Learned        => "Learned",
         when Added          => "Added",
         when Remembered     => "Remembered",
         when Contradicted   => "Contradicted",
         when Guessed        => "Guessed",
         when Dropped        => "Dropped",
         when Not_Found      => "Searches that found nothing",
         when To_Correct     => "Notes that need a correction",
         when Mistakes       => "Frequent mistakes",
         when Could_Be_Facts => "What may have become a fact",
         when Character      => "Personality",
         when Used           => "Used");

   --  The lines of each section.
   type Sentences is array (Section) of Core.Text_Lists.Vector;

   --  What has been noted so far, each as one line without its `- `.
   type Report is record
      Lines : Sentences;
   end record;

   --  Adds what E, an entry that a sleep run writes, means to a person. B is
   --  the base before E is worked in. Most kinds of entries add nothing. One
   --  without an origin is of a light sleep.
   procedure Note
     (R : in out Report; E : Entries.Item; B : Base.Base);

   --  E was written for an episode that wrote no experience itself.
   procedure Note_Memory (R : in out Report; E : Experiences.Experience);

   --  The experiences Group say the same, and Candidate, one of them, was
   --  marked for it.
   procedure Note_Candidate
     (R         : in out Report;
      Group     : Experiences.Experience_Vectors.Vector;
      Candidate : Experiences.Experience);

   --  What Added, the changes of one write, mean to a person. Now_Is is the
   --  personality after them, and Before the one before them.
   procedure Note_Character
     (R              : in out Report;
      Added          : Personalities.Change_Vectors.Vector;
      Before, Now_Is : Personalities.Personality);

   --  Query was searched for since the last run and not found.
   procedure Note_Gap (R : in out Report; Query : String);

   --  Wrong is no longer true, because of what Right says. Adds something
   --  only when Wrong came from a note, which still says it.
   procedure Note_Correction
     (R     : in out Report;
      B     : Base.Base;
      Wrong : Fragments.Fragment;
      Right : String);

   --  The cue T of F fitted a command that failed in so many Episodes.
   procedure Note_Mistake
     (R        : in out Report;
      B        : Base.Base;
      F        : Fragments.Fragment;
      T        : Fragments.Trigger;
      Episodes : Positive);

   --  What the budget did not reach.
   type Left_Over is record
      Episodes : Natural := 0;
      Notes    : Natural := 0;
      Cues     : Natural := 0;
      Pairs    : Natural := 0;
   end record;

   --  Budget is what the run was allowed, and Unit what both are counted in,
   --  such as "token". Problem is what went wrong, or "".
   procedure Note_Use
     (R            : in out Report;
      Cost, Budget : Natural;
      Unit         : String;
      Left         : Left_Over;
      Problem      : String);

   --  R as Markdown, with every heading of its kind and without secrets.
   --  Origin is "" for a light sleep. At_Time is when the run began, as
   --  RFC 3339.
   function Text
     (R : Report; Origin, At_Time : String) return String;

end Synapse.Brain.Reports;
