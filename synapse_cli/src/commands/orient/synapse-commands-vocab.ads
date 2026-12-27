with Ada.Containers.Indefinite_Hashed_Sets;
with Ada.Strings.Hash;

with Synapse.Adapters.Tags_Cache;
with Synapse.Core.Clustering;

--  The vocabulary of a grouping of a repository's files, out of the tags
--  cache: the words each group's symbols use, the words that tell a group by
--  the repository's own names, and the groups with nothing parsed. `index
--  refresh` gives the first and the last to the gate that flags clusters to
--  merge.
package Synapse.Commands.Vocab is

   --  The `groupwords.tsv` table in memory, `group<TAB>word<TAB>count`
   --  lines in the file's order, over the files of Path_To_Group (path to the
   --  key of its group). A file's words come out of Cache, which the caller
   --  has brought up to date; a file the cache lacks or could not parse adds
   --  none, nor does machine output. Env gives the stopwords.
   function Group_Words
     (Env           :        Environment;
      Cache         : in out Synapse.Adapters.Tags_Cache.Cache;
      Path_To_Group :        Core.Clustering.Path_To_Key.Map) return String;

   --  A set of symbol names.
   package Name_Sets is new Ada.Containers.Indefinite_Hashed_Sets
     (String, Ada.Strings.Hash, "=");

   --  The most a file's name counts for, however much the file defines.
   Name_Weight_Cap : constant := 20;

   --  The same table as Group_Words, over the same files, with the words that
   --  tell a group from the others: those of every name a file defines, those
   --  of a name it references only when Defined, the names the repository
   --  defines, holds it exactly, and those of the file's stem. Each distinct
   --  word of a stem counts once per distinct name the file defines, at most
   --  Name_Weight_Cap times, so a file that defines nothing adds nothing for
   --  its name. Words count from three characters.
   function Telling_Words
     (Env           :        Environment;
      Cache         : in out Synapse.Adapters.Tags_Cache.Cache;
      Path_To_Group :        Core.Clustering.Path_To_Key.Map;
      Defined       :        Name_Sets.Set) return String;

   --  The groups of Path_To_Group none of whose files Cache holds parsed
   --  words for: what the gate treats as unparseable.
   function Unparseable
     (Cache         : in out Synapse.Adapters.Tags_Cache.Cache;
      Path_To_Group :        Core.Clustering.Path_To_Key.Map)
      return Core.Text_Lists.Set;

end Synapse.Commands.Vocab;
