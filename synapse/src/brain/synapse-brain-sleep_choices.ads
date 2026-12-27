with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Brain.Base;
with Synapse.Brain.Sleep_History;
with Synapse.Core.Text_Lists;

--  Which fragments a sleep run compares, and of which it dreams.

package Synapse.Brain.Sleep_Choices is

   use Ada.Strings.Unbounded;

   --  Two fragments that may be about the same subject, by their ids.
   type Pair is record
      Left, Right : Unbounded_String;

      --  Since when both say what they say now, as a number of an entry.
      Since : Positive := 1;
   end record;

   --  A list of pairs.
   package Pair_Vectors is new Ada.Containers.Vectors (Positive, Pair);

   --  The pairs that nobody compared since one of the two got its text, the
   --  newest first. Both have one topic, or one of them has none, and
   --  they share two rare words: of four letters or more, not in Common, and
   --  in at most five fragments, or one in fifty when there are more than
   --  250. A guess is in no pair, because it claims nothing.
   --
   --  Fresh are the fragments that got their text in this run, which Past
   --  does not know yet.
   function Pairs
     (B      : Base.Base;
      Past   : Sleep_History.History;
      Fresh  : Core.Text_Lists.Set;
      Common : Core.Text_Lists.Set) return Pair_Vectors.Vector;

   --  The ids of three fragments from three notes, of which at least two are
   --  in different topics or folders, or nothing when there are none. The
   --  same Seed gives the same three.
   function Far_Apart
     (B : Base.Base; Seed : String) return Core.Text_Lists.Vector;

end Synapse.Brain.Sleep_Choices;
