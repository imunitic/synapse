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
      --  At most 3 paths.
      Reading_Set     : Text_Lists.Vector;
   end record;

   package Cluster_Vectors is new Ada.Containers.Vectors (Positive, Cluster);

   type Index is record
      Repo, Branch, Remote, Head : Unbounded_String;
      --  The boilerplate chains (`src/main/java`) the index was built with,
      --  which the map shows as `...`.
      Boilerplate                : Text_Lists.Vector;
      Clusters                   : Cluster_Vectors.Vector;
   end record;

   --  Why an index document was refused, naming the member at fault, such
   --  as `clusters[3].files: expected an array of strings`. Cluster
   --  positions count from 0, as in the document.
   package Index_Results is new Synapse.Core.Results (Index, Unbounded_String);

   --  The version-1 document: `{"version": 1, "repo", "branch", "remote",
   --  "head", "boilerplate", "clusters": [{"key", "folder", "namespace",
   --  "name", "files",
   --  "words", "entry_symbols", "related", "reading_set"}]}`, compact,
   --  clusters in key order and every list sorted but `words`, which keeps
   --  its order.
   function To_JSON (I : Index) return String;

   --  A version-1 document read back. A member that is missing or of the
   --  wrong type, and a version other than 1, are refused with the member
   --  named. Members it does not know are ignored.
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

   --  The cluster map the SessionStart hook injects: a heading line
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

   --  The most clusters the SessionStart hook shows.
   Injected_Map_Limit : constant := 60;

   --  What `synapse index show` prints for one cluster: `cluster: <name>`,
   --  `key:`, then `folder:`, `namespace:`, `words:`, `entry symbols:`,
   --  `uses:` (the keys) and `read first:` (the reading set), each only when
   --  not empty, and `files (<n>):` with one path a line, indented by two
   --  spaces, sorted. Every line ends in LF.
   function Show (C : Cluster) return String;

end Synapse.Core.Code_Index;
