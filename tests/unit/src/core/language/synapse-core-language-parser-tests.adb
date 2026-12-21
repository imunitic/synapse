with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.Language.Source_Errors;

package body Synapse.Core.Language.Parser.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   package Errors renames Synapse.Core.Language.Source_Errors;

   LF : constant Character := Character'Val (10);

   --  A toy grammar: `Thing` without a body, `Group` with a body of items
   --  called "member", no chains, and `Thing` and `Group` reserved.
   function Toy return Grammar is
      Result : Grammar;
   begin
      Result.Kinds.Append
        (Kind_Rule'(Keyword => To_Unbounded_String ("Thing"),
                    Has_Body => False,
                    others   => <>));
      Result.Kinds.Append
        (Kind_Rule'(Keyword => To_Unbounded_String ("Group"),
                    Has_Body => True,
                    others   => <>));
      Result.Item_Noun := To_Unbounded_String ("member");
      Result.Allows_Chains := False;
      Result.Reserved.Append (To_Unbounded_String ("Thing"));
      Result.Reserved.Append (To_Unbounded_String ("Group"));
      return Result;
   end Toy;

   --  A grammar with item kinds: `Group` with a body of plain items and
   --  chains, `Shape` with a body of parts that open with `Field`, `Heading`
   --  or `Section`, and `Group` and `Shape` reserved.
   function Shapes return Grammar is
      Result : Grammar;
      Shape  : Kind_Rule :=
        (Keyword => To_Unbounded_String ("Shape"), Has_Body => True,
         others  => <>);
   begin
      Shape.Item_Kinds.Append (To_Unbounded_String ("Field"));
      Shape.Item_Kinds.Append (To_Unbounded_String ("Heading"));
      Shape.Item_Kinds.Append (To_Unbounded_String ("Section"));
      Result.Kinds.Append
        (Kind_Rule'(Keyword  => To_Unbounded_String ("Group"),
                    Has_Body => True,
                    others   => <>));
      Result.Kinds.Append (Shape);
      Result.Item_Noun := To_Unbounded_String ("part");
      Result.Allows_Chains := True;
      Result.Reserved.Append (To_Unbounded_String ("Group"));
      Result.Reserved.Append (To_Unbounded_String ("Shape"));
      return Result;
   end Shapes;

   --  The definition in Source, which must parse.
   function Parsed
     (Source : String; Rules : Grammar := Toy) return Definition
   is
      R : constant Parse_Results.Result := Parse_Source (Source, Rules);
   begin
      Assert
        (Parse_Results.Is_Success (R),
         "parses: " & (if Parse_Results.Is_Success (R) then ""
                       else Errors.Image (Parse_Results.Error (R))));
      return Parse_Results.Value_Or (R, (others => <>));
   end Parsed;

   --  Source must fail with exactly Message, at Line and Column.
   procedure Assert_Fails
     (Source  : String;
      Line    : Positive;
      Column  : Positive;
      Message : String;
      Rules   : Grammar := Toy)
   is
      R : constant Parse_Results.Result := Parse_Source (Source, Rules);
   begin
      Assert (not Parse_Results.Is_Success (R), "fails: " & Source);
      if not Parse_Results.Is_Success (R) then
         declare
            E : constant Errors.Source_Error := Parse_Results.Error (R);
         begin
            Assert
              (Errors.Image (E)
               = Errors.Image (Errors.Make (Message, Line, Column)),
               "says '" & Message & "' at" & Line'Image & ":"
               & Column'Image & ", says " & Errors.Image (E));
         end;
      end if;
   end Assert_Fails;

   procedure A_Definition_Without_A_Body_Parses
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      D : constant Definition :=
        Parsed ("Thing Box [Size => 3, Label => ""big""];");
   begin
      Assert (To_String (D.Keyword.Name) = "Thing", "the keyword");
      Assert (D.Keyword.Line = 1 and then D.Keyword.Column = 1,
              "the keyword's position");
      Assert (To_String (D.Name.Name) = "Box", "the name");
      Assert (D.Name.Line = 1 and then D.Name.Column = 7,
              "the name's position");
      Assert (Natural (D.Attributes.Length) = 2, "two attributes");
      Assert (To_String (D.Attributes (1).Name.Name) = "Size",
              "the first attribute");
      Assert (D.Attributes (1).Item.Kind = Integer_Value
              and then D.Attributes (1).Item.Number = 3, "Size is 3");
      Assert (D.Attributes (1).Name.Column = 12, "Size's column");
      Assert (D.Attributes (2).Item.Kind = String_Value
              and then To_String (D.Attributes (2).Item.Text) = "big",
              "Label is a string");
      Assert (D.Items.Is_Empty and then D.Chains.Is_Empty, "no body");
   end A_Definition_Without_A_Body_Parses;

   procedure A_Body_Parses_To_Items_In_Order (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      D : constant Definition :=
        Parsed
          ("Group Team [Size => 2] {" & LF
           & "  Ann [Role => Lead];" & LF
           & "  Bob [];" & LF
           & "}");
   begin
      Assert (To_String (D.Keyword.Name) = "Group", "the keyword");
      Assert (To_String (D.Name.Name) = "Team", "the name");
      Assert (Natural (D.Attributes.Length) = 1, "the group's attribute");
      Assert (Natural (D.Items.Length) = 2, "two items");
      Assert (To_String (D.Items (1).Name.Name) = "Ann", "Ann first");
      Assert (D.Items (1).Name.Line = 2 and then D.Items (1).Name.Column = 3,
              "Ann's position");
      Assert (D.Items (1).Attributes (1).Item.Kind = Name_Value
              and then To_String (D.Items (1).Attributes (1).Item.Name)
                       = "Lead", "Ann's role");
      Assert (To_String (D.Items (2).Name.Name) = "Bob", "Bob second");
      Assert (D.Items (2).Attributes.Is_Empty, "Bob has no attributes");
      Assert (D.Chains.Is_Empty, "no chains");
   end A_Body_Parses_To_Items_In_Order;

   procedure A_Chain_Fails_Where_Chains_Are_Not_Allowed
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        ("Group Team {" & LF & "  A -> B;" & LF & "}", 2, 5,
         "expected '[' after the member name 'A', found '->'");
   end A_Chain_Fails_Where_Chains_Are_Not_Allowed;

   procedure An_Unknown_Keyword_Names_The_Kinds
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        ("Pipeline P {}", 1, 1, "expected Thing or Group, found 'Pipeline'");
   end An_Unknown_Keyword_Names_The_Kinds;

   procedure A_Reserved_Name_Cannot_Name_A_Member
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        ("Group Team {" & LF & "  Thing [];" & LF & "}", 2, 3,
         "'Thing' is a keyword and cannot name a member");
      Assert_Fails
        ("Thing Group [];", 1, 7,
         "'Group' is a keyword and cannot name a Thing");
   end A_Reserved_Name_Cannot_Name_A_Member;

   procedure A_File_Holds_One_Definition (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        ("Thing A [];" & LF & "Thing B [];", 2, 1,
         "expected the end of the file after the definition, found "
         & "'Thing'; a file holds one definition");
   end A_File_Holds_One_Definition;

   procedure An_Open_Body_Names_Its_Kind (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        ("Group Team {" & LF & "  Ann [];" & LF, 3, 1,
         "expected '}' to close the group, found the end of the file");
   end An_Open_Body_Names_Its_Kind;

   procedure An_Item_Kind_Opens_An_Item (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      D : constant Definition :=
        Parsed
          ("Shape Note {" & LF
           & "  Field title [Type => String];" & LF
           & "  Section Problem;" & LF
           & "}", Shapes);
   begin
      Assert (Natural (D.Items.Length) = 2, "two items");
      Assert (To_String (D.Items (1).Kind.Name) = "Field", "a Field");
      Assert (D.Items (1).Kind.Line = 2 and then D.Items (1).Kind.Column = 3,
              "the kind's position");
      Assert (To_String (D.Items (1).Name.Name) = "title", "named title");
      Assert (D.Items (1).Name.Line = 2 and then D.Items (1).Name.Column = 9,
              "the name's position");
      Assert (Natural (D.Items (1).Attributes.Length) = 1
              and then To_String (D.Items (1).Attributes (1).Name.Name)
                       = "Type", "its Type");
      Assert (To_String (D.Items (2).Kind.Name) = "Section", "a Section");
      Assert (To_String (D.Items (2).Name.Name) = "Problem",
              "named Problem");
      Assert (D.Items (2).Attributes.Is_Empty, "with no attributes");
      Assert (D.Chains.Is_Empty, "no chains");
   end An_Item_Kind_Opens_An_Item;

   procedure An_Item_Kind_Word_Is_Not_Reserved
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      D : constant Definition :=
        Parsed
          ("Shape Note {" & LF
           & "  Section Section;" & LF
           & "  Field Field [Type => String];" & LF
           & "}", Shapes);
   begin
      Assert (Natural (D.Items.Length) = 2, "two items");
      Assert (To_String (D.Items (1).Name.Name) = "Section",
              "a Section named Section");
      Assert (To_String (D.Items (2).Name.Name) = "Field",
              "a Field named Field");
   end An_Item_Kind_Word_Is_Not_Reserved;

   procedure An_Unknown_Item_Kind_Names_The_Kinds
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        ("Shape Note {" & LF & "  Part title;" & LF & "}", 2, 3,
         "expected Field, Heading or Section, found 'Part'", Shapes);
      Assert_Fails
        ("Shape Note {" & LF & "  A -> B;" & LF & "}", 2, 3,
         "expected Field, Heading or Section, found 'A'", Shapes);
   end An_Unknown_Item_Kind_Names_The_Kinds;

   procedure An_Item_Kind_Needs_A_Name (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        ("Shape Note {" & LF & "  Field ;" & LF & "}", 2, 9,
         "expected a part name, found ';'", Shapes);
      Assert_Fails
        ("Shape Note {" & LF & "  Field Group;" & LF & "}", 2, 9,
         "'Group' is a keyword and cannot name a part", Shapes);
      Assert_Fails
        ("Shape Note {" & LF & "  Field a -> b;" & LF & "}", 2, 11,
         "expected '[' or ';' after the part name 'a', found '->'", Shapes);
   end An_Item_Kind_Needs_A_Name;

   procedure A_Kind_Without_Item_Kinds_Reads_As_Before
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      D : constant Definition :=
        Parsed
          ("Group Team {" & LF & "  A -> B -> C;" & LF & "  B [];" & LF
           & "}", Shapes);
   begin
      Assert_Fails
        ("Group Team {" & LF & "  Problem;" & LF & "}", 2, 10,
         "expected '[' or '->' after the part name 'Problem', found ';'",
         Shapes);
      Assert_Fails
        ("Group Team {" & LF & "  Problem;" & LF & "}", 2, 10,
         "expected '[' after the member name 'Problem', found ';'");
      Assert (Natural (D.Chains.Length) = 1
              and then Natural (D.Chains (1).Names.Length) = 3,
              "one chain of three names");
      Assert (Natural (D.Items.Length) = 1, "one item");
      Assert (Length (D.Items (1).Kind.Name) = 0, "the item has no kind");
   end A_Kind_Without_Item_Kinds_Reads_As_Before;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Language.Parser");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Definition_Without_A_Body_Parses'Access,
         "A definition without a body parses with its attributes");
      Register_Routine
        (T, A_Body_Parses_To_Items_In_Order'Access,
         "A body parses to items in order");
      Register_Routine
        (T, A_Chain_Fails_Where_Chains_Are_Not_Allowed'Access,
         "A chain fails at the arrow where chains are not allowed");
      Register_Routine
        (T, An_Unknown_Keyword_Names_The_Kinds'Access,
         "An unknown keyword names the kinds");
      Register_Routine
        (T, A_Reserved_Name_Cannot_Name_A_Member'Access,
         "A reserved name cannot name a member");
      Register_Routine
        (T, A_File_Holds_One_Definition'Access,
         "A file holds one definition");
      Register_Routine
        (T, An_Open_Body_Names_Its_Kind'Access,
         "An open body names its kind");
      Register_Routine
        (T, An_Item_Kind_Opens_An_Item'Access,
         "An item kind opens an item, with or without attributes");
      Register_Routine
        (T, An_Item_Kind_Word_Is_Not_Reserved'Access,
         "An item kind word is not reserved");
      Register_Routine
        (T, An_Unknown_Item_Kind_Names_The_Kinds'Access,
         "An unknown item kind names the item kinds");
      Register_Routine
        (T, An_Item_Kind_Needs_A_Name'Access,
         "An item kind needs a name, then '[' or ';'");
      Register_Routine
        (T, A_Kind_Without_Item_Kinds_Reads_As_Before'Access,
         "A kind without item kinds reads items and chains as before");
   end Register_Tests;

end Synapse.Core.Language.Parser.Tests;
