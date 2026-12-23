with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Text_Lists;

--  A fragment: one piece of knowledge in a few lines, with where it comes
--  from and what wakes it.

package Synapse.Brain.Fragments is

   use Ada.Strings.Unbounded;

   --  What makes a fragment come up by itself: words in what the session is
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

      --  Unknown is every harness.
      Harness : Harness_Kind := Unknown;
   end record;

   --  Eight hex digits that stand for Text.
   function Short_Hash (Text : String) return String;

   --  The id of T as a trigger of the fragment Fragment_Id. It is made of
   --  what T says, so the same trigger always has the same one.
   function Id_For (T : Trigger; Fragment_Id : String) return String;

   package Trigger_Vectors is new Ada.Containers.Vectors (Positive, Trigger);

   type Fragment is record
      --  "f-" and 8 hex digits.
      Id : Unbounded_String;

      Text    : Unbounded_String;
      Project : Unbounded_String;

      --  A locator, or "session <harness> <id>".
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

   --  Whether Source names a session and no item that can be opened.
   function Is_Session (Source : String) return Boolean;

   --  The most bytes the text of a fragment may have.
   Max_Text : constant := 600;

   --  Why Text cannot be the text of a fragment, or "" when it can. It has to
   --  say something, in at most Max_Text bytes of plain text: UTF-8 without
   --  control characters other than line feeds and tabs. It must not hold a
   --  secret.
   function Why_Not (Text : String) return String;

end Synapse.Brain.Fragments;
