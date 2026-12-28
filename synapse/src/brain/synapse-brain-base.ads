with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Ordered_Maps;
with Ada.Containers.Ordered_Sets;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Interfaces;

with Synapse.Adapters.Brain_Settings;
with Synapse.Brain.Entries;
with Synapse.Brain.Experiences;
with Synapse.Brain.Fragments;
with Synapse.Brain.Intentions;
with Synapse.Brain.Layers;
with Synapse.Brain.Lists;
with Synapse.Brain.Source;
with Synapse.Core.Text_Lists;

--  The base: what the brain knows at one point of the record. It holds
--  nothing that cannot be built again from the record and the source, except
--  the experiences and the intentions, which are read from their own files.
--
--  Apply says what an entry of the record does to it, and is the only place
--  that does. A nap calls it for good, a lookup for the entries that are
--  newer than the base it has read.

package Synapse.Brain.Base is

   use Ada.Strings.Unbounded;
   use type Experiences.Experience;
   use type Fragments.Fragment;
   use type Intentions.Intention;
   use type Source.Item;

   --  Something the source has, and words that name it.
   type Pointer is record
      --  As in a trigger: all of them must occur.
      Terms : Core.Text_Lists.Vector;

      Exact : Boolean := False;

      --  The locators of what is called so, the most recently changed first.
      Items : Core.Text_Lists.Vector;

      --  General when Exact, else that of the first of Items. The others can
      --  have another topic; only the base's Items tell.
      Topic : Unbounded_String;
   end record;

   --  Pointers in the order they were put in.
   package Pointer_Vectors is new Ada.Containers.Vectors (Positive, Pointer);

   --  How often a trigger showed something, and how often that was then used.
   type Count is record
      Fired  : Natural := 0;
      Helped : Natural := 0;
   end record;

   --  A trigger whose fragment was pushed out. It points to where the
   --  fragment came from.
   type Leftover is record
      Trigger : Fragments.Trigger;
      Locator : Unbounded_String;
      Topic   : Unbounded_String;
   end record;

   --  A list of leftover triggers.
   package Leftover_Vectors is new Ada.Containers.Vectors (Positive, Leftover);

   --  Target was shown because of the trigger.
   type Firing is record
      Trigger_Id : Unbounded_String;
      Target     : Unbounded_String;
   end record;

   --  A list of firings.
   package Firing_Vectors is new Ada.Containers.Vectors (Positive, Firing);

   --  The words that were already there, by fragment id.
   package Waiting_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps
       (String, Core.Text_Lists.Set, "=" => Core.Text_Lists.Sets."=");

   --  An episode as the base follows it.
   type Episode is record
      --  The ordinal of the last entry that showed the episode at work.
      Last : Natural := 0;

      Trace : Unbounded_String;

      --  How many of its steps were replayed.
      Replayed : Natural := 0;

      --  Fragment ids and locators its context holds.
      Shown : Core.Text_Lists.Set;

      --  The pinned fragments that held something back.
      Stopped : Core.Text_Lists.Set;

      --  Those that no use has followed yet.
      Firings : Firing_Vectors.Vector;

      --  By fragment id: what it was shown and did not act on since, with the
      --  words that were there already.
      Waiting : Waiting_Maps.Map;
   end record;

   --  What happened to a fragment, as far as its certainty needs it.
   type Past is record
      --  When its text was last taken from its source, or "".
      Made  : Unbounded_String;

      --  The episodes that used it, each as in the Source of a fragment. The
      --  one that made it can be among them.
      Users : Core.Text_Lists.Set;
   end record;

   --  The most Users that are kept: the one that made it, and two others.
   Most_Users : constant := 3;

   --  What a nap took in from an item.
   type Intake is record
      --  The fragment, or "" when that was retired: it was not true, or the
      --  item no longer begins with a sentence. Also "" when a fragment of
      --  the item was forgotten.
      Id      : Unbounded_String;

      --  When it was taken in, retired or forgotten.
      At_Time : Unbounded_String;
   end record;

   --  So many episodes have to open an item before it is taken in.
   Openings_To_Take_In : constant := 2;

   --  Two fragments that cannot both be true, for a person to decide.
   type Contradiction is record
      Target : Unbounded_String;
      Other  : Unbounded_String;
   end record;

   --  Contradictions in the order they were found.
   package Contradiction_Vectors is new
     Ada.Containers.Vectors (Positive, Contradiction);

   --  What holds a word: a trigger of the fragment Id, the leftover trigger
   --  Id, the pointer at Place, or a trigger of the experience or the
   --  intention Id.
   type Holder_Kind is
     (Of_Fragment, Of_Leftover, Of_Pointer, Of_Experience, Of_Intention);

   --  The kind of holder for what is in the layer K.
   function Holder_Of (K : Layers.Layer_Kind) return Holder_Kind is
     (case K is
         when Layers.Facts      => Of_Fragment,
         when Layers.Experience => Of_Experience,
         when Layers.Intentions => Of_Intention);

   --  One thing that holds a word.
   type Holder is record
      Kind  : Holder_Kind := Of_Fragment;
      Id    : Unbounded_String;
      Place : Natural := 0;
   end record;

   --  An order of holders, so that they can be kept in a set.
   function "<" (Left, Right : Holder) return Boolean is
     (if Left.Kind /= Right.Kind then Left.Kind < Right.Kind
      elsif Left.Place /= Right.Place then Left.Place < Right.Place
      else Left.Id < Right.Id);

   --  A set of the holders of one word.
   package Holder_Sets is new Ada.Containers.Ordered_Sets (Holder);

   --  A word in the table of words. The hash comes first in the order, so
   --  that two words are compared only when their hashes are the same.
   type Word_Key is record
      Hash : Interfaces.Unsigned_32 := 0;
      Word : Unbounded_String;
   end record;

   --  The order of the table of words.
   function "<" (Left, Right : Word_Key) return Boolean is
     (Interfaces."<" (Left.Hash, Right.Hash)
      or else
        (Interfaces."=" (Left.Hash, Right.Hash)
         and then Left.Word < Right.Word));

   --  A date by origin.
   package Last_Sleep_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Unbounded_String);
   --  Fragments by id.
   package Fragment_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Fragments.Fragment);
   --  What happened to each fragment, by id.
   package Past_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Past);
   --  Severities by id.
   package Pin_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Severity);
   --  Sets of episodes by locator.
   package Opener_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps
       (String, Core.Text_Lists.Set, "=" => Core.Text_Lists.Sets."=");
   --  Intakes by locator.
   package Intake_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Intake);
   --  Sets of fragment ids by fragment id.
   package Link_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps
       (String, Core.Text_Lists.Set, "=" => Core.Text_Lists.Sets."=");
   --  Experiences by id.
   package Experience_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Experiences.Experience);
   --  Intentions by id.
   package Intention_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Intentions.Intention);
   --  The uses of each experience, by its id.
   package Act_Maps renames Experiences.Act_Maps;
   --  Counts by trigger id.
   package Count_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Count);
   --  Items of the source by locator.
   package Item_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Source.Item);
   --  Episodes by their id.
   package Episode_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Episode);
   --  A number by word.
   package Word_Counts is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Natural);
   --  What holds each word.
   package Word_Maps is new
     Ada.Containers.Ordered_Maps
       (Word_Key, Holder_Sets.Set, "=" => Holder_Sets."=");

   --  The most a base keeps of each.
   Max_Leftovers : constant := 200;
   Max_Episodes  : constant := 50;
   Max_Gaps      : constant := 100;

   --  What the brain knows at one point of the record.
   type Base is record
      --  How many bytes of the record are worked in, and the ordinal of the
      --  last entry there.
      Offset  : Natural := 0;
      Ordinal : Natural := 0;

      --  When the source was last asked for changes, as RFC 3339.
      Built : Unbounded_String;

      --  The date of the last sleep run of each origin.
      Last_Sleep : Last_Sleep_Maps.Map;

      --  By id.
      Fragments : Fragment_Maps.Map;

      --  By fragment id.
      Pasts : Past_Maps.Map;

      --  The severity of the pinned ones, by id. Every other fragment is in
      --  List.
      Pins : Pin_Maps.Map;

      --  By locator: the episodes that opened an item of which nothing is
      --  taken in now, at most Openings_To_Take_In, each as in the Source of
      --  a fragment. The item need not be in Items.
      Openers : Opener_Maps.Map;

      --  By locator.
      Taken : Intake_Maps.Map;

      List : Lists.List;

      --  By trigger id.
      Counts : Count_Maps.Map;

      --  The newest first.
      Left : Leftover_Vectors.Vector;

      Pointers : Pointer_Vectors.Vector;

      --  By locator.
      Items : Item_Maps.Map;

      --  By episode id, those last seen at work.
      Episodes : Episode_Maps.Map;

      Open : Contradiction_Vectors.Vector;

      --  By fragment id: the ids of those that bring it up by a single word
      --  once they were shown. That goes one way, and the other way only when
      --  it is there too. No pinned fragment is in it.
      Links : Link_Maps.Map;

      --  What was searched for and not found, the newest first.
      Gaps : Core.Text_Lists.Vector;

      --  By id. They come from their own file and are not in the bytes of the
      --  base.
      Experiences : Experience_Maps.Map;

      --  As the experiences.
      Intentions : Intention_Maps.Map;

      --  The uses of experiences, by id.
      Acts : Act_Maps.Map;

      --  How many items hold a word, for the words of titles, and how many
      --  items were counted.
      Document_Counts : Word_Counts.Map;
      Documents       : Natural := 0;

      --  The compiled part: every word of a trigger or a pointer with what
      --  holds it, so that one pass over the words of a text finds all that
      --  can wake. It may name a holder that is gone or has lost the word;
      --  whoever reads it checks the holder itself.
      Words : Word_Maps.Map;
   end record;

   --  Whether the layer K has something with this id.
   function Has
     (B : Base; K : Layers.Layer_Kind; Id : String) return Boolean is
     (case K is
         when Layers.Facts      => B.Fragments.Contains (Id),
         when Layers.Experience => B.Experiences.Contains (Id),
         when Layers.Intentions => B.Intentions.Contains (Id));

   --  The fragment that is in the layer K under Id.
   function Get
     (B : Base; K : Layers.Layer_Kind; Id : String) return Fragments.Fragment
   is
     (case K is
         when Layers.Facts      => B.Fragments (Id),
         when Layers.Experience => B.Experiences (Id).What,
         when Layers.Intentions => B.Intentions (Id).What)
   with Pre => Has (B, K, Id);

   --  Whether Other may go into Target: both are there and neither is pinned,
   --  no contradiction between them is open, they do not hold for different
   --  versions, and when one is private both have the same topic. What they
   --  say is not looked at.
   function May_Join (B : Base; Target, Other : String) return Boolean;

   --  Works E into B. Ordinal is the number of the entry in the record,
   --  counted from 1 over all that can be read. It is also the seed when a
   --  random fragment has to go, so the same record always gives the same
   --  base.
   --
   --  An entry about a fragment that B does not have does nothing, but the
   --  use of an experience counts also when B does not have it. Offset, Built,
   --  Pointers and the counts of documents are left to the nap.
   procedure Apply
     (B        : in out Base;
      E        : Entries.Item;
      Ordinal  : Natural;
      Settings : Adapters.Brain_Settings.Settings);

   --  Takes Items as the experiences of B, in place of those it has.
   procedure Set_Experiences
     (B : in out Base; Items : Experiences.Experience_Vectors.Vector);

   --  Takes Items as the intentions of B, in place of those it has.
   procedure Set_Intentions
     (B : in out Base; Items : Intentions.Intention_Vectors.Vector);

   --  The id for a fragment with the text and the topic of F. The same text
   --  always has the same id, so a lesson that is learned twice is one
   --  fragment; only a private one is another for each topic. A fragment of B
   --  with another text keeps its id for itself.
   function Id_For (B : Base; F : Fragments.Fragment) return String;

   --  Builds Words anew, without what is gone. Needed after a change of
   --  Pointers; Apply adds its own words.
   procedure Compile (B : in out Base);

   --  What holds Word, which comes from Cues.Words_Of.
   function Holders (B : Base; Word : String) return Holder_Sets.Set;

end Synapse.Brain.Base;
