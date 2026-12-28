with Ada.Strings.Unbounded;

with Synapse.Core.Code_Index;
with Synapse.Core.Options;

--  Where a namespace's code index lives: one JSON file in its work
--  directory, derived and never in the vault, beside the two locks that keep
--  a refresh and a description run from overlapping with themselves.

package Synapse.Adapters.Code_Index_Store is

   use Ada.Strings.Unbounded;

   --  A lock older than this is taken to be abandoned by a process that
   --  died. Both holders renew their lock after each step (a refresh after
   --  each phase, a description run after each cluster, which is at most
   --  the 300 seconds of one model call and the wait for the refresh lock),
   --  so only a step longer than this loses it.
   Lock_Stale_After : constant Duration := 600.0;

   --  `<work>/_code_index.json`.
   function Path (Work_Dir : String) return String;

   --  `<work>/_code_index.lock`, the Dir_Lock a refresh holds.
   function Refresh_Lock (Work_Dir : String) return String;

   --  `<work>/_code_index.describe.lock`, the Dir_Lock a description run
   --  holds.
   function Describe_Lock (Work_Dir : String) return String;

   --  An index, or none.
   package Maybe_Indexes is new Synapse.Core.Options
     (Core.Code_Index.Index);

   --  What reading a work directory's index gave.
   type Read_Outcome is record
      Index : Maybe_Indexes.Option;
      --  Why a file that is there gave no index; "" when it was read or
      --  there is none.
      Why   : Unbounded_String;
   end record;

   --  The index in Work_Dir. A missing file is none and not an error; one
   --  that cannot be read or is not a version-2 index is none too, with Why
   --  saying what was wrong: the next refresh rewrites it.
   function Read (Work_Dir : String) return Read_Outcome;

   --  Writes the index through Atomic_File, so a reader sees the old file
   --  or the new one whole, and then its stamp. Built is the build time
   --  (`YYYY-MM-DD HH:MM`, as `synapse now --built-at` prints it); it goes
   --  into the stamp only, so an unchanged index keeps the same bytes.
   --  Exceptions of the file system are raised.
   procedure Write
     (Work_Dir : String; Index : Core.Code_Index.Index; Built : String);

   --  `<work>/_code_index.head`: six lines, one value a line: the branch,
   --  the commit, the checkout root, the build time, the number of clusters
   --  and the number of areas of the index beside it. A check on every
   --  prompt and `index list` read these few bytes and not an index of
   --  megabytes. Written after the index, so a stamp never names an index
   --  that is not there yet.
   function Stamp_Path (Work_Dir : String) return String;

   --  What the stamp beside an index says about it.
   type Stamp is record
      Found                     : Boolean := False;
      Branch, Head, Root, Built : Unbounded_String;
      Clusters, Areas           : Natural := 0;
   end record;

   --  The stamp in Work_Dir; not Found when there is none, or it is not
   --  exactly six lines whose last two are decimal numbers, as for the
   --  two-line stamp an older version wrote.
   function Read_Stamp (Work_Dir : String) return Stamp;

end Synapse.Adapters.Code_Index_Store;
