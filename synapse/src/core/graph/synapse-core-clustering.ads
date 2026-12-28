with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Gate;
with Synapse.Core.Links;
with Synapse.Core.Text_Lists;
with Synapse.Ports.Byte_Source;

--  How a checkout's files fall into clusters before any model sees them.
--  Pure: the refresh tags the files and hands each one's grouping key in.
--
--  Every file gets a key, its folder. The keys form a tree by `/` segment,
--  and `Cut` walks that tree from the root so that each group holds
--  between `Budget.Min` and `Budget.Max` files where the tree allows it.

package Synapse.Core.Clustering with
  SPARK_Mode => Off
is

   use Ada.Strings.Unbounded;

   --  The file counts a group is kept between.
   type Budget is record
      Min : Positive := 8;
      Max : Positive := 40;
   end record;

   --  A file and the key it is grouped under.
   type Keyed_File is record
      Path, Key : Unbounded_String;
   end record;

   --  The files to cut into groups.
   package Keyed_File_Vectors is new
     Ada.Containers.Vectors (Positive, Keyed_File);

   --  One group of files.
   type Group is record
      Key   : Unbounded_String;
      --  Sorted.
      Files : Text_Lists.Vector;
      --  More than `Budget.Max` files, all directly at one key: the next
      --  step splits it by file stem.
      Flat  : Boolean := False;
   end record;

   --  Groups in key order.
   package Group_Vectors is new Ada.Containers.Vectors (Positive, Group);

   --  The key a file is grouped under: the folder of its path, "" for a
   --  file at the root. A declared namespace is not a key: in some
   --  languages it names one unit (every Ada package has its own), and
   --  grouping by it gives a cluster per unit.
   function Group_Key (Path : String) return String;

   --  The files cut into groups along the tree of their keys.
   --
   --  A key with no files of its own and a single child stands for that
   --  child, so a chain of such keys is keyed by its deepest one. A subtree
   --  with at most `B.Max` files is one group, keyed by the subtree's root. A larger subtree splits into its children. A group
   --  under `B.Min` is not left on its own: it is passed up, and at each
   --  key the files directly there and the small groups passed up from its
   --  children are packed, in key order, into groups within `B.Max`. A
   --  packed group is keyed by that key when it holds the files directly
   --  there, by its one member's key when it holds a single small group, and
   --  else by that key, or `<key>#<first member's key below that key>` once
   --  the key is taken, so two packs never share a key. A packed group still under `B.Min` is passed further
   --  up; what is under it at the root stays as it is. The files directly
   --  at one key are one group marked `Flat` when they are more than
   --  `B.Max`.
   --
   --  Groups come in key order, and the result does not depend on the
   --  order of Files.
   function Cut
     (Files : Keyed_File_Vectors.Vector; B : Budget := (others => <>))
      return Group_Vectors.Vector;

   --  The stem a file is split by: its base name up to the first `.`, so
   --  `activity.ts` and `activity.test.ts` share `activity`, and
   --  `activity-search.ts` is `activity-search`. A `.` at the very start of
   --  the base name does not end the stem (`.gitignore` is `.gitignore`), so
   --  no stem is empty.
   function Stem_Of (Path : String) return String;

   --  A flat group split into parts by file stem and the reference edges
   --  between the stems.
   --
   --  Each stem starts as a part. A stem first joins the shortest stem it
   --  starts with at a `-` or `_` (`activity-search` joins `activity`), when
   --  the two stay within `B.Max`. Parts are then joined along the heaviest
   --  edge first, never past `B.Max`: the weight between two parts is the
   --  sum of `Weights` between their stems, both directions, and ties go to
   --  the pair whose keys come first. Then each part under `B.Min`, in key
   --  order, joins the part it has the heaviest edge to when that stays
   --  within `B.Max`. The parts still under `B.Min` are then packed in key
   --  order, each pack within `B.Max` and keyed by its first part. A stem
   --  larger than `B.Max` alone stays one part.
   --
   --  `Weights` has stems as node names, and an edge counts for the parts its
   --  stems are in; an edge naming a stem outside the group is ignored. Each part is keyed `<G.Key>#<smallest stem>`, its
   --  files sorted and `Flat` false. Parts come in key order, and the result
   --  does not depend on the order of `G.Files` or `Weights`.
   function Split_Flat
     (G : Group; Weights : Links.Edge_Vectors.Vector;
      B : Budget := (others => <>)) return Group_Vectors.Vector;

   --  The groups after each one the gate flagged joins its strongest
   --  neighbour.
   --
   --  A group whose verdict in `Verdicts` (by `Cluster` = group key) is
   --  `Flagged` joins the group it has the heaviest edge to in `Edges`
   --  (`From` and `To` are group keys), ties to the smaller key. Only a
   --  group under the same top-level folder counts, and only while the two
   --  stay within `B.Max` together; an edge to itself or to a key that is
   --  not a group does not count either. A group with no
   --  such edge stays, and so does one that is `Ok`, `Unparseable` or has
   --  no verdict. Merges are applied in key order, and an edge to a group
   --  that already merged away follows it to where it went; one that leads
   --  back to the group itself leaves it where it is. The group joined keeps
   --  its key, its files sorted.
   function Merge_Flagged
     (Groups : Group_Vectors.Vector; Verdicts : Gate.Verdict_Vectors.Vector;
      Edges  : Links.Edge_Vectors.Vector; B : Budget := (others => <>))
      return Group_Vectors.Vector;

   --  Test path to the key of the group it references most.
   package Path_To_Key is new Ada.Containers.Indefinite_Ordered_Maps
     (String, String);

   --  The groups with the test files added.
   --
   --  A test joins, in this order of preference: the group of its mirror,
   --  the file with the test's stem in the folder that is the test's own
   --  once each of Chains (`src/main/java`, `src/test/java`) is set aside
   --  (`m/src/test/java/a/FooTest.java` goes with `m/src/main/java/a/
   --  Foo.java`), when exactly one group holds such a file; the group of a
   --  file anywhere in the tree whose stem equals the test's stem without its
   --  test marker (`activity.test.ts` and `ActivityTest.java` go with
   --  `activity.ts` and `Activity.java`, and `tests/unit/src/a/x-tests.adb`
   --  with `src/a/x.adb`), the one whose folder shares the most leading `/`
   --  segments with the test's, ties to the smaller key, and with none
   --  sharing a segment only when a single group holds that stem; the group
   --  `Refs_Target` names for it, when that group exists; the group whose
   --  key, up to any `#stem`, shares the most leading `/` segments with the
   --  test's folder, at least one, ties to the smaller key. The tests with
   --  none of these are cut by their folders as `Cut` cuts sources, a flat
   --  group of them split by `Split_Flat` with no edges, and each of those
   --  groups joins the group with its key, or is added. Groups stay
   --  in key order, their files sorted.
   function Attach_Tests
     (Groups      : Group_Vectors.Vector; Tests : Text_Lists.Vector;
      Refs_Target : Path_To_Key.Map;
      Chains      : Text_Lists.Vector := Text_Lists.Vectors.Empty_Vector)
      return Group_Vectors.Vector;

   --  Folder with each of Chains, wherever it stands as whole segments,
   --  replaced by Mark: `m/src/test/java/a` is `m/*/a` with the chain
   --  `src/test/java` and the mark `*`.
   function Without_Chains
     (Folder : String; Chains : Text_Lists.Vector; Mark : String)
      return String;

   --  Whether groups hold every file exactly once.
   type Coverage is record
      --  Every file of `All_Files` is in exactly one group.
      Ok         : Boolean := True;
      --  The files of `All_Files` that no group holds, sorted.
      Uncovered  : Text_Lists.Vector;
      --  The files held more than once, across groups or within one,
      --  sorted and each listed once.
      Duplicated : Text_Lists.Vector;
   end record;

   --  Compares the files of Groups with All_Files.
   function Check_Coverage
     (Groups : Group_Vectors.Vector; All_Files : Text_Lists.Vector)
      return Coverage;

   --  The symbols other clusters reach a cluster by: over every edge in
   --  `Edges` whose `To` is `Key` and whose `From` is another cluster, the
   --  number of distinct `From` clusters that name each symbol. The top
   --  five by that number, ties by name. `Edges` should come from
   --  `Links.Compute` with `Symbols_Shown => 0`, so no symbol is cut first.
   function Entry_Symbols
     (Key : String; Edges : Links.Edge_Vectors.Vector)
      return Text_Lists.Vector;

   --  File path to a number of references.
   package Path_Counts is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Natural);

   --  How much other clusters use each file of the cluster `Key` through
   --  `Symbols`, each named once: for every symbol a file defines, the number
   --  of references to it in `Refs`, the refs index, from files that `Owner`,
   --  path to cluster key, puts in another cluster. A path `Owner` does not
   --  hold counts for nothing, and a file with no such reference is left out.
   --  Each symbol is looked up by bisection; the index is never read whole.
   function Outside_References
     (Refs    : in out Ports.Byte_Source.Source'Class;
      Key     :        String;
      Symbols :        Text_Lists.Vector;
      Owner   :        Path_To_Key.Map) return Path_Counts.Map;

   --  The clusters a cluster leans on: the `To` of the three heaviest edges
   --  in `Edges` from `Key` to another cluster, heaviest first, ties by key.
   --  Edges to the same `To` add up. `Edges` should come from
   --  `Links.Compute` with `Top => 0`, so no edge is cut first.
   function Related
     (Key : String; Edges : Links.Edge_Vectors.Vector)
      return Text_Lists.Vector;

end Synapse.Core.Clustering;
