with Ada.Strings.Unbounded;

with Synapse.Adapters.Brain_Settings;
with Synapse.Core.Text_Lists;

--  The light sleep: puts in order what the brain holds. It joins what is the
--  same, links what is used together, learns cues from searches and lets go
--  of cues that never help. It works only with the base and the record.
--  Everything it does is an entry in the record, without an origin and
--  without an episode.

package Synapse.Brain.Light_Sleeps is

   --  A fragment brings up another one when so many episodes used both, and
   --  when its strength for the other one is at least Percent_To_Link. The
   --  link goes when the strength falls below Percent_To_Keep. What lies
   --  between them keeps a link from coming and going.
   Episodes_For_A_Link : constant := 3;
   Percent_To_Link     : constant := 50;
   Percent_To_Keep     : constant := 30;

   --  How much an episode without the other one weighs against one with it.
   Weight_Without : constant := 1;

   --  Whether the strength R / (R + K * L) is at least Percent, where R is
   --  Together, the episodes that used both, L is Without, those that used
   --  the first and not the other, and K is Weight_Without.
   function Is_As_Strong
     (Together, Without : Natural; Percent : Positive) return Boolean is
     (Together > 0
      and then
        100 * Together >= Percent * (Together + Weight_Without * Without));

   --  A cue goes when it brought something up so often and never helped.
   Firings_In_Vain : constant := 10;

   --  A search with more telling words is no cue: they would hardly occur
   --  together again. A fragment that has so many cues learns no more.
   Most_Words : constant := 5;
   Most_Cues  : constant := 10;

   --  Held: another sleep is at work.
   type State is (Done, Held, Failed);

   --  How a run ended.
   type Outcome is record
      State   : Light_Sleeps.State := Failed;

      --  What went wrong, or "".
      Problem : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  One run at Now. Does nothing when there is no brain. It never raises.
   --
   --  Root is that of Store, and Stopwords are those of Naps. When it did
   --  something, Store.Report_Path gets a report.
   function Run
     (Root, Now : String;
      Stopwords : Core.Text_Lists.Set;
      Settings  : Adapters.Brain_Settings.Settings) return Outcome;

end Synapse.Brain.Light_Sleeps;
