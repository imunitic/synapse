with Ada.Strings.Unbounded;

with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Working_Trees;

--  Working trees that are told what to answer: the snapshots and the HEADs in
--  order, and the one patch and list of files every comparison gives. It
--  records what it was asked.

package Synapse.Pipeline.Fake_Working_Trees is

   --  Working trees with scripted answers.
   type Fake_Working_Trees is limited new Working_Trees.Working_Tree
   with record
      --  Handed out one to each snapshot asked for; a snapshot past the last
      --  finds no repository.
      Snapshots  : Synapse.Core.Text_Lists.Vector;
      Taken      : Natural := 0;

      --  What a comparison answers when Patch_Known; nothing otherwise.
      Patch       : Ada.Strings.Unbounded.Unbounded_String;
      Patch_Known : Boolean := False;

      --  What snapshots were asked for: the directory and the name of each.
      Directories : Synapse.Core.Text_Lists.Vector;
      Names       : Synapse.Core.Text_Lists.Vector;

      --  What comparisons were asked for, each as `before..after`.
      Compared    : Synapse.Core.Text_Lists.Vector;

      --  Handed out one to each HEAD asked for; one asked for past the last
      --  gets nothing.
      Heads            : Synapse.Core.Text_Lists.Vector;
      Heads_Taken      : Natural := 0;

      --  The directory of each HEAD asked for.
      Head_Directories : Synapse.Core.Text_Lists.Vector;

      --  What a list of changed files answers when Files_Known; nothing
      --  otherwise.
      Files       : Ada.Strings.Unbounded.Unbounded_String;
      Files_Known : Boolean := False;

      --  What lists of changed files were asked for, each as `before..after`.
      Listed      : Synapse.Core.Text_Lists.Vector;
   end record;

   --  The next of the scripted snapshots.
   overriding
   function Snapshot
     (T : in out Fake_Working_Trees; Directory, Name : String)
      return Working_Trees.Maybe_Text;

   --  The scripted patch.
   overriding
   function Changes
     (T : in out Fake_Working_Trees; Directory, Before, After : String)
      return Working_Trees.Maybe_Text;

   --  The next of the scripted HEADs.
   overriding
   function Head
     (T : in out Fake_Working_Trees; Directory : String)
      return Working_Trees.Maybe_Text;

   --  The scripted list of changed files.
   overriding
   function Changed_Files
     (T : in out Fake_Working_Trees; Directory, Before, After : String)
      return Working_Trees.Maybe_Text;

end Synapse.Pipeline.Fake_Working_Trees;
