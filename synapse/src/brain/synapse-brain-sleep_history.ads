with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Brain.Entries;
with Synapse.Brain.Fragments;
with Synapse.Core.Text_Lists;

--  What a sleep run has to know of the record and what the base does not
--  keep: every episode, what was done with each note, and what was spent.
--  A light sleep is no sleep run here.

package Synapse.Brain.Sleep_History is

   use Ada.Strings.Unbounded;

   --  What the record says of one episode.
   type Episode is record
      --  Its last Episode_Began, which tells where its trace is.
      Started : Entries.Item (Entries.Episode_Began);

      --  The number of that entry in the record.
      Place : Positive := 1;

      --  How many of its steps were replayed.
      Replayed    : Natural := 0;
      Corrections : Entries.Step_Numbers.Vector;

      --  Fragment ids and locators, each once.
      Seen : Core.Text_Lists.Vector;

      --  The texts of the fragments it made.
      Kept : Core.Text_Lists.Vector;

      --  It wrote an experience, also when that is deleted by now.
      Remembers : Boolean := False;

      --  Up to which of its steps the stand of the topic was brought by a run
      --  in the background, or 0.
      Stand_Steps : Natural := 0;
   end record;

   --  A list of episodes.
   package Episode_Vectors is new Ada.Containers.Vectors (Positive, Episode);

   --  What was done with one note.
   type Note is record
      --  The numbers of the last entries that used it and that condensed it,
      --  or 0.
      Used      : Natural := 0;
      Condensed : Natural := 0;

      --  When it was read to be condensed.
      Read_At : Unbounded_String;

      --  A fragment was made from it at some time, other than by a nap.
      Gave_Fragments : Boolean := False;

      --  When a fragment of it was last forgotten, or "".
      Forgotten_At : Unbounded_String;
   end record;

   --  Notes by locator or fragment id.
   package Note_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Note);

   --  What the record says of one fragment.
   type Fragment_State is record
      --  As it was last made, also when it is gone since, but with the
      --  triggers it got and lost after that.
      Last : Fragments.Fragment;

      --  The number of the entry that gave it its text.
      Since : Positive := 1;
   end record;

   --  Fragment states by id.
   package Fragment_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Fragment_State);

   --  A fragment that came from a dream.
   type Guess is record
      --  How many sleep runs began since.
      Runs : Natural := 0;

      --  It was asked for or acted on, or its note was opened in an episode
      --  that was shown it.
      Was_Used : Boolean := False;
   end record;

   --  Guesses by fragment id.
   package Guess_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Guess);
   --  Entry numbers by key.
   package Place_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Positive);

   --  A person, or an episode for one, replaced a fragment by another.
   type Correction is record
      Wrong : Fragments.Fragment;
      Right : Unbounded_String;   --  a fragment id
   end record;

   --  A list of corrections.
   package Correction_Vectors is new
     Ada.Containers.Vectors (Positive, Correction);

   --  The two ids in one order, so that a pair has one key.
   function Pair_Key (Left, Right : String) return String is
     (if Left < Right then Left & " " & Right else Right & " " & Left);

   --  What the record says, as far as a sleep run needs it.
   type History is record
      --  When the record began, or "" when it is empty.
      Began : Unbounded_String;

      --  Those that have a Episode_Began, the newest first.
      Episodes : Episode_Vectors.Vector;

      --  By locator, under the name each has now. Also holds the fragment
      --  ids that were used.
      Notes : Note_Maps.Map;

      --  The ids of the triggers made since the last sleep run began.
      New_Triggers : Core.Text_Lists.Set;

      --  The ids of the fragments a sleep run took from notes.
      From_Notes : Core.Text_Lists.Set;

      --  By id.
      Known   : Fragment_Maps.Map;
      Guesses : Guess_Maps.Map;

      --  The number of the last entry that compared two fragments, by their
      --  Pair_Key.
      Compared : Place_Maps.Map;

      --  Since the last sleep run began: what was searched for and not found,
      --  each once, and what was corrected by hand.
      Gaps      : Core.Text_Lists.Vector;
      Corrected : Correction_Vectors.Vector;

      --  What the sleep runs of Today cost.
      Spent : Natural := 0;
   end record;

   --  Today is a date as in `2026-01-31`.
   function Read
     (Items : Entries.Entry_Vectors.Vector; Today : String) return History;

end Synapse.Brain.Sleep_History;
