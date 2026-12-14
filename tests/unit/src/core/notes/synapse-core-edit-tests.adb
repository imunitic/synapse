with AUnit.Assertions;

package body Synapse.Core.Edit.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);
   CR : constant Character := Character'Val (13);

   --  The note after an edit that worked, or a marker that says it did not.
   function Text_Of (O : Outcome) return String is
     (if O.Kind = Replaced then To_String (O.Text)
      else "FAILED: " & Status'Image (O.Kind));

   Note : constant String :=
     "---" & LF & "status: TODO" & LF & "---" & LF & "# Title" & LF & LF &
     "First line." & LF & "Second line." & LF;

   procedure One_Match_Is_Replaced_And_Every_Other_Byte_Kept
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert
        (Text_Of (Replace (Note, "First", "Opening", False)) =
         "---" & LF & "status: TODO" & LF & "---" & LF & "# Title" & LF & LF &
         "Opening line." & LF & "Second line." & LF,
         "only the match changes");
   end One_Match_Is_Replaced_And_Every_Other_Byte_Kept;

   procedure A_Match_Can_Span_Lines (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert
        (Text_Of
           (Replace (Note, "line." & LF & "Second", "and" & LF & "2nd",
            False)) =
         "---" & LF & "status: TODO" & LF & "---" & LF & "# Title" & LF & LF &
         "First and" & LF & "2nd line." & LF,
         "a match across a line break");
   end A_Match_Can_Span_Lines;

   procedure A_Match_Inside_Frontmatter_Is_Replaced
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert
        (Text_Of (Replace (Note, "status: TODO", "status: REVIEW", False)) =
         "---" & LF & "status: REVIEW" & LF & "---" & LF & "# Title" & LF &
         LF & "First line." & LF & "Second line." & LF,
         "frontmatter is not special");
   end A_Match_Inside_Frontmatter_Is_Replaced;

   procedure Empty_New_Text_Deletes_The_Match (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert
        (Text_Of (Replace (Note, "Second line." & LF, "", False)) =
         "---" & LF & "status: TODO" & LF & "---" & LF & "# Title" & LF & LF &
         "First line." & LF,
         "the match is gone");
   end Empty_New_Text_Deletes_The_Match;

   procedure No_Match_Fails (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert
        (Replace (Note, "Third", "x", False).Kind = No_Match, "no match");
   end No_Match_Fails;

   procedure Two_Matches_Give_Their_Line_Numbers
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      O : constant Outcome := Replace (Note, "line.", "x", False);
   begin
      Assert (O.Kind = Several_Matches, "several matches");
      Assert (Natural (O.Lines.Length) = 2, "two lines");
      Assert (O.Lines (1) = 6, "first match on line 6");
      Assert (O.Lines (2) = 7, "second match on line 7");
      Assert (Length (O.Text) = 0, "no text");
   end Two_Matches_Give_Their_Line_Numbers;

   procedure All_Matches_Replaces_Both (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert
        (Text_Of (Replace (Note, "line.", "row.", True)) =
         "---" & LF & "status: TODO" & LF & "---" & LF & "# Title" & LF & LF &
         "First row." & LF & "Second row." & LF,
         "both replaced");
      Assert
        (Text_Of (Replace ("aaa", "aa", "b", True)) = "ba",
         "non-overlapping, left to right");
   end All_Matches_Replaces_Both;

   procedure All_Matches_With_No_Match_Fails (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert
        (Replace (Note, "Third", "x", True).Kind = No_Match, "no match");
   end All_Matches_With_No_Match_Fails;

   procedure Empty_Old_Text_Is_Refused (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert
        (Replace (Note, "", "x", False).Kind = Empty_Old_Text, "one match");
      Assert
        (Replace (Note, "", "x", True).Kind = Empty_Old_Text, "all matches");
   end Empty_Old_Text_Is_Refused;

   procedure Crlf_Text_Is_Matched_Only_By_Crlf_Old_Text
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Text : constant String := "one" & CR & LF & "two" & CR & LF;
   begin
      Assert
        (Replace (Text, "one" & LF & "two", "x", False).Kind = No_Match,
         "LF old text does not match CRLF");
      Assert
        (Text_Of (Replace (Text, "one" & CR & LF & "two", "x", False)) =
         "x" & CR & LF,
         "CRLF old text matches");
   end Crlf_Text_Is_Matched_Only_By_Crlf_Old_Text;

   procedure Bounds_Of_The_Text_Do_Not_Matter (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Shifted : constant String (10 .. 17) := "ab" & LF & "cd" & LF & "ab";
      O       : constant Outcome := Replace (Shifted, "ab", "x", False);
   begin
      Assert (O.Kind = Several_Matches, "several");
      Assert (O.Lines (1) = 1 and then O.Lines (2) = 3, "lines 1 and 3");
      Assert
        (Text_Of (Replace (Shifted, "cd", "x", False)) =
         "ab" & LF & "x" & LF & "ab",
         "replaced");
   end Bounds_Of_The_Text_Do_Not_Matter;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Edit");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, One_Match_Is_Replaced_And_Every_Other_Byte_Kept'Access,
         "One match is replaced and every other byte kept");
      Register_Routine
        (T, A_Match_Can_Span_Lines'Access, "A match can span lines");
      Register_Routine
        (T, A_Match_Inside_Frontmatter_Is_Replaced'Access,
         "A match inside frontmatter is replaced");
      Register_Routine
        (T, Empty_New_Text_Deletes_The_Match'Access,
         "Empty new text deletes the match");
      Register_Routine (T, No_Match_Fails'Access, "No match fails");
      Register_Routine
        (T, Two_Matches_Give_Their_Line_Numbers'Access,
         "Two matches give their line numbers");
      Register_Routine
        (T, All_Matches_Replaces_Both'Access, "All matches replaces both");
      Register_Routine
        (T, All_Matches_With_No_Match_Fails'Access,
         "All matches with no match fails");
      Register_Routine
        (T, Empty_Old_Text_Is_Refused'Access, "Empty old text is refused");
      Register_Routine
        (T, Crlf_Text_Is_Matched_Only_By_Crlf_Old_Text'Access,
         "CRLF text is matched only by CRLF old text");
      Register_Routine
        (T, Bounds_Of_The_Text_Do_Not_Matter'Access,
         "Bounds of the text do not matter");
   end Register_Tests;

end Synapse.Core.Edit.Tests;
