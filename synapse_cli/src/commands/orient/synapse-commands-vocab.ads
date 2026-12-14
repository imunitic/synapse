--  The vocabulary of a grouping of a repository's files, out of the tags
--  cache: the words each group's symbols use, and the groups with nothing
--  parsed. `index refresh` gives both to the gate that flags clusters to
--  merge.
with Synapse.Adapters.Tags_Cache;
with Synapse.Core.Clustering;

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

   --  The groups of Path_To_Group none of whose files Cache holds parsed
   --  words for: what the gate treats as unparseable.
   function Unparseable
     (Cache         : in out Synapse.Adapters.Tags_Cache.Cache;
      Path_To_Group :        Core.Clustering.Path_To_Key.Map)
      return Core.Text_Lists.Set;

end Synapse.Commands.Vocab;
