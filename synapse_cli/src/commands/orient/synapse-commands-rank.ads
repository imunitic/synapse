--  The files of a cluster in the order they are worth reading. Code is
--  ranked by its definitions per kilobyte from the tags cache, never tagged
--  here. Declarative files are ranked by the code that consumes them.
with Synapse.Adapters.Tags_Cache;

package Synapse.Commands.Rank is

   --  The summary pool of Paths, the files of Repo_Root worth reading first:
   --  the Top best code files by definitions per kilobyte in Cache, then the
   --  Top declarative files most consumed. Top 0 keeps all. Empty when the
   --  grammar registry cannot be read.
   function Summary_Pool
     (Env   :        Environment; Repo_Root : String;
      Cache : in out Synapse.Adapters.Tags_Cache.Cache; Paths : Lists.Vector;
      Top   :        Natural) return Lists.Vector;

end Synapse.Commands.Rank;
