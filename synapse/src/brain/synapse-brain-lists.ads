with Ada.Containers.Hashed_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Ada.Strings.Unbounded.Hash;

with Synapse.Adapters.Brain_Settings;

--  A list of fragment ids, the last used first, that decides which fragment
--  is forgotten. Only the order counts, never the time, so a holiday forgets
--  nothing.
--
--  It has two parts. A new fragment enters the rear one and reaches the front
--  one when an episode other than the one that brought it in uses it, so that
--  one busy episode does not push out what helped for months. Fragments leave
--  only from the rear part.
--
--  Being shown is no use, and a pinned fragment belongs in no list; both are
--  up to the caller.

package Synapse.Brain.Lists is

   use Ada.Strings.Unbounded;

   --  Which fragment of the rear part is forgotten.
   subtype Eviction is Adapters.Brain_Settings.Eviction;

   --  Empty by default.
   type List is private;

   --  Puts the new fragment Id, which Episode brought in, at the head of the
   --  rear part. One that is in the list already keeps its place.
   procedure Add (L : in out List; Id, Episode : String);

   --  Episode used the fragment Id: it moves to the head of its part when
   --  Episode brought it in, else to the head of the front part. Does nothing
   --  when Id is not in the list.
   procedure Used (L : in out List; Id, Episode : String);

   --  Does nothing when Id is not in the list.
   procedure Remove (L : in out List; Id : String);

   --  Id goes. Into takes its place when that is further ahead than its own.
   --  Does nothing when one of the two is not in the list, or when both are
   --  the same.
   procedure Join (L : in out List; Id, Into : String);

   --  Brings the list back to its limits; to be called after each Add and
   --  Used. What the front part holds beyond half of Size goes to the head of
   --  the rear part. If the list is then longer than Size, one fragment of
   --  the rear part is taken out and returned, else the result is "". With
   --  Oldest it is the last one, with Random the one Seed picks.
   function Evict
     (L : in out List; Size : Positive; How : Eviction; Seed : Natural)
      return String;

   --  The place of Id, where 1 is the head of the front part, or 0 when it is
   --  not in the list.
   function Position (L : List; Id : String) return Natural;

   --  A position by fragment id.
   package Position_Maps is new Ada.Containers.Hashed_Maps
     (Unbounded_String, Natural, Ada.Strings.Unbounded.Hash, "=");

   --  The position of every id in the list, for a caller that needs many:
   --  each Position walks the list.
   function Positions (L : List) return Position_Maps.Map;

   --  A fragment in the list, with the episode that brought it in.
   type Place is record
      Id       : Unbounded_String;
      Episode  : Unbounded_String;
      In_Front : Boolean := False;
   end record;

   --  Places in the order of the list.
   package Place_Vectors is new Ada.Containers.Vectors (Positive, Place);

   --  Everything in the list, in its order.
   function Places (L : List) return Place_Vectors.Vector;

   --  The list that Places gave Items for.
   function From_Places (Items : Place_Vectors.Vector) return List;

private

   --  A doubly linked list for each part, held in one map so that an id is
   --  found in one step. The links are ids, not cursors, so that a copy of a
   --  List stands on its own. No id is "", which stands for no neighbour.
   type Node is record
      --  The episode that brought it in.
      Episode : Unbounded_String;

      --  The neighbours in its part, towards the head and away from it.
      Before, After : Unbounded_String;

      In_Front : Boolean := False;
   end record;

   --  The nodes of a list, by fragment id.
   package Node_Maps is new Ada.Containers.Hashed_Maps
     (Unbounded_String, Node, Ada.Strings.Unbounded.Hash, "=");

   --  Both are indexed by In_Front.
   type Ends is array (Boolean) of Unbounded_String;
   --  The number of ids in each part.
   type Lengths is array (Boolean) of Natural;

   --  Both parts of the list.
   type List is record
      Nodes      : Node_Maps.Map;
      Head, Tail : Ends;
      Length     : Lengths := [others => 0];
   end record;

end Synapse.Brain.Lists;
