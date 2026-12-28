with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Text_Lists;

--  A fragment: one piece of knowledge in a few lines, with where it comes
--  from and what wakes it.

package Synapse.Brain.Fragments is

   use Ada.Strings.Unbounded;

   --  What makes a fragment come up by itself: words in what the episode is
   --  doing, and the situation it is in.
   type Trigger is record
      --  "t-" and 8 hex digits.
      Id : Unbounded_String;

      --  All of them must occur. A term of several words means these words
      --  side by side.
      Terms : Core.Text_Lists.Vector;

      --  In any situation; when False only in State.
      Any   : Boolean   := True;
      State : Situation := Neither;

      --  Only in an episode of this one; "" is every origin.
      Origin : Unbounded_String;
   end record;

   --  Eight hex digits that stand for Text.
   function Short_Hash (Text : String) return String;

   --  The id of T as a trigger of the fragment Fragment_Id. It is made of
   --  what T says, so the same trigger always has the same one.
   function Id_For (T : Trigger; Fragment_Id : String) return String;

   --  Triggers in the order they were given.
   package Trigger_Vectors is new Ada.Containers.Vectors (Positive, Trigger);

   --  One piece of knowledge with what wakes it.
   type Fragment is record
      --  "f-" and 8 hex digits.
      Id : Unbounded_String;

      Text : Unbounded_String;

      --  What it was learned about, or General.
      Topic : Unbounded_String;

      --  It comes up nowhere but at its topic.
      Is_Private : Boolean := False;

      --  A locator, or "episode <origin>:<id>".
      Source : Unbounded_String;

      --  Of the source.
      Title : Unbounded_String;

      Triggers : Trigger_Vectors.Vector;

      --  The date it was tested, or "".
      Tested : Unbounded_String;

      --  The version it holds for, or "".
      Version : Unbounded_String;

      --  From text others wrote.
      Foreign : Boolean := False;

      --  From a dream: a pattern nobody has checked.
      Guess : Boolean := False;
   end record;

   --  Before the origin in the Source of what an episode wrote.
   Episode_Word : constant String := "episode ";

   --  The Source of what the episode Id of Origin wrote.
   function Episode_Source (Origin, Id : String) return String is
     (Episode_Word & Origin & ":" & Id);

   --  Whether Source names an episode and no item that can be opened. No
   --  locator begins like this and holds a colon.
   function Is_Episode (Source : String) return Boolean;

   --  What Episode_Source made Source of.
   procedure Take_Episode
     (Source : String; Origin, Id : out Unbounded_String)
   with Pre => Is_Episode (Source);

   --  The most bytes the text of a fragment has, unless its kind has a limit
   --  of its own.
   Max_Text : constant := 600;

   --  Why Text cannot be the text of a fragment, or "" when it can. It has to
   --  say something, in at most Limit bytes of plain text: UTF-8 without
   --  control characters other than line feeds and tabs. It must not hold a
   --  secret.
   function Why_Not
     (Text : String; Limit : Positive := Max_Text) return String;

end Synapse.Brain.Fragments;
