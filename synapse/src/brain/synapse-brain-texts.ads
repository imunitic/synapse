--  Small operations on text that several units of the brain need.

package Synapse.Brain.Texts is

   --  Text up to its Most-th byte, or the end of the character before it.
   function Shortened (Text : String; Most : Positive) return String;

end Synapse.Brain.Texts;
