with Synapse.Core.Text_Lists;

--  The words of a text, as triggers and names are compared with it.

package Synapse.Brain.Cues is

   --  The words of Text in their order, in one case. ASCII white space,
   --  quotes, brackets and `; | & < > , =` separate them, and `.`, `:`, `!`
   --  and `?` at the end of one are dropped. Everything else belongs to the
   --  word, so `vault-read` is one word and not also `read`.
   --
   --  Of a long text only the first 64 KiB and the last 16 KiB count, as if
   --  nothing stood between them. A word that is cut there is left out.
   function Words_Of (Text : String) return Core.Text_Lists.Vector;

   --  Whether Word looks like a name and not like a word of a sentence: it
   --  holds a digit and a letter, or a `-`, `_`, `/`, `.` or `@` with
   --  something else before and after it. An option such as `--force` is
   --  none.
   function Is_Marked (Word : String) return Boolean;

   --  Whether the words of Term stand side by side in Words, which come from
   --  Words_Of. A Term without a word never does.
   function Occurs
     (Term : String; Words : Core.Text_Lists.Vector) return Boolean;

end Synapse.Brain.Cues;
