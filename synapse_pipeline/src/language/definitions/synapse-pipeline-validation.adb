with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Strings.Unbounded;

with Synapse.Core.Text_Lists;
with Synapse.Core.JSON;
with Synapse.Core.Language.Terms;
with Synapse.Pipeline.Attributes;
with Synapse.Pipeline.Choices;
with Synapse.Pipeline.Data_Shapes;
with Synapse.Pipeline.Guards;
with Synapse.Pipeline.Outcomes;
with Synapse.Pipeline.Source_Errors;
with Synapse.Pipeline.Syntax;

package body Synapse.Pipeline.Validation is

   use Ada.Strings.Unbounded;
   use type Syntax.Definition_Kind;
   use type Syntax.Value_Kind;

   function Article (Kind : Syntax.Definition_Kind) return String is
     (if Kind = Syntax.Agent_Definition then "an " else "a ");

   function Name_Of (Item : Syntax.Reference) return String is
     (To_String (Item.Name));

   function Has_Attribute
     (List : Syntax.Attribute_Vectors.Vector; Name : String) return Boolean is
     (for some A of List => Name_Of (A.Name) = Name);

   function Has_Instructions
     (List : Syntax.Attribute_Vectors.Vector) return Boolean is
     (Has_Attribute (List, "Prompt"));

   --  The value of the attribute called Key in List, null when there is none.
   function Json_Of
     (List : Syntax.Attribute_Vectors.Vector; Key : String)
      return Synapse.Core.JSON.Value is
   begin
      for A of List loop
         if Name_Of (A.Name) = Key and then A.Item.Kind = Syntax.JSON_Value
         then
            return A.Item.Json;
         end if;
      end loop;
      return Synapse.Core.JSON.Null_Value;
   end Json_Of;

   --  The JSON attribute Key of Step, else of the system it names, null when
   --  neither has it: how a step comes by its Outcomes and its Data.
   function Step_Or_System_Json
     (Defs : Namespaces.Namespace; Step : Syntax.Step; Key : String)
      return Synapse.Core.JSON.Value
   is
      use type Synapse.Core.JSON.Kind;
      Own : constant Synapse.Core.JSON.Value := Json_Of (Step.Attributes, Key);
   begin
      if Synapse.Core.JSON.Kind_Of (Own) /= Synapse.Core.JSON.JSON_Null then
         return Own;
      end if;
      for A of Step.Attributes loop
         if Name_Of (A.Name) = "System"
           and then A.Item.Kind = Syntax.Name_Value
           and then Namespaces.Contains (Defs, To_String (A.Item.Name))
         then
            declare
               Named : constant Syntax.Definition :=
                 Namespaces.Element (Defs, To_String (A.Item.Name)).Item;
            begin
               if Named.Kind = Syntax.System_Definition then
                  return Json_Of (Named.Attributes, Key);
               end if;
            end;
         end if;
      end loop;
      return Synapse.Core.JSON.Null_Value;
   end Step_Or_System_Json;

   function Declared_Outcomes
     (Defs : Namespaces.Namespace; Step : Syntax.Step)
      return Synapse.Core.JSON.Value is
     (Step_Or_System_Json (Defs, Step, "Outcomes"));

   --  The keys of Mapping, in source order; none when it is not an object.
   function Keys_Of
     (Mapping : Synapse.Core.JSON.Value) return Synapse.Core.Text_Lists.Vector
   is
      use type Synapse.Core.JSON.Kind;
      Result : Synapse.Core.Text_Lists.Vector;
   begin
      if Synapse.Core.JSON.Kind_Of (Mapping) = Synapse.Core.JSON.JSON_Object
      then
         for I in 1 .. Synapse.Core.JSON.Length (Mapping) loop
            Result.Append
              (To_Unbounded_String
                 (Synapse.Core.JSON.Member_Key (Mapping, I)));
         end loop;
      end if;
      return Result;
   end Keys_Of;

   --  The field names a `{"fields": ..., "checks": ...}` declaration holds.
   function Fields_Of
     (Declaration : Synapse.Core.JSON.Value)
      return Synapse.Core.Text_Lists.Vector
   is
      use type Synapse.Core.JSON.Kind;
   begin
      if Synapse.Core.JSON.Kind_Of (Declaration) =
         Synapse.Core.JSON.JSON_Object
        and then Synapse.Core.JSON.Has_Member (Declaration, "fields")
      then
         return Keys_Of
           (Synapse.Core.JSON.Member_Value (Declaration, "fields"));
      end if;
      return Synapse.Core.Text_Lists.Vectors.Empty_Vector;
   end Fields_Of;

   --  The fields of Declaration, as Fields_Of reads it, that are required.
   function Required_Fields_Of
     (Declaration : Synapse.Core.JSON.Value)
      return Synapse.Core.Text_Lists.Vector
   is
      use type Synapse.Core.JSON.Kind;
      Result : Synapse.Core.Text_Lists.Vector;
   begin
      for Field of Fields_Of (Declaration) loop
         declare
            Rules : constant Synapse.Core.JSON.Value :=
              Synapse.Core.JSON.Member_Value
                (Synapse.Core.JSON.Member_Value (Declaration, "fields"),
                 To_String (Field));
         begin
            if Synapse.Core.JSON.Kind_Of (Rules) =
               Synapse.Core.JSON.JSON_Object
              and then Synapse.Core.JSON.Has_Member (Rules, "required")
            then
               declare
                  Need : constant Synapse.Core.JSON.Value :=
                    Synapse.Core.JSON.Member_Value (Rules, "required");
               begin
                  if Synapse.Core.JSON.Kind_Of (Need) =
                     Synapse.Core.JSON.JSON_Boolean
                    and then Synapse.Core.JSON.As_Boolean (Need)
                  then
                     Result.Append (Field);
                  end if;
               end;
            end if;
         end;
      end loop;
      return Result;
   end Required_Fields_Of;

   --  The choice Given holds, or none when it holds anything else or a
   --  choice that is not sound, which checking the attribute reports.
   function Sound_Choice (Given : Syntax.Value) return Choices.Choice is
      None : Choices.Choice;
   begin
      if Given.Kind = Syntax.JSON_Value
        and then not Choices.Problem (Given.Json).Found
      then
         return Choices.From_JSON (Given.Json);
      end if;
      return None;
   end Sound_Choice;

   --  Whether Given is a guard written as a rule: JsonLogic or patterns.
   function Is_Rule (Given : Syntax.Value) return Boolean is
     (Given.Kind = Syntax.JSON_Value
      or else Given.Kind = Syntax.Pattern_Value);

   --  The JSON of a guard that is a rule.
   function Rule_JSON (Given : Syntax.Value) return Synapse.Core.JSON.Value is
     (if Given.Kind = Syntax.Pattern_Value
      then Synapse.Core.Language.Terms.To_JSON (Given.Terms)
      else Given.Json)
   with Pre => Is_Rule (Given);

   --  The outcome the guard of Item tests and where it is written, when the
   --  edge has a guard that does nothing but test the outcome.
   procedure Tested_Outcome
     (Item  : Syntax.Edge;
      Found : out Boolean;
      Word  : out Unbounded_String;
      Where : out Syntax.Value)
   is
   begin
      Found := False;
      Word := Null_Unbounded_String;
      for A of Item.Attributes loop
         if Name_Of (A.Name) = "When" then
            Where := A.Item;
            if A.Item.Kind = Syntax.Name_Value then
               Found := True;
               Word := A.Item.Name;
            elsif Is_Rule (A.Item)
              and then Outcomes.Tested_Word (Rule_JSON (A.Item)).Found
            then
               Found := True;
               Word := Outcomes.Tested_Word (Rule_JSON (A.Item)).Value;
            end if;
         end if;
      end loop;
   end Tested_Outcome;

   function Has_Step
     (Item : Syntax.Definition; Step_Name : String) return Boolean is
   begin
      for S of Item.Steps loop
         if Name_Of (S.Name) = Step_Name then
            return True;
         end if;
      end loop;
      return False;
   end Has_Step;

   function Step_Called
     (Item : Syntax.Definition; Step_Name : String) return Syntax.Step is
   begin
      for S of Item.Steps loop
         if Name_Of (S.Name) = Step_Name then
            return S;
         end if;
      end loop;
      raise Program_Error with "no such step";
   end Step_Called;

   function Validate
     (Defs            : Namespaces.Namespace;
      Name            : String;
      Default_Harness : Harnesses.Kind_Options.Option;
      Selection       : Selections.Selection)
      return Definitions.Problem_Vectors.Vector
   is
      Problems : Definitions.Problem_Vectors.Vector;

      --  The pipelines, systems, agents and prompts already checked, so each
      --  is checked once.
      Checked : Synapse.Core.Text_Lists.Set;

      --  The pipelines being checked, the one called Name first and each
      --  then the one a step of the one before it runs: a step that runs
      --  one of them makes a cycle.
      Stack : Synapse.Core.Text_Lists.Vector;

      procedure Add (File : String; Error : Source_Errors.Source_Error) is
      begin
         Problems.Append (Source_Errors.With_File (Error, File));
      end Add;

      procedure Add_At
        (File : String; Where : Syntax.Reference; Message : String) is
      begin
         Add (File, Source_Errors.Make (Message, Where.Line, Where.Column));
      end Add_At;

      --  The attributes of one definition or node, each checked on its own,
      --  and then as a list.
      procedure Check_Attributes
        (File  : String; Where : Attributes.Context;
         List  : Syntax.Attribute_Vectors.Vector)
      is
         Seen : Synapse.Core.Text_Lists.Set;
      begin
         for A of List loop
            declare
               Attribute_Name : constant String := Name_Of (A.Name);
               Found          : constant Attributes.Error_Options.Option :=
                 Attributes.Check (Where, A);
            begin
               if Found.Found then
                  Add (File, Found.Value);
               elsif Seen.Contains (Attribute_Name) then
                  Add_At
                    (File, A.Name,
                     "'" & Attribute_Name & "' is given more than once");
               end if;
               Seen.Include (Attribute_Name);
            end;
         end loop;
      end Check_Attributes;

      --  What is wrong with Referred as the name of the Expected kind of
      --  definition, said at Line and Column. True when it names one that can
      --  be used.
      function Resolves
        (File     : String; Referred : String; Line, Column : Positive;
         Expected : Syntax.Definition_Kind) return Boolean
      is
         Wanted : constant String := Syntax.Kind_Word (Expected);

         procedure Fail (Message : String) is
         begin
            Add (File, Source_Errors.Make (Message, Line, Column));
         end Fail;
      begin
         if Namespaces.Has_Failed (Defs, Referred) then
            Fail
              (Wanted & " '" & Referred & "' failed to load: "
               & Source_Errors.Image (Namespaces.Failure (Defs, Referred)));
            return False;
         elsif not Namespaces.Contains (Defs, Referred) then
            Fail ("there is no " & Wanted & " named '" & Referred & "'");
            return False;
         elsif Namespaces.Element (Defs, Referred).Item.Kind /= Expected then
            Fail
              ("'" & Referred & "' is "
               & Article (Namespaces.Element (Defs, Referred).Item.Kind)
               & Syntax.Kind_Word
                   (Namespaces.Element (Defs, Referred).Item.Kind)
               & ", not " & Article (Expected) & Wanted);
            return False;
         end if;
         return True;
      end Resolves;

      --  The same for the name an attribute holds, said at its value. False
      --  when it holds something else, which checking the attribute reports.
      function Resolves
        (File     : String; Reference : Syntax.Attribute;
         Expected : Syntax.Definition_Kind) return Boolean is
        (Reference.Item.Kind = Syntax.Name_Value
         and then Resolves
                    (File, To_String (Reference.Item.Name),
                     Reference.Item.Line, Reference.Item.Column, Expected));

      procedure Check_Definition (Referred : String);

      --  Checks the prompt that the `Prompt` of List names, if it names one
      --  rather than giving the text itself.
      procedure Follow_Prompt
        (File : String; List : Syntax.Attribute_Vectors.Vector) is
      begin
         for A of List loop
            if Name_Of (A.Name) = "Prompt"
              and then A.Item.Kind = Syntax.Name_Value
              and then Resolves (File, A, Syntax.Prompt_Definition)
            then
               Check_Definition (To_String (A.Item.Name));
            end if;
         end loop;
      end Follow_Prompt;

      --  The attribute called Attribute_Name in List, if there is one.
      function Find
        (List : Syntax.Attribute_Vectors.Vector; Attribute_Name : String)
         return Syntax.Attribute_Vectors.Cursor
      is
      begin
         for C in List.Iterate loop
            if Name_Of (Syntax.Attribute_Vectors.Element (C).Name) =
               Attribute_Name
            then
               return C;
            end if;
         end loop;
         return Syntax.Attribute_Vectors.No_Element;
      end Find;

      use type Syntax.Attribute_Vectors.Cursor;

      --  Whether a system gives instructions: itself, or through its agent.
      --  Nothing is reported; checking the system does that.
      function System_Instructs (Item : Syntax.Definition) return Boolean is
         C : constant Syntax.Attribute_Vectors.Cursor :=
           Find (Item.Attributes, "Agent");
      begin
         if Has_Instructions (Item.Attributes) then
            return True;
         elsif C = Syntax.Attribute_Vectors.No_Element then
            return False;
         end if;
         declare
            Reference : constant Syntax.Attribute :=
              Syntax.Attribute_Vectors.Element (C);
            Referred  : constant String := To_String (Reference.Item.Name);
         begin
            return Reference.Item.Kind = Syntax.Name_Value
              and then Namespaces.Contains (Defs, Referred)
              and then Namespaces.Element (Defs, Referred).Item.Kind =
                       Syntax.Agent_Definition
              and then Has_Instructions
                         (Namespaces.Element (Defs, Referred).Item.Attributes);
         end;
      end System_Instructs;

      --  Whether the system a step names gives it a harness. Nothing is
      --  reported; following the reference does that.
      function System_Has_Harness
        (List : Syntax.Attribute_Vectors.Vector) return Boolean
      is
         C : constant Syntax.Attribute_Vectors.Cursor := Find (List, "System");
      begin
         if C = Syntax.Attribute_Vectors.No_Element then
            return False;
         end if;
         declare
            Reference : constant Syntax.Attribute :=
              Syntax.Attribute_Vectors.Element (C);
            Referred  : constant String := To_String (Reference.Item.Name);
         begin
            return Reference.Item.Kind = Syntax.Name_Value
              and then Namespaces.Contains (Defs, Referred)
              and then Namespaces.Element (Defs, Referred).Item.Kind =
                       Syntax.System_Definition
              and then Has_Attribute
                         (Namespaces.Element (Defs, Referred).Item.Attributes,
                          "Harness");
         end;
      end System_Has_Harness;

      --  Checks the system or the agent that the attribute Attribute_Name of
      --  List names, if there is one. Resolved says whether it could be used,
      --  and Instructed whether it, or what it names, gives instructions.
      procedure Follow
        (File : String; List : Syntax.Attribute_Vectors.Vector;
         Attribute_Name : String; Expected : Syntax.Definition_Kind;
         Resolved : in out Boolean; Instructed : in out Boolean)
      is
         C : constant Syntax.Attribute_Vectors.Cursor :=
           Find (List, Attribute_Name);
      begin
         if C = Syntax.Attribute_Vectors.No_Element then
            return;
         end if;
         declare
            Reference : constant Syntax.Attribute :=
              Syntax.Attribute_Vectors.Element (C);
            Referred  : constant String := To_String (Reference.Item.Name);
         begin
            if not Resolves (File, Reference, Expected) then
               Resolved := False;
               return;
            end if;
            Check_Definition (Referred);
            declare
               Item : constant Syntax.Definition :=
                 Namespaces.Element (Defs, Referred).Item;
            begin
               Instructed :=
                 Instructed
                 or else (if Expected = Syntax.Agent_Definition
                          then Has_Instructions (Item.Attributes)
                          else System_Instructs (Item));
            end;
         end;
      end Follow;

      --  Checks a system, an agent or a prompt, once.
      procedure Check_Definition (Referred : String) is
         Loaded : constant Namespaces.Loaded :=
           Namespaces.Element (Defs, Referred);
         Item   : Syntax.Definition renames Loaded.Item;
         File   : constant String := To_String (Loaded.Path);
      begin
         if Checked.Contains (Referred) then
            return;
         end if;
         Checked.Include (Referred);
         if Item.Kind = Syntax.System_Definition then
            Check_Attributes
              (File, Attributes.System_Context, Item.Attributes);
            Follow_Prompt (File, Item.Attributes);
            declare
               Resolved   : Boolean := True;
               Instructed : Boolean := False;
            begin
               Follow
                 (File, Item.Attributes, "Agent", Syntax.Agent_Definition,
                  Resolved, Instructed);
            end;
         elsif Item.Kind = Syntax.Agent_Definition then
            Check_Attributes
              (File, Attributes.Agent_Context, Item.Attributes);
            Follow_Prompt (File, Item.Attributes);
         elsif Item.Kind = Syntax.Prompt_Definition then
            Check_Attributes
              (File, Attributes.Prompt_Context, Item.Attributes);
         end if;
      end Check_Definition;

      package Step_Maps is new Ada.Containers.Indefinite_Ordered_Maps
        (String, Positive);

      procedure Check_Pipeline (Loaded : Namespaces.Loaded) is
         Item  : Syntax.Definition renames Loaded.Item;
         File  : constant String := To_String (Loaded.Path);
         Index : Step_Maps.Map;
         Count : Natural := 0;

         --  The pipeline's `Data` as written: the fields its steps name.
         Shapes : constant Synapse.Core.JSON.Value :=
           Json_Of (Item.Attributes, "Data");

         --  S's Data, own or its system's, with its names replaced.
         function Resolved_Data (S : Syntax.Step)
            return Synapse.Core.JSON.Value is
           (Data_Shapes.Resolve_Data
              (Shapes, Step_Or_System_Json (Defs, S, "Data")));

         --  The data fields S's outcomes declare, each once, with their
         --  names replaced.
         function Outcome_Fields (S : Syntax.Step)
            return Synapse.Core.Text_Lists.Vector
         is
            Declared : constant Synapse.Core.JSON.Value :=
              Data_Shapes.Resolve_Outcomes
                (Shapes, Declared_Outcomes (Defs, S));
            Result   : Synapse.Core.Text_Lists.Vector;
         begin
            for Word of Keys_Of (Declared) loop
               for Field of Keys_Of
                 (Outcomes.Data_Of (Declared, To_String (Word)))
               loop
                  if not Result.Contains (Field) then
                     Result.Append (Field);
                  end if;
               end loop;
            end loop;
            return Result;
         end Outcome_Fields;

         --  Whether S declares any data, in its Data or with an outcome.
         function Declares_Data (S : Syntax.Step) return Boolean is
            use type Synapse.Core.JSON.Kind;
         begin
            return Synapse.Core.JSON.Kind_Of (Resolved_Data (S)) /=
                   Synapse.Core.JSON.JSON_Null
              or else not Outcome_Fields (S).Is_Empty;
         end Declares_Data;

         --  Every data field S declares, in its Data or with an outcome.
         function Data_Fields (S : Syntax.Step)
            return Synapse.Core.Text_Lists.Vector
         is
            Result : Synapse.Core.Text_Lists.Vector :=
              Fields_Of (Resolved_Data (S));
         begin
            Result.Append (Outcome_Fields (S));
            return Result;
         end Data_Fields;

         --  Reports every data field S declares twice: in its Data and an
         --  outcome's data.
         procedure Check_Declared_Once (S : Syntax.Step) is
            Own : constant Synapse.Core.Text_Lists.Vector :=
              Fields_Of (Resolved_Data (S));
         begin
            for Field of Outcome_Fields (S) loop
               if Own.Contains (Field) then
                  Add_At
                    (File, S.Name,
                     "step '" & Name_Of (S.Name) & "' declares the data "
                     & "field '" & To_String (Field)
                     & "' that its Data declares");
               end if;
            end loop;
         end Check_Declared_Once;

         --  Reports every name S's Data or an outcome's data gives that the
         --  pipeline does not declare, and every field they write inline
         --  under a name the pipeline declares.
         procedure Check_Named_Data (S : Syntax.Step) is
            Step_Name : constant String := Name_Of (S.Name);
            Data      : constant Synapse.Core.JSON.Value :=
              Step_Or_System_Json (Defs, S, "Data");
            Declared  : constant Synapse.Core.JSON.Value :=
              Declared_Outcomes (Defs, S);

            --  Where a field is, after its name: nothing for the step's
            --  Data (Word is empty), the outcome for an outcome's data. An
            --  outcome's word is never empty.
            function In_Outcome (Word : String) return String is
              (if Word = "" then "" else " in its outcome '" & Word & "'");

            procedure Check_One (Value : Synapse.Core.JSON.Value;
                                 Word  : String) is
            begin
               if Data_Shapes.Is_Named (Value) then
                  for Field of Data_Shapes.Undeclared (Shapes, Value) loop
                     Add_At
                       (File, S.Name,
                        "step '" & Step_Name & "' names the data field '"
                        & To_String (Field) & "'" & In_Outcome (Word)
                        & ", which the pipeline does not declare");
                  end loop;
               else
                  declare
                     Inline : constant Synapse.Core.Text_Lists.Vector :=
                       (if Word = "" then Fields_Of (Value)
                        else Keys_Of (Value));
                  begin
                     for Field of Inline loop
                        if Data_Shapes.Declares (Shapes, To_String (Field))
                        then
                           Add_At
                             (File, S.Name,
                              "step '" & Step_Name & "' declares the data "
                              & "field '" & To_String (Field) & "'"
                              & In_Outcome (Word) & " inline, which the "
                              & "pipeline declares; name it instead");
                        end if;
                     end loop;
                  end;
               end if;
            end Check_One;
         begin
            Check_One (Data, "");
            for Word of Keys_Of (Declared) loop
               Check_One
                 (Outcomes.Data_Of (Declared, To_String (Word)),
                  To_String (Word));
            end loop;
         end Check_Named_Data;

         --  Reports every data field a guard on E reads that the step it
         --  leaves, From, does not declare, when From declares data at all.
         procedure Check_Guard_Data (E : Syntax.Edge; From : Syntax.Step) is
            Declared : constant Synapse.Core.Text_Lists.Vector :=
              Data_Fields (From);
         begin
            if not Declares_Data (From) then
               return;
            end if;
            for A of E.Attributes loop
               if Name_Of (A.Name) = "When" and then Is_Rule (A.Item) then
                  for Field of
                    Guards.Data_Fields_Read (Rule_JSON (A.Item))
                  loop
                     if not Declared.Contains (Field) then
                        Add
                          (File,
                           Source_Errors.Make
                             ("step '" & Name_Of (From.Name) & "' does not "
                              & "declare the data field '" & To_String (Field)
                              & "'", A.Item.Line, A.Item.Column));
                     end if;
                  end loop;
               end if;
            end loop;
         end Check_Guard_Data;

         --  Reports what is wrong with a While_Decreasing on E, which leaves
         --  From: the edge has to lead back to From, and the field it names
         --  has to be a required integer in From's Data, or in the data of
         --  the outcome the guard tests.
         procedure Check_Decreasing (E : Syntax.Edge; From : Syntax.Step) is
            use type Synapse.Core.JSON.Kind;
            Step_Name : constant String := Name_Of (From.Name);

            --  Name's rules in the field mapping Fields, or null.
            function Rules_In
              (Fields : Synapse.Core.JSON.Value; Name : String)
               return Synapse.Core.JSON.Value is
              (if Synapse.Core.JSON.Kind_Of (Fields) =
                    Synapse.Core.JSON.JSON_Object
                 and then Synapse.Core.JSON.Has_Member (Fields, Name)
               then Synapse.Core.JSON.Member_Value (Fields, Name)
               else Synapse.Core.JSON.Null_Value);

            --  The rules the step gives Name for the edge's results, or null.
            function Rules_Of (Name : String)
               return Synapse.Core.JSON.Value
            is
               Data  : constant Synapse.Core.JSON.Value :=
                 Resolved_Data (From);
               Own   : constant Synapse.Core.JSON.Value :=
                 Rules_In (Rules_In (Data, "fields"), Name);
               Tests : Boolean;
               Word  : Unbounded_String;
               Where : Syntax.Value;
            begin
               if Synapse.Core.JSON.Kind_Of (Own) /=
                  Synapse.Core.JSON.JSON_Null
               then
                  return Own;
               end if;
               Tested_Outcome (E, Tests, Word, Where);
               if not Tests then
                  return Synapse.Core.JSON.Null_Value;
               end if;
               return Rules_In
                 (Outcomes.Data_Of
                    (Data_Shapes.Resolve_Outcomes
                       (Shapes, Declared_Outcomes (Defs, From)),
                     To_String (Word)),
                  Name);
            end Rules_Of;
         begin
            for A of E.Attributes loop
               if Name_Of (A.Name) = "While_Decreasing"
                 and then A.Item.Kind = Syntax.Name_Value
               then
                  declare
                     Field : constant String := To_String (A.Item.Name);
                     Rules : constant Synapse.Core.JSON.Value :=
                       Rules_Of (Field);
                     Kind  : constant Synapse.Core.JSON.Value :=
                       Rules_In (Rules, "type");
                     Need  : constant Synapse.Core.JSON.Value :=
                       Rules_In (Rules, "required");

                     procedure Report (Message : String) is
                     begin
                        Add
                          (File,
                           Source_Errors.Make
                             (Message, A.Item.Line, A.Item.Column));
                     end Report;
                  begin
                     if Name_Of (E.To) /= Step_Name then
                        Report
                          ("'While_Decreasing' is only for an edge from a "
                           & "step to itself");
                     elsif Synapse.Core.JSON.Kind_Of (Rules) =
                           Synapse.Core.JSON.JSON_Null
                     then
                        Report
                          ("step '" & Step_Name & "' does not declare the "
                           & "data field '" & Field & "' for this edge");
                     elsif Synapse.Core.JSON.Kind_Of (Kind) /=
                           Synapse.Core.JSON.JSON_String
                       or else Synapse.Core.JSON.As_String (Kind) /= "integer"
                     then
                        Report
                          ("'While_Decreasing' needs an integer field, and '"
                           & Field & "' is not one");
                     elsif Synapse.Core.JSON.Kind_Of (Need) /=
                           Synapse.Core.JSON.JSON_Boolean
                       or else not Synapse.Core.JSON.As_Boolean (Need)
                     then
                        Report
                          ("'While_Decreasing' needs a required field, and '"
                           & Field & "' is not required");
                     end if;
                  end;
               end if;
            end loop;
         end Check_Decreasing;

         --  Checks each pipeline S's `Pipeline` names, the one or those of
         --  its choice, once, and reports a pipeline that runs itself through
         --  it, at the value: the pipelines from that one on, then that one
         --  again. A choice that is not sound names none; checking the
         --  attribute reports it.
         procedure Follow_Pipeline (S : Syntax.Step) is
            C : constant Syntax.Attribute_Vectors.Cursor :=
              Find (S.Attributes, "Pipeline");

            procedure Follow_One (Referred : String; Where : Syntax.Value) is
               On_Stack : constant
                 Synapse.Core.Text_Lists.Vectors.Extended_Index :=
                   Stack.Find_Index (To_Unbounded_String (Referred));
               Cycle    : Unbounded_String;
            begin
               if not Resolves
                        (File, Referred, Where.Line, Where.Column,
                         Syntax.Pipeline_Definition)
               then
                  return;
               elsif On_Stack /= Synapse.Core.Text_Lists.Vectors.No_Index then
                  for I in On_Stack .. Stack.Last_Index loop
                     Append (Cycle, Stack.Element (I) & " -> ");
                  end loop;
                  Add
                    (File,
                     Source_Errors.Make
                       ("pipeline '" & Referred & "' runs itself: "
                        & To_String (Cycle) & Referred,
                        Where.Line, Where.Column));
               elsif not Checked.Contains (Referred) then
                  Check_Pipeline (Namespaces.Element (Defs, Referred));
               end if;
            end Follow_One;
         begin
            if C = Syntax.Attribute_Vectors.No_Element then
               return;
            end if;
            declare
               Given : constant Syntax.Value :=
                 Syntax.Attribute_Vectors.Element (C).Item;
            begin
               if Given.Kind = Syntax.Name_Value then
                  Follow_One (To_String (Given.Name), Given);
               else
                  for Referred of Choices.Names_In (Sound_Choice (Given)) loop
                     Follow_One (To_String (Referred), Given);
                  end loop;
               end if;
            end;
         end Follow_Pipeline;

         --  The steps an `On_Fail` names, on the pipeline or on any of its
         --  steps, other than Continue: the handlers, run only on a failure.
         Handlers : Synapse.Core.Text_Lists.Set;

         --  Whether the `On_Fail` A says Continue.
         function Is_Continue (A : Syntax.Attribute) return Boolean is
           (A.Item.Kind = Syntax.Name_Value
            and then To_String (A.Item.Name) = Syntax.Continue_Name);

         --  Reports an `On_Fail` in List that names no step of this
         --  pipeline, at the value.
         procedure Check_Handler_Named (List : Syntax.Attribute_Vectors.Vector)
         is
            C : constant Syntax.Attribute_Vectors.Cursor :=
              Find (List, "On_Fail");
         begin
            if C = Syntax.Attribute_Vectors.No_Element then
               return;
            end if;
            declare
               A : constant Syntax.Attribute :=
                 Syntax.Attribute_Vectors.Element (C);
            begin
               if A.Item.Kind = Syntax.Name_Value and then not Is_Continue (A)
                 and then not Has_Step (Item, To_String (A.Item.Name))
               then
                  Add
                    (File,
                     Source_Errors.Make
                       ("there is no step named '" & To_String (A.Item.Name)
                        & "'", A.Item.Line, A.Item.Column));
               end if;
            end;
         end Check_Handler_Named;

         --  Reports an `On_Fail` on S that cannot work, at its name: on a
         --  handler, since a handler that fails fails the run; and for
         --  `Continue`, without a `Pipeline` there is no child run to fail,
         --  and with fewer than two declared outcomes the session has no
         --  other one to report a failed child with. A step name needs
         --  neither.
         procedure Check_On_Fail (S : Syntax.Step) is
            C : constant Syntax.Attribute_Vectors.Cursor :=
              Find (S.Attributes, "On_Fail");
         begin
            if C = Syntax.Attribute_Vectors.No_Element then
               return;
            end if;
            Check_Handler_Named (S.Attributes);
            declare
               A       : constant Syntax.Attribute :=
                 Syntax.Attribute_Vectors.Element (C);
               At_Name : constant Syntax.Reference := A.Name;
            begin
               if Handlers.Contains (Name_Of (S.Name)) then
                  Add_At
                    (File, At_Name,
                     "step '" & Name_Of (S.Name) & "' is a handler, so it "
                     & "cannot have 'On_Fail': a handler that fails fails "
                     & "the run");
               end if;
               if not Is_Continue (A) then
                  return;
               end if;
               if not Has_Attribute (S.Attributes, "Pipeline") then
                  Add_At
                    (File, At_Name,
                     "'On_Fail' needs Pipeline on the same step");
               end if;
               if Natural (Keys_Of (Declared_Outcomes (Defs, S)).Length) < 2
               then
                  Add_At
                    (File, At_Name,
                     "'On_Fail => Continue' needs at least two declared "
                     & "outcomes, so that a failed child run can be reported "
                     & "with one of them");
               end if;
            end;
         end Check_On_Fail;

         --  Adds the step the `On_Fail` in List names to Handlers.
         procedure Collect_Handler (List : Syntax.Attribute_Vectors.Vector) is
            C : constant Syntax.Attribute_Vectors.Cursor :=
              Find (List, "On_Fail");
         begin
            if C /= Syntax.Attribute_Vectors.No_Element
              and then Syntax.Attribute_Vectors.Element (C).Item.Kind =
                       Syntax.Name_Value
              and then not Is_Continue (Syntax.Attribute_Vectors.Element (C))
            then
               Handlers.Include
                 (To_String (Syntax.Attribute_Vectors.Element (C).Item.Name));
            end if;
         end Collect_Handler;

         --  Whether control can move from S to the next declared step: not
         --  when an edge is always taken, nor when every outcome S declares
         --  has an edge that is always taken for it.
         function Can_Fall_Through (S : Syntax.Step) return Boolean is
            Words  : constant Synapse.Core.Text_Lists.Vector :=
              Keys_Of (Declared_Outcomes (Defs, S));
            Routed : Synapse.Core.Text_Lists.Set;
         begin
            for E of Item.Edges loop
               if Name_Of (E.From) = Name_Of (S.Name)
                 and then not Has_Attribute (E.Attributes, "Max_Iterations")
                 and then not Has_Attribute (E.Attributes, "While_Decreasing")
               then
                  if not Has_Attribute (E.Attributes, "When") then
                     return False;
                  end if;
                  declare
                     Tests : Boolean;
                     Word  : Unbounded_String;
                     Where : Syntax.Value;
                  begin
                     Tested_Outcome (E, Tests, Word, Where);
                     if Tests then
                        Routed.Include (To_String (Word));
                     end if;
                  end;
               end if;
            end loop;
            return Words.Is_Empty
              or else (for some Word of Words =>
                         not Routed.Contains (To_String (Word)));
         end Can_Fall_Through;

         --  Reports, at S's choice, every data field its conditions read and
         --  every required input field of the pipelines it names that
         --  something S is given its data by does not declare. Those givers
         --  are the pipeline's `Input` for the first step, every step with
         --  an edge to S, and the step before S when control can move on from
         --  it; handlers are not in the step order. One that declares no
         --  data is not looked at.
         procedure Check_Choice_Data (S : Syntax.Step) is
            C : constant Syntax.Attribute_Vectors.Cursor :=
              Find (S.Attributes, "Pipeline");
         begin
            if C = Syntax.Attribute_Vectors.No_Element
              or else Handlers.Contains (Name_Of (S.Name))
            then
               return;
            end if;
            declare
               Given  : constant Syntax.Value :=
                 Syntax.Attribute_Vectors.Element (C).Item;
               Choice : constant Choices.Choice := Sound_Choice (Given);

               --  The fields the conditions read, each once.
               Read   : Synapse.Core.Text_Lists.Vector;

               --  The steps looked at, so that each is once.
               Seen   : Synapse.Core.Text_Lists.Set;

               --  Reports what Fields lacks; Giver ends each message.
               procedure Compare
                 (Fields : Synapse.Core.Text_Lists.Vector; Giver : String)
               is
                  procedure Report (Message : String) is
                  begin
                     Add
                       (File,
                        Source_Errors.Make
                          (Message & ", which " & Giver & " does not declare",
                           Given.Line, Given.Column));
                  end Report;
               begin
                  for Field of Read loop
                     if not Fields.Contains (Field) then
                        Report
                          ("a case of step '" & Name_Of (S.Name)
                           & "' reads the data field '" & To_String (Field)
                           & "'");
                     end if;
                  end loop;
                  for Named of Choices.Names_In (Choice) loop
                     if Namespaces.Contains (Defs, To_String (Named))
                       and then Namespaces.Element
                                  (Defs, To_String (Named)).Item.Kind =
                                Syntax.Pipeline_Definition
                     then
                        for Field of Required_Fields_Of
                          (Json_Of
                             (Namespaces.Element
                                (Defs, To_String (Named)).Item.Attributes,
                              "Input"))
                        loop
                           if not Fields.Contains (Field) then
                              Report
                                ("pipeline '" & To_String (Named)
                                 & "' needs the input field '"
                                 & To_String (Field) & "'");
                           end if;
                        end loop;
                     end if;
                  end loop;
               end Compare;

               procedure Compare_Step (Giver : Syntax.Step) is
                  Giver_Name : constant String := Name_Of (Giver.Name);
               begin
                  if not Seen.Contains (Giver_Name) then
                     Seen.Include (Giver_Name);
                     if Declares_Data (Giver) then
                        Compare
                          (Data_Fields (Giver), "step '" & Giver_Name & "'");
                     end if;
                  end if;
               end Compare_Step;

               --  The place of the step before S that is not a handler.
               Before : Natural := 0;
            begin
               if not Choices.Is_Given (Choice) then
                  return;
               end if;
               for One of Choice.Cases loop
                  for Field of Guards.Data_Fields_Read (One.Condition) loop
                     if not Read.Contains (Field) then
                        Read.Append (Field);
                     end if;
                  end loop;
               end loop;

               for I in Item.Steps.First_Index .. Item.Steps.Last_Index loop
                  exit when Name_Of (Item.Steps (I).Name) = Name_Of (S.Name);
                  if not Handlers.Contains (Name_Of (Item.Steps (I).Name))
                  then
                     Before := I;
                  end if;
               end loop;
               if Before = 0 then
                  if Has_Attribute (Item.Attributes, "Input") then
                     Compare
                       (Fields_Of (Json_Of (Item.Attributes, "Input")),
                        "the pipeline's Input");
                  end if;
               elsif Can_Fall_Through (Item.Steps (Before)) then
                  Compare_Step (Item.Steps (Before));
               end if;
               for E of Item.Edges loop
                  if Name_Of (E.To) = Name_Of (S.Name)
                    and then Has_Step (Item, Name_Of (E.From))
                  then
                     Compare_Step (Step_Called (Item, Name_Of (E.From)));
                  end if;
               end loop;
            end;
         end Check_Choice_Data;
      begin
         Stack.Append (To_Unbounded_String (Name_Of (Item.Name)));
         Checked.Include (Name_Of (Item.Name));
         if Item.Steps.Is_Empty then
            Add_At (File, Item.Name, "a pipeline needs at least one step");
         end if;
         Check_Attributes (File, Attributes.Pipeline_Context, Item.Attributes);
         Collect_Handler (Item.Attributes);
         for S of Item.Steps loop
            Collect_Handler (S.Attributes);
         end loop;
         Check_Handler_Named (Item.Attributes);
         if not Item.Steps.Is_Empty
           and then (for all S of Item.Steps =>
                       Handlers.Contains (Name_Of (S.Name)))
         then
            Add_At
              (File, Item.Name,
               "a pipeline needs at least one step that is not a handler");
         end if;

         for S of Item.Steps loop
            Count := Count + 1;
            declare
               Step_Name : constant String := Name_Of (S.Name);
            begin
               if Index.Contains (Step_Name) then
                  Add_At
                    (File, S.Name,
                     "step '" & Step_Name & "' is already declared as step"
                     & Natural'Image (Index.Element (Step_Name)));
               else
                  Index.Insert (Step_Name, Count);
               end if;
            end;
            Check_Attributes (File, Attributes.Step_Context, S.Attributes);
            Follow_Prompt (File, S.Attributes);
            declare
               Resolved   : Boolean := True;
               Instructed : Boolean := Has_Instructions (S.Attributes);
            begin
               Follow
                 (File, S.Attributes, "System", Syntax.System_Definition,
                  Resolved, Instructed);
               Follow
                 (File, S.Attributes, "Agent", Syntax.Agent_Definition,
                  Resolved, Instructed);
               if Resolved and then not Selection.Chosen
                 and then not Default_Harness.Found
                 and then not Has_Attribute (S.Attributes, "Harness")
                 and then not System_Has_Harness (S.Attributes)
               then
                  Add_At
                    (File, S.Name,
                     "step '" & Name_Of (S.Name) & "' has no harness: give "
                     & "a Harness, use a System that has one, or set the "
                     & "default harness");
               end if;
               if Resolved and then not Instructed then
                  Add_At
                    (File, S.Name,
                     "step '" & Name_Of (S.Name) & "' has no instructions: "
                     & "give a Prompt, or an Agent or a System that has "
                     & "one");
               end if;
            end;
            Follow_Pipeline (S);
            Check_Choice_Data (S);
            Check_On_Fail (S);
            Check_Named_Data (S);
            Check_Declared_Once (S);
         end loop;

         for E of Item.Edges loop
            declare
               From_Known : constant Boolean :=
                 Index.Contains (Name_Of (E.From));
               Ends       : constant Boolean :=
                 Name_Of (E.To) = Syntax.End_Name;
               To_Known   : constant Boolean :=
                 Ends or else Index.Contains (Name_Of (E.To));
               From_Handler : constant Boolean :=
                 Handlers.Contains (Name_Of (E.From));
            begin
               if not From_Known then
                  Add_At
                    (File, E.From,
                     "there is no step named '" & Name_Of (E.From) & "'");
               end if;
               if not To_Known then
                  Add_At
                    (File, E.To,
                     "there is no step named '" & Name_Of (E.To) & "'");
               end if;
               if To_Known and then not Ends
                 and then Handlers.Contains (Name_Of (E.To))
               then
                  Add_At
                    (File, E.To,
                     "step '" & Name_Of (E.To) & "' is a handler, reached "
                     & "only by a failure, so no edge can lead to it");
               end if;
               if From_Known and then From_Handler and then To_Known
                 and then not Ends
                 and then not Has_Attribute (E.Attributes, "Max_Iterations")
               then
                  Add_At
                    (File, E.From,
                     "the edge from the handler '" & Name_Of (E.From)
                     & "' to '" & Name_Of (E.To) & "' needs Max_Iterations, "
                     & "so that a step that fails again cannot loop for ever");
               end if;
               Check_Attributes (File, Attributes.Edge_Context, E.Attributes);
               for A of E.Attributes loop
                  if Name_Of (A.Name) = "Max_Extensions"
                    and then not Has_Attribute
                                   (E.Attributes, "Max_Iterations")
                    and then not Has_Attribute
                                   (E.Attributes, "While_Decreasing")
                  then
                     Add_At
                       (File, A.Name,
                        "'Max_Extensions' needs Max_Iterations or "
                        & "While_Decreasing on the same edge");
                  end if;
                  if Name_Of (A.Name) = "Ask"
                    and then Has_Attribute (E.Attributes, "Max_Extensions")
                  then
                     Add_At
                       (File, A.Name,
                        "'Ask' and 'Max_Extensions' cannot be on the same "
                        & "edge: each asks a person about the edge");
                  end if;
               end loop;
               if From_Known then
                  declare
                     Tests    : Boolean;
                     Word     : Unbounded_String;
                     Where    : Syntax.Value;
                     Declared : constant Synapse.Core.JSON.Value :=
                       Declared_Outcomes
                         (Defs, Step_Called (Item, Name_Of (E.From)));
                  begin
                     Tested_Outcome (E, Tests, Word, Where);
                     if Tests and then Outcomes.Is_Declared (Declared)
                       and then not Outcomes.Has_Word
                                      (Declared, To_String (Word))
                     then
                        Add
                          (File,
                           Source_Errors.Make
                             ("step '" & Name_Of (E.From) & "' does not "
                              & "declare the outcome '" & To_String (Word)
                              & "'", Where.Line, Where.Column));
                     end if;
                  end;
                  Check_Guard_Data
                    (E, Step_Called (Item, Name_Of (E.From)));
                  Check_Decreasing
                    (E, Step_Called (Item, Name_Of (E.From)));
               end if;
               if From_Known and then To_Known and then not Ends
                 and then not From_Handler
                 and then Index.Element (Name_Of (E.To)) <=
                          Index.Element (Name_Of (E.From))
                 and then not Has_Attribute (E.Attributes, "Max_Iterations")
                 and then not (Name_Of (E.From) = Name_Of (E.To)
                               and then Has_Attribute
                                          (E.Attributes, "While_Decreasing"))
               then
                  Add_At
                    (File, E.From,
                     "the edge back to '" & Name_Of (E.To) & "' needs "
                     & "Max_Iterations"
                     & (if Name_Of (E.From) = Name_Of (E.To)
                        then " or While_Decreasing" else "")
                     & ", so that the cycle is bounded");
               end if;
            end;
         end loop;
         Stack.Delete_Last;
      end Check_Pipeline;
   begin
      if Namespaces.Has_Failed (Defs, Name) then
         Problems.Append (Namespaces.Failure (Defs, Name));
      elsif not Namespaces.Contains (Defs, Name) then
         Problems.Append
           (Source_Errors.Make
              ("there is no pipeline named '" & Name & "'", 1, 1));
      elsif Namespaces.Element (Defs, Name).Item.Kind /=
            Syntax.Pipeline_Definition
      then
         Problems.Append
           (Source_Errors.With_File
              (Source_Errors.Make
                 ("'" & Name & "' is "
                  & Article (Namespaces.Element (Defs, Name).Item.Kind)
                  & Syntax.Kind_Word
                      (Namespaces.Element (Defs, Name).Item.Kind)
                  & ", not a pipeline", 1, 1),
               To_String (Namespaces.Element (Defs, Name).Path)));
      else
         Check_Pipeline (Namespaces.Element (Defs, Name));
      end if;
      return Problems;
   end Validate;

   function Advise
     (Defs : Namespaces.Namespace; Name : String)
      return Definitions.Problem_Vectors.Vector
   is
      use type Synapse.Core.JSON.Kind;
      Advice : Definitions.Problem_Vectors.Vector;
   begin
      if not Namespaces.Contains (Defs, Name)
        or else Namespaces.Element (Defs, Name).Item.Kind /=
                Syntax.Pipeline_Definition
      then
         return Advice;
      end if;
      declare
         Loaded : constant Namespaces.Loaded :=
           Namespaces.Element (Defs, Name);
         Item   : Syntax.Definition renames Loaded.Item;
         Said   : Synapse.Core.Text_Lists.Set;
         Named  : Synapse.Core.Text_Lists.Set;

         --  Says which case of S's choice is the first that is always true,
         --  when there are cases after it.
         procedure Advise_On_Choice (S : Syntax.Step) is
         begin
            for A of S.Attributes loop
               if Name_Of (A.Name) = "Pipeline" then
                  declare
                     Cases : constant Choices.Case_Vectors.Vector :=
                       Sound_Choice (A.Item).Cases;
                  begin
                     for N in Cases.First_Index .. Cases.Last_Index - 1 loop
                        if Guards.Always_True (Cases (N).Condition) then
                           Advice.Append
                             (Source_Errors.With_File
                                (Source_Errors.Make
                                   ("step '" & Name_Of (S.Name) & "': case"
                                    & N'Image & " is always true, so the "
                                    & "cases after it never run",
                                    A.Item.Line, A.Item.Column),
                                 To_String (Loaded.Path)));
                           return;
                        end if;
                     end loop;
                  end;
               end if;
            end loop;
         end Advise_On_Choice;
      begin
         for E of Item.Edges loop
            declare
               Tests : Boolean;
               Word  : Unbounded_String;
               Where : Syntax.Value;
            begin
               Tested_Outcome (E, Tests, Word, Where);
               if Tests and then Has_Step (Item, Name_Of (E.From))
                 and then not Said.Contains (Name_Of (E.From))
               then
                  declare
                     From : constant Syntax.Step :=
                       Step_Called (Item, Name_Of (E.From));
                  begin
                     if Synapse.Core.JSON.Kind_Of
                          (Declared_Outcomes (Defs, From)) =
                        Synapse.Core.JSON.JSON_Null
                     then
                        Said.Insert (Name_Of (E.From));
                        Advice.Append
                          (Source_Errors.With_File
                             (Source_Errors.Make
                                ("step '" & Name_Of (From.Name) & "' has "
                                 & "edges that test its outcome but "
                                 & "declares no Outcomes; declaring them "
                                 & "makes a misspelt outcome an error",
                                 From.Name.Line, From.Name.Column),
                              To_String (Loaded.Path)));
                     end if;
                  end;
               end if;
            end;
         end loop;

         for S of Item.Steps loop
            Advise_On_Choice (S);
            for Field of
              Data_Shapes.Names_Of (Step_Or_System_Json (Defs, S, "Data"))
            loop
               Named.Include (To_String (Field));
            end loop;
            declare
               Declared : constant Synapse.Core.JSON.Value :=
                 Declared_Outcomes (Defs, S);
            begin
               for Word of Keys_Of (Declared) loop
                  for Field of Data_Shapes.Names_Of
                    (Outcomes.Data_Of (Declared, To_String (Word)))
                  loop
                     Named.Include (To_String (Field));
                  end loop;
               end loop;
            end;
         end loop;
         for Field of Fields_Of (Json_Of (Item.Attributes, "Data")) loop
            if not Named.Contains (To_String (Field)) then
               Advice.Append
                 (Source_Errors.With_File
                    (Source_Errors.Make
                       ("the pipeline declares the data field '"
                        & To_String (Field) & "', which no step names",
                        Item.Name.Line, Item.Name.Column),
                     To_String (Loaded.Path)));
            end if;
         end loop;
      end;
      return Advice;
   end Advise;

end Synapse.Pipeline.Validation;
