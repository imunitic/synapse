with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Text_Lists;

--  The areas of a code index: at most `Limit` groups of clusters, cut from
--  the folder tree above them, so that a large repository has an overview
--  short enough to inject at session start. Pure: the clusters' facts and
--  the areas' names, words and uses are the caller's job.
--
--  A cluster sits at its folder: the deepest folder all its files share, ""
--  for the root. A folder that holds no clusters directly and only one
--  subfolder holding clusters stands for that subfolder, so an area is
--  keyed by the deepest folder of such a chain.

package Synapse.Core.Areas with
  SPARK_Mode => Off
is

   use Ada.Strings.Unbounded;

   --  A cluster's key and the folder it sits at.
   type Placed_Cluster is record
      Key, Folder : Unbounded_String;
   end record;

   --  Clusters to group, in any order.
   package Placed_Vectors is new Ada.Containers.Vectors
     (Positive, Placed_Cluster);

   --  One area: a folder and the clusters under it.
   type Area_Group is record
      --  Its folder, or the cluster key when there is one area per cluster.
      Key      : Unbounded_String;
      Folder   : Unbounded_String;
      --  The key of the area it is in; "" at the top level.
      Parent   : Unbounded_String;
      --  Cluster keys, sorted: every cluster under it, at any depth.
      Clusters : Text_Lists.Vector;
   end record;

   --  Areas in key order.
   package Area_Group_Vectors is new Ada.Containers.Vectors
     (Positive, Area_Group);

   Limit : constant := 30;

   --  The areas of Clusters, in key order. With at most Max_Areas clusters
   --  each cluster is its own area, keyed by its key. Otherwise the cut
   --  starts with one area at the root and, while there are fewer than
   --  Max_Areas areas, splits the area with the most clusters among those
   --  with a subfolder holding clusters (ties to the smaller key) into those
   --  subfolders, plus the area itself holding only the clusters directly
   --  at its folder when there are any. It stops when that split would take
   --  the count past Max_Areas, or when no area can split. The result does
   --  not depend on the order of Clusters.
   function Cut
     (Clusters : Placed_Vectors.Vector; Max_Areas : Positive := Limit)
      return Area_Group_Vectors.Vector;

   --  Every area at every level, in key order. The top level is Cut
   --  (Clusters). An area with more than Max_Areas clusters whose clusters
   --  do not all sit at its own folder is cut again below it, the same way,
   --  its sub-areas naming it as Parent. When that cut cannot split it
   --  because its subfolders are too many, its Max_Areas - 1 largest
   --  subfolders (most clusters first, ties to the smaller folder) become
   --  sub-areas and the rest, with any clusters at its own folder, one more
   --  keyed `<its key>#(other)`. A sub-area keyed like an area already
   --  there is keyed `<parent key>#(own)` instead. An area with at most
   --  Max_Areas clusters, or whose clusters all sit at its own folder, has
   --  no sub-areas. The result does not depend on the order of Clusters.
   function Tree
     (Clusters : Placed_Vectors.Vector; Max_Areas : Positive := Limit)
      return Area_Group_Vectors.Vector;

end Synapse.Core.Areas;
