with Ada.Strings.Fixed;

with Synapse.Core.Patterns;
with Synapse.Core.Schema_Pattern;
with Synapse.Core.Schema_Rules;
with Synapse.Core.Decimal_Image;

package body Synapse.Core.Schema_Checks is

   use Ada.Strings.Unbounded;
   use JSON;

   subtype Value is JSON.Value;

   Per_Item_Key_Names : constant array (1 .. 3) of Unbounded_String :=
     [To_Unbounded_String ("when"), To_Unbounded_String ("for_each"),
      To_Unbounded_String ("where")];

   function Bad (Message : String) return Check_Result is
     (Note_Schema.Check_Results.Failure (To_Unbounded_String (Message)));

   function Unknown_Key
     (V : Value; Allowed : String; Key : out Unbounded_String) return Boolean
   is
   begin
      if Kind_Of (V) /= JSON_Object then
         Key := To_Unbounded_String ("<non-mapping>");
         return True;
      end if;
      for I in 1 .. Length (V) loop
         declare
            Name : constant String := Member_Key (V, I);
         begin
            if Ada.Strings.Fixed.Index
                (" " & Allowed & " ", " " & Name & " ") =
              0
            then
               Key := To_Unbounded_String (Name);
               return True;
            end if;
         end;
      end loop;
      return False;
   end Unknown_Key;

   --  The name a pattern fault is reported under, so messages are stable.
   function Fault_Name (F : Schema_Pattern.Fault) return String is
     (case F is when Schema_Pattern.None => "",
        when Schema_Pattern.Invalid_Escape => "InvalidEscape",
        when Schema_Pattern.Unterminated_Class => "UnterminatedClass",
        when Schema_Pattern.Empty_Class => "EmptyClass",
        when Schema_Pattern.Invalid_Quantifier => "InvalidQuantifier",
        when Schema_Pattern.Unsupported_Construct => "UnsupportedConstruct");

   function Pattern_Fault (Pattern : String) return String is
     (Fault_Name (Schema_Pattern.Validate (Pattern)));

   function Boolean_Rule
     (V : Value; Key, Prefix : String) return Check_Result is
     (if Has (V, Key) and then Kind_Of (Child (V, Key)) /= JSON_Boolean then
        Bad (Prefix & ": must be boolean")
      else Fine);

   function Integer_Rule
     (V       : Value; Key, Prefix : String; Lowest : Long_Long_Integer;
      Too_Low : String) return Check_Result
   is
   begin
      if not Has (V, Key) then
         return Fine;
      end if;
      if Kind_Of (Child (V, Key)) /= JSON_Integer then
         return Bad (Prefix & ": must be integer");
      end if;
      if As_Integer (Child (V, Key)) < Lowest then
         return Bad (Prefix & ": " & Too_Low);
      end if;
      return Fine;
   end Integer_Rule;

   --  The first operator name in Rule that is neither built in nor in Ops.
   function First_Unknown_Operator
     (Rule :     Value; Ops : JSON_Logic.Operator_Set'Class;
      Name : out Unbounded_String) return Boolean
   is
   begin
      case Kind_Of (Rule) is
         when JSON_Object =>
            if Length (Rule) = 1 then
               declare
                  Operator : constant String := Member_Key (Rule, 1);
               begin
                  if not JSON_Logic.Is_Built_In (Operator)
                    and then not Ops.Has_Operator (Operator)
                  then
                     Name := To_Unbounded_String (Operator);
                     return True;
                  end if;
                  return
                    First_Unknown_Operator (Member_At (Rule, 1), Ops, Name);
               end;
            end if;
            for I in 1 .. Length (Rule) loop
               if First_Unknown_Operator (Member_At (Rule, I), Ops, Name) then
                  return True;
               end if;
            end loop;
            return False;

         when JSON_Array =>
            for I in 1 .. Length (Rule) loop
               if First_Unknown_Operator (Element (Rule, I), Ops, Name) then
                  return True;
               end if;
            end loop;
            return False;

         when others =>
            return False;
      end case;
   end First_Unknown_Operator;

   --  The rule under Key of an entry (`when` or `where`): no bare null and
   --  no unknown operator, reported under "<Prefix>.<Key>".
   function Condition_Rule
     (Item : Value; Key, Prefix : String;
      Ops  : JSON_Logic.Operator_Set'Class) return Check_Result
   is
      Converted : Schema_Rules.Rule_Result;
      Name      : Unbounded_String;
   begin
      if not Has (Item, Key) then
         return Fine;
      end if;
      Converted := Schema_Rules.To_Rule (Child (Item, Key));
      if not Converted.Found then
         return Bad (Prefix & "." & Key & ": a bare null is not valid here");
      end if;
      if First_Unknown_Operator (Converted.Value, Ops, Name) then
         return
           Bad
             (Prefix & "." & Key & ": unknown operator '" & To_String (Name) &
              "'");
      end if;
      return Fine;
   end Condition_Rule;

   --  An entry with `fails_when`: its patterns are read, `when`, `for_each`
   --  and `where` cannot stand beside it, and `on` is `create`.
   function Patterns_Rule
     (Item : Value; Prefix : String; Rule : Value) return Check_Result
   is
      Read : constant Patterns.Rule_Results.Result :=
        Patterns.From_JSON (Rule, Patterns.Note_Rule);
   begin
      for Key of Per_Item_Key_Names loop
         if Has (Item, To_String (Key)) then
            return
              Bad
                (Prefix & "." & To_String (Key) &
                 ": cannot stand beside fails_when");
         end if;
      end loop;
      if Has (Item, "on")
        and then
        (not String_At (Item, "on") or else Text_At (Item, "on") /= "create")
      then
         return Bad (Prefix & ".on: must be 'create'");
      end if;
      if not Patterns.Rule_Results.Is_Success (Read) then
         return
           Bad
             (Prefix & "." & Schema_Rules.Patterns_Key & ": " &
              To_String (Patterns.Rule_Results.Error (Read).Message));
      end if;
      return Fine;
   end Patterns_Rule;

   --  `when`, `for_each` and `where`: allowed only Per_Item; then `when` and
   --  `where` are rules, `for_each` a non-empty string, and `where` needs
   --  `for_each`. `on` stands only beside `fails_when`.
   function Per_Item_Keys
     (Item     : Value; Prefix : String; Ops : JSON_Logic.Operator_Set'Class;
      Per_Item : Boolean) return Check_Result
   is
   begin
      if not Per_Item then
         for Key of Per_Item_Key_Names loop
            if Has (Item, To_String (Key)) then
               return Bad (Prefix & "." & To_String (Key) & ": unsupported key");
            end if;
         end loop;
         if Has (Item, "on") then
            return Bad (Prefix & ".on: unsupported key");
         end if;
         return Fine;
      end if;

      if Has (Item, "on") then
         return Bad (Prefix & ".on: needs fails_when");
      end if;
      if Has (Item, "for_each")
        and then
        (not String_At (Item, "for_each")
         or else Text_At (Item, "for_each") = "")
      then
         return Bad (Prefix & ".for_each: must be a non-empty string");
      end if;
      if Has (Item, "where") and then not Has (Item, "for_each") then
         return Bad (Prefix & ".where: needs for_each");
      end if;
      declare
         When_Result : constant Check_Result :=
           Condition_Rule (Item, "when", Prefix, Ops);
      begin
         if not Note_Schema.Check_Results.Is_Success (When_Result) then
            return When_Result;
         end if;
      end;
      return Condition_Rule (Item, "where", Prefix, Ops);
   end Per_Item_Keys;

   function Entry_Rule
     (Item     : Value; Section : String; Index : Natural;
      Ops      : JSON_Logic.Operator_Set'Class; With_Severity : Boolean;
      Per_Item : Boolean) return Check_Result
   is
      Prefix : constant String                   :=
        "schema." & Section & "[" & Decimal_Image.Image (Index) & "]";
      Shape  : constant Schema_Rules.Entry_Shape :=
        Schema_Rules.Shape_Of (Item);
   begin
      if not Shape.Is_Rule then
         return Bad (Prefix & ": exactly one rule operator is required");
      end if;
      if Shape.Message_Invalid then
         return Bad (Prefix & ".message: must be string");
      end if;
      declare
         Keys_Result : constant Check_Result :=
           (if Per_Item and then Schema_Rules.Has_Patterns (Shape)
            then Patterns_Rule (Item, Prefix, Shape.Rule)
            else Per_Item_Keys (Item, Prefix, Ops, Per_Item));
      begin
         if not Note_Schema.Check_Results.Is_Success (Keys_Result) then
            return Keys_Result;
         end if;
      end;

      if With_Severity then
         if not String_At (Item, "severity") then
            return Bad (Prefix & ".severity: required string is missing");
         end if;
         if not Note_Schema.Parse_Severity (Text_At (Item, "severity")).Found
         then
            return
              Bad
                (Prefix & ".severity: unsupported value '" &
                 Text_At (Item, "severity") & "'");
         end if;
      end if;

      if Per_Item and then Schema_Rules.Has_Patterns (Shape) then
         return Fine;
      end if;
      declare
         Converted : constant Schema_Rules.Rule_Result :=
           Schema_Rules.To_Rule (Schema_Rules.Rule_Object (Shape));
         Name      : Unbounded_String;
      begin
         if not Converted.Found then
            return
              Bad
                (Prefix & "." & To_String (Shape.Key) &
                 ": a bare null is not valid here");
         end if;
         if First_Unknown_Operator (Converted.Value, Ops, Name) then
            return
              Bad (Prefix & ": unknown operator '" & To_String (Name) & "'");
         end if;
      end;
      return Fine;
   end Entry_Rule;

end Synapse.Core.Schema_Checks;
