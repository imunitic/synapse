with Ada.Containers.Hashed_Sets;
with Ada.Strings.Unbounded.Hash;

with Synapse.Core.JSON_Logic;
with Synapse.Core.Language.Terms;
with Synapse.Core.Note_Text;

package body Synapse.Core.Patterns is

   use Language;
   use type JSON.Kind;

   package Term_Text renames Synapse.Core.Language.Terms;

   --  What a variable stands for while a rule is read.
   type Held_Kind is
     (Holds_Note, Holds_Section, Holds_Block, Holds_Result, Holds_Value);

   subtype Compared_Kind is Held_Kind
   with Static_Predicate => Compared_Kind in Holds_Section | Holds_Value;

   type Known_Variable is record
      Name  : Unbounded_String;
      Holds : Held_Kind := Holds_Value;
   end record;

   package Known_Vectors is new Ada.Containers.Vectors
     (Positive, Known_Variable);

   Shape_Message : constant String :=
     "a pattern is [thing, name, value] or [operator, value, value]";

   function Noun (Item : Thing) return String is
     (case Item is
        when A_Note    => "a note",
        when A_Section => "a section",
        when A_Block   => "a block",
        when A_Result  => "a result");

   function Thing_Of (Holds : Held_Kind) return Thing is
     (case Holds is
        when Holds_Note    => A_Note,
        when Holds_Section => A_Section,
        when Holds_Block   => A_Block,
        when Holds_Result  => A_Result,
        when Holds_Value   => raise Program_Error)
   with Pre => Holds /= Holds_Value;

   function Held_By (Gives : Value_Type) return Held_Kind is
     (case Gives is
        when Section_Value                          => Holds_Section,
        when Block_Value                            => Holds_Block,
        when Text_Value | Number_Value | Flag_Value => Holds_Value);

   procedure Add_To_List (List : in out Unbounded_String; Name : String) is
   begin
      if Length (List) > 0 then
         Append (List, ", ");
      end if;
      Append (List, Name);
   end Add_To_List;

   function Names_Of (Item : Thing) return String is
      Result : Unbounded_String;
   begin
      for Row of Names loop
         if Row.Of_Thing = Item then
            Add_To_List (Result, To_String (Row.Name));
         end if;
      end loop;
      return To_String (Result);
   end Names_Of;

   function Operator_Names return String is
      Result : Unbounded_String;
   begin
      for Row of Operators loop
         Add_To_List (Result, To_String (Row.Name));
      end loop;
      return To_String (Result);
   end Operator_Names;

   --  The index in Names of the name of Item, or 0.
   function Name_Index (Item : Thing; Name : Unbounded_String) return Natural
   is
   begin
      for I in Names'Range loop
         if Names (I).Of_Thing = Item and then Names (I).Name = Name then
            return I;
         end if;
      end loop;
      return 0;
   end Name_Index;

   --  The index in Operators of the operator Name, or 0.
   function Operator_Index (Name : Unbounded_String) return Natural is
   begin
      for I in Operators'Range loop
         if Operators (I).Name = Name then
            return I;
         end if;
      end loop;
      return 0;
   end Operator_Index;

   function Is_Flag (T : Term) return Boolean is
     (T.Kind = Word_Term
      and then (T.Text = "True" or else T.Text = "False"));

   --  Whether T is a text, a number or a flag.
   function Is_Fixed (T : Term) return Boolean is
     (T.Kind in Text_Term | Number_Term or else Is_Flag (T));

   function Fixed_JSON (T : Term) return JSON.Value is
     (case T.Kind is
        when Text_Term   => JSON.Make_String (To_String (T.Text)),
        when Number_Term => JSON.Make_Integer (T.Number),
        when others      => JSON.Make_Boolean (T.Text = "True"))
   with Pre => Is_Fixed (T);

   procedure Add_Once
     (List : in out Text_Lists.Vector; Name : Unbounded_String) is
   begin
      if not List.Contains (Name) then
         List.Append (Name);
      end if;
   end Add_Once;

   function Read
     (Terms : Language.Term_Vectors.Vector; Kind : Rule_Kind)
      return Rule_Results.Result
   is
      Result  : Rule;
      Known   : Known_Vectors.Vector;
      Failed  : Boolean := False;
      Problem : Source_Errors.Source_Error;

      --  Only the first problem counts.
      procedure Fail (T : Term; Message : String) is
      begin
         if not Failed then
            Failed := True;
            Problem := Source_Errors.Make (Message, T.Line, T.Column);
         end if;
      end Fail;

      --  The index in Known of the variable Name, or 0.
      function Known_Index (Name : Unbounded_String) return Natural is
      begin
         for I in 1 .. Known.Last_Index loop
            if Known (I).Name = Name then
               return I;
            end if;
         end loop;
         return 0;
      end Known_Index;

      procedure Fail_Without_Value (T : Term) is
      begin
         Fail
           (T,
            "':" & To_String (T.Text) & "' has no value yet; it has to "
            & "stand in the last place of a pattern above");
      end Fail_Without_Value;

      --  T, a variable that has a value, stands where values are compared.
      procedure Check_Compared (T : Term; Holds : Held_Kind) is
      begin
         if Holds not in Compared_Kind then
            Fail
              (T,
               "':" & To_String (T.Text) & "' is " & Noun (Thing_Of (Holds))
               & "; only its names can be compared");
         end if;
      end Check_Compared;

      function Variable_Of (T : Term) return Operand is
        (Is_Variable => True, Variable => T.Text, others => <>);

      --  The fixed value or the list of them at Index, the last place of a
      --  pattern.
      function Read_Fixed (Index : Positive) return Operand is
         T : constant Term := Terms (Index);
      begin
         if Is_Fixed (T) then
            return (Fixed => Fixed_JSON (T), others => <>);
         elsif T.Kind /= List_Term then
            Fail
              (T,
               "'" & To_String (T.Text)
               & "' is no value; a text stands in quotes");
            return (others => <>);
         end if;
         for I in Index + 1 .. T.Last loop
            if not Is_Fixed (Terms (I)) then
               Fail (Terms (I), "a list holds texts, numbers, True and False");
               return (others => <>);
            end if;
         end loop;
         return
           (Fixed  =>
              JSON.Make_Array
                ([for I in 1 .. T.Last - Index =>
                    Fixed_JSON (Terms (Index + I))]),
            others => <>);
      end Read_Fixed;

      --  The value at Index of a name that gives Holds. A variable without a
      --  value gets it here.
      function Read_Value
        (Index : Positive; Name : String; Holds : Held_Kind) return Operand
      is
         T     : constant Term := Terms (Index);
         Found : Natural;
      begin
         if T.Kind /= Variable_Term then
            if Holds = Holds_Block then
               Fail (T, "the value of '" & Name & "' is a variable");
               return (others => <>);
            end if;
            return Read_Fixed (Index);
         end if;

         Found := Known_Index (T.Text);
         if Found = 0 then
            Known.Append (Known_Variable'(Name => T.Text, Holds => Holds));
         elsif Holds /= Holds_Block then
            Check_Compared (T, Known (Found).Holds);
         elsif Known (Found).Holds /= Holds_Block then
            Fail
              (T,
               "':" & To_String (T.Text)
               & "' has a value already and is no block");
         end if;
         return Variable_Of (T);
      end Read_Value;

      --  A value of an operator. Only the second may be a list.
      function Read_Compared
        (Index : Positive; May_Be_List : Boolean) return Operand
      is
         T     : constant Term := Terms (Index);
         Found : Natural;
      begin
         if T.Kind = Variable_Term then
            Found := Known_Index (T.Text);
            if Found = 0 then
               Fail_Without_Value (T);
            else
               Check_Compared (T, Known (Found).Holds);
            end if;
            return Variable_Of (T);
         elsif T.Kind = List_Term and then not May_Be_List then
            Fail (T, "a list can only stand in the last place");
            return (others => <>);
         end if;
         return Read_Fixed (Index);
      end Read_Compared;

      --  The thing T, in the first place, and what it is.
      procedure Read_Thing
        (T : Term; Item : out Operand; Of_Thing : out Thing)
      is
         Found : Natural;
      begin
         Item := (others => <>);
         Of_Thing := A_Section;
         if T.Kind = Text_Term then
            if Kind = Result_Rule then
               Fail
                 (T,
                  "a text in the first place is a section of a note, and "
                  & "this rule is about a result");
            end if;
            Item := (Fixed => Fixed_JSON (T), others => <>);
            return;
         end if;

         Item := Variable_Of (T);
         Found := Known_Index (T.Text);
         if Found = 0 then
            Fail_Without_Value (T);
         elsif Known (Found).Holds = Holds_Value then
            Fail
              (T,
               "':" & To_String (T.Text)
               & "' is a text, a number or a flag and has no names");
         else
            Of_Thing := Thing_Of (Known (Found).Holds);
         end if;
      end Read_Thing;

      --  [thing, name, value], whose three terms are at Thing_At, Name_At
      --  and Value_At.
      procedure Read_Named (Thing_At, Name_At, Value_At : Positive) is
         Name_Term : constant Term := Terms (Name_At);
         Name      : constant String := To_String (Name_Term.Text);
         Item      : Pattern;
         Row       : Natural;
         Holds     : Held_Kind := Holds_Value;
      begin
         if Terms (Thing_At).Kind not in Variable_Term | Text_Term then
            Fail (Terms (Thing_At), Shape_Message);
            return;
         end if;
         Read_Thing (Terms (Thing_At), Item.First, Item.Of_Thing);
         if Failed then
            return;
         end if;

         case Name_Term.Kind is
            when Word_Term =>
               Item.Kind := Name_Pattern;
               Row := Name_Index (Item.Of_Thing, Name_Term.Text);
               if Row = 0 then
                  Fail
                    (Name_Term,
                     Noun (Item.Of_Thing) & " has no name '" & Name
                     & "'; its names are " & Names_Of (Item.Of_Thing));
                  return;
               end if;
               Holds := Held_By (Names (Row).Gives);

            when Text_Term =>
               Item.Kind := Property_Pattern;
               if Item.Of_Thing not in A_Note | A_Result then
                  Fail
                    (Name_Term,
                     "only :note and :result have properties; '" & Name
                     & "' in quotes is one");
                  return;
               end if;

            when Variable_Term | Number_Term | List_Term =>
               Fail (Name_Term, Shape_Message);
               return;
         end case;

         Item.Line := Name_Term.Line;
         Item.Column := Name_Term.Column;
         Item.Name := Name_Term.Text;
         Item.Second := Read_Value (Value_At, Name, Holds);
         Item.Last := Result.Patterns.Last_Index + 1;
         Result.Patterns.Append (Item);
      end Read_Named;

      --  The pattern at Index.
      procedure Read_Pattern (Index : Positive; Inside_Not : Boolean) is
         Whole : constant Term := Terms (Index);
         Head  : Term;
         Found : Natural;

         --  The pattern that begins with the word Head.
         procedure Read_Operator is
            Own  : constant Positive := Result.Patterns.Last_Index + 1;
            Item : Pattern :=
              (Kind   => Operator_Pattern,
               Line   => Head.Line,
               Column => Head.Column,
               Name   => Head.Text,
               Op     => Operators (Found).Op,
               Last   => Own,
               others => <>);
         begin
            if Item.Op /= Has_No_Fit then
               Item.First := Read_Compared (Index + 2, May_Be_List => False);
               if not Failed then
                  Item.Second :=
                    Read_Compared (Index + 3, May_Be_List => True);
               end if;
               Result.Patterns.Append (Item);
               return;
            end if;

            Item.Kind := Not_Pattern;
            Result.Patterns.Append (Item);
            declare
               Outside : constant Natural := Known.Last_Index;
               Next    : Positive := Index + 2;
            begin
               while not Failed and then Next <= Whole.Last loop
                  Read_Pattern (Next, Inside_Not => True);
                  Next := Terms (Next).Last + 1;
               end loop;
               for I in Outside + 1 .. Known.Last_Index loop
                  Add_Once (Result.Inside_Not, Known (I).Name);
               end loop;
               Known.Set_Length (Ada.Containers.Count_Type (Outside));
            end;
            Result.Patterns (Own).Last := Result.Patterns.Last_Index;
         end Read_Operator;

         --  How many terms the pattern has, those inside its lists not
         --  counted.
         function Size return Natural is
            Count : Natural := 0;
            Next  : Positive := Index + 1;
         begin
            while Next <= Whole.Last loop
               Count := Count + 1;
               Next := Terms (Next).Last + 1;
            end loop;
            return Count;
         end Size;
      begin
         if Whole.Kind /= List_Term or else Whole.Last = Index then
            Fail (Whole, Shape_Message);
            return;
         end if;

         Head := Terms (Index + 1);
         if Head.Kind = Word_Term then
            Found := Operator_Index (Head.Text);
            if Found = 0 then
               Fail
                 (Head,
                  "'" & To_String (Head.Text)
                  & "' is no operator; the operators are " & Operator_Names);
            elsif Operators (Found).Op = Has_No_Fit then
               if Inside_Not then
                  Fail (Head, "a not cannot stand inside a not");
               elsif Size = 1 then
                  Fail (Head, "a not needs at least one pattern");
               else
                  Read_Operator;
               end if;
            elsif Size /= 3 then
               Fail (Whole, Shape_Message);
            else
               Read_Operator;
            end if;
         elsif Size /= 3 then
            Fail (Whole, Shape_Message);
         else
            declare
               Name_At : constant Positive := Head.Last + 1;
            begin
               Read_Named
                 (Thing_At => Index + 1,
                  Name_At  => Name_At,
                  Value_At => Terms (Name_At).Last + 1);
            end;
         end if;
      end Read_Pattern;

      Next : Positive := 2;
   begin
      Known.Append
        (case Kind is
            when Note_Rule   =>
              Known_Variable'(Name => +"note", Holds => Holds_Note),
            when Result_Rule =>
              Known_Variable'(Name => +"result", Holds => Holds_Result));

      if Terms.Is_Empty then
         Fail (Term'(others => <>), "a rule needs at least one pattern");
      elsif Terms (1).Kind /= List_Term then
         Fail (Terms (1), Shape_Message);
      elsif Terms (1).Last = 1 then
         Fail (Terms (1), "a rule needs at least one pattern");
      else
         while not Failed and then Next <= Terms (1).Last loop
            Read_Pattern (Next, Inside_Not => False);
            Next := Terms (Next).Last + 1;
         end loop;
      end if;

      if Failed then
         return Rule_Results.Failure (Problem);
      end if;
      Result.Terms := Terms;
      for Variable of Known loop
         Result.Variables.Append (Variable.Name);
      end loop;
      return Rule_Results.Success (Result);
   end Read;

   function From_JSON
     (Item : JSON.Value; Kind : Rule_Kind) return Rule_Results.Result
   is (Read (Term_Text.From_JSON (Item), Kind));

   function To_JSON (Item : Rule) return JSON.Value is
     (Term_Text.To_JSON (Item.Terms));

   function Image (Item : Rule) return String is
     (Term_Text.Image (Item.Terms));

   function Properties (Item : Rule) return Text_Lists.Vector is
      Result : Text_Lists.Vector;
   begin
      for P of Item.Patterns loop
         if P.Kind = Property_Pattern then
            Add_Once (Result, P.Name);
         end if;
      end loop;
      return Result;
   end Properties;

   function Undeclared
     (Item : Rule; Declared : Text_Lists.Vector)
      return Source_Errors.Error_Options.Option is
   begin
      for P of Item.Patterns loop
         if P.Kind = Property_Pattern and then not Declared.Contains (P.Name)
         then
            return Source_Errors.Error_Options.Of_Value
              (Source_Errors.Make
                 ("the schema has no field '" & To_String (P.Name) & "'",
                  P.Line, P.Column));
         end if;
      end loop;
      return Source_Errors.Error_Options.None;
   end Undeclared;

   function Reads_Body (Item : Rule) return Boolean is
     (for some P of Item.Patterns =>
        P.Kind = Name_Pattern
        and then (P.Of_Thing in A_Section | A_Block
                  or else (P.Of_Thing = A_Note
                           and then (P.Name = "sections"
                                     or else P.Name = "blocks"))));

   --  The first variable of Message at From or later: First is its `:` and
   --  Last the last character of its name. First is 0 when there is none.
   procedure Find_Variable
     (Message : String; From : Positive; First, Last : out Natural)
   is
      subtype Letter is Character
      with Static_Predicate => Letter in 'A' .. 'Z' | 'a' .. 'z' | '_';
      subtype Digit is Character range '0' .. '9';
   begin
      for I in From .. Message'Last - 1 loop
         if Message (I) = ':'
           and then Message (I + 1) in Letter
           and then (I = Message'First or else Message (I - 1) /= ':')
         then
            First := I;
            Last := I + 1;
            while Last < Message'Last
              and then Message (Last + 1) in Letter | Digit
            loop
               Last := Last + 1;
            end loop;
            return;
         end if;
      end loop;
      First := 0;
      Last := 0;
   end Find_Variable;

   function Message_Problem
     (Item : Rule; Message : String) return Optional_Text.Option
   is
      From        : Positive := Message'First;
      First, Last : Natural;
   begin
      loop
         Find_Variable (Message, From, First, Last);
         exit when First = 0;
         declare
            Name : constant Unbounded_String := +Message (First + 1 .. Last);
            Said : constant String := "'" & Message (First .. Last) & "'";
         begin
            if not Item.Variables.Contains (Name) then
               return Optional_Text.Of_Value
                 (+(Said & " in the message "
                    & (if Item.Inside_Not.Contains (Name)
                       then "has a value only inside a not"
                       else "is no variable of the rule")));
            end if;
         end;
         From := Last + 1;
      end loop;
      return Optional_Text.None;
   end Message_Problem;

   ---------------------------------------------------------------------------
   --  Working a rule out
   ---------------------------------------------------------------------------

   --  A variable with its value: a block is the object of the data tree, a
   --  section its heading path.
   type Binding is record
      Name     : Unbounded_String;
      Item     : JSON.Value;
      Is_Block : Boolean := False;
   end record;

   package Binding_Vectors is new Ada.Containers.Vectors (Positive, Binding);

   --  The index in Held of the variable Name, or 0.
   function Held_Index
     (Held : Binding_Vectors.Vector; Name : Unbounded_String) return Natural
   is
   begin
      for I in 1 .. Held.Last_Index loop
         if Held (I).Name = Name then
            return I;
         end if;
      end loop;
      return 0;
   end Held_Index;

   function Is_List (V : JSON.Value) return Boolean is
     (JSON.Kind_Of (V) = JSON.JSON_Array);

   function Is_Null (V : JSON.Value) return Boolean is
     (JSON.Kind_Of (V) = JSON.JSON_Null);

   --  The member Key of V, or null when V has none.
   function Member_Of (V : JSON.Value; Key : String) return JSON.Value is
     (if JSON.Kind_Of (V) = JSON.JSON_Object and then JSON.Has_Member (V, Key)
      then JSON.Member_Value (V, Key)
      else JSON.Null_Value);

   --  The section of Data with the heading path Path, or null. The path ""
   --  is the text above the first heading and no section.
   function Section_At (Data : JSON.Value; Path : String) return JSON.Value is
     (if Path = "" then JSON.Null_Value
      else Member_Of (Member_Of (Member_Of (Data, "body"), "sections"), Path));

   --  The `line` of a block or a section, or 0.
   function Line_Of (V : JSON.Value) return Natural is
      Line : constant JSON.Value := Member_Of (V, "line");
   begin
      return
        (if JSON.Kind_Of (Line) = JSON.JSON_Integer
         then Natural (JSON.As_Integer (Line))
         else 0);
   end Line_Of;

   --  The first folder of the note's path, or null for a note in none.
   function Folder_Of (Data : JSON.Value) return JSON.Value is
      Path : constant JSON.Value := Member_Of (Data, "path");
   begin
      if JSON.Kind_Of (Path) = JSON.JSON_String then
         declare
            Text : constant String := JSON.As_String (Path);
         begin
            for I in Text'Range loop
               if Text (I) = '/' then
                  return JSON.Make_String (Text (Text'First .. I - 1));
               end if;
            end loop;
         end;
      end if;
      return JSON.Null_Value;
   end Folder_Of;

   function File_Name_Of (Data : JSON.Value) return JSON.Value is
      Path : constant JSON.Value := Member_Of (Data, "path");
   begin
      if JSON.Kind_Of (Path) /= JSON.JSON_String then
         return JSON.Null_Value;
      end if;
      declare
         Text : constant String := JSON.As_String (Path);
         Stem : constant Note_Text.Span := Note_Text.Filename_Stem (Text);
      begin
         return JSON.Make_String
           (Text (Text'First + Stem.First .. Text'First + Stem.Stop - 1));
      end;
   end File_Name_Of;

   --  The answer of the JsonLogic operator Name on A and B. They are read as
   --  data, so an object in a result is never taken for a rule.
   function Logic (Name : String; A, B : JSON.Value) return Boolean is
      function Read (Key : String) return JSON.Value is
        (JSON.Make_Object ([(+"var", JSON.Make_String (Key))]));

      Rule : constant JSON.Value :=
        JSON.Make_Object
          ([(+Name, JSON.Make_Array ([Read ("a"), Read ("b")]))]);
   begin
      return JSON_Logic.Truthy
        (JSON_Logic.Evaluate
           (Rule,
            (Data   => JSON.Make_Object ([(+"a", A), (+"b", B)]),
             others => <>)));
   end Logic;

   function Holds (Op : Operator; A, B : JSON.Value) return Boolean is
     (case Op is
        when Is_Equal            => JSON_Logic.Loosely_Equal (A, B),
        when Is_Not_Equal        => not JSON_Logic.Loosely_Equal (A, B),
        when Is_Less             => Logic ("<", A, B),
        when Is_Less_Or_Equal    => Logic ("<=", A, B),
        when Is_Greater          => Logic (">", A, B),
        when Is_Greater_Or_Equal => Logic (">=", A, B),
        when Has_Text            => Logic ("in", B, A),
        when Has_Prefix          => Logic ("starts_with", A, B),
        when Fits_Regex          => Logic ("regexp", B, A),
        when Fits_Glob           => Logic ("glob", B, A),
        when Has_No_Fit          => raise Program_Error)
   with Pre => Op /= Has_No_Fit;

   --  Holds with the list List: for one of its items, and for Is_Not_Equal
   --  for all of them.
   function Holds_In_List
     (Op : Operator; A, List : JSON.Value) return Boolean
   is
     (if Op = Is_Not_Equal
      then (for all I in 1 .. JSON.Length (List) =>
              Holds (Op, A, JSON.Element (List, I)))
      else (for some I in 1 .. JSON.Length (List) =>
              Holds (Op, A, JSON.Element (List, I))))
   with Pre => Is_List (List);

   --  Calls Report for every way Item fits Data, with the variables that have
   --  a value and the line of the block or section reached last, until Report
   --  sets Stop.
   procedure Search
     (Item   : Rule;
      Data   : JSON.Value;
      Report : not null access procedure
        (Held : Binding_Vectors.Vector; Line : Natural; Stop : out Boolean))
   is
      --  The variables with a value; those of a pattern are taken off again
      --  when the patterns below it have been tried.
      Held  : Binding_Vectors.Vector;
      Steps : Natural := 0;

      procedure Count_Step is
      begin
         Steps := Steps + 1;
         if Steps >= Step_Limit then
            raise Too_Long;
         end if;
      end Count_Step;

      function Value_Of (Item : Operand) return JSON.Value is
        (if Item.Is_Variable
         then Held (Held_Index (Held, Item.Variable)).Item
         else Item.Fixed);

      --  Whether V is the value Wanted, or one of the list Wanted fixes.
      function Agrees (Wanted : Operand; Op : Operator; V : JSON.Value)
        return Boolean
      is
        (if not Wanted.Is_Variable and then Is_List (Wanted.Fixed)
         then Holds_In_List (Op, V, Wanted.Fixed)
         else Holds (Op, V, Value_Of (Wanted)));

      --  Tries the patterns from Index to Last and calls Done for every way
      --  they fit, until it sets Stop.
      procedure Try
        (Index : Positive;
         Last  : Natural;
         Line  : Natural;
         Done  : not null access procedure
           (Line : Natural; Stop : out Boolean);
         Stop  : out Boolean);

      --  Whether nothing fits the patterns from First to Last.
      function Nothing_Fits (First : Positive; Last : Natural) return Boolean
      is
         Found   : Boolean := False;
         Stopped : Boolean;

         procedure Take (Line : Natural; Stop : out Boolean) is
            pragma Unreferenced (Line);
         begin
            Found := True;
            Stop := True;
         end Take;
      begin
         Try (First, Last, 0, Take'Access, Stopped);
         return not Found;
      end Nothing_Fits;

      --  Try for the pattern at Index, which reads a name or a property.
      procedure Try_Named
        (Index : Positive;
         Last  : Natural;
         Line  : Natural;
         Done  : not null access procedure
           (Line : Natural; Stop : out Boolean);
         Stop  : out Boolean)
      is
         P    : Pattern renames Item.Patterns (Index);
         Name : constant String := To_String (P.Name);

         Is_Name     : constant Boolean := P.Kind = Name_Pattern;
         Gives_Block : constant Boolean := Is_Name and then Name = "blocks";

         Whole : constant JSON.Value :=
           (case P.Of_Thing is
              when A_Note | A_Result => Data,
              when A_Block           => Value_Of (P.First),
              when A_Section         =>
                Section_At (Data, JSON.As_String (Value_Of (P.First))));

         --  Goes on below with V in the last place, when it fits there.
         procedure Offer (V : JSON.Value; Reached : Natural) is
         begin
            if Is_Null (V) then
               return;
            elsif P.Second.Is_Variable
              and then Held_Index (Held, P.Second.Variable) = 0
            then
               Held.Append
                 (Binding'
                    (Name     => P.Second.Variable,
                     Item     => V,
                     Is_Block => Gives_Block));
               Try (Index + 1, Last, Reached, Done, Stop);
               Held.Delete_Last;
            elsif Agrees (P.Second, Is_Equal, V) then
               Try (Index + 1, Last, Reached, Done, Stop);
            end if;
         end Offer;

         function Value return JSON.Value is
           (if not Is_Name then
              Member_Of
                (Member_Of
                   (Data,
                    (if P.Of_Thing = A_Note then "frontmatter" else "data")),
                 Name)
            elsif Gives_Block then
              Member_Of (Member_Of (Data, "body"), "blocks")
            elsif Name = "folder" then Folder_Of (Data)
            elsif Name = "file_name" then File_Name_Of (Data)
            else Member_Of (Whole, Name));

         Reached : constant Natural :=
           (if P.Of_Thing in A_Block | A_Section then Line_Of (Whole)
            else Line);
      begin
         Stop := False;
         if Is_Name and then Name = "sections" then
            declare
               Sections : constant JSON.Value :=
                 Member_Of (Member_Of (Data, "body"), "sections");
            begin
               if JSON.Kind_Of (Sections) = JSON.JSON_Object then
                  for I in 1 .. JSON.Length (Sections) loop
                     Count_Step;
                     Offer
                       (JSON.Make_String (JSON.Member_Key (Sections, I)),
                        Line_Of (JSON.Member_At (Sections, I)));
                     exit when Stop;
                  end loop;
               end if;
            end;
            return;
         end if;

         declare
            V : constant JSON.Value := Value;
         begin
            if not Is_List (V) then
               Offer (V, Reached);
               return;
            end if;
            for I in 1 .. JSON.Length (V) loop
               Count_Step;
               Offer
                 (JSON.Element (V, I),
                  (if Gives_Block then Line_Of (JSON.Element (V, I))
                   else Reached));
               exit when Stop;
            end loop;
         end;
      end Try_Named;

      procedure Try
        (Index : Positive;
         Last  : Natural;
         Line  : Natural;
         Done  : not null access procedure
           (Line : Natural; Stop : out Boolean);
         Stop  : out Boolean) is
      begin
         Stop := False;
         if Index > Last then
            Done (Line, Stop);
            return;
         end if;

         Count_Step;
         declare
            P : Pattern renames Item.Patterns (Index);
         begin
            case P.Kind is
               when Name_Pattern | Property_Pattern =>
                  Try_Named (Index, Last, Line, Done, Stop);

               when Operator_Pattern =>
                  if Agrees (P.Second, P.Op, Value_Of (P.First)) then
                     Try (Index + 1, Last, Line, Done, Stop);
                  end if;

               when Not_Pattern =>
                  if Nothing_Fits (Index + 1, P.Last) then
                     Try (P.Last + 1, Last, Line, Done, Stop);
                  end if;
            end case;
         end;
      end Try;

      procedure Report_Fit (Line : Natural; Stop : out Boolean) is
      begin
         Report (Held, Line, Stop);
      end Report_Fit;

      Stopped : Boolean;
   begin
      Try (1, Item.Patterns.Last_Index, 0, Report_Fit'Access, Stopped);
   exception
      when JSON_Logic.Pattern_Too_Complex =>
         raise Too_Long;
   end Search;

   function Fits (Item : Rule; Data : JSON.Value) return Boolean is
      Found : Boolean := False;

      procedure Take
        (Held : Binding_Vectors.Vector; Line : Natural; Stop : out Boolean)
      is
         pragma Unreferenced (Held, Line);
      begin
         Found := True;
         Stop := True;
      end Take;
   begin
      Search (Item, Data, Take'Access);
      return Found;
   end Fits;

   --  Message with the value of each variable in its place. The two that a
   --  rule starts at are not in Held.
   function Filled
     (Message : String; Held : Binding_Vectors.Vector; Data : JSON.Value)
      return Unbounded_String
   is
      function As_Text (V : JSON.Value) return String is
        (case JSON.Kind_Of (V) is
           when JSON.JSON_String => JSON.As_String (V),
           when JSON.JSON_Null   => "",
           when others           => JSON.To_String (V));

      function Text_Of (Name : String) return String is
         Index : constant Natural := Held_Index (Held, +Name);
      begin
         if Index = 0 then
            return As_Text
              (Member_Of (Data, (if Name = "note" then "path"
                                 else "outcome")));
         elsif Held (Index).Is_Block then
            return As_Text (Member_Of (Held (Index).Item, "text"));
         end if;
         return As_Text (Held (Index).Item);
      end Text_Of;

      Result      : Unbounded_String;
      From        : Positive := Message'First;
      First, Last : Natural;
   begin
      loop
         Find_Variable (Message, From, First, Last);
         exit when First = 0;
         Append (Result, Message (From .. First - 1));
         Append (Result, Text_Of (Message (First + 1 .. Last)));
         From := Last + 1;
      end loop;
      Append (Result, Message (From .. Message'Last));
      return Result;
   end Filled;

   function Every_Fit
     (Item : Rule; Data : JSON.Value; Message : String)
      return Fit_Vectors.Vector
   is
      function Hash (Item : Fit) return Ada.Containers.Hash_Type is
        (Ada.Strings.Unbounded.Hash (Item.Message));

      package Fit_Sets is new Ada.Containers.Hashed_Sets
        (Fit, Hash, "=");

      Result : Fit_Vectors.Vector;
      Seen   : Fit_Sets.Set;

      procedure Take
        (Held : Binding_Vectors.Vector; Line : Natural; Stop : out Boolean)
      is
         Found : constant Fit :=
           (Message => Filled (Message, Held, Data), Line => Line);
      begin
         Stop := False;
         if not Seen.Contains (Found) then
            Seen.Insert (Found);
            Result.Append (Found);
         end if;
      end Take;
   begin
      Search (Item, Data, Take'Access);
      return Result;
   end Every_Fit;

   function Path_Only (Item : Rule) return Rule is
      --  The variables with a value from a pattern that stays, and those
      --  with one from a pattern that is left out.
      Given   : Text_Lists.Vector;
      Unknown : Text_Lists.Vector;

      function Has_Value (Value : Operand) return Boolean is
        (not Value.Is_Variable or else Given.Contains (Value.Variable));

      --  Whether the pattern at Index stays. The variable it gives a value
      --  is then in Given.
      function Stays (Index : Positive) return Boolean is
         P : Pattern renames Item.Patterns (Index);
      begin
         case P.Kind is
            when Name_Pattern =>
               if P.Of_Thing /= A_Note
                 or else To_String (P.Name)
                         not in "path" | "folder" | "file_name"
                 or else (P.Second.Is_Variable
                          and then Unknown.Contains (P.Second.Variable))
               then
                  return False;
               end if;
               if P.Second.Is_Variable then
                  Add_Once (Given, P.Second.Variable);
               end if;
               return True;

            when Property_Pattern =>
               return False;

            when Operator_Pattern =>
               return Has_Value (P.First) and then Has_Value (P.Second);

            when Not_Pattern =>
               declare
                  Outside : constant Ada.Containers.Count_Type :=
                    Given.Length;
                  Result  : constant Boolean :=
                    (for all I in Index + 1 .. P.Last => Stays (I));
               begin
                  Given.Set_Length (Outside);
                  return Result;
               end;
         end case;
      end Stays;

      Terms   : Language.Term_Vectors.Vector;
      Term_At : Positive := 2;
      Index   : Positive := 1;
   begin
      Terms.Append (Term'(Kind => List_Term, others => <>));
      while Index <= Item.Patterns.Last_Index loop
         declare
            P     : Pattern renames Item.Patterns (Index);
            Stop  : constant Positive := Item.Terms (Term_At).Last;
            Moved : constant Natural := Term_At - Terms.Last_Index - 1;
         begin
            if Stays (Index) then
               for I in Term_At .. Stop loop
                  Terms.Append (Item.Terms (I));
                  Terms (Terms.Last_Index).Last := Item.Terms (I).Last - Moved;
               end loop;
            elsif P.Kind in Name_Pattern | Property_Pattern
              and then P.Second.Is_Variable
              and then not Given.Contains (P.Second.Variable)
            then
               Add_Once (Unknown, P.Second.Variable);
            end if;
            Term_At := Stop + 1;
            Index := P.Last + 1;
         end;
      end loop;
      Terms (1).Last := Terms.Last_Index;

      --  What stays is a rule of its own: each variable in it has its value
      --  from a pattern that stays too.
      return
        (if Terms.Last_Index = 1 then (Terms => Terms, others => <>)
         else Rule_Results.Value (Read (Terms, Note_Rule)));
   end Path_Only;

end Synapse.Core.Patterns;
