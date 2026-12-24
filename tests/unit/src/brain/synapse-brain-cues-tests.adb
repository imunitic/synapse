with Ada.Strings.Unbounded;

with AUnit.Assertions;

package body Synapse.Brain.Cues.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  The words, each followed by a line feed.
   function Joined (Text : String) return String is
      Result : Unbounded_String;
   begin
      for Word of Words_Of (Text) loop
         Append (Result, Word & LF);
      end loop;
      return To_String (Result);
   end Joined;

   procedure Check (Text, Expected : String) is
   begin
      Assert (Joined (Text) = Expected, "got: " & Joined (Text));
   end Check;

   procedure A_Text_Is_Split (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check ("", "");
      Check (" ... ", "");
      Check
        ("a" & LF & "b;c|d&e<f>g,h=i",
         "a" & LF & "b" & LF & "c" & LF & "d" & LF & "e" & LF & "f" & LF
         & "g" & LF & "h" & LF & "i" & LF);
      Check
        ("Run `hurl` (""twice""), [then] {stop}!",
         "run" & LF & "hurl" & LF & "twice" & LF & "then" & LF & "stop" & LF);
      Check ("Really?! Yes: v1.2.", "really" & LF & "yes" & LF & "v1.2" & LF);
      Check
        ("vault-read a_b src/x.adb me@host .gitignore --force",
         "vault-read" & LF & "a_b" & LF & "src/x.adb" & LF & "me@host" & LF
         & ".gitignore" & LF & "--force" & LF);
      --  A capital C with an acute accent.
      Check
        (Character'Val (16#C4#) & Character'Val (16#86#) & "UK",
         Character'Val (16#C4#) & Character'Val (16#87#) & "uk" & LF);
   end A_Text_Is_Split;

   procedure The_Middle_Of_A_Long_Text (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Head : constant := 64 * 1024;
      Tail : constant := 16 * 1024;
      Text : String (11 .. 10 + Head + 100 + Tail) := [others => ' '];

      --  The first character after the head, and the first of the tail.
      Cut  : constant Positive := Text'First + Head;
      Back : constant Positive := Text'Last - Tail + 1;
   begin
      Text (Text'First .. Text'First + 4) := "first";
      Text (Cut - 5 .. Cut - 1) := "whole";
      Text (Cut + 10 .. Cut + 15) := "middle";
      Text (Back .. Back + 3) := "back";
      Text (Text'Last - 3 .. Text'Last) := "last";
      Check
        (Text, "first" & LF & "whole" & LF & "back" & LF & "last" & LF);

      Text (Cut) := 'x';
      Text (Back - 1) := 'x';
      Check (Text, "first" & LF & "last" & LF);

      Check ([1 .. 100_000 => 'x'], "");
   end The_Middle_Of_A_Long_Text;

   procedure A_Word_That_Looks_Like_A_Name (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      for Word of
        Core.Text_Lists.Vector'
          (Words_Of ("abc-73 utf8 vault-read a_b src/x x.adb me@host ~/x"))
      loop
         Assert (Is_Marked (To_String (Word)), To_String (Word));
      end loop;
      for Word of
        Core.Text_Lists.Vector'(Words_Of ("read 2026 - -- --force x- /tmp"))
      loop
         Assert (not Is_Marked (To_String (Word)), To_String (Word));
      end loop;
      Assert (not Is_Marked (""), "nothing");
   end A_Word_That_Looks_Like_A_Name;

   procedure A_Term_In_A_Text (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      function Has (Text, Term : String) return Boolean is
        (Occurs (Term, Words_Of (Text)));
   begin
      Assert (Has ("run synapse read now", "synapse read"), "side by side");
      Assert (Has ("now Synapse ""read""", "SYNAPSE read"), "quoted, at end");
      Assert (Has ("git git push", "git push"), "a false start");
      Assert (not Has ("synapse vault-read x", "synapse read"), "vault-read");
      Assert (not Has ("synapse can read", "synapse read"), "apart");
      Assert (not Has ("read synapse", "synapse read"), "other order");
      Assert (not Has ("synapse", "synapse read"), "text ends");
      Assert (Has ("a vault-read b", "vault-read"), "one word");
      Assert (not Has ("a vault-read b", "read"), "part of a word");
      Assert (not Has ("a b", " . "), "a term without a word");
      Assert (not Has ("", "a"), "a text without a word");
   end A_Term_In_A_Text;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Cues");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, A_Text_Is_Split'Access, "A text is split");
      Register_Routine
        (T, The_Middle_Of_A_Long_Text'Access,
         "The middle of a long text does not count");
      Register_Routine
        (T, A_Word_That_Looks_Like_A_Name'Access,
         "A word that looks like a name");
      Register_Routine (T, A_Term_In_A_Text'Access, "A term in a text");
   end Register_Tests;

end Synapse.Brain.Cues.Tests;
