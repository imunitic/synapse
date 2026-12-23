with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Ordered_Maps;
with Ada.Containers.Ordered_Sets;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Interfaces;

with Synapse.Adapters.Brain_Settings;
with Synapse.Brain.Entries;
with Synapse.Brain.Fragments;
with Synapse.Brain.Lists;
with Synapse.Brain.Source;
with Synapse.Core.Text_Lists;

--  The base: what the brain knows at one point of the record. It holds
--  nothing that cannot be built again from the record and the source.
--
--  Apply says what an entry of the record does to it, and is the only place
--  that does. A nap calls it for good, a lookup for the entries that are
--  newer than the base it has read.

package Synapse.Brain.Base is

   use Ada.Strings.Unbounded;
   use type Fragments.Fragment;
   use type Lists.List;
   use type Source.Item;

   --  Something the source has, and words that name it.
   type Pointer is record
      --  As in a trigger: all of them must occur.
      Terms : Core.Text_Lists.Vector;

      Exact : Boolean := False;

      --  The locators of what is called so, the most recently changed first.
      Items : Core.Text_Lists.Vector;

      --  General when Exact, else that of the first of Items. The others can
      --  belong to another project; only the base's Items tell.
      Project : Unbounded_String;
   end record;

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
      Project : Unbounded_String;
   end record;

   package Leftover_Vectors is new Ada.Containers.Vectors (Positive, Leftover);

   --  Target was shown because of the trigger.
   type Firing is record
      Trigger_Id : Unbounded_String;
      Target     : Unbounded_String;
   end record;

   package Firing_Vectors is new Ada.Containers.Vectors (Positive, Firing);

   type Session is record
      --  The ordinal of the last entry that showed the session at work.
      Last : Natural := 0;

      Transcript : Unbounded_String;

      --  How many of its turns were replayed.
      Replayed : Natural := 0;

      --  Fragment ids and locators its context holds.
      Shown : Core.Text_Lists.Set;

      --  The pinned fragments that stopped a command.
      Stopped : Core.Text_Lists.Set;

      --  Those that no use has followed yet.
      Firings : Firing_Vectors.Vector;
   end record;

   --  Two fragments that cannot both be true, for a person to decide.
   type Contradiction is record
      Target : Unbounded_String;
      Other  : Unbounded_String;
   end record;

   package Contradiction_Vectors is new
     Ada.Containers.Vectors (Positive, Contradiction);

   --  What holds a word: a trigger of the fragment Id, the leftover trigger
   --  Id, or the pointer at Place.
   type Holder_Kind is (Of_Fragment, Of_Leftover, Of_Pointer);

   type Holder is record
      Kind  : Holder_Kind := Of_Fragment;
      Id    : Unbounded_String;
      Place : Natural := 0;
   end record;

   function "<" (Left, Right : Holder) return Boolean is
     (if Left.Kind /= Right.Kind then Left.Kind < Right.Kind
      elsif Left.Place /= Right.Place then Left.Place < Right.Place
      else Left.Id < Right.Id);

   package Holder_Sets is new Ada.Containers.Ordered_Sets (Holder);

   --  A word in the table of words. The hash comes first in the order, so
   --  that two words are compared only when their hashes are the same.
   type Word_Key is record
      Hash : Interfaces.Unsigned_32 := 0;
      Word : Unbounded_String;
   end record;

   function "<" (Left, Right : Word_Key) return Boolean is
     (Interfaces."<" (Left.Hash, Right.Hash)
      or else
        (Interfaces."=" (Left.Hash, Right.Hash)
         and then Left.Word < Right.Word));

   package Last_Sleep_Maps is new
     Ada.Containers.Ordered_Maps (Harness_Kind, Unbounded_String);
   package Fragment_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Fragments.Fragment);
   package List_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Lists.List);
   package Count_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Count);
   package Item_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Source.Item);
   package Session_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Session);
   package Word_Counts is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Natural);
   package Word_Maps is new
     Ada.Containers.Ordered_Maps
       (Word_Key, Holder_Sets.Set, "=" => Holder_Sets."=");

   --  The most a base keeps of each.
   Max_Leftovers : constant := 200;
   Max_Sessions  : constant := 50;
   Max_Gaps      : constant := 100;

   type Base is record
      --  How many bytes of the record are worked in, and the ordinal of the
      --  last entry there.
      Offset  : Natural := 0;
      Ordinal : Natural := 0;

      --  When the source was last asked for changes, as RFC 3339.
      Built : Unbounded_String;

      --  The date of the last sleep run of each harness.
      Last_Sleep : Last_Sleep_Maps.Map;

      --  By id.
      Fragments : Fragment_Maps.Map;

      --  The ids of the pinned ones. Every other fragment is in the list of
      --  its project.
      Pins : Core.Text_Lists.Set;

      --  By project.
      Lists : List_Maps.Map;

      --  By trigger id.
      Counts : Count_Maps.Map;

      --  The newest first.
      Left : Leftover_Vectors.Vector;

      Pointers : Pointer_Vectors.Vector;

      --  By locator.
      Items : Item_Maps.Map;

      --  By session id, those last seen at work.
      Sessions : Session_Maps.Map;

      Open : Contradiction_Vectors.Vector;

      --  What was searched for and not found, the newest first.
      Gaps : Core.Text_Lists.Vector;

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

   --  Works E into B. Ordinal is the number of the entry in the record,
   --  counted from 1 over all that can be read. It is also the seed when a
   --  random fragment has to go, so the same record always gives the same
   --  base.
   --
   --  An entry about a fragment that B does not have does nothing. Offset,
   --  Built, Pointers and the counts of documents are left to the nap.
   procedure Apply
     (B        : in out Base;
      E        : Entries.Item;
      Ordinal  : Natural;
      Settings : Adapters.Brain_Settings.Settings);

   --  The id for a fragment with Text in Project. The same text in the same
   --  project always has the same id, so a lesson that is learned twice is
   --  one fragment. A fragment of B with another text keeps its id for
   --  itself.
   function Id_For (B : Base; Text, Project : String) return String;

   --  Builds Words anew, without what is gone. Needed after a change of
   --  Pointers; Apply adds its own words.
   procedure Compile (B : in out Base);

   --  What holds Word, which comes from Cues.Words_Of.
   function Holders (B : Base; Word : String) return Holder_Sets.Set;

end Synapse.Brain.Base;
