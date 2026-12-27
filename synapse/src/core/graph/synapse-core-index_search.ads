with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Code_Index;

--  The search over a code index: the files, areas and clusters a piece of
--  text stands for, the likeliest first. Pure.

package Synapse.Core.Index_Search with
  SPARK_Mode => Off
is

   use Ada.Strings.Unbounded;

   --  A file that matched, with its cluster and area.
   type File_Hit is record
      Path         : Unbounded_String;
      Cluster_Key  : Unbounded_String;
      Cluster_Name : Unbounded_String;
      --  The deepest area holding the cluster; both "" when none does.
      Area_Key     : Unbounded_String;
      Area_Name    : Unbounded_String;
   end record;

   --  Matching files, the likeliest first.
   package File_Hit_Vectors is new Ada.Containers.Vectors
     (Positive, File_Hit);

   --  Everything a search found.
   type Hits is record
      Files         : File_Hit_Vectors.Vector;
      --  Positions in the index's Areas and Clusters.
      Areas         : Code_Index.Position_Lists.Vector;
      Clusters      : Code_Index.Position_Lists.Vector;
      --  Whether the limit cut the list.
      More_Files    : Boolean := False;
      More_Areas    : Boolean := False;
      More_Clusters : Boolean := False;
   end record;

   --  What Text matches in I, at most Limit of each kind. The case of ASCII
   --  letters is ignored.
   --
   --  A file matches when its path contains Text. First come those whose
   --  base name starts with it, then those whose base name contains it, then
   --  the others; within each, the shorter path first, then by path.
   --
   --  An area, at any level, or a cluster matches when its name, its folder
   --  or one of its words contains Text. First come those whose name starts
   --  with it, then those whose name contains it, then the others; within
   --  each by key.
   function Find
     (I : Code_Index.Index; Text : String; Limit : Positive) return Hits with
     Pre => Text'Length > 0;

end Synapse.Core.Index_Search;
