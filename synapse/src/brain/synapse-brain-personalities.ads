with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Brain_Settings;
with Synapse.Brain.Fragments;
with Synapse.Core.Options;
with Synapse.Core.Text_Lists;

--  The personality: one small character that all episodes share. It begins
--  with a seed a person wrote. After that a trait, one sentence on how
--  something shows in the way it talks or works, enters it when it has
--  shown in enough episodes on enough days. Until then it is a candidate.
--
--  What is kept is the list of its changes; the personality of today is what
--  they give together.

package Synapse.Brain.Personalities is

   use Ada.Strings.Unbounded;

   --  The seed counts as one as long as it is there.
   Most_Traits     : constant := 12;
   Most_Candidates : constant := 24;

   --  A trait enters when it has shown in so many episodes, on so many days.
   Episodes_To_Enter : constant := 3;
   Days_To_Enter     : constant := 3;

   --  In bytes.
   Largest_Seed  : constant := 2_000;
   Largest_Trait : constant := 200;

   --  What a change does: it brings the seed, notes that a trait showed, lets
   --  a trait enter or leave, or goes back.
   type Change_Kind is (Seeded, Noticed, Entered, Left, Reset);

   --  One entry of the file of changes.
   type Change is record
      Kind    : Change_Kind := Noticed;

      --  When it was written, RFC 3339.
      At_Time : Unbounded_String;

      --  Of the trait, "p-" and 8 hex digits. "" for a Reset.
      Id      : Unbounded_String;

      --  The seed, or the trait when it is noticed for the first time.
      Text    : Unbounded_String;

      --  Noticed: the episode, as in the Source of a fragment, and when
      --  the trait showed there.
      Episode : Unbounded_String;
      Shown   : Unbounded_String;

      --  Reset: the date it goes back to, or "" for the seed.
      To      : Unbounded_String;
   end record;

   --  Changes, the oldest first.
   package Change_Vectors is new Ada.Containers.Vectors (Positive, Change);
   --  A change that may be missing.
   package Change_Options is new Synapse.Core.Options (Change);
   --  A change, or nothing.
   subtype Maybe_Change is Change_Options.Option;

   --  One line of JSON without a line feed, and back. A member that is
   --  unknown is ignored; a line that is no change gives nothing.
   function To_Line (C : Change) return String;
   --  The change in Line, or nothing when it is none.
   function From_Line (Line : String) return Maybe_Change;

   --  A trait or a candidate, as the changes leave it.
   type Trait is record
      Id         : Unbounded_String;
      Text       : Unbounded_String;
      Is_Seed    : Boolean := False;

      --  The episodes it showed in, each once, in the order they were noticed.
      Episodes   : Core.Text_Lists.Vector;
      Days       : Core.Text_Lists.Set;
      Last_Shown : Unbounded_String;

      --  "" for a candidate.
      Entered    : Unbounded_String;
   end record;

   --  A list of traits.
   package Trait_Vectors is new Ada.Containers.Vectors (Positive, Trait);

   --  The personality at one time.
   type Personality is record
      --  As it was given, also when nothing of it is left. "" when there is
      --  no personality.
      Seed       : Unbounded_String;

      --  Both with the last that came first.
      Traits     : Trait_Vectors.Vector;
      Candidates : Trait_Vectors.Vector;
   end record;

   --  The id of the trait or seed Text, so the same words are the same trait.
   function Id_For (Text : String) return String is
     ("p-" & Fragments.Short_Hash (Text));

   --  The personality that Changes give, the oldest of them first. A change
   --  that does not fit what was there before it does nothing.
   function State_Of (Changes : Change_Vectors.Vector) return Personality;

   --  An episode a trait showed in, and when.
   type Showing is record
      Shown   : Unbounded_String;
      Episode : Unbounded_String;
   end record;

   --  A list of showings.
   package Showing_Vectors is new Ada.Containers.Vectors (Positive, Showing);

   --  A time in the personality. To is "" while it lasts.
   type Span is record
      From : Unbounded_String;
      To   : Unbounded_String;
   end record;

   --  A list of spans.
   package Span_Vectors is new Ada.Containers.Vectors (Positive, Span);

   --  Where a trait is at the end: in the personality, a candidate, or
   --  neither.
   type Standing is (Is_In, On_The_Way, Gone);

   --  What became of one trait over time.
   type Course is record
      --  As the last state that had it says. For the seed, Entered is when it
      --  was planted.
      What     : Trait;
      Stands   : Standing := Gone;

      --  Both the oldest first. The showings are also those from before a
      --  reset, which count no more.
      Showings : Showing_Vectors.Vector;
      Spans    : Span_Vectors.Vector;
   end record;

   --  A list of courses.
   package Course_Vectors is new Ada.Containers.Vectors (Positive, Course);

   --  How the personality became what it is.
   type History is record
      Seed   : Course;

      --  All others: those in the personality in the order of State_Of, the
      --  candidates in the order of Closest_First, and those that left, the
      --  last that left first. One that never entered and is no candidate
      --  is not here.
      Traits : Course_Vectors.Vector;

      --  Each Reset that came when there was a personality.
      Resets : Change_Vectors.Vector;
   end record;

   --  The history that Changes give, the oldest of them first. Empty when
   --  they give no personality.
   function History_Of (Changes : Change_Vectors.Vector) return History;

   --  Candidates by how many episodes and days together they still need to
   --  enter, the fewest first. On a tie it is the one that showed last, then
   --  the one that is first in Candidates.
   function Closest_First
     (Candidates : Trait_Vectors.Vector) return Trait_Vectors.Vector;

   --  The id of the one in P that goes when the next trait enters, or "" when
   --  there is room or How does not tell it before.
   function Next_To_Go
     (P : Personality; How : Adapters.Brain_Settings.Eviction)
      return Unbounded_String;

   --  Why Text cannot be a trait or a seed, or "".
   function Why_No_Trait (Text : String) return String is
     (Fragments.Why_Not (Text, Largest_Trait));
   --  Why Text cannot be a seed, or "".
   function Why_No_Seed (Text : String) return String is
     (Fragments.Why_Not (Text, Largest_Seed));

   --  A trait that showed in an episode.
   type Sighting is record
      --  Of a trait or candidate that is known, or "" for a new one.
      Id      : Unbounded_String;
      Text    : Unbounded_String;
      Episode : Unbounded_String;
      Shown   : Unbounded_String;
   end record;

   --  A list of sightings.
   package Sighting_Vectors is new
     Ada.Containers.Vectors (Positive, Sighting);

   --  Works Seen into Changes. Added is what came to them. Nothing without
   --  a personality.
   procedure Notice
     (Changes : in out Change_Vectors.Vector;
      Seen    : Sighting_Vectors.Vector;
      Now     : String;
      How     : Adapters.Brain_Settings.Eviction;
      Added   : out Change_Vectors.Vector);

end Synapse.Brain.Personalities;
