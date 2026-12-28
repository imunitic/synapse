with Ada.Exceptions;

with Synapse.Core.JSON_Logic;
with Synapse.Core.Patterns;

package body Synapse.Pipeline.Guards is

   use Ada.Strings.Unbounded;
   use type JSON.Kind;

   package Logic renames Synapse.Core.JSON_Logic;
   package Patterns renames Synapse.Core.Patterns;

   function Member (Key : String; Item : JSON.Value) return JSON.Member is
     (Key => To_Unbounded_String (Key), Item => Item);

   function View
     (Outcome, Summary : String; Data : JSON.Value) return JSON.Value is
     (JSON.Make_Object
        ([Member ("outcome", JSON.Make_String (Outcome)),
          Member ("summary", JSON.Make_String (Summary)),
          Member ("data", Data)]));

   --  The member of Result called Key, or null when it has none.
   function Seen (Result : JSON.Value; Key : String) return JSON.Value is
     (if JSON.Kind_Of (Result) = JSON.JSON_Object
        and then JSON.Has_Member (Result, Key)
      then JSON.Member_Value (Result, Key) else JSON.Null_Value);

   --  The name of the first operator in Item that the evaluator does not
   --  have. A one-key object is a rule; any other object is a literal, whose
   --  members are looked into all the same.
   function Unknown_Operator (Item : JSON.Value)
      return Synapse.Core.Optional_Text.Option
   is
      None : constant Synapse.Core.Optional_Text.Option :=
        Synapse.Core.Optional_Text.None;
   begin
      case JSON.Kind_Of (Item) is
         when JSON.JSON_Array =>
            for I in 1 .. JSON.Length (Item) loop
               declare
                  Found : constant Synapse.Core.Optional_Text.Option :=
                    Unknown_Operator (JSON.Element (Item, I));
               begin
                  if Found.Found then
                     return Found;
                  end if;
               end;
            end loop;

         when JSON.JSON_Object =>
            if JSON.Length (Item) = 1
              and then not Logic.Is_Built_In (JSON.Member_Key (Item, 1))
            then
               return Synapse.Core.Optional_Text.Of_Value
                 (To_Unbounded_String (JSON.Member_Key (Item, 1)));
            end if;
            for I in 1 .. JSON.Length (Item) loop
               declare
                  Found : constant Synapse.Core.Optional_Text.Option :=
                    Unknown_Operator (JSON.Member_At (Item, I));
               begin
                  if Found.Found then
                     return Found;
                  end if;
               end;
            end loop;

         when others =>
            null;
      end case;
      return None;
   end Unknown_Operator;

   function Problem (Guard : JSON.Value)
      return Synapse.Core.Optional_Text.Option
   is
   begin
      if JSON.Kind_Of (Guard) /= JSON.JSON_Object
        or else JSON.Length (Guard) /= 1
      then
         return Synapse.Core.Optional_Text.Of_Value
           (To_Unbounded_String
              ("a guard is a single JsonLogic rule, an object with one key "
               & "such as {""=="": [...]}"));
      end if;
      declare
         Unknown : constant Synapse.Core.Optional_Text.Option :=
           Unknown_Operator (Guard);
      begin
         if Unknown.Found then
            return Synapse.Core.Optional_Text.Of_Value
              (To_Unbounded_String
                 ("'" & To_String (Unknown.Value)
                  & "' is not a JsonLogic operator"));
         end if;
      end;
      return Synapse.Core.Optional_Text.None;
   end Problem;

   function Data_Fields_Read (Guard : JSON.Value)
      return Synapse.Core.Text_Lists.Vector
   is
      Prefix : constant String := "data.";
      Found  : Synapse.Core.Text_Lists.Vector;

      --  Adds the field Path reads, when it is a data path.
      procedure Note (Path : String) is
      begin
         if Path'Length <= Prefix'Length
           or else Path (Path'First .. Path'First + Prefix'Length - 1)
                   /= Prefix
         then
            return;
         end if;
         declare
            Rest  : constant String :=
              Path (Path'First + Prefix'Length .. Path'Last);
            Field : Unbounded_String := To_Unbounded_String (Rest);
         begin
            for I in Rest'Range loop
               if Rest (I) = '.' then
                  Field := To_Unbounded_String (Rest (Rest'First .. I - 1));
                  exit;
               end if;
            end loop;
            if Length (Field) > 0 and then not Found.Contains (Field) then
               Found.Append (Field);
            end if;
         end;
      end Note;

      procedure Walk (Item : JSON.Value) is
      begin
         case JSON.Kind_Of (Item) is
            when JSON.JSON_Array =>
               for I in 1 .. JSON.Length (Item) loop
                  Walk (JSON.Element (Item, I));
               end loop;

            when JSON.JSON_Object =>
               if JSON.Length (Item) = 1
                 and then JSON.Member_Key (Item, 1) = "var"
               then
                  declare
                     Path : constant JSON.Value := JSON.Member_At (Item, 1);
                     Read : constant JSON.Value :=
                       (if JSON.Kind_Of (Path) = JSON.JSON_Array
                          and then JSON.Length (Path) > 0
                        then JSON.Element (Path, 1) else Path);
                  begin
                     if JSON.Kind_Of (Read) = JSON.JSON_String then
                        Note (JSON.As_String (Read));
                     end if;
                  end;
               end if;
               for I in 1 .. JSON.Length (Item) loop
                  Walk (JSON.Member_At (Item, I));
               end loop;

            when others =>
               null;
         end case;
      end Walk;
   begin
      if JSON.Kind_Of (Guard) = JSON.JSON_Array then
         declare
            Read : constant Patterns.Rule_Results.Result :=
              Patterns.From_JSON (Guard, Patterns.Result_Rule);
         begin
            return
              (if Patterns.Rule_Results.Is_Success (Read)
               then Patterns.Properties (Patterns.Rule_Results.Value (Read))
               else Found);
         end;
      end if;
      Walk (Guard);
      return Found;
   end Data_Fields_Read;

   --  Whether the patterns Guard holds fit Seen_Result.
   function Patterns_Hold (Guard, Seen_Result : JSON.Value)
      return Guard_Results.Result
   is
      Read : constant Patterns.Rule_Results.Result :=
        Patterns.From_JSON (Guard, Patterns.Result_Rule);
   begin
      if not Patterns.Rule_Results.Is_Success (Read) then
         return Guard_Results.Failure
           ("the guard is no list of patterns: "
            & Patterns.Rule_Results.Error (Read).Message);
      end if;
      return Guard_Results.Success
        (Patterns.Fits (Patterns.Rule_Results.Value (Read), Seen_Result));
   exception
      when Patterns.Too_Long =>
         return Guard_Results.Failure
           (To_Unbounded_String ("the guard takes too long"));
   end Patterns_Hold;

   function Holds
     (Guard : JSON.Value; Result : JSON.Value) return Guard_Results.Result
   is
      Seen_Result : constant JSON.Value :=
        View
          (Outcome =>
             (if JSON.Kind_Of (Seen (Result, "outcome")) = JSON.JSON_String
              then JSON.As_String (Seen (Result, "outcome")) else ""),
           Summary =>
             (if JSON.Kind_Of (Seen (Result, "summary")) = JSON.JSON_String
              then JSON.As_String (Seen (Result, "summary")) else ""),
           Data    => Seen (Result, "data"));
   begin
      if JSON.Kind_Of (Guard) = JSON.JSON_Array then
         return Patterns_Hold (Guard, Seen_Result);
      end if;
      declare
         Answer : constant JSON.Value :=
           Logic.Evaluate (Guard, (Data => Seen_Result, others => <>));
      begin
         if JSON.Kind_Of (Answer) /= JSON.JSON_Boolean then
            return Guard_Results.Failure
              (To_Unbounded_String
                 ("the guard did not come to true or false but to "
                  & JSON.To_String (Answer)));
         end if;
         return Guard_Results.Success (JSON.As_Boolean (Answer));
      end;
   exception
      when E : Logic.Unknown_Operator =>
         return Guard_Results.Failure
           (To_Unbounded_String
              ("the guard names an operator that does not exist: "
               & Ada.Exceptions.Exception_Message (E)));
      when Logic.Invalid_Arguments =>
         return Guard_Results.Failure
           (To_Unbounded_String
              ("the guard gives an operator too few arguments"));
      when E : Logic.Pattern_Too_Complex =>
         return Guard_Results.Failure
           (To_Unbounded_String
              ("the guard has a pattern that is too complex: "
               & Ada.Exceptions.Exception_Message (E)));
   end Holds;

   --  Whether an operator anywhere in Item reads the result.
   function Reads_Result (Item : JSON.Value) return Boolean is
   begin
      case JSON.Kind_Of (Item) is
         when JSON.JSON_Array =>
            return (for some I in 1 .. JSON.Length (Item) =>
                      Reads_Result (JSON.Element (Item, I)));

         when JSON.JSON_Object =>
            return (JSON.Length (Item) = 1
                    and then JSON.Member_Key (Item, 1) in
                               "var" | "missing" | "missing_some")
              or else (for some I in 1 .. JSON.Length (Item) =>
                         Reads_Result (JSON.Member_At (Item, I)));

         when others =>
            return False;
      end case;
   end Reads_Result;

   function Always_True (Guard : JSON.Value) return Boolean is
   begin
      if Reads_Result (Guard) then
         return False;
      end if;
      declare
         Answer : constant Guard_Results.Result :=
           Holds (Guard, JSON.Null_Value);
      begin
         return Guard_Results.Is_Success (Answer)
           and then Guard_Results.Value (Answer);
      end;
   end Always_True;

end Synapse.Pipeline.Guards;
