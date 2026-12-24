with Ada.Strings.Fixed;

package body Synapse.Core.Language.Terms is

   use Ada.Strings.Unbounded;

   Variable_Key : constant String := "variable";
   Name_Key     : constant String := "name";

   function Image (Terms : Term_Vectors.Vector) return String is
      Result : Unbounded_String;

      procedure Add (Index : Positive) is
         T    : constant Term := Terms (Index);
         Next : Positive := Index + 1;
      begin
         case T.Kind is
            when Variable_Term =>
               Append (Result, ":" & T.Text);

            when Word_Term =>
               Append (Result, T.Text);

            when Text_Term =>
               Append
                 (Result,
                  JSON.To_String (JSON.Make_String (To_String (T.Text))));

            when Number_Term =>
               Append
                 (Result,
                  Ada.Strings.Fixed.Trim
                    (Long_Long_Integer'Image (T.Number), Ada.Strings.Left));

            when List_Term =>
               Append (Result, "[");
               while Next <= T.Last loop
                  if Next > Index + 1 then
                     Append (Result, ", ");
                  end if;
                  Add (Next);
                  Next := Terms (Next).Last + 1;
               end loop;
               Append (Result, "]");
         end case;
      end Add;
   begin
      if not Terms.Is_Empty then
         Add (Terms.First_Index);
      end if;
      return To_String (Result);
   end Image;

   function To_JSON (Terms : Term_Vectors.Vector) return JSON.Value is

      function Tagged_Text
        (Key : String; Text : Unbounded_String) return JSON.Value
      is (JSON.Make_Object
            ([(Key  => To_Unbounded_String (Key),
               Item => JSON.Make_String (To_String (Text)))]));

      function Converted (Index : Positive) return JSON.Value is
         T : constant Term := Terms (Index);
      begin
         case T.Kind is
            when Variable_Term =>
               return Tagged_Text (Variable_Key, T.Text);

            when Word_Term =>
               if T.Text = "True" or else T.Text = "False" then
                  return JSON.Make_Boolean (T.Text = "True");
               end if;
               return Tagged_Text (Name_Key, T.Text);

            when Text_Term =>
               return JSON.Make_String (To_String (T.Text));

            when Number_Term =>
               return JSON.Make_Integer (T.Number);

            when List_Term =>
               declare
                  Items : JSON.Value_Array (1 .. T.Last - Index);
                  Count : Natural := 0;
                  Next  : Positive := Index + 1;
               begin
                  while Next <= T.Last loop
                     Count := Count + 1;
                     Items (Count) := Converted (Next);
                     Next := Terms (Next).Last + 1;
                  end loop;
                  return JSON.Make_Array (Items (1 .. Count));
               end;
         end case;
      end Converted;
   begin
      return
        (if Terms.Is_Empty then JSON.Null_Value
         else Converted (Terms.First_Index));
   end To_JSON;

   --  Whether Text is a name as the lexer reads one; only a variable's may
   --  begin with an underscore.
   function Is_Name
     (Text : String; Underscore_First : Boolean) return Boolean
   is (Text'Length > 0
       and then (Text (Text'First) in 'A' .. 'Z' | 'a' .. 'z'
                 or else (Underscore_First and then Text (Text'First) = '_'))
       and then (for all C of Text =>
                   C in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_'));

   function From_JSON (Item : JSON.Value) return Term_Vectors.Vector is
      Result : Term_Vectors.Vector;
      Good   : Boolean := True;

      procedure Add
        (Kind : Term_Kind; Text : String := "";
         Number : Long_Long_Integer := 0) is
      begin
         Result.Append
           (Term'(Kind   => Kind,
                  Text   => To_Unbounded_String (Text),
                  Number => Number,
                  Last   => Result.Last_Index + 1,
                  others => <>));
      end Add;

      procedure Add_Object (Given : JSON.Value) is
      begin
         if JSON.Length (Given) = 1
           and then JSON.Kind_Of (JSON.Member_At (Given, 1))
                    in JSON.JSON_String
         then
            declare
               Key  : constant String := JSON.Member_Key (Given, 1);
               Text : constant String :=
                 JSON.As_String (JSON.Member_At (Given, 1));
            begin
               if Key = Variable_Key
                 and then Is_Name (Text, Underscore_First => True)
               then
                  Add (Variable_Term, Text);
                  return;
               elsif Key = Name_Key
                 and then Is_Name (Text, Underscore_First => False)
                 and then Text not in "True" | "False"
               then
                  Add (Word_Term, Text);
                  return;
               end if;
            end;
         end if;
         Good := False;
      end Add_Object;

      procedure Add_Value (Given : JSON.Value; Depth : Natural) is
      begin
         case JSON.Kind_Of (Given) is
            when JSON.JSON_Array =>
               if Depth >= Max_List_Depth then
                  Good := False;
                  return;
               end if;
               Add (List_Term);
               declare
                  Own : constant Positive := Result.Last_Index;
               begin
                  for I in 1 .. JSON.Length (Given) loop
                     Add_Value (JSON.Element (Given, I), Depth + 1);
                     exit when not Good;
                  end loop;
                  Result (Own).Last := Result.Last_Index;
               end;

            when JSON.JSON_Object =>
               Add_Object (Given);

            when JSON.JSON_String =>
               Add (Text_Term, JSON.As_String (Given));

            when JSON.JSON_Integer =>
               --  The language writes no sign.
               Good := JSON.As_Integer (Given) >= 0;
               Add (Number_Term, Number => JSON.As_Integer (Given));

            when JSON.JSON_Boolean =>
               Add
                 (Word_Term,
                  (if JSON.As_Boolean (Given) then "True" else "False"));

            when JSON.JSON_Null | JSON.JSON_Float | JSON.JSON_Number_String
            =>
               Good := False;
         end case;
      end Add_Value;
   begin
      if JSON.Kind_Of (Item) in JSON.JSON_Array then
         Add_Value (Item, 0);
      end if;
      return (if Good then Result else Term_Vectors.Empty_Vector);
   end From_JSON;

end Synapse.Core.Language.Terms;
