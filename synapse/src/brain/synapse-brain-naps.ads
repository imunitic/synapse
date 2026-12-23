with Synapse.Adapters.Brain_Settings;
with Synapse.Brain.Base;
with Synapse.Brain.Entries;
with Synapse.Brain.Source;
with Synapse.Core.Text_Lists;

--  The nap: works the newer part of the record into the base and brings the
--  names of the source up to date. It needs nothing but this machine.
--
--  A name becomes a pointer here. An exact name is one term. A descriptive
--  one is a title, and most words of a title say nothing, so only its rare
--  words count: each pair of them is a pointer, and each one that looks like
--  a name is one by itself.

package Synapse.Brain.Naps is

   --  English words of four and more letters that say nothing by themselves.
   function Common_Words return Core.Text_Lists.Set;

   --  Old with New_Entries worked in and the names of From as they are now.
   --  Next is the offset in the record after New_Entries. Now is the time
   --  before the nap began to read, as RFC 3339, so that the next one sees
   --  what changes in the meantime.
   --
   --  With Rebuild, Old does not count and New_Entries is the whole record.
   --  Only then, and at the very first nap, are the words of all items
   --  counted. A word that is new in a title since then counts as rare.
   --
   --  A fragment whose item is gone keeps its text and loses its locator. A
   --  leftover trigger whose item is gone goes too, because it has nothing
   --  left to point to.
   --
   --  Stopwords are never rare, and neither are the Common_Words.
   function Napped
     (Old         : Base.Base;
      New_Entries : Entries.Entry_Vectors.Vector;
      Next        : Natural;
      From        : in out Source.Source'Class;
      Now         : String;
      Rebuild     : Boolean;
      Stopwords   : Core.Text_Lists.Set;
      Settings    : Adapters.Brain_Settings.Settings) return Base.Base;

end Synapse.Brain.Naps;
