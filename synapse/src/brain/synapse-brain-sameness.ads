--  When two texts say the same: they have the same words in the same order,
--  filler words aside. Any other word that differs keeps them apart, because
--  a wrong join loses a lesson and a missed one only leaves a duplicate. What
--  a word means is not known here.

package Synapse.Brain.Sameness is

   --  Text without its filler words, without the punctuation around a word
   --  and in one case. Two texts are the same when their keys are, unless
   --  the key is "", which stands for nothing but filler words.
   --
   --  A word is what stands between white space. One that begins with `-`
   --  keeps its case, because `-D` and `-d` are two options.
   --  One that is only punctuation stays as it is: `!` can be a "not", and
   --  `git add .` is not `git add`.
   function Key_Of (Text : String) return String;

end Synapse.Brain.Sameness;
