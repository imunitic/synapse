with AUnit.Assertions;

with Synapse.Core.UTF8;

package body Synapse.Brain.Texts.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  Expects Expected as the first sentences of Text. Text is a slice that
   --  does not begin at 1.
   procedure Check
     (Text, Expected, What : String; Most : Positive := 600)
   is
      Longer : constant String := "xx" & Text;
      Actual : constant String :=
        First_Sentences (Longer (Longer'First + 2 .. Longer'Last), Most);
   begin
      Assert (Actual = Expected, What & ": " & Actual);
   end Check;

   procedure Whole_Sentences_Are_Taken (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check ("One is here.", "One is here.", "one");
      Check ("One. Two! Three? Four", "One. Two! Three?", "several");
      Check ("One." & LF & "Two." & LF, "One." & LF & "Two.", "line feeds");
      Check ("Wait ... what? Yes.", "Wait ... what? Yes.", "three dots");
      Check ("It says stop. and goes on", "", "a small letter follows");
      Check ("No end", "", "no end");
      Check ("", "", "nothing");
   end Whole_Sentences_Are_Taken;

   procedure The_Limit_Cuts_Between_Sentences
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Check ("One. Two. Three.", "One. Two.", "in the middle", Most => 12);
      Check ("One. Two. Three.", "One. Two.", "just enough", Most => 9);
      Check ("One. Two. Three.", "One.", "one byte less", Most => 8);
      Check ("The first is long. Two.", "", "too long", Most => 10);
      Check ("(One.) Two.", "", "the bracket counts", Most => 5);
   end The_Limit_Cuts_Between_Sentences;

   procedure Not_Every_Dot_Ends_A_Sentence (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check ("Use one, e.g. Hurl. Then", "Use one, e.g. Hurl.", "e.g.");
      Check ("Take (z.B. Hurl) now", "", "after a bracket");
      Check ("Do 1. This", "", "a number");
      Check ("It is 1. ", "It is 1.", "a number at the end");
      Check ("Use hurl, e.g.", "Use hurl, e.g.", "e.g. at the end");
      Check
        ("Set it in synapse.conf first. Then go",
         "Set it in synapse.conf first.", "a file name");
      Check ("It is in synapse.conf. Go", "It is in synapse.conf.",
             "a file name at the end of a sentence");
   end Not_Every_Dot_Ends_A_Sentence;

   procedure Closing_Marks_Belong_To_It (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      --  A right double quotation mark, and a right guillemet.
      Curly     : constant String := Core.UTF8.Encode (16#201D#);
      Guillemet : constant String := Core.UTF8.Encode (16#00BB#);

      --  A dash, which closes nothing.
      Dash      : constant String := Core.UTF8.Encode (16#2014#);
   begin
      Check ("He said ""go."" Then", "He said ""go.""", "a quote");
      Check ("**Do it.** Then", "**Do it.**", "asterisks");
      Check ("(Run `it.`) Then", "(Run `it.`)", "several");
      Check ("Go." & Curly & " Then", "Go." & Curly, "a curly quote");
      Check ("Go." & Curly & " Then", "", "it is not cut", Most => 5);
      Check ("Go." & Guillemet & " Then", "Go." & Guillemet, "a guillemet");
      Check ("Go." & Dash & " Then", "", "a dash is no closing mark");
   end Closing_Marks_Belong_To_It;

   procedure Letters_Outside_ASCII (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      --  A small and a capital c with a caron.
      Small   : constant String := Core.UTF8.Encode (16#010D#);
      Capital : constant String := Core.UTF8.Encode (16#010C#);
   begin
      Check
        ("Re" & Small & ". " & Capital & "ekaj. x", "Re" & Small & ".",
         "in words");
      Check ("Ma" & Small & ". " & Capital & ". Go", "Ma" & Small & ".",
             "a single letter with a dot");
   end Letters_Outside_ASCII;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Texts");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Whole_Sentences_Are_Taken'Access, "Whole sentences are taken");
      Register_Routine
        (T, The_Limit_Cuts_Between_Sentences'Access,
         "The limit cuts between sentences");
      Register_Routine
        (T, Not_Every_Dot_Ends_A_Sentence'Access,
         "Not every dot ends a sentence");
      Register_Routine
        (T, Closing_Marks_Belong_To_It'Access,
         "Closing marks belong to the sentence");
      Register_Routine
        (T, Letters_Outside_ASCII'Access, "Letters outside ASCII");
   end Register_Tests;

end Synapse.Brain.Texts.Tests;
