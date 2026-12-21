with Ada.Characters.Latin_1;
with Ada.Exceptions;
with Ada.Strings.Unbounded;
with Interfaces;

with AUnit.Assertions;

package body Synapse.Test_Schema_YAML.Tests is

   use AUnit.Assertions;
   use JSON;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Ada.Characters.Latin_1.LF;
   CR : constant Character := Ada.Characters.Latin_1.CR;
   HT : constant Character := Ada.Characters.Latin_1.HT;

   function Doc (Source : String) return Value is
      R : constant Parse_Result := Parse (Source);
   begin
      if not Parse_Results.Is_Success (R) then
         Assert
           (False,
            "should parse: " & Parse_Results.Error (R).Fault'Image &
            " at line" & Parse_Results.Error (R).Line'Image & " in " & Source);
      end if;
      return Parse_Results.Value (R);
   end Doc;

   procedure Expect_Fault
     (Source : String; Want : Parse_Fault; Line : Natural := 0)
   is
      R : constant Parse_Result := Parse (Source);
   begin
      if Parse_Results.Is_Success (R) then
         Assert (False, "should fail with " & Want'Image & ": " & Source);
      else
         Assert
           (Parse_Results.Error (R).Fault = Want,
            "got " & Parse_Results.Error (R).Fault'Image & " for " & Source);
         if Line /= 0 then
            Assert
              (Parse_Results.Error (R).Line = Line,
               Want'Image & " at line" & Parse_Results.Error (R).Line'Image &
               ", wanted" & Line'Image & " in " & Source);
         end if;
      end if;
   end Expect_Fault;

   function Get (V : Value; Path : String) return Value is
      Current : Value    := V;
      First   : Positive := Path'First;
   begin
      loop
         declare
            Stop : Natural := First;
         begin
            while Stop <= Path'Last and then Path (Stop) /= '.' loop
               Stop := Stop + 1;
            end loop;
            declare
               Key : constant String := Path (First .. Stop - 1);
            begin
               Assert
                 (Kind_Of (Current) = JSON_Object
                  and then Has_Member (Current, Key),
                  "path " & Path & " breaks at " & Key);
               Current := Member_Value (Current, Key);
            end;
            exit when Stop > Path'Last;
            First := Stop + 1;
         end;
      end loop;
      return Current;
   end Get;

   function Str (V : Value; Path : String) return String is
     (As_String (Get (V, Path)));

   ---------------------------------------------------------------------------
   --  Parsing
   ---------------------------------------------------------------------------

   procedure Parses_The_Schema_DSL_Shapes (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Root     : constant Value :=
        Doc
          ("schema: synapse-note-schema/v1" & LF & "id: vault-note/v1" & LF &
           "frontmatter:" & LF & "  fields:" & LF & "    title:" & LF &
           "      type: string" & LF & "      required: true" & LF & "body:" &
           LF & "  sections:" & LF & "    - title: Summary" & LF &
           "      level: 2" & LF & "checks:" & LF &
           "  - equals: [filename.stem, frontmatter.title] # same title" & LF);
      Sections : constant Value := Get (Root, "body.sections");
   begin
      Assert (Str (Root, "schema") = "synapse-note-schema/v1", "a scalar");
      Assert
        (As_Boolean (Get (Root, "frontmatter.fields.title.required")),
         "a boolean");
      Assert
        (Kind_Of (Sections) = JSON_Array and then Length (Sections) = 1,
         "a list of one mapping");
      Assert (Str (Element (Sections, 1), "title") = "Summary", "its title");
      Assert
        (As_Integer (Get (Element (Sections, 1), "level")) = 2, "its integer");
      Assert (Length (Get (Root, "checks")) = 1, "checks");
      Assert
        (Length (Get (Element (Get (Root, "checks"), 1), "equals")) = 2,
         "a flow list, with its comment cut");
   end Parses_The_Schema_DSL_Shapes;

   procedure Refuses_YAML_Outside_The_Subset (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Expect_Fault ("x: &anchor value" & LF, Anchor_Or_Alias, 1);
      Expect_Fault ("x: !thing value" & LF, Custom_Tag, 1);
      Expect_Fault ("x: |" & LF & "  value: here" & LF, Block_Scalar, 1);
      Expect_Fault ("x: {a: b}" & LF, Flow_Map, 1);
      Expect_Fault
        ("x: y" & LF & "---" & LF & "z: q" & LF, Multiple_Documents, 2);
      Expect_Fault ("x: yes" & LF, Implicit_Type, 1);
      Expect_Fault ("x:" & LF & HT & "y: z" & LF, Tab_Indent, 2);
   end Refuses_YAML_Outside_The_Subset;

   procedure Duplicate_Keys_Fail_Closed (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Expect_Fault ("x: one" & LF & "x: two" & LF, Duplicate_Key, 2);
      Expect_Fault ("- a: 1" & LF & "  a: 2" & LF, Duplicate_Key);
      Expect_Fault
        ("m:" & LF & "  k: 1" & LF & "  k: 2" & LF, Duplicate_Key, 3);
   end Duplicate_Keys_Fail_Closed;

   procedure A_Literal_Null_Is_A_Tombstone (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert
        (Kind_Of (Get (Doc ("x: null" & LF), "x")) = JSON_Null,
         "null reads as a null value");
      Expect_Fault ("x: Null" & LF, Implicit_Type, 1);
      Expect_Fault ("x: NULL" & LF, Implicit_Type, 1);
      Expect_Fault ("x: ~" & LF, Implicit_Type, 1);
   end A_Literal_Null_Is_A_Tombstone;

   ---------------------------------------------------------------------------
   --  Parsing: faults, scalars, quoting
   ---------------------------------------------------------------------------

   procedure Every_Fault_Names_Its_Line (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Expect_Fault ("", Empty_Document);
      Expect_Fault ("# only a comment" & LF & LF, Empty_Document);
      Expect_Fault (" a: 1" & LF, Invalid_Indent, 1);
      Expect_Fault ("  a: 1" & LF, Unexpected_Indent, 1);
      Expect_Fault ("a: 1" & LF & "    b: 2" & LF, Unexpected_Indent, 2);
      Expect_Fault ("a:" & LF & "b: 1" & LF, Empty_Value, 1);
      Expect_Fault ("a:" & LF, Empty_Value, 1);
      Expect_Fault ("- a" & LF & "b: 1" & LF, Mixed_Collection, 2);
      Expect_Fault ("a: 1" & LF & "- b" & LF, Mixed_Collection, 2);
      Expect_Fault ("a b" & LF, Malformed_Mapping, 1);
      Expect_Fault ("1a: x" & LF, Malformed_Mapping, 1);
      Expect_Fault ("'a': x" & LF, Malformed_Mapping, 1);
      Expect_Fault ("a: *.md" & LF, Anchor_Or_Alias, 1);
      Expect_Fault ("a: x&y" & LF, Anchor_Or_Alias, 1);
      Expect_Fault ("a: [1, 2" & LF, Invalid_Flow_List, 1);
      Expect_Fault ("a: [[1]]" & LF, Invalid_Flow_List, 1);
      Expect_Fault ("a: [1,,2]" & LF, Invalid_Flow_List, 1);
      Expect_Fault ("a: 'x" & LF, Unterminated_String, 1);
      Expect_Fault ("a: ""x" & LF, Unterminated_String, 1);
      Expect_Fault ("a: 'it''s'" & LF, Invalid_Escape, 1);
      Expect_Fault ("a: ""\q""" & LF, Invalid_Escape, 1);
      Expect_Fault ("a: 99999999999999999999" & LF, Invalid_Integer, 1);
      Expect_Fault ("a: 007" & LF, Implicit_Type, 1);
      Expect_Fault ("a: -012" & LF, Implicit_Type, 1);
      Expect_Fault ("x:" & LF & "  - " & LF, Empty_Value);
      Expect_Fault
        ("a:" & LF & "  b: 1" & LF & "c:" & LF & "d: 2" & LF, Empty_Value, 3);
   end Every_Fault_Names_Its_Line;

   procedure Reads_Scalars (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Root : constant Value :=
        Doc
          ("t: true" & LF & "f: false" & LF & "n: 0" & LF & "neg: -5" & LF &
           "minus_zero: -0" & LF & "big: 9223372036854775807" & LF &
           "low: -9223372036854775808" & LF & "dash: -" & LF & "dec: 1.5" &
           LF & "word: hello world" & LF & "url: http://example.org/x" & LF &
           "path: designs/a" & LF);
   begin
      Assert
        (As_Boolean (Get (Root, "t"))
         and then not As_Boolean (Get (Root, "f")),
         "booleans");
      Assert (As_Integer (Get (Root, "n")) = 0, "zero");
      Assert (As_Integer (Get (Root, "neg")) = -5, "negative");
      Assert (As_Integer (Get (Root, "minus_zero")) = 0, "-0");
      Assert
        (As_Integer (Get (Root, "big")) = Long_Long_Integer'Last,
         "the largest integer");
      Assert
        (As_Integer (Get (Root, "low")) = Long_Long_Integer'First,
         "the smallest");
      Assert (Str (Root, "dash") = "-", "a lone minus is text");
      Assert (Str (Root, "dec") = "1.5", "a decimal is text");
      Assert (Str (Root, "word") = "hello world", "a plain string");
      Assert
        (Str (Root, "url") = "http://example.org/x",
         "a value may hold colons");
      Assert (Str (Root, "path") = "designs/a", "a slash");
   end Reads_Scalars;

   procedure Reads_Quoted_Strings (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Root : constant Value :=
        Doc
          ("s: 'single ""quoted"" # not a comment'" & LF & "d: ""double " &
           '\' & """q" & '\' & """ " & '\' & "n" & '\' & "t" & '\' & '\' &
           "end""" & LF & "glob: ""designs/*""" & LF & "empty: ''" & LF &
           "colon: 'a: b'" & LF & "bare: a#b" & LF & "cut: a #cut" & LF);
   begin
      Assert
        (Str (Root, "s") = "single ""quoted"" # not a comment",
         "single quotes keep everything, a hash included");
      Assert
        (Str (Root, "d") = "double ""q"" " & LF & HT & '\' & "end",
         "double-quoted escapes");
      Assert (Str (Root, "glob") = "designs/*", "a quoted glob");
      Assert (Str (Root, "empty") = "", "an empty string");
      Assert (Str (Root, "colon") = "a: b", "a quoted colon");
      Assert (Str (Root, "bare") = "a#b", "a hash inside a word");
      Assert (Str (Root, "cut") = "a", "a comment after whitespace");
   end Reads_Quoted_Strings;

   procedure Reads_Flow_Lists (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Root : constant Value :=
        Doc
          ("a: [x, y, 3, true]" & LF & "b: []" & LF & "c: [ ]" & LF &
           "d: [""a, b"", 'c, d']" & LF & "e: [  spaced ,  out  ]" & LF);
   begin
      Assert (Length (Get (Root, "a")) = 4, "four items");
      Assert (As_String (Element (Get (Root, "a"), 1)) = "x", "a string");
      Assert (As_Integer (Element (Get (Root, "a"), 3)) = 3, "an integer");
      Assert (As_Boolean (Element (Get (Root, "a"), 4)), "a boolean");
      Assert (Length (Get (Root, "b")) = 0, "empty");
      Assert (Length (Get (Root, "c")) = 0, "blank");
      Assert
        (As_String (Element (Get (Root, "d"), 1)) = "a, b",
         "a comma inside quotes stays");
      Assert (As_String (Element (Get (Root, "e"), 2)) = "out", "trimmed");
   end Reads_Flow_Lists;

   procedure Reads_Lists_And_List_Items (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Root  : constant Value :=
        Doc
          ("items:" & LF & "  - plain" & LF & "  - name: one" & LF &
           "    level: 2" & LF & "  - nested:" & LF & "      deep: 1" & LF &
           "    after: 2" & LF & "  - http://example.org" & LF &
           "  - ""quoted: text""" & LF & "  - [a, b]" & LF & "top: 1" & LF);
      Items : constant Value := Get (Root, "items");
   begin
      Assert (Length (Items) = 6, "six items");
      Assert (As_String (Element (Items, 1)) = "plain", "a scalar item");
      Assert
        (Str (Element (Items, 2), "name") = "one"
         and then As_Integer (Get (Element (Items, 2), "level")) = 2,
         "a mapping item with a second field");
      Assert
        (As_Integer (Get (Element (Items, 3), "nested.deep")) = 1
         and then As_Integer (Get (Element (Items, 3), "after")) = 2,
         "a nested block under the first key, then another field");
      Assert
        (Kind_Of (Element (Items, 4)) = JSON_Object
         and then Str (Element (Items, 4), "http") = "//example.org",
         "an unquoted item with a colon reads as a mapping");
      Assert
        (As_String (Element (Items, 5)) = "quoted: text",
         "a quoted item stays text");
      Assert (Kind_Of (Element (Items, 6)) = JSON_Array, "a flow list item");
      Assert (As_Integer (Get (Root, "top")) = 1, "and the map continues");
   end Reads_Lists_And_List_Items;

   procedure Handles_Layout_And_Line_Endings (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Source : constant String :=
        "# header" & LF & LF & "a: 1  # trailing" & LF & "   " & LF & "b:" &
        LF & "  c: two" & LF & "  # inner" & LF & "  d: 3" & LF;
      Crlf   : constant String :=
        "# header" & CR & LF & CR & LF & "a: 1  # trailing" & CR & LF & "b:" &
        CR & LF & "  c: two" & CR & LF & "  d: 3" & CR & LF;
   begin
      Assert (As_Integer (Get (Doc (Source), "a")) = 1, "a comment is cut");
      Assert
        (Str (Doc (Source), "b.c") = "two"
         and then As_Integer (Get (Doc (Source), "b.d")) = 3,
         "blank and comment lines are skipped");
      Assert (Doc (Crlf) = Doc (Source), "CRLF reads the same as LF");
      Assert (As_Integer (Get (Doc ("a: 1"), "a")) = 1, "no final line feed");
   end Handles_Layout_And_Line_Endings;

   procedure Refuses_Bad_Text_And_Deep_Nesting (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      function Nested (Depth : Natural) return String is
         use Ada.Strings.Unbounded;
         Result : Unbounded_String;
      begin
         for I in 0 .. Depth - 1 loop
            Append (Result, String'(1 .. 2 * I => ' ') & "k:" & LF);
         end loop;
         Append (Result, String'(1 .. 2 * Depth => ' ') & "v: 1" & LF);
         return To_String (Result);
      end Nested;
   begin
      Expect_Fault ("a: " & Character'Val (16#FF#) & LF, Invalid_UTF8, 1);
      Expect_Fault
        ("a: ""x" & Character'Val (16#C3#) & """" & LF, Invalid_UTF8, 1);
      Assert
        (Parse_Results.Is_Success (Parse (Nested (Max_Depth - 4))),
         "deep, but within the limit");
      Expect_Fault (Nested (Max_Depth + 20), Too_Deep);
   end Refuses_Bad_Text_And_Deep_Nesting;

   ---------------------------------------------------------------------------
   --  Properties
   ---------------------------------------------------------------------------

   Seed : Interfaces.Unsigned_64 := 20_261_012;

   function Next (Limit : Positive) return Natural is
      use type Interfaces.Unsigned_64;
   begin
      Seed := Seed * 6_364_136_223_846_793_005 + 1_442_695_040_888_963_407;
      return Natural ((Seed / 2**20) mod Interfaces.Unsigned_64 (Limit));
   end Next;

   procedure Random_Text_Never_Raises (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Alphabet : constant String :=
        "ab:-[],'#&*!|>{}""\ " & LF & CR & HT & "01 ";
   begin
      for I in 1 .. 20_000 loop
         declare
            Text : String (1 .. Next (50));
         begin
            for C of Text loop
               C := Alphabet (Alphabet'First + Next (Alphabet'Length));
            end loop;
            declare
               R : constant Parse_Result := Parse (Text);
               pragma Unreferenced (R);
            begin
               null;
            end;
         exception
            when E : others =>
               Assert (False, "raised " & Ada.Exceptions.Exception_Name (E));
         end;
      end loop;
   end Random_Text_Never_Raises;

   ---------------------------------------------------------------------------

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Test_Schema_YAML");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Parses_The_Schema_DSL_Shapes'Access,
         "Parses the schema DSL shapes");
      Register_Routine
        (T, Refuses_YAML_Outside_The_Subset'Access,
         "Refuses YAML outside the subset");
      Register_Routine
        (T, Duplicate_Keys_Fail_Closed'Access, "Duplicate keys fail closed");
      Register_Routine
        (T, A_Literal_Null_Is_A_Tombstone'Access,
         "A literal null is a tombstone");
      Register_Routine
        (T, Every_Fault_Names_Its_Line'Access, "Every fault names its line");
      Register_Routine (T, Reads_Scalars'Access, "Reads scalars");
      Register_Routine
        (T, Reads_Quoted_Strings'Access, "Reads quoted strings");
      Register_Routine (T, Reads_Flow_Lists'Access, "Reads flow lists");
      Register_Routine
        (T, Reads_Lists_And_List_Items'Access, "Reads lists and list items");
      Register_Routine
        (T, Handles_Layout_And_Line_Endings'Access,
         "Handles layout and line endings");
      Register_Routine
        (T, Refuses_Bad_Text_And_Deep_Nesting'Access,
         "Refuses bad text and deep nesting");
      Register_Routine
        (T, Random_Text_Never_Raises'Access, "Random text never raises");
   end Register_Tests;

end Synapse.Test_Schema_YAML.Tests;
