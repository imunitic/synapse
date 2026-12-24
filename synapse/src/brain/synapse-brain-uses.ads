with Synapse.Brain.Base;
with Synapse.Brain.Fragments;
with Synapse.Core.Text_Lists;

--  Whether what was shown to an episode was acted on. An action says so when
--  it holds words of a fragment that were not there before it was shown.

package Synapse.Brain.Uses is

   --  The words of Text that tell something: those that look like a name
   --  (Cues.Is_Marked), options such as `--force`, and those of four and
   --  more characters that are not in Naps.Common_Words.
   function Telling_Words (Text : String) return Core.Text_Lists.Set;

   --  The telling words of F that stand in Text already.
   function Already_In
     (F : Fragments.Fragment; Text : String) return Core.Text_Lists.Set;

   --  The ids of the fragments that Episode was shown and that Action acts
   --  on: it holds one word that looks like a name or is an option, or two
   --  others, which are telling words of the fragment, were not there when
   --  it was shown, and are in few fragments.
   function Acted_On
     (B : Base.Base; Episode, Action : String)
      return Core.Text_Lists.Vector;

end Synapse.Brain.Uses;
