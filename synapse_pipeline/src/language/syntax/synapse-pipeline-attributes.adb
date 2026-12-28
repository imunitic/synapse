with Ada.Strings.Unbounded;

with Synapse.Core.Object_Schema;
with Synapse.Core.JSON;
with Synapse.Core.Patterns;
with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Choices;
with Synapse.Pipeline.Data_Shapes;
with Synapse.Pipeline.Durations;
with Synapse.Pipeline.Guards;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Limits;
with Synapse.Pipeline.Outcomes;
with Synapse.Pipeline.Permission_Levels;

package body Synapse.Pipeline.Attributes is

   use Ada.Strings.Unbounded;
   use type Syntax.Value_Kind;
   use type Synapse.Core.JSON.Kind;

   type Context_Set is array (Context) of Boolean;
   type Value_Set is array (Syntax.Value_Kind) of Boolean;

   type Rule is record
      Known    : Boolean;
      Contexts : Context_Set;
      Values   : Value_Set;
   end record;

   Nowhere : constant Context_Set := [others => False];
   Name_Only   : constant Value_Set :=
     [Syntax.Name_Value => True, others => False];
   String_Only : constant Value_Set :=
     [Syntax.String_Value => True, others => False];

   --  Whether the attribute Name holds a length of time.
   function Is_Duration (Name : String) return Boolean is
     (Name in "Timeout" | "Idle_Timeout" | "Command_Timeout");

   --  The rule for Name in Where: only Prompt takes different values in
   --  different places.
   function Rule_Of (Name : String; Where : Context) return Rule is
      Both : constant Context_Set :=
        [Step_Context | System_Context => True, others => False];
   begin
      if Name = "Agent" then
         return (True, Both, Name_Only);
      elsif Name = "System" then
         return (True, [Step_Context => True, others => False], Name_Only);
      elsif Name = "Prompt" and then Where = Prompt_Context then
         return
           (True, [Prompt_Context => True, others => False], String_Only);
      elsif Name = "Prompt" then
         return
           (True,
            [Step_Context | System_Context | Agent_Context
             | Prompt_Context => True,
             others => False],
            [Syntax.Name_Value | Syntax.String_Value => True,
             others => False]);
      elsif Name = "Description" then
         return
           (True,
            [Pipeline_Context | System_Context | Agent_Context
             | Prompt_Context => True,
             others => False],
            String_Only);
      elsif Name = "Harness" or else Name = "Permissions" then
         return (True, Both, Name_Only);
      elsif Name = "Model" or else Name = "Effort" then
         return
           (True, Both,
            [Syntax.Name_Value | Syntax.String_Value => True,
             others => False]);
      elsif Is_Duration (Name) then
         return (True, Both, String_Only);
      elsif Name = "Retries" then
         return
           (True, Both, [Syntax.Integer_Value => True, others => False]);
      elsif Name = "Pipeline" then
         return
           (True, [Step_Context => True, others => False],
            [Syntax.Name_Value | Syntax.JSON_Value => True,
             others => False]);
      elsif Name = "On_Fail" then
         return
           (True,
            [Step_Context | Pipeline_Context => True, others => False],
            Name_Only);
      elsif Name = "When" then
         return
           (True, [Edge_Context => True, others => False],
            [Syntax.Name_Value | Syntax.JSON_Value
             | Syntax.Pattern_Value => True,
             others => False]);
      elsif Name = "Outcomes" then
         return
           (True, Both, [Syntax.JSON_Value => True, others => False]);
      elsif Name = "Input" then
         return
           (True, [Pipeline_Context => True, others => False],
            [Syntax.JSON_Value => True, others => False]);
      elsif Name = "Data" then
         return
           (True,
            [Step_Context | System_Context | Pipeline_Context => True,
             others => False],
            [Syntax.JSON_Value => True, others => False]);
      elsif Name = "Max_Steps" then
         return
           (True, [Pipeline_Context => True, others => False],
            [Syntax.Integer_Value => True, others => False]);
      elsif Name = "Max_Iterations" or else Name = "Max_Extensions" then
         return
           (True, [Edge_Context => True, others => False],
            [Syntax.Integer_Value => True, others => False]);
      elsif Name = "While_Decreasing" or else Name = "Ask" then
         return
           (True, [Edge_Context => True, others => False],
            [Syntax.Name_Value => True, others => False]);
      end if;
      return (False, Nowhere, [others => False]);
   end Rule_Of;

   function Is_Known (Name : String) return Boolean is
     (Rule_Of (Name, Step_Context).Known);

   function Noun (Where : Context) return String is
     (case Where is
        when Step_Context     => "a step",
        when Edge_Context     => "an edge",
        when System_Context   => "a system",
        when Agent_Context    => "an agent",
        when Pipeline_Context => "a pipeline",
        when Prompt_Context   => "a prompt");

   function Describe (Kind : Syntax.Value_Kind) return String is
     (case Kind is
        when Syntax.Name_Value    => "a name",
        when Syntax.String_Value  => "a string",
        when Syntax.Integer_Value => "an integer",
        when Syntax.JSON_Value    => "a JSON value",
        when Syntax.Pattern_Value => "a list of patterns");

   function Accepts (Values : Value_Set) return String is
      Result : Unbounded_String;
   begin
      for K in Values'Range loop
         if Values (K) then
            if Length (Result) > 0 then
               Append (Result, " or ");
            end if;
            Append (Result, Describe (K));
         end if;
      end loop;
      return To_String (Result);
   end Accepts;

   function At_Name (Item : Syntax.Attribute; Message : String)
      return Error_Options.Option
   is
     (Error_Options.Of_Value
        (Source_Errors.Make (Message, Item.Name.Line, Item.Name.Column)));

   function At_Value (Item : Syntax.Attribute; Message : String)
      return Error_Options.Option
   is
     (Error_Options.Of_Value
        (Source_Errors.Make (Message, Item.Item.Line, Item.Item.Column)));

   --  Every problem in Problems, joined by "; ", since one attribute gives
   --  one error.
   function Joined (Problems : Synapse.Core.Text_Lists.Vector) return String
   is
      Result : Unbounded_String;
   begin
      for Problem of Problems loop
         if Length (Result) > 0 then
            Append (Result, "; ");
         end if;
         Append (Result, Problem);
      end loop;
      return To_String (Result);
   end Joined;

   function Check
     (Where : Context; Item : Syntax.Attribute) return Error_Options.Option
   is
      Name : constant String := To_String (Item.Name.Name);
      Spec : constant Rule := Rule_Of (Name, Where);
   begin
      if not Spec.Known then
         return At_Name (Item, "unknown attribute '" & Name & "'");
      elsif Name = "System" and then Where = System_Context then
         return At_Name (Item, "a system cannot refer to another system");
      elsif not Spec.Contexts (Where) then
         return At_Name
           (Item, "'" & Name & "' is not an attribute of " & Noun (Where));
      elsif Name = "Ask"
        and then (Item.Item.Kind /= Syntax.Name_Value
                  or else To_String (Item.Item.Name) /= "True")
      then
         return At_Value
           (Item, "'Ask' takes only True; leave it out for no question");
      elsif not Spec.Values (Item.Item.Kind) then
         return At_Value
           (Item,
            "'" & Name & "' takes " & Accepts (Spec.Values) & ", not "
            & Describe (Item.Item.Kind));
      elsif Name = "On_Fail" and then Where = Pipeline_Context
        and then To_String (Item.Item.Name) = Syntax.Continue_Name
      then
         return At_Value
           (Item,
            "'On_Fail' on a pipeline names a step; Continue is only for a "
            & "step with Pipeline");
      end if;
      if Name = "Data" and then Where = Pipeline_Context
        and then Data_Shapes.Is_Named (Item.Item.Json)
      then
         return At_Value
           (Item,
            "'Data': a pipeline's Data declares fields, not a list of names");
      elsif Name = "Data" and then Where = Pipeline_Context
        and then Synapse.Core.JSON.Kind_Of (Item.Item.Json)
                   = Synapse.Core.JSON.JSON_Object
        and then Synapse.Core.JSON.Has_Member (Item.Item.Json, "checks")
      then
         return At_Value
           (Item,
            "'Data': a pipeline's Data declares fields only, not checks");
      elsif Name = "Data" and then Data_Shapes.Is_Named (Item.Item.Json) then
         declare
            Problems : constant Synapse.Core.Text_Lists.Vector :=
              Data_Shapes.Name_List_Problems (Item.Item.Json, Root => "Data");
         begin
            if not Problems.Is_Empty then
               return At_Value (Item, Joined (Problems));
            end if;
         end;
      elsif Name = "Input" or else Name = "Data" then
         declare
            Root     : constant String :=
              (if Name = "Input" then "input" else Name);
            Problems : constant Synapse.Core.Text_Lists.Vector :=
              Synapse.Core.Object_Schema.Validate_Declaration
                (Item.Item.Json, Root => Root);
         begin
            if not Problems.Is_Empty then
               return At_Value
                 (Item, "'" & Name & "': " & Joined (Problems));
            end if;
         end;
      elsif Name = "Prompt" and then Item.Item.Kind = Syntax.String_Value
        and then Length (Item.Item.Text) = 0
      then
         return At_Value (Item, "'Prompt' is empty");
      elsif Name = "Effort" and then Item.Item.Kind = Syntax.String_Value
        and then Length (Item.Item.Text) = 0
      then
         return At_Value (Item, "'Effort' is empty");
      elsif Name = "Harness"
        and then not Harnesses.Find (To_String (Item.Item.Name)).Found
      then
         return At_Value
           (Item,
            "'" & To_String (Item.Item.Name) & "' is not a harness; the "
            & "harnesses are " & Harnesses.Names);
      elsif Name = "Permissions"
        and then not Permission_Levels.Find (To_String (Item.Item.Name)).Found
      then
         return At_Value
           (Item,
            "'" & To_String (Item.Item.Name) & "' is not a permission "
            & "level; the levels are " & Permission_Levels.Names);
      elsif Is_Duration (Name)
        and then Durations.Seconds (To_String (Item.Item.Text)) = 0
      then
         return At_Value
           (Item,
            "'" & Name & "' is a number and a unit, such as ""30m"", of at "
            & "most 30 days; found """ & To_String (Item.Item.Text) & """");
      elsif Name = "Retries"
        and then Item.Item.Number > Limits.Largest_Repeat
      then
         return At_Value
           (Item,
            "'Retries' is at most" & Natural'Image (Limits.Largest_Repeat));
      elsif Name = "Max_Steps" and then Item.Item.Number < 1 then
         return At_Value (Item, "'Max_Steps' is at least 1");
      elsif Name = "Max_Steps"
        and then Item.Item.Number > Limits.Largest_Steps
      then
         return At_Value
           (Item,
            "'Max_Steps' is at most" & Natural'Image (Limits.Largest_Steps));
      elsif (Name = "Max_Iterations" or else Name = "Max_Extensions")
        and then Item.Item.Number < 1
      then
         return At_Value (Item, "'" & Name & "' is at least 1");
      elsif (Name = "Max_Iterations" or else Name = "Max_Extensions")
        and then Item.Item.Number > Limits.Largest_Repeat
      then
         return At_Value
           (Item,
            "'" & Name & "' is at most"
            & Natural'Image (Limits.Largest_Repeat));
      elsif Name = "Outcomes"
        and then Outcomes.Problem (Item.Item.Json).Found
      then
         return At_Value
           (Item, To_String (Outcomes.Problem (Item.Item.Json).Value));
      elsif Name = "When" and then Item.Item.Kind = Syntax.JSON_Value
        and then Guards.Problem (Item.Item.Json).Found
      then
         return At_Value
           (Item,
            "'When': "
            & To_String (Guards.Problem (Item.Item.Json).Value));
      elsif Name = "When" and then Item.Item.Kind = Syntax.Pattern_Value then
         declare
            package Patterns renames Synapse.Core.Patterns;
            Read : constant Patterns.Rule_Results.Result :=
              Patterns.Read (Item.Item.Terms, Patterns.Result_Rule);
         begin
            if not Patterns.Rule_Results.Is_Success (Read) then
               return Error_Options.Of_Value
                 (Patterns.Rule_Results.Error (Read));
            end if;
         end;
      elsif Name = "Pipeline" and then Item.Item.Kind = Syntax.JSON_Value
        and then Choices.Problem (Item.Item.Json).Found
      then
         return At_Value
           (Item,
            "'Pipeline': "
            & To_String (Choices.Problem (Item.Item.Json).Value));
      end if;
      return Error_Options.None;
   end Check;

end Synapse.Pipeline.Attributes;
