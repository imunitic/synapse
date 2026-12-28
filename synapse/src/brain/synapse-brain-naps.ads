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

   --  The characters of a UTF-8 text: every byte that continues none.
   function Characters (Text : String) return Natural;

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

   --  The entries that take in what is due: the items of B that enough
   --  episodes opened, and those that changed since they were taken in. Now is
   --  that of Napped. The caller adds them to the record; B does not have them
   --  yet.
   --
   --  A new fragment wakes by the names that only its item has. One whose
   --  item no longer begins with a sentence is retired. A pinned one stays as
   --  it is.
   function Intakes
     (B : Base.Base; From : in out Source.Source'Class; Now : String)
      return Entries.Entry_Vectors.Vector;

end Synapse.Brain.Naps;
