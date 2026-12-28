with Ada.Characters.Handling;

package body Synapse.Core.Language.Parser is

   function Ends_With_End_Of_Input
     (Tokens : Lexer.Token_Vectors.Vector) return Boolean is
     (not Tokens.Is_Empty
      and then Tokens.Last_Element.Kind = Lexer.End_Of_Input);

   use Ada.Strings.Unbounded;

   function Describe (T : Lexer.Token) return String is
     (case T.Kind is
        when Lexer.Identifier      => "'" & To_String (T.Name) & "'",
        when Lexer.String_Literal  => "a string",
        when Lexer.Integer_Literal => "the number " & To_String (T.Numeral),
        when Lexer.Variable        => "':" & To_String (T.Name) & "'",
        when Lexer.JSON_Literal    => "a JSON value",
        when Lexer.Arrow           => "'->'",
        when Lexer.Fat_Arrow       => "'=>'",
        when Lexer.Left_Brace      => "'{'",
        when Lexer.Right_Brace     => "'}'",
        when Lexer.Left_Bracket    => "'['",
        when Lexer.Right_Bracket   => "']'",
        when Lexer.Comma           => "','",
        when Lexer.Semicolon       => "';'",
        when Lexer.End_Of_Input    => "the end of the file");

   function Reference_Of (T : Lexer.Token) return Reference is
     (Name => T.Name, Line => T.Line, Column => T.Column)
   with Pre => T.Kind = Lexer.Identifier;

   function Value_Of (T : Lexer.Token) return Value is
     (case T.Kind is
        when Lexer.Identifier      =>
          (Kind => Name_Value, Line => T.Line, Column => T.Column,
           Name => T.Name),
        when Lexer.String_Literal  =>
          (Kind => String_Value, Line => T.Line, Column => T.Column,
           Text => T.Text),
        when Lexer.Integer_Literal =>
          (Kind => Integer_Value, Line => T.Line, Column => T.Column,
           Number => T.Number),
        when others                =>
          (Kind => JSON_Value, Line => T.Line, Column => T.Column,
           Source => T.Source, Json => T.Json))
   with
     Pre =>
       T.Kind in Lexer.Identifier | Lexer.String_Literal
                 | Lexer.Integer_Literal | Lexer.JSON_Literal;

   --  Reads the list whose `[` is at Pos to the end of Terms, and moves Pos
   --  behind its `]`. Depth is how deep the list is nested, 1 for the outer
   --  one. Problem is the first thing wrong, or none; Pos and Terms mean
   --  nothing then.
   procedure Read_List
     (Tokens  : Lexer.Token_Vectors.Vector;
      Depth   : Positive;
      Pos     : in out Positive;
      Terms   : in out Term_Vectors.Vector;
      Problem : out Source_Errors.Error_Options.Option)
   with Pre => Tokens (Pos).Kind = Lexer.Left_Bracket
   is
      Opening : constant Lexer.Token := Tokens (Pos);
      Own     : constant Positive := Terms.Last_Index + 1;

      function Problem_At
        (T : Lexer.Token; Message : String)
         return Source_Errors.Error_Options.Option
      is (Source_Errors.Error_Options.Of_Value
            (Source_Errors.Make (Message, T.Line, T.Column)));

      procedure Add
        (T : Lexer.Token; Kind : Term_Kind; Text : Unbounded_String;
         Number : Long_Long_Integer := 0) is
      begin
         Terms.Append
           (Term'(Kind   => Kind,
                  Line   => T.Line,
                  Column => T.Column,
                  Text   => Text,
                  Number => Number,
                  Last   => Terms.Last_Index + 1));
      end Add;
   begin
      Problem := Source_Errors.Error_Options.None;
      if Depth > Max_List_Depth then
         Problem := Problem_At (Opening, "nested too deeply");
         return;
      end if;
      Add (Opening, List_Term, Null_Unbounded_String);
      Pos := Pos + 1;
      if Tokens (Pos).Kind = Lexer.Right_Bracket then
         Pos := Pos + 1;
         return;
      end if;
      loop
         declare
            T : constant Lexer.Token := Tokens (Pos);
         begin
            case T.Kind is
               when Lexer.Left_Bracket =>
                  Read_List (Tokens, Depth + 1, Pos, Terms, Problem);
                  if Problem.Found then
                     return;
                  end if;

               when Lexer.Variable =>
                  Add (T, Variable_Term, T.Name);
                  Pos := Pos + 1;

               when Lexer.Identifier =>
                  Add (T, Word_Term, T.Name);
                  Pos := Pos + 1;

               when Lexer.String_Literal =>
                  Add (T, Text_Term, T.Text);
                  Pos := Pos + 1;

               when Lexer.Integer_Literal =>
                  Add (T, Number_Term, Null_Unbounded_String, T.Number);
                  Pos := Pos + 1;

               when others =>
                  Problem :=
                    Problem_At
                      (T,
                       "expected a variable, a name, a string, a number or "
                       & "a list, found " & Describe (T));
                  return;
            end case;
         end;
         if Tokens (Pos).Kind = Lexer.Right_Bracket then
            Terms (Own).Last := Terms.Last_Index;
            Pos := Pos + 1;
            return;
         elsif Tokens (Pos).Kind /= Lexer.Comma then
            Problem :=
              Problem_At
                (Tokens (Pos),
                 "expected ',' or ']', found " & Describe (Tokens (Pos)));
            return;
         end if;
         Pos := Pos + 1;
      end loop;
   end Read_List;

   --  Word with "a" or "an" before it: "a step", "an Agent".
   function With_Article (Word : String) return String is
     ((if Word'Length > 0
          and then Ada.Characters.Handling.To_Lower (Word (Word'First))
                   in 'a' | 'e' | 'i' | 'o' | 'u'
       then "an "
       else "a ")
      & Word);

   --  The keywords of Rules as a message lists them: "A", "A or B",
   --  "A, B or C".
   function Kind_List (Rules : Grammar) return String is
      Result : Unbounded_String;
      Last   : constant Natural := Rules.Kinds.Last_Index;
   begin
      for I in Rules.Kinds.First_Index .. Last loop
         if I > Rules.Kinds.First_Index then
            Append (Result, (if I = Last then " or " else ", "));
         end if;
         Append (Result, Rules.Kinds (I).Keyword);
      end loop;
      return To_String (Result);
   end Kind_List;

   --  Item kinds as a message lists them, the way Kind_List does.
   function Item_Kind_List (Kinds : Text_Vectors.Vector) return String is
      Result : Unbounded_String;
      Last   : constant Natural := Kinds.Last_Index;
   begin
      for I in Kinds.First_Index .. Last loop
         if I > Kinds.First_Index then
            Append (Result, (if I = Last then " or " else ", "));
         end if;
         Append (Result, Kinds (I));
      end loop;
      return To_String (Result);
   end Item_Kind_List;

   function Parse
     (Tokens : Lexer.Token_Vectors.Vector; Rules : Grammar)
      return Parse_Results.Result
   is
      Noun    : constant String := To_String (Rules.Item_Noun);
      Pos     : Positive := Tokens.First_Index;
      Failed  : Boolean := False;
      Problem : Source_Errors.Source_Error;

      function Here return Lexer.Token is (Tokens (Pos));

      procedure Fail (T : Lexer.Token; Message : String) is
      begin
         if not Failed then
            Failed := True;
            Problem := Source_Errors.Make (Message, T.Line, T.Column);
         end if;
      end Fail;

      procedure Advance is
      begin
         if Here.Kind /= Lexer.End_Of_Input then
            Pos := Pos + 1;
         end if;
      end Advance;

      --  Takes a token of Kind, or fails saying what was wanted.
      function Expect (Kind : Lexer.Token_Kind; What : String) return Boolean
      is
      begin
         if Here.Kind = Kind then
            Advance;
            return True;
         end if;
         Fail (Here, "expected " & What & ", found " & Describe (Here));
         return False;
      end Expect;

      --  A name for a definition or an item: an identifier that is not one
      --  of the reserved names. What is the wanted name in "expected ...",
      --  Named what a reserved name "cannot name". The token has not been
      --  taken.
      function Take_Name
        (What, Named : String; Result : out Reference) return Boolean
      is
         T : constant Lexer.Token := Here;
      begin
         if T.Kind /= Lexer.Identifier then
            Fail (T, "expected " & What & ", found " & Describe (T));
            return False;
         elsif Rules.Reserved.Contains (T.Name) then
            Fail
              (T, "'" & To_String (T.Name) & "' is a keyword and cannot name "
                  & With_Article (Named));
            return False;
         end if;
         Result := Reference_Of (T);
         Advance;
         return True;
      end Take_Name;

      function Is_Terminal (Name : Unbounded_String) return Boolean is
        (Length (Rules.Terminal) > 0 and then Name = Rules.Terminal);

      --  The name a chain goes on to: an item, or the terminal. The token
      --  has not been taken.
      function Take_Target (Result : out Reference) return Boolean is
         T : constant Lexer.Token := Here;
      begin
         if T.Kind = Lexer.Identifier and then Is_Terminal (T.Name) then
            Result := Reference_Of (T);
            Advance;
            return True;
         end if;
         return Take_Name
           ("a " & Noun & " name after '->'", Noun, Result);
      end Take_Target;

      --  `[` attribute { `,` attribute } `]`, or `[]`.
      procedure Parse_Attributes (Into : in out Attribute_Vectors.Vector) is
      begin
         if not Expect (Lexer.Left_Bracket, "'['") then
            return;
         end if;
         if Here.Kind = Lexer.Right_Bracket then
            Advance;
            return;
         end if;
         loop
            declare
               Name_Token : constant Lexer.Token := Here;
            begin
               if Name_Token.Kind /= Lexer.Identifier then
                  Fail
                    (Name_Token,
                     "expected an attribute name, found "
                     & Describe (Name_Token));
                  return;
               end if;
               Advance;
               if not Expect (Lexer.Fat_Arrow, "'=>'") then
                  return;
               end if;
               declare
                  Value_Token : constant Lexer.Token := Here;
               begin
                  if Value_Token.Kind = Lexer.Left_Bracket then
                     declare
                        Made  : Value (Pattern_Value);
                        Wrong : Source_Errors.Error_Options.Option;
                     begin
                        Made.Line := Value_Token.Line;
                        Made.Column := Value_Token.Column;
                        Read_List (Tokens, 1, Pos, Made.Terms, Wrong);
                        if Wrong.Found then
                           Failed := True;
                           Problem := Wrong.Value;
                           return;
                        end if;
                        Into.Append
                          (Attribute'
                             (Name => Reference_Of (Name_Token),
                              Item => Made));
                     end;
                  elsif Value_Token.Kind
                     not in Lexer.Identifier | Lexer.String_Literal
                            | Lexer.Integer_Literal | Lexer.JSON_Literal
                  then
                     Fail
                       (Value_Token,
                        "expected a value after '=>', found "
                        & Describe (Value_Token));
                     return;
                  else
                     Advance;
                     Into.Append
                       (Attribute'
                          (Name => Reference_Of (Name_Token),
                           Item => Value_Of (Value_Token)));
                  end if;
               end;
            end;
            if Here.Kind = Lexer.Comma then
               Advance;
            elsif Here.Kind = Lexer.Right_Bracket then
               Advance;
               return;
            else
               Fail (Here, "expected ',' or ']', found " & Describe (Here));
               return;
            end if;
         end loop;
      end Parse_Attributes;

      --  `Kind Name [attributes];` or `Kind Name;`, where Kind is one of
      --  Item_Kinds.
      procedure Parse_Kind_Item
        (Item_Kinds : Text_Vectors.Vector;
         Items      : in out Item_Vectors.Vector)
      is
         Opening : constant Lexer.Token := Here;
         Made    : Item;
      begin
         if Opening.Kind /= Lexer.Identifier
           or else not Item_Kinds.Contains (Opening.Name)
         then
            Fail
              (Opening,
               "expected " & Item_Kind_List (Item_Kinds) & ", found "
               & Describe (Opening));
            return;
         end if;
         Made.Kind := Reference_Of (Opening);
         Advance;
         if not Take_Name ("a " & Noun & " name", Noun, Made.Name) then
            return;
         end if;
         if Here.Kind = Lexer.Left_Bracket then
            Parse_Attributes (Made.Attributes);
            if not Failed and then Expect (Lexer.Semicolon, "';'") then
               Items.Append (Made);
            end if;
         elsif Here.Kind = Lexer.Semicolon then
            Advance;
            Items.Append (Made);
         else
            Fail
              (Here,
               "expected '[' or ';' after the " & Noun & " name '"
               & To_String (Made.Name.Name) & "', found " & Describe (Here));
         end if;
      end Parse_Kind_Item;

      --  A statement of a body: an item, or a chain where chains are
      --  allowed.
      procedure Parse_Statement
        (Items  : in out Item_Vectors.Vector;
         Chains : in out Chain_Vectors.Vector)
      is
         First : Reference;
      begin
         if not Take_Name ("a " & Noun & " name", Noun, First) then
            return;
         end if;
         if Here.Kind = Lexer.Left_Bracket then
            declare
               Made : Item := (Name => First, others => <>);
            begin
               Parse_Attributes (Made.Attributes);
               if not Failed and then Expect (Lexer.Semicolon, "';'") then
                  Items.Append (Made);
               end if;
            end;

         elsif Here.Kind = Lexer.Arrow and then Rules.Allows_Chains then
            declare
               Made : Chain;
               Next : Reference;
            begin
               Made.Names.Append (First);
               while Here.Kind = Lexer.Arrow loop
                  Advance;
                  if not Take_Target (Next) then
                     return;
                  end if;
                  Made.Names.Append (Next);
                  if Is_Terminal (Next.Name) and then Here.Kind = Lexer.Arrow
                  then
                     Fail (Here, To_String (Rules.Terminal_Error));
                     return;
                  end if;
               end loop;
               if Here.Kind = Lexer.Left_Bracket then
                  Parse_Attributes (Made.Attributes);
               end if;
               if not Failed and then Expect (Lexer.Semicolon, "';'") then
                  Chains.Append (Made);
               end if;
            end;

         else
            Fail
              (Here,
               "expected '['"
               & (if Rules.Allows_Chains then " or '->'" else "")
               & " after the " & Noun & " name '" & To_String (First.Name)
               & "', found " & Describe (Here));
         end if;
      end Parse_Statement;

      Result : Definition;

      procedure Parse_Definition is
         Opening : constant Lexer.Token := Here;
         Rule    : Kind_Rule;
         Known   : Boolean := False;
      begin
         if Opening.Kind = Lexer.Identifier then
            for Candidate of Rules.Kinds loop
               if Candidate.Keyword = Opening.Name then
                  Rule := Candidate;
                  Known := True;
                  exit;
               end if;
            end loop;
         end if;
         if not Known then
            Fail
              (Opening,
               "expected " & Kind_List (Rules) & ", found "
               & Describe (Opening));
            return;
         end if;
         Result.Keyword := Reference_Of (Opening);
         Advance;
         if not Take_Name
                  ("the name of the " & To_String (Rule.Keyword),
                   To_String (Rule.Keyword), Result.Name)
         then
            return;
         end if;
         if Rule.Has_Body then
            if Here.Kind = Lexer.Left_Bracket then
               Parse_Attributes (Result.Attributes);
               if Failed then
                  return;
               end if;
            end if;
            if not Expect (Lexer.Left_Brace, "'{'") then
               return;
            end if;
            while not Failed and then Here.Kind /= Lexer.Right_Brace loop
               if Here.Kind = Lexer.End_Of_Input then
                  Fail
                    (Here,
                     "expected '}' to close the "
                     & Ada.Characters.Handling.To_Lower
                         (To_String (Rule.Keyword))
                     & ", found the end of the file");
                  return;
               end if;
               if Rule.Item_Kinds.Is_Empty then
                  Parse_Statement (Result.Items, Result.Chains);
               else
                  Parse_Kind_Item (Rule.Item_Kinds, Result.Items);
               end if;
            end loop;
            if not Failed then
               Advance;
            end if;
         else
            Parse_Attributes (Result.Attributes);
            if not Failed then
               if not Expect (Lexer.Semicolon, "';'") then
                  return;
               end if;
            end if;
         end if;
      end Parse_Definition;

   begin
      Parse_Definition;
      if not Failed and then Here.Kind /= Lexer.End_Of_Input then
         Fail
           (Here,
            "expected the end of the file after the definition, found "
            & Describe (Here) & "; a file holds one definition");
      end if;
      if Failed then
         return Parse_Results.Failure (Problem);
      end if;
      return Parse_Results.Success (Result);
   end Parse;

   function Parse_Source
     (Source : String; Rules : Grammar) return Parse_Results.Result
   is
      Lexed : constant Lexer.Lex_Results.Result := Lexer.Tokenize (Source);
   begin
      if not Lexer.Lex_Results.Is_Success (Lexed) then
         return Parse_Results.Failure (Lexer.Lex_Results.Error (Lexed));
      end if;
      return Parse (Lexer.Lex_Results.Value (Lexed), Rules);
   end Parse_Source;

   function Parse_Patterns (Source : String) return Term_Results.Result is
      Lexed : constant Lexer.Lex_Results.Result := Lexer.Tokenize (Source);
   begin
      if not Lexer.Lex_Results.Is_Success (Lexed) then
         return Term_Results.Failure (Lexer.Lex_Results.Error (Lexed));
      end if;
      declare
         Tokens  : constant Lexer.Token_Vectors.Vector :=
           Lexer.Lex_Results.Value (Lexed);
         Pos     : Positive := Tokens.First_Index;
         Terms   : Term_Vectors.Vector;
         Problem : Source_Errors.Error_Options.Option;

         function Expected (What : String) return Term_Results.Result is
           (Term_Results.Failure
              (Source_Errors.Make
                 ("expected " & What & ", found " & Describe (Tokens (Pos)),
                  Tokens (Pos).Line, Tokens (Pos).Column)));
      begin
         if Tokens (Pos).Kind /= Lexer.Left_Bracket then
            return Expected ("'['");
         end if;
         Read_List (Tokens, 1, Pos, Terms, Problem);
         if Problem.Found then
            return Term_Results.Failure (Problem.Value);
         elsif Tokens (Pos).Kind /= Lexer.End_Of_Input then
            return Expected ("nothing after the list of patterns");
         end if;
         return Term_Results.Success (Terms);
      end;
   end Parse_Patterns;

end Synapse.Core.Language.Parser;
