with AUnit.Assertions;

package body Synapse.Pipeline.Choices.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type JSON.Value;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   --  The example of the language's documentation.
   Example : constant String :=
     "{""cases"": ["
     & "{""when"": {""=="": [{""var"": ""data.kind""}, ""docs""]},"
     & " ""pipeline"": ""Docs_Change""},"
     & "{""when"": {""<"": [{""var"": ""data.size""}, 3]},"
     & " ""pipeline"": ""Small_Fix""}],"
     & " ""else"": ""Full_Feature""}";

   --  A case that is sound, for a choice with a mistake elsewhere.
   Sound_Case : constant String :=
     "{""when"": {""=="": [1, 1]}, ""pipeline"": ""Child""}";

   function Parsed (Text : String) return JSON.Value is
      Read : constant JSON.Parse_Result := JSON.Parse (Text);
   begin
      Assert (Read.Ok, "the sample is JSON: " & Text);
      return Read.Item;
   end Parsed;

   function Choice_Of (Text : String) return Choice is
     (From_JSON (Parsed (Text)));

   --  A choice of the one case given, with an `else`.
   function With_Case (Item : String) return String is
     ("{""cases"": [" & Item & "], ""else"": ""Other""}");

   --  Text as a choice must have exactly the problem Message.
   procedure Assert_Problem (Text, Message : String) is
      Found : constant Synapse.Core.Optional_Text.Option :=
        Problem (Parsed (Text));
      Said  : constant String :=
        (if Found.Found then To_String (Found.Value) else "nothing");
   begin
      Assert (Said = Message, Text & " says '" & Message & "', says " & Said);
   end Assert_Problem;

   --  What Item picks for Result, which it must be able to say.
   function Picked_By (Item, Result : String) return Picked is
      Answer : constant Pick_Results.Result :=
        Pick (Choice_Of (Item), Parsed (Result));
   begin
      Assert (Pick_Results.Is_Success (Answer), "picks for " & Result);
      return Pick_Results.Value (Answer);
   end Picked_By;

   procedure Assert_Picked
     (Item, Result, Pipeline : String;
      Source                 : Pick_Source;
      Position               : Natural;
      Label                  : String)
   is
      Got : constant Picked := Picked_By (Item, Result);
   begin
      Assert
        (To_String (Got.Pipeline) = Pipeline,
         Label & ": the pipeline, got " & To_String (Got.Pipeline));
      Assert
        (Got.Source = Source, Label & ": the source, got " & Got.Source'Image);
      Assert
        (Got.Position = Position,
         Label & ": the position, got" & Got.Position'Image);
   end Assert_Picked;

   procedure A_Sound_Choice_Has_No_Problem (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (not Problem (Parsed (Example)).Found, "the example is sound");
      Assert (Is_Given (Choice_Of (Example)), "and is a choice");
      Assert (not Is_Given ((others => <>)), "the default is none");
   end A_Sound_Choice_Has_No_Problem;

   procedure The_Object_And_Its_Members_Are_Checked
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      No_Cases : constant String :=
        """cases"" is a list of at least one case; for one pipeline write "
        & "its name";
      No_Else  : constant String :=
        """else"" is required: the name of the pipeline to run when no case "
        & "is true";
   begin
      Assert_Problem
        ("[1]", "a choice is an object with ""cases"" and ""else""");
      Assert_Problem
        ("{""default"": ""A""}",
         "a choice has only ""cases"" and ""else"", not ""default""");
      Assert_Problem ("{""else"": ""A""}", No_Cases);
      Assert_Problem ("{""cases"": {}, ""else"": ""A""}", No_Cases);
      Assert_Problem ("{""cases"": [], ""else"": ""A""}", No_Cases);
      Assert_Problem ("{""cases"": [" & Sound_Case & "]}", No_Else);
      Assert_Problem
        ("{""cases"": [" & Sound_Case & "], ""else"": 1}", No_Else);
      Assert_Problem
        ("{""cases"": [" & Sound_Case & "], ""else"": ""not a name""}",
         No_Else);
      Assert_Problem
        ("{""cases"": [" & Sound_Case & "], ""else"": ""End""}", No_Else);
   end The_Object_And_Its_Members_Are_Checked;

   procedure Each_Case_Is_Checked (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Rule    : constant String := """when"": {""=="": [1, 1]}";
      No_Name : constant String :=
        "case 1 needs ""pipeline"", the name of a pipeline";
   begin
      Assert_Problem
        (With_Case ("1"),
         "case 1 is not an object with ""when"" and ""pipeline""");
      Assert_Problem
        (With_Case ("{" & Rule & ", ""pipeline"": ""A"", ""prompt"": ""P""}"),
         "case 1 has ""prompt""; a case has only ""when"" and ""pipeline""");
      Assert_Problem
        (With_Case ("{""pipeline"": ""A""}"), "case 1 has no ""when""");
      Assert_Problem
        (With_Case ("{""when"": {""frob"": [1]}, ""pipeline"": ""A""}"),
         "case 1: 'frob' is not a JsonLogic operator");
      Assert_Problem
        (With_Case
           ("{""when"": [[{""variable"": ""result""}, {""name"": "
            & """outcome""}, ""Done""]], ""pipeline"": ""A""}"),
         "case 1: a guard is a single JsonLogic rule, an object with one key "
         & "such as {""=="": [...]}");
      Assert_Problem (With_Case ("{" & Rule & "}"), No_Name);
      Assert_Problem
        (With_Case ("{" & Rule & ", ""pipeline"": 3}"), No_Name);
      Assert_Problem
        (With_Case ("{" & Rule & ", ""pipeline"": ""1st""}"), No_Name);
      Assert_Problem
        (With_Case ("{" & Rule & ", ""pipeline"": ""Continue""}"), No_Name);
      Assert_Problem
        (With_Case (Sound_Case & ", {""pipeline"": ""A""}"),
         "case 2 has no ""when""");
   end Each_Case_Is_Checked;

   procedure A_Choice_Is_Written_As_It_Was_Read
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Item : constant Choice := Choice_Of (Example);
   begin
      Assert (Natural (Item.Cases.Length) = 2, "two cases");
      Assert (To_JSON (Item) = Parsed (Example), "the same JSON again");
   end A_Choice_Is_Written_As_It_Was_Read;

   procedure The_First_True_Case_Is_Picked (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_Picked
        (Example, "{""data"": {""kind"": ""docs"", ""size"": 1}}",
         "Docs_Change", By_Case, 1, "both are true");
      Assert_Picked
        (Example, "{""data"": {""kind"": ""code"", ""size"": 1}}",
         "Small_Fix", By_Case, 2, "only the second is true");
      Assert_Picked
        (Example, "{""data"": {""kind"": ""code"", ""size"": 9}}",
         "Full_Feature", By_Else, 0, "none is true");
   end The_First_True_Case_Is_Picked;

   procedure A_Condition_Reads_The_Whole_Result
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Result : constant String :=
        "{""outcome"": ""Done"", ""summary"": ""s"", ""data"": {""n"": 2}}";

      --  A choice whose one case compares Path with Value.
      function Comparing (Path, Value : String) return String is
        (With_Case
           ("{""when"": {""=="": [{""var"": """ & Path & """}, " & Value
            & "]}, ""pipeline"": ""Child""}"));

      --  A first step is given only data: what it lacks is empty text to a
      --  condition, not null.
      procedure Assert_Empty_When_Absent (Path : String) is
         Only_Data : constant String := "{""data"": {}}";
      begin
         Assert_Picked
           (Comparing (Path, """"""), Only_Data, "Child", By_Case, 1,
            "an absent " & Path & " is empty text");
         Assert_Picked
           (Comparing (Path, "null"), Only_Data, "Other", By_Else, 0,
            "an absent " & Path & " is not null");
      end Assert_Empty_When_Absent;
   begin
      Assert_Picked
        (Comparing ("outcome", """Done"""), Result, "Child", By_Case, 1,
         "the outcome");
      Assert_Picked
        (Comparing ("summary", """s"""), Result, "Child", By_Case, 1,
         "the summary");
      Assert_Empty_When_Absent ("outcome");
      Assert_Empty_When_Absent ("summary");
      Assert_Picked
        (Comparing ("data.n", "2"), Result, "Child", By_Case, 1, "the data");
   end A_Condition_Reads_The_Whole_Result;

   procedure A_Condition_That_Fails_Names_Its_Case
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Number : constant String :=
        "{""when"": {""var"": ""data.n""}, ""pipeline"": ""B""}";
      Never  : constant String :=
        "{""when"": {""=="": [1, 2]}, ""pipeline"": ""A""}";
      Result : constant JSON.Value := Parsed ("{""data"": {""n"": 3}}");
      Answer : constant Pick_Results.Result :=
        Pick (Choice_Of (With_Case (Never & ", " & Number)), Result);
   begin
      Assert (not Pick_Results.Is_Success (Answer), "a number is no answer");
      Assert
        (To_String (Pick_Results.Error (Answer))
         = "the condition of case 2 failed: the guard did not come to true "
           & "or false but to 3",
         "says which case, says " & To_String (Pick_Results.Error (Answer)));
      Assert
        (Pick_Results.Is_Success
           (Pick
              (Choice_Of (With_Case (Sound_Case & ", " & Number)), Result)),
         "a case after a true one is not looked at");
   end A_Condition_That_Fails_Names_Its_Case;

   --  The names of the choice written as Text, joined by commas.
   function Names_Of (Text : String) return String is
      Joined : Unbounded_String;
   begin
      for Name of Names_In (Choice_Of (Text)) loop
         if Length (Joined) > 0 then
            Append (Joined, ",");
         end if;
         Append (Joined, Name);
      end loop;
      return To_String (Joined);
   end Names_Of;

   procedure The_Pipelines_Are_Named_Once (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      function Naming (Pipeline : String) return String is
        ("{""when"": {""=="": [1, 1]}, ""pipeline"": """ & Pipeline & """}");

      Repeated : constant String :=
        Names_Of
          (With_Case
             (Naming ("B") & ", " & Naming ("Other") & ", " & Naming ("A")
              & ", " & Naming ("B")));
   begin
      Assert
        (Names_Of (Example) = "Docs_Change,Small_Fix,Full_Feature",
         "in order, else last, says " & Names_Of (Example));
      Assert
        (Repeated = "B,A,Other", "each once, else last, says " & Repeated);
      Assert (Names_In ((others => <>)).Is_Empty, "none without a choice");
   end The_Pipelines_Are_Named_Once;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Choices");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Sound_Choice_Has_No_Problem'Access,
         "A sound choice has no problem");
      Register_Routine
        (T, The_Object_And_Its_Members_Are_Checked'Access,
         "The object and its members are checked");
      Register_Routine
        (T, Each_Case_Is_Checked'Access, "Each case is checked");
      Register_Routine
        (T, A_Choice_Is_Written_As_It_Was_Read'Access,
         "A choice is written as it was read");
      Register_Routine
        (T, The_First_True_Case_Is_Picked'Access,
         "The first true case is picked, else when none is");
      Register_Routine
        (T, A_Condition_Reads_The_Whole_Result'Access,
         "A condition reads outcome, summary and data");
      Register_Routine
        (T, A_Condition_That_Fails_Names_Its_Case'Access,
         "A condition that fails names its case");
      Register_Routine
        (T, The_Pipelines_Are_Named_Once'Access,
         "The pipelines are named once, else last");
   end Register_Tests;

end Synapse.Pipeline.Choices.Tests;
