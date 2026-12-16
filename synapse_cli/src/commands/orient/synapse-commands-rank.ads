--  The files of a cluster in the order they are worth reading. Code is
--  ranked by how it is named after the cluster, then by how much other
--  clusters use it, then by its definitions per kilobyte from the tags cache,
--  never tagged here. Declarative files are ranked by the code that consumes
--  them.
with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Hash;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Tags_Cache;
with Synapse.Core.Clustering;
with Synapse.Core.Rank;

package Synapse.Commands.Rank is

   --  The summary pool of Paths, the files of Repo_Root worth reading first:
   --  the Top best code files by definitions per kilobyte in Cache, then the
   --  Top declarative files most consumed. Top 0 keeps all. Empty when the
   --  grammar registry cannot be read.
   function Summary_Pool
     (Env   :        Environment; Repo_Root : String;
      Cache : in out Synapse.Adapters.Tags_Cache.Cache; Paths : Lists.Vector;
      Top   :        Natural) return Lists.Vector;

   --  What Summary_Pool reads once per repository and not once per call:
   --  the grammar registry and the listing of the files that consume
   --  declarative ones.
   type Pool_Context is limited private;

   --  Reads the registry and lists Repo_Root for Ctx. A registry that cannot
   --  be read leaves Ctx giving empty pools.
   procedure Prepare
     (Env : Environment; Repo_Root : String; Ctx : in out Pool_Context);

   --  Summary_Pool over a context Prepare filled, for many path lists at the
   --  cost of one listing. The code files are ordered by how they are named
   --  after Cluster_Key (`Core.Rank.Match_Name`), then by their count in
   --  Outside, the highest first and 0 when absent, then by definitions per
   --  kilobyte, then by path. With the defaults the first two tell nothing
   --  apart, and the pool is the one above. The declarative files are ordered
   --  as above whatever the two say.
   function Summary_Pool
     (Ctx         :        Pool_Context;
      Cache       : in out Synapse.Adapters.Tags_Cache.Cache;
      Paths       :        Lists.Vector;
      Top         :        Natural;
      Cluster_Key :        String := "";
      Outside     :        Core.Clustering.Path_Counts.Map :=
        Core.Clustering.Path_Counts.Empty_Map) return Lists.Vector;

private

   package Key_Vectors is new Ada.Containers.Vectors
     (Positive, Core.Rank.Key, Core.Rank."=");

   package Module_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (String, Key_Vectors.Vector, Ada.Strings.Hash, "=", Key_Vectors."=");

   type Pool_Context is limited record
      Loaded : Boolean := False;
      Root   : Ada.Strings.Unbounded.Unbounded_String;
      Usable : Lists.Vector;
      Index  : Module_Maps.Map;
   end record;

end Synapse.Commands.Rank;
