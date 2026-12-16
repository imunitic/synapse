with Synapse.Pipeline.Guards;
with Synapse.Pipeline.Outcomes;

package body Synapse.Pipeline.Choices is

   use Ada.Strings.Unbounded;
   use type JSON.Kind;

   Cases_Key    : constant String := "cases";
   Else_Key     : constant String := "else";
   When_Key     : constant String := "when";
   Pipeline_Key : constant String := "pipeline";

   function Member (Key : String; Item : JSON.Value) return JSON.Member is
     (Key => To_Unbounded_String (Key), Item => Item);

   --  "case N", for a message.
   function Case_Text (Position : Positive) return String is
      Image : constant String := Positive'Image (Position);
   begin
      return "case " & Image (Image'First + 1 .. Image'Last);
   end Case_Text;

   function Is_Given (Item : Choice) return Boolean is
     (Length (Item.Otherwise) > 0);

   --  Whether the member Key of Item is there and is a name a pipeline can
   --  have: what an outcome's word may be, a definition's name may be.
   function Names_Pipeline (Item : JSON.Value; Key : String) return Boolean is
     (JSON.Has_Member (Item, Key)
      and then JSON.Kind_Of (JSON.Member_Value (Item, Key)) = JSON.JSON_String
      and then Outcomes.Is_Word
                 (JSON.As_String (JSON.Member_Value (Item, Key))));

   --  The first member of Item that is called neither First nor Second.
   function Other_Member (Item : JSON.Value; First, Second : String)
      return Synapse.Core.Optional_Text.Option is
   begin
      for I in 1 .. JSON.Length (Item) loop
         if JSON.Member_Key (Item, I) not in First | Second then
            return Synapse.Core.Optional_Text.Of_Value
              (To_Unbounded_String (JSON.Member_Key (Item, I)));
         end if;
      end loop;
      return Synapse.Core.Optional_Text.None;
   end Other_Member;

   function Found (Text : String) return Synapse.Core.Optional_Text.Option is
     (Synapse.Core.Optional_Text.Of_Value (To_Unbounded_String (Text)));

   --  What is wrong with the case at Position.
   function Case_Problem (Item : JSON.Value; Position : Positive)
      return Synapse.Core.Optional_Text.Option
   is
      Label : constant String := Case_Text (Position);
   begin
      if JSON.Kind_Of (Item) /= JSON.JSON_Object then
         return Found
           (Label & " is not an object with ""when"" and ""pipeline""");
      end if;
      declare
         Other : constant Synapse.Core.Optional_Text.Option :=
           Other_Member (Item, When_Key, Pipeline_Key);
      begin
         if Other.Found then
            return Found
              (Label & " has """ & To_String (Other.Value)
               & """; a case has only ""when"" and ""pipeline""");
         end if;
      end;
      if not JSON.Has_Member (Item, When_Key) then
         return Found (Label & " has no ""when""");
      end if;
      declare
         Wrong : constant Synapse.Core.Optional_Text.Option :=
           Guards.Problem (JSON.Member_Value (Item, When_Key));
      begin
         if Wrong.Found then
            return Found (Label & ": " & To_String (Wrong.Value));
         end if;
      end;
      if not Names_Pipeline (Item, Pipeline_Key) then
         return Found
           (Label & " needs ""pipeline"", the name of a pipeline");
      end if;
      return Synapse.Core.Optional_Text.None;
   end Case_Problem;

   function Problem (Written : JSON.Value)
      return Synapse.Core.Optional_Text.Option is
   begin
      if JSON.Kind_Of (Written) /= JSON.JSON_Object then
         return Found ("a choice is an object with ""cases"" and ""else""");
      end if;
      declare
         Other : constant Synapse.Core.Optional_Text.Option :=
           Other_Member (Written, Cases_Key, Else_Key);
      begin
         if Other.Found then
            return Found
              ("a choice has only ""cases"" and ""else"", not """
               & To_String (Other.Value) & """");
         end if;
      end;
      if not JSON.Has_Member (Written, Cases_Key)
        or else JSON.Kind_Of (JSON.Member_Value (Written, Cases_Key))
                  /= JSON.JSON_Array
        or else JSON.Length (JSON.Member_Value (Written, Cases_Key)) = 0
      then
         return Found
           ("""cases"" is a list of at least one case; for one pipeline "
            & "write its name");
      end if;
      declare
         Cases : constant JSON.Value := JSON.Member_Value (Written, Cases_Key);
      begin
         for I in 1 .. JSON.Length (Cases) loop
            declare
               Wrong : constant Synapse.Core.Optional_Text.Option :=
                 Case_Problem (JSON.Element (Cases, I), I);
            begin
               if Wrong.Found then
                  return Wrong;
               end if;
            end;
         end loop;
      end;
      if not Names_Pipeline (Written, Else_Key) then
         return Found
           ("""else"" is required: the name of the pipeline to run when no "
            & "case is true");
      end if;
      return Synapse.Core.Optional_Text.None;
   end Problem;

   --  The text of the member Key of Item.
   function Text_Of (Item : JSON.Value; Key : String) return Unbounded_String
   is
     (To_Unbounded_String (JSON.As_String (JSON.Member_Value (Item, Key))));

   function From_JSON (Written : JSON.Value) return Choice is
      Cases : constant JSON.Value := JSON.Member_Value (Written, Cases_Key);
      Made  : Choice;
   begin
      for I in 1 .. JSON.Length (Cases) loop
         declare
            Item : constant JSON.Value := JSON.Element (Cases, I);
         begin
            Made.Cases.Append
              (Choice_Case'
                 (Condition => JSON.Member_Value (Item, When_Key),
                  Pipeline  => Text_Of (Item, Pipeline_Key)));
         end;
      end loop;
      Made.Otherwise := Text_Of (Written, Else_Key);
      return Made;
   end From_JSON;

   function To_JSON (Item : Choice) return JSON.Value is
      Cases : JSON.Value_Array (1 .. Natural (Item.Cases.Length));
   begin
      for I in Cases'Range loop
         Cases (I) :=
           JSON.Make_Object
             ([Member (When_Key, Item.Cases (I).Condition),
               Member
                 (Pipeline_Key,
                  JSON.Make_String (To_String (Item.Cases (I).Pipeline)))]);
      end loop;
      return JSON.Make_Object
        ([Member (Cases_Key, JSON.Make_Array (Cases)),
          Member
            (Else_Key, JSON.Make_String (To_String (Item.Otherwise)))]);
   end To_JSON;

   function Names_In (Item : Choice) return Synapse.Core.Text_Lists.Vector is
      Names : Synapse.Core.Text_Lists.Vector;

      procedure Add (Name : Unbounded_String) is
      begin
         if Length (Name) > 0 and then not Names.Contains (Name) then
            Names.Append (Name);
         end if;
      end Add;
   begin
      for One of Item.Cases loop
         --  A case that names the same pipeline as `else` leaves it to be
         --  added last.
         if One.Pipeline /= Item.Otherwise then
            Add (One.Pipeline);
         end if;
      end loop;
      Add (Item.Otherwise);
      return Names;
   end Names_In;

   function Pick (Item : Choice; Result : JSON.Value)
      return Pick_Results.Result is
   begin
      for I in 1 .. Natural (Item.Cases.Length) loop
         declare
            Answer : constant Guards.Guard_Results.Result :=
              Guards.Holds (Item.Cases (I).Condition, Result);
         begin
            if not Guards.Guard_Results.Is_Success (Answer) then
               return Pick_Results.Failure
                 ("the condition of " & Case_Text (I) & " failed: "
                  & Guards.Guard_Results.Error (Answer));
            elsif Guards.Guard_Results.Value (Answer) then
               return Pick_Results.Success
                 ((Pipeline => Item.Cases (I).Pipeline,
                   Source   => By_Case,
                   Position => I));
            end if;
         end;
      end loop;
      return Pick_Results.Success
        ((Pipeline => Item.Otherwise, Source => By_Else, Position => 0));
   end Pick;

end Synapse.Pipeline.Choices;
