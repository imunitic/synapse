with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

--  An exact-string splice of a note: one piece of text replaced by another,
--  refused when the piece occurs nowhere or more than once. Built over the
--  whole text of a note and not over a store, like `Patch`: read the note,
--  splice, write the whole result back.
--
--  Matching is plain bytes: no pattern syntax, no whitespace folding, no
--  line-ending normalising, and frontmatter is text like any other.

package Synapse.Core.Edit is

   use Ada.Strings.Unbounded;

   --  1-based line numbers.
   package Line_Lists is new Ada.Containers.Vectors (Positive, Positive);

   --  How a replacement ended.
   type Status is (Replaced, Empty_Old_Text, No_Match, Several_Matches);

   --  The result of Replace.
   type Outcome is record
      Kind  : Status := No_Match;
      --  The whole new note, when Replaced.
      Text  : Unbounded_String;
      --  The 1-based line where each match starts, in document order, when
      --  Several_Matches.
      Lines : Line_Lists.Vector;
   end record;

   --  Text with Old replaced by New_Text. Without All_Matches, Old must occur
   --  exactly once. With All_Matches, every non-overlapping occurrence,
   --  scanning left to right, is replaced and only no occurrence fails. An
   --  empty New_Text deletes the match; an empty Old is refused.
   function Replace
     (Text, Old, New_Text : String; All_Matches : Boolean) return Outcome;

end Synapse.Core.Edit;
