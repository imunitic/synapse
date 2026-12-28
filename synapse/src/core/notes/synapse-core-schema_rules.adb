with Ada.Containers.Vectors;

with Synapse.Core.Patterns;

package body Synapse.Core.Schema_Rules is

   use Ada.Strings.Unbounded;
   use JSON;

   package Name_Vectors is new
     Ada.Containers.Vectors (Positive, Unbounded_String);

   ---------------------------------------------------------------------------
   --  Conversion
   ---------------------------------------------------------------------------

   function Renamed (Key : String) return String
   is (if Key = "eq" then "=="
       elsif Key = "ne" then "!="
       elsif Key = "lt" then "<"
       elsif Key = "lte" then "<="
       elsif Key = "gt" then ">"
       elsif Key = "gte" then ">="
       elsif Key = "not" then "!"
       else Key);

   function To_Rule (Value : JSON.Value) return Rule_Result is
   begin
      case Kind_Of (Value) is
         when JSON_Null =>
            return (Found => False);

         when JSON_Array =>
            declare
               Items : JSON.Value_Array (1 .. Length (Value));
            begin
               for I in Items'Range loop
                  declare
                     Item : constant Rule_Result :=
                       To_Rule (Element (Value, I));
                  begin
                     if not Item.Found then
                        return (Found => False);
                     end if;
                     Items (I) := Item.Value;
                  end;
               end loop;
               return (Found => True, Value => Make_Array (Items));
            end;

         when JSON_Object =>
            declare
               Members : JSON.Member_Array (1 .. Length (Value));
               Rename  : constant Boolean := Length (Value) = 1;
            begin
               for I in Members'Range loop
                  declare
                     Item : constant Rule_Result :=
                       To_Rule (Member_At (Value, I));
                     Key  : constant String := Member_Key (Value, I);
                  begin
                     if not Item.Found then
                        return (Found => False);
                     end if;
                     Members (I) :=
                       (Key  =>
                          To_Unbounded_String
                            (if Rename then Renamed (Key) else Key),
                        Item => Item.Value);
                  end;
               end loop;
               return (Found => True, Value => Make_Object (Members));
            end;

         when others =>
            return (Found => True, Value => Value);
      end case;
   end To_Rule;

   ---------------------------------------------------------------------------
   --  Scans
   ---------------------------------------------------------------------------

   Vocabulary_Prefix : constant String := "vocabularies.";

   --  A one-key `{"var": <string>}` object's path.
   function Var_Path (Rule : JSON.Value; Found : out Boolean) return String is
   begin
      Found :=
        Kind_Of (Rule) = JSON_Object
        and then Length (Rule) = 1
        and then Member_Key (Rule, 1) = "var"
        and then Kind_Of (Member_At (Rule, 1)) = JSON_String;
      return (if Found then As_String (Member_At (Rule, 1)) else "");
   end Var_Path;

   procedure Collect_Stems
     (Rule : JSON.Value; Into : in out Name_Vectors.Vector)
   is
      Is_Var : Boolean;
      Path   : constant String := Var_Path (Rule, Is_Var);
   begin
      if Is_Var then
         if Path'Length >= Vocabulary_Prefix'Length
           and then
             Path (Path'First .. Path'First + Vocabulary_Prefix'Length - 1)
                    = Vocabulary_Prefix
         then
            declare
               Stem : constant String :=
                 Path (Path'First + Vocabulary_Prefix'Length .. Path'Last);
            begin
               for Seen of Into loop
                  if To_String (Seen) = Stem then
                     return;
                  end if;
               end loop;
               Into.Append (To_Unbounded_String (Stem));
            end;
         end if;
         return;
      end if;

      case Kind_Of (Rule) is
         when JSON_Object =>
            for I in 1 .. Length (Rule) loop
               Collect_Stems (Member_At (Rule, I), Into);
            end loop;

         when JSON_Array =>
            for I in 1 .. Length (Rule) loop
               Collect_Stems (Element (Rule, I), Into);
            end loop;

         when others =>
            null;
      end case;
   end Collect_Stems;

   function To_Array (Names : Name_Vectors.Vector) return String_Array is
      Result : String_Array (1 .. Natural (Names.Length));
   begin
      for I in Result'Range loop
         Result (I) := Names (I);
      end loop;
      return Result;
   end To_Array;

   function Vocabulary_Stems (Rule : JSON.Value) return String_Array is
      Names : Name_Vectors.Vector;
   begin
      Collect_Stems (Rule, Names);
      return To_Array (Names);
   end Vocabulary_Stems;

   function References_Var (Rule : JSON.Value; Path : String) return Boolean is
      Is_Var : Boolean;
      Found  : constant String := Var_Path (Rule, Is_Var);
   begin
      if Is_Var then
         return Found = Path;
      end if;
      case Kind_Of (Rule) is
         when JSON_Object =>
            for I in 1 .. Length (Rule) loop
               if References_Var (Member_At (Rule, I), Path) then
                  return True;
               end if;
            end loop;
            return False;

         when JSON_Array =>
            for I in 1 .. Length (Rule) loop
               if References_Var (Element (Rule, I), Path) then
                  return True;
               end if;
            end loop;
            return False;

         when others =>
            return False;
      end case;
   end References_Var;

   function References_Var_Prefix
     (Rule : JSON.Value; Prefix : String) return Boolean
   is
      Is_Var : Boolean;
      Found  : constant String := Var_Path (Rule, Is_Var);
   begin
      if Is_Var then
         return
           Found = Prefix
           or else
             (Found'Length > Prefix'Length
              and then
                Found (Found'First .. Found'First + Prefix'Length - 1)
                = Prefix
              and then Found (Found'First + Prefix'Length) = '.');
      end if;
      case Kind_Of (Rule) is
         when JSON_Object =>
            for I in 1 .. Length (Rule) loop
               if References_Var_Prefix (Member_At (Rule, I), Prefix) then
                  return True;
               end if;
            end loop;
            return False;

         when JSON_Array =>
            for I in 1 .. Length (Rule) loop
               if References_Var_Prefix (Element (Rule, I), Prefix) then
                  return True;
               end if;
            end loop;
            return False;

         when others =>
            return False;
      end case;
   end References_Var_Prefix;

   ---------------------------------------------------------------------------
   --  Entries
   ---------------------------------------------------------------------------

   function Shape_Of (Entry_Value : JSON.Value) return Entry_Shape is
      Found           : Boolean := False;
      Key             : Unbounded_String;
      Rule            : JSON.Value;
      Message_Present : Boolean := False;
      Message_Invalid : Boolean := False;
   begin
      if Kind_Of (Entry_Value) /= JSON_Object then
         return (Is_Rule => False);
      end if;

      for I in 1 .. Length (Entry_Value) loop
         declare
            Name : constant String := Member_Key (Entry_Value, I);
            Item : constant JSON.Value := Member_At (Entry_Value, I);
         begin
            if Name = "message" then
               if Kind_Of (Item) = JSON_String then
                  Message_Present := True;
               else
                  Message_Invalid := True;
               end if;
            elsif Name /= "severity"
              and then Name /= "name"
              and then Name /= "on"
              and then Name /= "when"
              and then Name /= "for_each"
              and then Name /= "where"
            then
               if Found then
                  return (Is_Rule => False);  --  two rule-shaped keys
               end if;
               Found := True;
               Key := To_Unbounded_String (Name);
               Rule := Item;
            end if;
         end;
      end loop;

      if not Found then
         return (Is_Rule => False);
      end if;
      return
        (Is_Rule         => True,
         Key             => Key,
         Rule            => Rule,
         Message_Present => Message_Present,
         Message_Invalid => Message_Invalid);
   end Shape_Of;

   function Rule_Object (Shape : Entry_Shape) return JSON.Value
   is (Make_Object ([(Shape.Key, Shape.Rule)]));

   procedure Collect_From_List
     (List : JSON.Value; Into : in out Name_Vectors.Vector) is
   begin
      if Kind_Of (List) /= JSON_Array then
         return;
      end if;
      for I in 1 .. Length (List) loop
         declare
            Shape : constant Entry_Shape := Shape_Of (Element (List, I));
         begin
            if Shape.Is_Rule and then not Has_Patterns (Shape) then
               declare
                  Converted : constant Rule_Result :=
                    To_Rule (Rule_Object (Shape));
               begin
                  if Converted.Found then
                     Collect_Stems (Converted.Value, Into);
                  end if;
               end;
            end if;
         end;
      end loop;
   end Collect_From_List;

   function Needed_Vocabulary_Stems (Schema : JSON.Value) return String_Array
   is
      Names : Name_Vectors.Vector;
   begin
      if Kind_Of (Schema) = JSON_Object then
         for Key of String_Array'[To_Unbounded_String ("checks"),
                                  To_Unbounded_String ("lints")]
         loop
            if Has_Member (Schema, To_String (Key)) then
                Collect_From_List
                  (Member_Value (Schema, To_String (Key)), Names);
            end if;
         end loop;
      end if;
      return To_Array (Names);
   end Needed_Vocabulary_Stems;

   function Needs_Identity_Scan (Schema : JSON.Value) return Boolean is
   begin
      if Kind_Of (Schema) /= JSON_Object
        or else not Has_Member (Schema, "checks")
      then
         return False;
      end if;
      declare
         Checks : constant JSON.Value := Member_Value (Schema, "checks");
      begin
         if Kind_Of (Checks) /= JSON_Array then
            return False;
         end if;
         for I in 1 .. Length (Checks) loop
            declare
               Shape : constant Entry_Shape := Shape_Of (Element (Checks, I));
            begin
               if Shape.Is_Rule and then not Has_Patterns (Shape) then
                  declare
                     Converted : constant Rule_Result :=
                       To_Rule (Rule_Object (Shape));
                  begin
                     if Converted.Found
                       and then References_Var
                         (Converted.Value, "id_is_unique")
                     then
                        return True;
                     end if;
                  end;
               end if;
            end;
         end loop;
         return False;
      end;
   end Needs_Identity_Scan;

   function Needs_Blocks (Schema : JSON.Value) return Boolean is

      function Reads_Blocks (Value : JSON.Value) return Boolean
      is (References_Var_Prefix (Value, "body.blocks")
          or else References_Var_Prefix (Value, "body.sections"));

      function Patterns_Read_Body (Rule : JSON.Value) return Boolean is
         Read : constant Patterns.Rule_Results.Result :=
           Patterns.From_JSON (Rule, Patterns.Note_Rule);
      begin
         return
           Patterns.Rule_Results.Is_Success (Read)
           and then Patterns.Reads_Body (Patterns.Rule_Results.Value (Read));
      end Patterns_Read_Body;

      function Entry_Needs (Entry_Value : JSON.Value) return Boolean is
         Shape : constant Entry_Shape := Shape_Of (Entry_Value);
      begin
         if Has_Patterns (Shape) then
            return Patterns_Read_Body (Shape.Rule);
         end if;
         if Shape.Is_Rule and then Reads_Blocks (Rule_Object (Shape)) then
            return True;
         end if;
         if Kind_Of (Entry_Value) /= JSON_Object then
            return False;
         end if;
         for Key of String_Array'[To_Unbounded_String ("when"),
                                  To_Unbounded_String ("where")]
         loop
            if Has_Member (Entry_Value, To_String (Key))
              and then
                Reads_Blocks (Member_Value (Entry_Value, To_String (Key)))
            then
               return True;
            end if;
         end loop;
         if Has_Member (Entry_Value, "for_each") then
            declare
               Each : constant JSON.Value :=
                 Member_Value (Entry_Value, "for_each");
            begin
               return
                 Kind_Of (Each) = JSON_String
                 and then As_String (Each) in "body.blocks" | "body.sections";
            end;
         end if;
         return False;
      end Entry_Needs;

   begin
      if Kind_Of (Schema) /= JSON_Object then
         return False;
      end if;
      for Key of String_Array'[To_Unbounded_String ("checks"),
                               To_Unbounded_String ("lints")]
      loop
         if Has_Member (Schema, To_String (Key)) then
            declare
               List : constant JSON.Value :=
                 Member_Value (Schema, To_String (Key));
            begin
               if Kind_Of (List) = JSON_Array then
                  for I in 1 .. Length (List) loop
                     if Entry_Needs (Element (List, I)) then
                        return True;
                     end if;
                  end loop;
               end if;
            end;
         end if;
      end loop;
      return False;
   end Needs_Blocks;

end Synapse.Core.Schema_Rules;
