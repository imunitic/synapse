with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Brain.Base;
with Synapse.Brain.Certainties;
with Synapse.Brain.Entries;
with Synapse.Brain.Experiences;
with Synapse.Brain.Fragments;
with Synapse.Brain.Intentions;
with Synapse.Brain.Layers;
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

   --  What the brain is asked about.
   type Request is record
      --  What is going on, such as a question or an action with its result.
      Text : Unbounded_String;

      Topic : Unbounded_String;

      --  With "" nothing counts as shown before.
      Episode : Unbounded_String;

      Origin  : Unbounded_String;
      State   : Situation    := Neither;
   end record;

   --  What the brain says, and what goes into the record for it.
   type Answer is record
      --  What to say, or "" when nothing wakes.
      Text : Unbounded_String;

      --  A Fired for each trigger that brought up something in Text, and one
      --  without a trigger for a name or a link. At_Time is left to the
      --  caller.
      Fired : Entries.Entry_Vectors.Vector;
   end record;

   --  What a text says.
   type Heard is record
      --  In their order.
      Words : Core.Text_Lists.Vector;

      --  The same words, each once.
      Known : Core.Text_Lists.Set;
   end record;

   --  The words of Text, as triggers are compared with them.
   function Hear (Text : String) return Heard;

   --  Whether T wakes in the state and the origin of R by the text of H. The
   --  text in R does not count.
   function Fits
     (T : Fragments.Trigger; R : Request; H : Heard) return Boolean;

   --  Whether what is about Topic is at home at Here.
   function Is_Home (Topic, Here : Unbounded_String) return Boolean
   renames Certainties.Is_Home;

   --  Whether something about Topic may come up at Here at all.
   function May_Come_Up
     (Topic : Unbounded_String; Is_Private : Boolean; Here : Unbounded_String)
      return Boolean
   renames Certainties.May_Come_Up;

   --  Whether T, a trigger of something about Topic, can wake it at Here. The
   --  place is one more cue: elsewhere the words of T have to be clear by
   --  themselves, which are two that are not common, or one that looks like a
   --  name.
   function Reaches
     (T          : Fragments.Trigger;
      Topic      : Unbounded_String;
      Is_Private : Boolean;
      Here       : Unbounded_String) return Boolean;

   --  A list of fragments.
   package Fragment_Vectors is new
     Ada.Containers.Vectors
       (Positive, Fragments.Fragment, "=" => Fragments."=");

   --  A fragment that may be missing.
   package Fragment_Options is new Synapse.Core.Options (Fragments.Fragment);

   --  A fragment, or nothing.
   subtype Maybe_Fragment is Fragment_Options.Option;

   --  The intentions of exactly Here that are due on Today, a date as in
   --  `2026-01-31`, the last made first; with "" none is.
   function Due_At_Start
     (B : Base.Base; Here : Unbounded_String; Today : String)
      return Intentions.Intention_Vectors.Vector;

   --  What comes up at the start of an episode at Here: the pinned fragments
   --  of this topic, then those without one, each as a Line_Of, then where
   --  exactly this topic stands, as a Memory_Line, then what Due_At_Start
   --  gives, each as an Intention_Line however often it was shown, and last
   --  each of Missed, which the caller has deleted, as a Missed_Line. Each
   --  line begins with a line feed; "" for none.
   function At_Start
     (B      : Base.Base;
      Here   : Unbounded_String;
      Today  : String := "";
      Missed : Intentions.Intention_Vectors.Vector :=
        Intentions.Intention_Vectors.Empty_Vector) return String;

   --  At most Shown fragments, after them at most one experience and at most
   --  one intention, and last at most one line that points to a note.
   --
   --  A fragment wakes when one of its triggers fits and reaches the topic of
   --  R, and the episode was not shown it before. Those at home come first,
   --  then the one whose trigger helped most often for its firings, then the
   --  one further ahead in the list, where a pinned one is ahead of all.
   --
   --  When the episode was shown a fragment that this one is linked with, one
   --  telling word of a trigger for the state and the origin of R is enough,
   --  also away from its topic, where a private one still stays silent. No
   --  trigger counts that, and in the order it is like one that never fired.
   --
   --  An experience wakes in the same way, though never by a link, but not in
   --  the episode that wrote it last. The one that was changed last comes up.
   --  Where a topic stands is given at the start of an episode there, so it
   --  wakes only elsewhere; in an episode without a topic its name is enough.
   --
   --  An intention wakes as an experience does, whether it is due or not. One
   --  that is missed on Today, a date as in `2026-01-31`, stays silent; with
   --  "" none is.
   --
   --  The line is for an exact name, else for a leftover trigger, else for a
   --  title, and of each the one that comes first in the text. An exact name
   --  wakes everywhere, the others only at home. When a name
   --  fits several notes, the line gives the latest of them. A note that the
   --  episode was pointed to before, or that a fragment of this answer comes
   --  from, gets no line.
   function Look_Up
     (B     : Base.Base;
      R     : Request;
      Shown : Positive;
      Today : String := "") return Answer;

   --  The fragment that holds back the action in R, or none; of several the
   --  strongest. A pinned one that the action wakes holds it back once in an
   --  episode. Before something irreversible every other one does too, unless
   --  the episode was shown it already: what has to be checked first is said
   --  before and not with the result. A foreign one stops nothing, and a
   --  guess only when it is pinned. Without an episode there is none either,
   --  because nobody could tell later that it was stopped already.
   function Stopping (B : Base.Base; R : Request) return Maybe_Fragment;

   --  The intentions that hold back the command in R: those Due_At_Start gives
   --  for its topic whose command it runs, the last made first, that have not
   --  stopped the episode. One that the episode was shown counts too. Without
   --  an episode there is none. Runs says whether a command runs the one an
   --  intention names.
   function Stopping_Intentions
     (B     : Base.Base;
      R     : Request;
      Today : String;
      Runs  : not null access function
        (Command, Named : String) return Boolean)
      return Intentions.Intention_Vectors.Vector;

   --  What the layer K has on a question, best first, at most Limit: what
   --  may come up at Here and shares a word with Query. A word of a trigger
   --  counts twice. Common words do not count, and a word of fewer than four
   --  letters only when a trigger has it. The matter of an experience counts
   --  as a trigger. Of several that answer equally well those at home come
   --  first, then the experience that was changed or the intention that was
   --  made last. An intention that is missed on Today, a date as in
   --  `2026-01-31`, is left out; with "" none is.
   function Find
     (B           : Base.Base;
      Query, Here : String;
      Limit       : Positive;
      K           : Layers.Layer_Kind := Layers.Facts;
      Today       : String            := "")
      return Fragment_Vectors.Vector;

   --  The text of F as the episode of R gets it: with its topic when that is
   --  another one, then how sure it is unless it is sure, and with its further
   --  lines indented.
   function Statement
     (B : Base.Base; F : Fragments.Fragment; R : Request) return String;

   --  Where F comes from, or "" when its note is gone. A note that no nap has
   --  seen yet, or that has no id, is named by its locator.
   function Origin (B : Base.Base; F : Fragments.Fragment) return String;

   --  F as one entry of a list: its Statement, and in brackets its id and
   --  where it comes from.
   function Line_Of
     (B : Base.Base; F : Fragments.Fragment; R : Request) return String;

   --  What is said of E at Here: how sure it is, which names its day, then its
   --  matter and its text.
   function Memory_Statement
     (E     : Experiences.Experience;
      Here  : Unbounded_String;
      State : Situation := Neither) return String;

   --  E as one entry of a list: its Memory_Statement, and in brackets its id
   --  and the episode that wrote it last.
   function Memory_Line
     (E     : Experiences.Experience;
      Here  : Unbounded_String;
      State : Situation := Neither) return String;

   --  What is said of I at Here: how sure it is, which names the day it was
   --  made, then its matter, its text and its conditions.
   function Intention_Statement
     (I     : Intentions.Intention;
      Here  : Unbounded_String;
      State : Situation := Neither) return String;

   --  I as one entry of a list: its Intention_Statement, and in brackets its
   --  id and the episode that wrote it last.
   function Intention_Line
     (I     : Intentions.Intention;
      Here  : Unbounded_String;
      State : Situation := Neither) return String;

   --  I, which was missed and is gone, as one entry of a list: the day it was
   --  made, then its matter, its text and its conditions.
   function Missed_Line (I : Intentions.Intention) return String;

end Synapse.Brain.Lookups;
