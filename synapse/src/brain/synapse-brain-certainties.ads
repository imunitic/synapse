with Ada.Strings.Unbounded;

with Synapse.Brain.Base;
with Synapse.Brain.Experiences;
with Synapse.Brain.Fragments;
with Synapse.Brain.Intentions;

--  How far a memory can be trusted. It is worked out from what the base
--  holds each time it is asked for. Nobody states it, and it is never stored.

package Synapse.Brain.Certainties is

   use Ada.Strings.Unbounded;

   --  What one can do with a memory: not build on it, look it up first, or
   --  go on. The lowest that applies counts.
   type Level is (Guess, Check_First, Sure);

   --  What is said about how far one memory can be trusted.
   type Certainty is record
      --  A pinned fragment is a rule and has no level. Its severity says what
      --  it asks for. Level does not count then, and Severity only then.
      Is_Rule  : Boolean := False;
      Severity : Synapse.Brain.Severity := Warn;

      Level : Certainties.Level := Sure;

      --  Why, in a few words on one line, or "" when Sure. For a rule only
      --  what contradicts it.
      Why   : Unbounded_String;
   end record;

   --  So many episodes other than the one that made a fragment have to use
   --  it before it is sure without a note.
   Uses_To_Be_Sure : constant := 2;

   --  Whether what is about Topic is at home in an episode at Here.
   function Is_Home (Topic, Here : Unbounded_String) return Boolean is
     (Topic = General or else Topic = Here);

   --  Whether something about Topic may come up at Here at all.
   function May_Come_Up
     (Topic : Unbounded_String; Is_Private : Boolean; Here : Unbounded_String)
      return Boolean is
     (Is_Home (Topic, Here) or else not Is_Private);

   --  How sure F is for an episode at Here, in the situation State. Text is
   --  what is going on, for the version it names.
   function Of_Fragment
     (B     : Base.Base;
      F     : Fragments.Fragment;
      Text  : String;
      Here  : Unbounded_String;
      State : Situation) return Certainty;

   --  An experience is never Sure. Why says what it is and of which day.
   function Of_Experience
     (E : Experiences.Experience; State : Situation) return Certainty;

   --  As an experience, an intention is never Sure. Why names the day it was
   --  made.
   function Of_Intention
     (I : Intentions.Intention; State : Situation) return Certainty;

   --  What stands before the text: "", "Check first (<why>): " or
   --  "A guess (<why>): ". For a rule "Take care: " with Warn and "A rule,
   --  ask before you break it: " with Ask, and with a contradiction
   --  "Take care (<why>): " and "A rule, ask before you break it (<why>): ".
   function Mark (C : Certainty) return String;

end Synapse.Brain.Certainties;
