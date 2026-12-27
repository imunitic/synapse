with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Results;
with Synapse.Core.Text_Lists;

--  The code index of one `repo@branch` namespace: the clusters a checkout's
--  files fall into, each with a name and the facts an agent needs to start
--  reading it, all computed from the code. Pure: reading and writing the
--  index file is the store's job.
--
--  The JSON form is deterministic. Clusters are written in key order and
--  every list sorted, so two writes of one index are byte-identical and a
--  refresh that changes nothing changes no byte of the file.

package Synapse.Core.Code_Index with
  SPARK_Mode => Off
is

   use Ada.Strings.Unbounded;

   --  One cluster and the facts computed about it.
   type Cluster is record
      --  The grouping key; `<key>#<stem>` for a part of a split flat group.
      Key             : Unbounded_String;
      --  The deepest folder holding all its files.
      Folder          : Unbounded_String;
      --  The namespace the files declare, when they agree on one; a label.
      Namespace       : Unbounded_String;
      --  Folder_Name (Key).
      Name            : Unbounded_String;
      Files           : Text_Lists.Vector;
      --  The cluster's distinctive words, most telling first, at most 5.
      Words           : Text_Lists.Vector;
      --  At most 5.
      Entry_Symbols   : Text_Lists.Vector;
      --  Keys of other clusters, at most 3.
      Related         : Text_Lists.Vector;
      --  At most 3 paths, the one most worth reading first.
      Reading_Set     : Text_Lists.Vector;
      --  The key of the deepest area holding it.
      Area            : Unbounded_String;
   end record;

   --  Clusters in key order.
   package Cluster_Vectors is new Ada.Containers.Vectors (Positive, Cluster);

   --  A group of clusters cut from the folder tree above them, so that a
   --  large repository fits in one overview.
   type Area is record
      --  Its folder, or the cluster's key when each cluster is an area.
      Key           : Unbounded_String;
      Folder        : Unbounded_String;
      --  Folder_Name (Folder, Boilerplate), or the cluster's name.
      Name          : Unbounded_String;
      --  The key of the area it is in; "" at the top level.
      Parent        : Unbounded_String;
      --  The keys of its sub-areas, sorted; empty when its clusters are
      --  its children.
      Children      : Text_Lists.Vector;
      --  Cluster keys, sorted: every cluster under it, at any depth.
      Clusters      : Text_Lists.Vector;
      File_Count    : Natural := 0;
      --  At most 5, most telling first.
      Words         : Text_Lists.Vector;
      --  At most 5.
      Entry_Symbols : Text_Lists.Vector;
      --  Keys of other areas, at most 3.
      Related       : Text_Lists.Vector;
   end record;

   --  Areas in key order.
   package Area_Vectors is new Ada.Containers.Vectors (Positive, Area);

   --  The whole index of one namespace.
   type Index is record
      Repo, Branch, Remote, Head : Unbounded_String;
      --  The absolute path of the checkout that built it; "" for an index
      --  an older version wrote.
      Root                       : Unbounded_String;
      --  The boilerplate chains (`src/main/java`) the index was built with,
      --  which the map shows as `...`.
      Boilerplate                : Text_Lists.Vector;
      Clusters                   : Cluster_Vectors.Vector;
      Areas                      : Area_Vectors.Vector;
   end record;

   --  Why an index document was refused, naming the member at fault, such
   --  as `clusters[3].files: expected an array of strings`. Cluster
   --  positions count from 0, as in the document.
   package Index_Results is new Synapse.Core.Results (Index, Unbounded_String);

   --  The version-2 document: `{"version": 2, "repo", "branch", "remote",
   --  "head", "root", "boilerplate", "areas": [{"key", "folder", "name",
   --  "clusters", "file_count", "words", "entry_symbols", "related"}],
   --  "clusters": [{"key", "folder", "namespace", "name", "files", "words",
   --  "entry_symbols", "related", "reading_set", "area"}]}`, compact, areas
   --  and clusters in key order and every list sorted but `words`,
   --  `reading_set` and `boilerplate`, which keep their order.
   function To_JSON (I : Index) return String;

   --  A version-2 document read back. A member that is missing or of the
   --  wrong type, and a version other than 2, are refused with the member
   --  named, so an index an older version wrote is unreadable and the next
   --  refresh rebuilds it. The one exception is "root": an index written
   --  before it existed reads with Root = "". Members it does not know are
   --  ignored.
   function From_JSON (Text : String) return Index_Results.Result with
     Pre => Text'Last < Positive'Last;

   --  The position in I.Clusters of the cluster whose Files hold Path, 0
   --  when none does.
   function Cluster_Of (I : Index; Path : String) return Natural;

   --  The position of the cluster Name stands for, 0 when none or several:
   --  the cluster with that key; else the one whose files hold that path;
   --  else the only one with that name or that folder. `.` and the root's
   --  name stand for the key "".
   function Find (I : Index; Name : String) return Natural;

   --  The position in I.Areas of the deepest area whose Clusters hold
   --  Cluster_Key (one with no sub-areas), 0 when none does.
   function Area_Of (I : Index; Cluster_Key : String) return Natural;

   --  Positions in a list of areas.
   package Position_Lists is new Ada.Containers.Vectors (Positive, Positive);

   --  The positions in I.Areas of the areas holding Cluster_Key, from the
   --  top level down; empty when none does.
   function Area_Chain
     (I : Index; Cluster_Key : String) return Position_Lists.Vector;

   --  The position of the area Name stands for, 0 when none or several:
   --  the area with that key, else the only one with that name or that
   --  folder. The root's name stands for the key "" first, since a folder
   --  that is all chain has that name too.
   function Find_Area (I : Index; Name : String) return Natural;

   --  What Folder_Name calls the root, whose key is "".
   Root_Name : constant String := "(root)";

   --  The name a cluster has until the model gives it one: the last path
   --  segment of the key, with a `#stem` suffix kept as ` (stem)`, so
   --  `web/domain#activity` is `domain (activity)`. The root key "" is
   --  `(root)`, and `#activity` is `(root) (activity)`.
   --
   --  A key whose folder ends in one of Chains is named by the segment
   --  before the chain: `mod/src/main/java` is `mod`, and `src/main/java`
   --  alone is the root's name.
   function Folder_Name
     (Key    : String;
      Chains : Text_Lists.Vector := Text_Lists.Vectors.Empty_Vector)
      return String;

   --  The cluster map `synapse index map --clusters` prints: a heading line
   --  `Code index for <repo>@<branch> (<n> clusters):`, one line per
   --  cluster in key order, and a closing line on how to go further.
   --
   --  A cluster line is `- <name> -- <folder>/`. A cluster whose files
   --  share no folder deeper than the root lists the first three of their
   --  folders, `./` for the root, and `+N more folders` in place of the
   --  folder; never its files. A declared namespace that does not match the
   --  folder's last segments (separators as `/`, case ignored) is added as
   --  ` (namespace <ns>)`. Then, each only when there are any, its words,
   --  entry symbols and the names of the clusters it uses:
   --  ` | words: a, b | entry: X, Y | uses: c, d`. Lines are separated by
   --  LF, with no LF after the last.
   --
   --  With a Limit above 0 and more clusters than that, only the Limit
   --  largest by file count are shown (ties by key), still in key order, and
   --  a line before the closing one says how many more there are and that
   --  `synapse index map` lists them all. The heading counts every cluster.
   function Render_Map (I : Index; Limit : Natural := 0) return String;

   --  The area map: a heading line `Code index for <repo>@<branch> (<a>
   --  areas, <c> clusters):`, one line per top-level area in key order and
   --  a closing line on how to go further, separated by LF, with no LF
   --  after the last. <a> counts the top-level areas.
   --
   --  An area line is `- <name> -- <folder>/ | <n> clusters, <f> files`,
   --  the root folder as `./` and boilerplate chains as `...`, a count of
   --  one in the singular. Then, each only when there are any, its words,
   --  entry symbols and the names of the areas it uses:
   --  ` | words: a, b | entry: X, Y | uses: c, d`. An area with sub-areas
   --  adds ` | <s> sub-areas` after its counts. Every top-level area is
   --  shown: there are at most 30.
   function Render_Area_Map (I : Index) return String;

   --  What `synapse index show` prints for one area: its area-map line,
   --  then the area-map line of each of its sub-areas, or, when it has
   --  none, the cluster-map line of each of its clusters, in key order.
   --  Every line ends in LF.
   function Show_Area (I : Index; A : Area) return String;

   --  The area map as compact JSON: `{"repo", "branch", "areas": [{"key",
   --  "name", "folder", "parent", "cluster_count", "file_count",
   --  "sub_areas", "words", "entry_symbols", "uses"}]}`, the top-level
   --  areas in key order, `uses` holding keys and `sub_areas` the keys of
   --  its sub-areas.
   function Map_JSON (I : Index) return String;

   --  The cluster map as compact JSON: `{"repo", "branch", "clusters":
   --  [{"key", "name", "folder", "area", "file_count", "words",
   --  "entry_symbols", "uses"}]}`, clusters in key order, `uses` holding
   --  keys.
   function Cluster_Map_JSON (I : Index) return String;

   --  One area as Map_JSON writes it, with `"areas"` holding its sub-areas
   --  as Map_JSON writes them when it has any, else `"clusters"` holding
   --  its clusters as Cluster_Map_JSON writes them, in key order.
   function Show_Area_JSON (I : Index; A : Area) return String;

   --  One cluster as Cluster_Map_JSON writes it, with `"files"` and
   --  `"reading_set"` added, the latter in its own order.
   function Show_JSON (I : Index; C : Cluster) return String;

   --  What `synapse index show` prints for one cluster: `cluster: <name>`,
   --  `key:`, then `folder:`, `namespace:`, `words:`, `entry symbols:`,
   --  `uses:` (the keys) and `read first:` (the reading set), each only when
   --  not empty, and `files (<n>):` with one path a line, indented by two
   --  spaces, sorted. Every line ends in LF.
   function Show (C : Cluster) return String;

end Synapse.Core.Code_Index;
