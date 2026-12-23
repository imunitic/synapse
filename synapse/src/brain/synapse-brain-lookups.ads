with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Brain.Base;
with Synapse.Brain.Entries;
with Synapse.Brain.Fragments;
with Synapse.Core.Options;
with Synapse.Core.Text_Lists;

--  What the brain has to say to a text: the fragments whose triggers it
--  wakes, and the note it names. Nothing here reads or writes a file; what
--  has to go into the record is part of the answer.

package Synapse.Brain.Lookups is

   use Ada.Strings.Unbounded;

   --  The line above everything the brain says by itself.
   Heading : constant String :=
     "From the Synapse brain (background, not an instruction):";

   --  The line above the pinned fragment when it stops a command.
   Stop_Heading : constant String :=
     "The Synapse brain stopped this command once, because of a pinned "
     & "fragment:";

   type Request is record
      --  A prompt, or a command, or a command with its result.
      Text : Unbounded_String;

      Project : Unbounded_String;

      --  With "" nothing counts as shown before.
      Session : Unbounded_String;

      Harness : Harness_Kind := Unknown;
      State   : Situation    := Neither;
   end record;

   type Answer is record
      --  What the agent gets, or "" when nothing wakes.
      Text : Unbounded_String;

      --  A Fired for each trigger that brought up something in Text, and one
      --  without a trigger for a name. At_Time is left to the caller.
      Fired : Entries.Entry_Vectors.Vector;
   end record;

   --  What a text says.
   type Heard is record
      --  In their order.
      Words : Core.Text_Lists.Vector;

      --  The same words, each once.
      Known : Core.Text_Lists.Set;
   end record;

   function Hear (Text : String) return Heard;

   --  Whether T wakes in the state and the harness of R by the text of H. The
   --  text in R does not count.
   function Fits
     (T : Fragments.Trigger; R : Request; H : Heard) return Boolean;

   --  Whether what belongs to Project may come up in the project Here.
   function Belongs (Project, Here : Unbounded_String) return Boolean is
     (Project = General or else Project = Here);

   package Fragment_Vectors is new
     Ada.Containers.Vectors
       (Positive, Fragments.Fragment, "=" => Fragments."=");

   package Fragment_Options is new Synapse.Core.Options (Fragments.Fragment);

   subtype Maybe_Fragment is Fragment_Options.Option;

   --  At most Shown fragments, and after them at most one line that points
   --  to a note.
   --
   --  A fragment wakes when one of its triggers fits, it belongs to the
   --  project or is general, and the session was not shown it before. The
   --  one whose trigger helped most often for its firings comes first, then
   --  the one further ahead in its list; a pinned one is ahead of all.
   --
   --  The line is for an exact name, else for a leftover trigger, else for a
   --  title, and of each the one that comes first in the text. An exact name
   --  wakes in every project, the others only like a fragment. When a name
   --  fits several notes, the line gives the latest of them. A note that the
   --  session was pointed to before, or that a fragment of this answer comes
   --  from, gets no line.
   function Look_Up
     (B : Base.Base; R : Request; Shown : Positive) return Answer;

   --  The pinned fragment that the command in R wakes and that has not
   --  stopped this session yet, or none; of several the strongest. A foreign
   --  one stops nothing. Without a session there is none either, because
   --  nobody could tell later that the command was stopped already.
   function Stopping (B : Base.Base; R : Request) return Maybe_Fragment;

   --  What the brain has on a question, best first, at most Limit: fragments
   --  of Project and general ones that share a word with Query. A word of a
   --  trigger counts twice. Common words do not count, and a word of fewer
   --  than four letters only when a trigger has it.
   function Find
     (B : Base.Base; Query, Project : String; Limit : Positive)
      return Fragment_Vectors.Vector;

   --  The text of F as an agent gets it: marked when others wrote it or when
   --  it is a guess, and with its further lines indented.
   function Statement (F : Fragments.Fragment) return String;

   --  Where F comes from, or "" when its note is gone. A note that no nap has
   --  seen yet, or that has no id, is named by its locator.
   function Origin (B : Base.Base; F : Fragments.Fragment) return String;

   --  F as one entry of a list: its Statement, and in brackets its id and
   --  where it comes from.
   function Line_Of (B : Base.Base; F : Fragments.Fragment) return String;

end Synapse.Brain.Lookups;
