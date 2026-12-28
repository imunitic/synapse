with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Brain_Settings;
with Synapse.Brain.Fragments;
with Synapse.Core.Options;
with Synapse.Core.Text_Lists;

--  Experience: what happened in the episodes of the last weeks. An experience
--  is a fragment about one matter. It is forgotten by time, and a later one on
--  the same matter of the same topic takes its place.

package Synapse.Brain.Experiences is

   use Ada.Strings.Unbounded;

   --  What an experience is about.
   type Experience_Kind is
     (
      --  Where things stand: one for each topic, and one for what has none.
      Stand,

      --  What was done, and why that way.
      Happened,

      --  What is open, and what it waits for.
      Open_Point,

      --  An open point that was closed.
      Closed_Point,

      --  A small thing beside the work.
      Small);

   --  K as it is written in a line and shown to a person.
   function Image (K : Experience_Kind) return String is
     (case K is
         when Stand        => "stand",
         when Happened     => "happened",
         when Open_Point   => "open",
         when Closed_Point => "closed",
         when Small        => "small");

   --  One experience, with the days it was written on.
   type Experience is record
      Kind : Experience_Kind := Happened;

      --  Its Id is "e-" and 8 hex digits, its Title the matter ("" for a
      --  stand), and its Source the episode that wrote it last.
      What : Fragments.Fragment;

      --  The Source of the first one.
      First_Episode : Unbounded_String;

      --  RFC 3339.
      Made, Changed : Unbounded_String;

      --  The dates on which it was written.
      Days : Core.Text_Lists.Set;

      --  Since when it is a candidate, one that may have become a fact, or "".
      Marked : Unbounded_String;

      --  When an episode last decided that it is no fact, or "".
      Decided : Unbounded_String;
   end record;

   --  A list of experiences.
   package Experience_Vectors is new
     Ada.Containers.Vectors (Positive, Experience);

   --  An experience that may be missing.
   package Experience_Options is new Synapse.Core.Options (Experience);

   --  An experience, or nothing.
   subtype Maybe_Experience is Experience_Options.Option;

   --  One use of an experience.
   type Act is record
      --  As in the Source of a fragment.
      Episode : Unbounded_String;
      At_Time : Unbounded_String;
   end record;

   --  The uses of one experience.
   package Act_Vectors is new Ada.Containers.Vectors (Positive, Act);

   --  By the id of the experience.
   package Act_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Act_Vectors.Vector, "=" => Act_Vectors."=");

   --  The most bytes the text of a K may have. A stand holds everything in
   --  progress about a topic, so it may be longer.
   function Largest_Text (K : Experience_Kind) return Positive is
     (if K = Stand then 1_200 else Fragments.Max_Text);

   --  Before every time that can be written, and far enough from the first
   --  number that a lifetime can be taken off.
   No_Time : constant Long_Long_Integer := Long_Long_Integer'First / 2;

   --  Text, such as the Changed of an experience, in seconds, so that two
   --  times can be compared. No_Time when it is no time.
   function Instant (Text : Unbounded_String) return Long_Long_Integer;

   --  E as one line of JSON, without a line feed. Secrets are taken out of
   --  the text, the matter and the terms of the triggers.
   function To_Line (E : Experience) return String;

   --  The experience in Line, or nothing when it is none. A member that is
   --  unknown is ignored.
   function From_Line (Line : String) return Maybe_Experience;

   --  Works New_One into Items. Only its Kind, its Made and Changed and its
   --  What without the ids are looked at. Why is "" when that was done, and Id
   --  is then the one it has; else Why says what is against it and Items stay
   --  as they are.
   --
   --  The experience on the same matter of the same topic is replaced and
   --  keeps its id. When it was private, the new one is too. When it was
   --  changed later than New_One, it only gets the day of New_One. A
   --  stand is replaced only when Replaces is its id, so that no episode
   --  overwrites what another one wrote in the meantime, and gets a new id.
   --  Its trigger is the name of its topic.
   --
   --  An episode writes as many as Settings say, stands not counted, and at
   --  most one Small. When there are too many of all episodes, the oldest go,
   --  candidates last.
   procedure Remember
     (Items    : in out Experience_Vectors.Vector;
      New_One  : Experience;
      Replaces : String;
      Settings : Adapters.Brain_Settings.Settings;
      Id, Why  : out Unbounded_String);

   --  Takes the mark of a candidate away. What it did up to Now does not mark
   --  it again.
   procedure Unmark
     (Items   : in out Experience_Vectors.Vector;
      Id, Now : String;
      Found   : out Boolean);

   --  Items without what is forgotten at Now, and with the marks of today. An
   --  experience becomes a candidate when it was written on three days, or
   --  when episodes other than its first one used it twice. A candidate is
   --  not forgotten, and loses the mark after Settings.Experience_Days.
   --
   --  Items as they are when Now is no time.
   function Aged
     (Items    : Experience_Vectors.Vector;
      Acts     : Act_Maps.Map;
      Now      : String;
      Settings : Adapters.Brain_Settings.Settings)
      return Experience_Vectors.Vector;

end Synapse.Brain.Experiences;
