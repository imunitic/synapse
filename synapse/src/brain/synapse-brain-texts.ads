--  Small operations on text that several units of the brain need.

package Synapse.Brain.Texts is

   --  Text up to its Most-th byte, or the end of the character before it.
   function Shortened (Text : String; Most : Positive) return String;

   --  The longest beginning of Text that is made of whole sentences and has
   --  at most Most bytes, or "" when its first sentence is longer or has no
   --  end.
   --
   --  A sentence ends at a `.`, `!` or `?` and the closing marks after it, at
   --  the end of Text or before white space and a word that does not begin
   --  with a small letter. An abbreviation such as `e.g.` and a number such
   --  as `1.` end one only at the end of Text.
   function First_Sentences (Text : String; Most : Positive) return String;

end Synapse.Brain.Texts;
