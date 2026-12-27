with Synapse.Core.Optional_Text;

--  Looking at the changes made in a working tree, so that a run can keep what
--  each session changed. Implementations are Git_Working_Trees, which asks
--  git, and Fake_Working_Trees, for tests.

package Synapse.Pipeline.Working_Trees is

   --  A text, or nothing when it cannot be had.
   subtype Maybe_Text is Synapse.Core.Optional_Text.Option;

   --  The port to the working trees sessions change.
   type Working_Tree is limited interface;

   --  A snapshot of the working tree of Directory, which is empty for where
   --  the program is: the id of the tree object it is made into, or nothing
   --  when Directory is not in a git repository or git cannot be run. Name,
   --  a plain name, tells this snapshot from the others of the run. Nothing
   --  is committed, staged or stashed: the repository is left as it was, but
   --  for the objects the snapshot is made of.
   function Snapshot
     (T : in out Working_Tree; Directory, Name : String) return Maybe_Text
   is abstract;

   --  What changed between two snapshots of Directory, as `git diff` prints
   --  it, or nothing when it cannot be had. An empty text is no change.
   function Changes
     (T : in out Working_Tree; Directory, Before, After : String)
      return Maybe_Text
   is abstract;

   --  What HEAD of the repository of Directory is: the branch it is on, if
   --  any, and the commit, if any, in words a person can read. Nothing when
   --  git cannot say. The repository is not changed.
   function Head
     (T : in out Working_Tree; Directory : String) return Maybe_Text
   is abstract;

   --  The paths that differ between two snapshots of Directory, one to a line
   --  with no line break after the last, or nothing when they cannot be had.
   --  A renamed file is named by both its paths. An empty text is no change.
   --  The repository is not changed.
   function Changed_Files
     (T : in out Working_Tree; Directory, Before, After : String)
      return Maybe_Text
   is abstract;

end Synapse.Pipeline.Working_Trees;
