with AUnit.Assertions;

with Synapse.Core.Prose;

package body Synapse.Core.Note_Blocks.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);
   CR : constant Character := Character'Val (13);

   --  A note body with a block of every kind; its first line is line 7 of
   --  the note file.
   Sample : constant String :=
     "# Title" & LF                                         --  7
     & "> Compiled task: [[tasks/Other note.md]]" & LF      --  8
     & LF                                                   --  9
     & "## Status" & LF                                     --  10
     & "Ready" & LF                                         --  11
     & LF                                                   --  12
     & "## Approach" & LF                                   --  13
     & "A paragraph with [[Linked]] and" & LF               --  14
     & "a second line [[Linked]]." & LF                     --  15
     & LF                                                   --  16
     & "### Alternatives considered" & LF                   --  17
     & "- item one" & LF                                    --  18
     & "  continued here" & LF                              --  19
     & LF                                                   --  20
     & "  after a blank" & LF                               --  21
     & "  - [x] nested task" & LF                           --  22
     & "* [ ] open task" & LF                               --  23
     & "2. ordered" & LF                                    --  24
     & "| a | b |" & LF                                     --  25
     & "```ada" & LF                                        --  26
     & "code one" & LF                                      --  27
     & LF                                                   --  28
     & "code two" & LF                                      --  29
     & "```" & LF                                           --  30
     & "    indented, no block" & LF                        --  31
     & "## References" & LF                                 --  32
     & "- [[Linked]]" & LF                                  --  33
     & "- [[Other note#Part|alias]]" & LF;                  --  34

   function Str (V : JSON.Value; Key : String) return String
   is (JSON.As_String (JSON.Member_Value (V, Key)));

   function Int (V : JSON.Value; Key : String) return Long_Long_Integer
   is (JSON.As_Integer (JSON.Member_Value (V, Key)));

   function Links (V : JSON.Value) return String
   is (JSON.To_String (JSON.Member_Value (V, "links")));

   procedure Expect
     (Blocks  : JSON.Value;
      Index   : Positive;
      Kind    : String;
      Text    : String;
      Line    : Long_Long_Integer;
      Lines   : Long_Long_Integer;
      Section : String;
      Words   : Long_Long_Integer;
      Linked  : String := "[]")
   is
      B     : constant JSON.Value := JSON.Element (Blocks, Index);
      Where : constant String := "block" & Index'Image & " ";
   begin
      Assert (Str (B, "kind") = Kind, Where & "kind " & Str (B, "kind"));
      Assert (Str (B, "text") = Text,
              Where & "text '" & Str (B, "text") & "'");
      Assert (Int (B, "line") = Line, Where & "line" & Int (B, "line")'Image);
      Assert (Int (B, "lines") = Lines,
              Where & "lines" & Int (B, "lines")'Image);
      Assert (Str (B, "section") = Section,
              Where & "section '" & Str (B, "section") & "'");
      Assert (Int (B, "words") = Words,
              Where & "words" & Int (B, "words")'Image);
      Assert (Links (B) = Linked, Where & "links " & Links (B));
      Assert (JSON.Has_Member (B, "depth")
              = (Kind in "list_item" | "task_item"),
              Where & "depth only on items");
      Assert (JSON.Has_Member (B, "checked") = (Kind = "task_item"),
              Where & "checked only on task items");
   end Expect;

   procedure Every_Block_Kind_Is_Read (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Blocks : constant JSON.Value := Blocks_JSON (Sample, 7);
      Alt    : constant String := "Approach::Alternatives considered";
   begin
      Assert (JSON.Length (Blocks) = 16,
              "block count" & JSON.Length (Blocks)'Image);
      Expect (Blocks, 1, "heading", "Title", 7, 1, "", 1);
      Expect (Blocks, 2, "quote", "Compiled task: [[tasks/Other note.md]]",
              8, 1, "", 4, "[""Other note""]");
      Expect (Blocks, 3, "heading", "Status", 10, 1, "Status", 1);
      Expect (Blocks, 4, "paragraph", "Ready", 11, 1, "Status", 1);
      Expect (Blocks, 5, "heading", "Approach", 13, 1, "Approach", 1);
      Expect (Blocks, 6, "paragraph",
              "A paragraph with [[Linked]] and a second line [[Linked]].",
              14, 2, "Approach", 9, "[""Linked""]");
      Expect (Blocks, 7, "heading", "Alternatives considered", 17, 1, Alt, 2);
      Expect (Blocks, 8, "list_item", "item one continued here after a blank",
              18, 4, Alt, 7);
      Expect (Blocks, 9, "task_item", "nested task", 22, 1, Alt, 2);
      Expect (Blocks, 10, "task_item", "open task", 23, 1, Alt, 2);
      Expect (Blocks, 11, "list_item", "ordered", 24, 1, Alt, 1);
      Expect (Blocks, 12, "table_row", "| a | b |", 25, 1, Alt, 5);
      Expect (Blocks, 13, "code", "code one" & LF & LF & "code two",
              26, 5, Alt, 4);
      Expect (Blocks, 14, "heading", "References", 32, 1, "References", 1);
      Expect (Blocks, 15, "list_item", "[[Linked]]", 33, 1, "References", 1,
              "[""Linked""]");
      Expect (Blocks, 16, "list_item", "[[Other note#Part|alias]]", 34, 1,
              "References", 2, "[""Other note""]");

      Assert (Int (JSON.Element (Blocks, 8), "depth") = 0, "depth 0");
      Assert (Int (JSON.Element (Blocks, 9), "depth") = 1, "depth 1");
      Assert (JSON.As_Boolean
                (JSON.Member_Value (JSON.Element (Blocks, 9), "checked")),
              "[x] is checked");
      Assert (not JSON.As_Boolean
                    (JSON.Member_Value (JSON.Element (Blocks, 10), "checked")),
              "[ ] is not checked");
      Assert (Int (JSON.Element (Blocks_JSON ("" & Character'Val (9)
                                              & Character'Val (9) & "- deep",
                                              1), 1),
                   "depth") = 2,
              "a tab is one level");
   end Every_Block_Kind_Is_Read;

   procedure Sections_Are_Named_By_Their_Path (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Sections : constant JSON.Value := Sections_JSON (Sample, 7);
      Alt      : constant String := "Approach::Alternatives considered";
   begin
      Assert (JSON.Length (Sections) = 4,
              "section count" & JSON.Length (Sections)'Image);
      Assert (not JSON.Has_Member (Sections, "Title")
              and then not JSON.Has_Member (Sections, ""),
              "the H1 is no section");
      Assert (JSON.Has_Member (Sections, Alt), "nested path");
      declare
         Status   : constant JSON.Value :=
           JSON.Member_Value (Sections, "Status");
         Approach : constant JSON.Value :=
           JSON.Member_Value (Sections, "Approach");
         Refs   : constant JSON.Value :=
           JSON.Member_Value (Sections, "References");
      begin
         Assert (Str (Status, "text") = "Ready", "Status text");
         Assert (Int (Status, "line") = 10, "Status line");
         Assert (Int (Status, "words") = 1, "Status words");
         Assert (Str (Approach, "text") = "A paragraph with [[Linked]] and"
                 & LF & "a second line [[Linked]].",
                 "Approach stops at the next heading of any level: '"
                 & Str (Approach, "text") & "'");
         Assert (Links (Approach) = "[""Linked""]", "Approach links");
         Assert (Links (Refs) = "[""Linked"",""Other note""]",
                 "References links " & Links (Refs));
      end;
   end Sections_Are_Named_By_Their_Path;

   procedure A_Design_Notes_Status_Is_Its_Text (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Design : constant String :=
        LF & "# A design" & CR & LF
        & "> Compiled task: [[A design implementation]]" & CR & LF
        & CR & LF & CR & LF
        & "## Status" & CR & LF & "Ready  " & CR & LF & CR & LF
        & "## Problem" & CR & LF & "Text." & CR & LF
        & "## Status" & CR & LF & "Discussing" & CR & LF;
      Sections : constant JSON.Value := Sections_JSON (Design, 10);
      Status   : constant JSON.Value :=
        JSON.Member_Value (Sections, "Status");
   begin
      Assert (Str (Status, "text") = "Ready",
              "trimmed: '" & Str (Status, "text") & "'");
      Assert (Int (Status, "line") = 15, "the first Status is kept");
      Assert (JSON.Length (Sections) = 2, "two paths");
   end A_Design_Notes_Status_Is_Its_Text;

   procedure A_Code_Block_Has_No_Links (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Blocks : constant JSON.Value :=
        Blocks_JSON
          ("```" & LF & "[[X]]" & LF & "```" & LF & "a `[[Y]]` [[Z]]" & LF, 1);
   begin
      Expect (Blocks, 1, "code", "[[X]]", 1, 3, "", 1);
      Expect (Blocks, 2, "paragraph", "a `[[Y]]` [[Z]]", 4, 1, "", 3,
              "[""Z""]");
   end A_Code_Block_Has_No_Links;

   --  Texts of paragraphs, fences and the lines that end a paragraph.
   type Text_Access is access constant String;
   type Text_List is array (Positive range <>) of Text_Access;

   T1  : aliased constant String :=
     "This is a sentence that got" & LF & "hard-wrapped across two lines."
     & LF;
   T2  : aliased constant String := "One continuous line." & LF;
   T3  : aliased constant String := "One." & LF & LF & "Two." & LF;
   T4  : aliased constant String := "";
   T5  : aliased constant String := "one";
   T6  : aliased constant String := "a" & LF & "b";
   T7  : aliased constant String := "a" & CR & LF & "b" & CR & LF;
   T8  : aliased constant String := "a" & LF & "b" & LF & "c" & LF;
   T9  : aliased constant String := "a" & LF & "# h" & LF & "b" & LF;
   T10 : aliased constant String := "a" & LF & "> q" & LF & "b" & LF;
   T11 : aliased constant String := "# h" & LF & "a" & LF & "b" & LF;
   T12 : aliased constant String :=
     "| a | b |" & LF & "| c | d |" & LF & LF
     & "- item one" & LF & "  a continuation paragraph" & LF
     & "  and another line" & LF & LF
     & "```" & LF & "code line one" & LF & "code line two" & LF
     & "```" & LF;
   T13 : aliased constant String :=
     "```" & LF & "two" & LF & "lines" & LF & "```" & LF;
   T14 : aliased constant String :=
     "~~~" & LF & "two" & LF & "lines" & LF & "~~~" & LF;
   T15 : aliased constant String := "```" & LF & "two" & LF & "lines" & LF;
   T16 : aliased constant String :=
     "```" & LF & "x" & LF & "```" & LF & "two" & LF & "lines" & LF;
   T17 : aliased constant String :=
     "1. one" & LF & "2) two" & LF & "+ three" & LF;
   T18 : aliased constant String := "1.5 apples" & LF & "2.5 pears" & LF;
   T19 : aliased constant String :=
     "#tag line" & LF & "prose" & LF & "  indented" & LF & "more" & LF;
   T20 : aliased constant String :=
     "- item" & LF & "  more" & LF & "after" & LF & "it" & LF;

   Prose_Texts : constant Text_List :=
     [T1'Access, T2'Access, T3'Access, T4'Access, T5'Access, T6'Access,
      T7'Access, T8'Access, T9'Access, T10'Access, T11'Access, T12'Access,
      T13'Access, T14'Access, T15'Access, T16'Access, T17'Access,
      T18'Access, T19'Access, T20'Access];

   function Paragraphs_Are_Single (Text : String) return Boolean is
      Blocks : constant JSON.Value := Blocks_JSON (Text, 1);
   begin
      for I in 1 .. JSON.Length (Blocks) loop
         declare
            B : constant JSON.Value := JSON.Element (Blocks, I);
         begin
            if Str (B, "kind") = "paragraph" and then Int (B, "lines") /= 1
            then
               return False;
            end if;
         end;
      end loop;
      return True;
   end Paragraphs_Are_Single;

   --  The reference: whether every run of paragraph lines outside fences,
   --  each line classified by `Prose.Kind_Of_Line`, is one line long.
   function Runs_Are_Single (Text : String) return Boolean is
      In_Fence : Boolean := False;
      Run      : Natural := 0;
      First    : Positive := Text'First;
   begin
      for I in Text'First .. Text'Last + 1 loop
         if I > Text'Last or else Text (I) = LF then
            if I > Text'Last and then First > Text'Last then
               exit;
            end if;
            declare
               use type Prose.Line_Kind;
               Kind : constant Prose.Line_Kind :=
                 Prose.Kind_Of_Line (Text (First .. I - 1));
            begin
               if Kind = Prose.Fence then
                  In_Fence := not In_Fence;
                  Run := 0;
               elsif not In_Fence and then Kind = Prose.Paragraph_Line then
                  Run := Run + 1;
                  if Run > 1 then
                     return False;
                  end if;
               else
                  Run := 0;
               end if;
            end;
            First := I + 1;
         end if;
      end loop;
      return True;
   end Runs_Are_Single;

   procedure Paragraphs_Are_The_Runs_Of_Paragraph_Lines
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      for I in Prose_Texts'Range loop
         Assert
           (Runs_Are_Single (Prose_Texts (I).all)
            = Paragraphs_Are_Single (Prose_Texts (I).all),
            "text" & I'Image);
      end loop;
   end Paragraphs_Are_The_Runs_Of_Paragraph_Lines;

   ---------------------------------------------------------------------------

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Note_Blocks");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Every_Block_Kind_Is_Read'Access, "Every block kind is read");
      Register_Routine
        (T, Sections_Are_Named_By_Their_Path'Access,
         "Sections are named by their path");
      Register_Routine
        (T, A_Design_Notes_Status_Is_Its_Text'Access,
         "A design note's Status is its text");
      Register_Routine
        (T, A_Code_Block_Has_No_Links'Access, "A code block has no links");
      Register_Routine
        (T, Paragraphs_Are_The_Runs_Of_Paragraph_Lines'Access,
         "Paragraphs are the runs of paragraph lines");
   end Register_Tests;

end Synapse.Core.Note_Blocks.Tests;
