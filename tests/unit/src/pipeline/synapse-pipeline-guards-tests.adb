with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.JSON_Logic;
with Synapse.Core.Language.Parser;
with Synapse.Core.Language.Terms;
with Synapse.Core.Text_Lists;

package body Synapse.Pipeline.Guards.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   Approved : constant String :=
     "{""=="": [{""var"": ""outcome""}, ""Approved""]}";

   function Rule (Text : String) return JSON.Value is
      Parsed : constant JSON.Parse_Result := JSON.Parse (Text);
   begin
      Assert (Parsed.Ok, "the sample is JSON: " & Text);
      return Parsed.Item;
   end Rule;

   --  The guard that the patterns in Text become.
   function Pattern_Rule (Text : String) return JSON.Value is
      package Parser renames Synapse.Core.Language.Parser;
      Read : constant Parser.Term_Results.Result :=
        Parser.Parse_Patterns (Text);
   begin
      Assert (Parser.Term_Results.Is_Success (Read), "patterns: " & Text);
      return
        Synapse.Core.Language.Terms.To_JSON (Parser.Term_Results.Value (Read));
   end Pattern_Rule;

   function Data_Of (Text : String) return JSON.Value is (Rule (Text));

   --  The result of a step.
   function Result
     (Outcome : String; Data : String := "{}") return JSON.Value is
     (View (Outcome, "a summary", Data_Of (Data)));

   --  Whether the guard holds, which it must be able to say.
   function Holds_Of (Guard : String; Of_Result : JSON.Value) return Boolean is
      R : constant Guard_Results.Result := Holds (Rule (Guard), Of_Result);
   begin
      Assert
        (Guard_Results.Is_Success (R),
         "evaluates: " & Guard & " -> "
         & (if Guard_Results.Is_Success (R) then ""
            else To_String (Guard_Results.Error (R))));
      return Guard_Results.Is_Success (R) and then Guard_Results.Value (R);
   end Holds_Of;

   --  The guard must fail, saying Message.
   procedure Assert_Fails
     (Guard, Message, Label : String; Of_Result : JSON.Value) is
      R : constant Guard_Results.Result := Holds (Rule (Guard), Of_Result);
   begin
      Assert (not Guard_Results.Is_Success (R), Label & ": fails");
      if not Guard_Results.Is_Success (R) then
         Assert
           (Ada.Strings.Fixed.Index
              (To_String (Guard_Results.Error (R)), Message) > 0,
            Label & ": says '" & Message & "', says "
            & To_String (Guard_Results.Error (R)));
      end if;
   end Assert_Fails;

   procedure A_Guard_Tests_The_Outcome_And_The_Data
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert (Holds_Of (Approved, Result ("Approved")), "the outcome");
      Assert (not Holds_Of (Approved, Result ("Rejected")), "another outcome");
      Assert
        (Holds_Of
           ("{"">"": [{""var"": ""data.findings""}, 0]}",
            Result ("Changes_Requested", "{""findings"": 2}")),
         "a field of the data");
      Assert
        (not Holds_Of
               ("{"">"": [{""var"": ""data.findings""}, 0]}",
                Result ("Changes_Requested", "{""findings"": 0}")),
         "and not when it is zero");
      Assert
        (Holds_Of
           ("{""and"": [" & Approved
            & ", {""<"": [{""var"": ""data.score""}, 5]}]}",
            Result ("Approved", "{""score"": 3}")),
         "rules combine");
      Assert
        (Holds_Of
           ("{""=="": [{""var"": ""summary""}, ""a summary""]}",
            Result ("Approved")),
         "the summary");
   end A_Guard_Tests_The_Outcome_And_The_Data;

   procedure A_Missing_Field_Reads_As_Null (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert
        (Holds_Of
           ("{""=="": [{""var"": ""data.nothing""}, null]}", Result ("x")),
         "a field the data lacks is null");
      Assert
        (not Holds_Of
               ("{"">"": [{""var"": ""data.nothing""}, 0]}", Result ("x")),
         "and is not more than zero");
   end A_Missing_Field_Reads_As_Null;

   procedure A_Guard_Sees_Only_Outcome_Summary_And_Data
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Document : constant JSON.Value :=
        Rule
          ("{""outcome"": ""Approved"", ""summary"": ""s"", ""data"": {},"
           & " ""secret"": 1, ""environment"": {""TOKEN"": ""x""}}");
   begin
      Assert
        (Holds_Of ("{""=="": [{""var"": ""secret""}, null]}", Document),
         "another member is not there to read");
      Assert
        (Holds_Of
           ("{""=="": [{""var"": ""environment.TOKEN""}, null]}", Document),
         "nor is the environment");
      Assert (Holds_Of (Approved, Document), "while the outcome is");
   end A_Guard_Sees_Only_Outcome_Summary_And_Data;

   procedure Only_A_Boolean_Is_An_Answer (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        ("{""var"": ""data.n""}", "did not come to true or false",
         "a number", Result ("x", "{""n"": 3}"));
      Assert_Fails
        ("{""var"": ""outcome""}", "did not come to true or false",
         "a string", Result ("Approved"));
      Assert_Fails
        ("{""var"": ""data.nothing""}", "did not come to true or false",
         "null", Result ("x"));
   end Only_A_Boolean_Is_An_Answer;

   procedure A_Guard_That_Cannot_Run_Fails_And_Does_Not_Raise
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        ("{""frob"": [1]}", "operator that does not exist: frob",
         "an unknown operator", Result ("x"));
      Assert_Fails
        ("{""=="": [1]}", "too few arguments", "too few arguments",
         Result ("x"));
   end A_Guard_That_Cannot_Run_Fails_And_Does_Not_Raise;

   procedure A_Rule_Is_Checked_Without_Being_Run (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert (not Problem (Rule (Approved)).Found, "a sound rule");
      Assert
        (not Problem
               (Rule
                  ("{""and"": [" & Approved
                   & ", {""in"": [""a"", {""var"": ""data.tags""}]}]}")).Found,
         "nested sound rules");
      Assert
        (Problem (Rule ("{""frob"": [1]}")).Found
         and then Ada.Strings.Fixed.Index
                    (To_String (Problem (Rule ("{""frob"": [1]}")).Value),
                     "'frob' is not a JsonLogic operator") > 0,
         "an unknown operator");
      Assert
        (Problem
           (Rule ("{""and"": [" & Approved & ", {""nope"": 1}]}")).Found,
         "an unknown operator inside another rule");
      Assert (Problem (Rule ("[1, 2]")).Found, "a list is not a rule");
      Assert
        (Problem (Rule ("{""=="": [1, 1], ""x"": 2}")).Found,
         "two keys are not one rule");
      Assert (Problem (Rule ("{}")).Found, "nor are none");
      for I in 1 .. Synapse.Core.JSON_Logic.Built_In_Count loop
         declare
            Name : constant String :=
              Synapse.Core.JSON_Logic.Built_In_Name (I);
         begin
            Assert
              (not Problem (Rule ("{""" & Name & """: []}")).Found,
               "the operator '" & Name & "' is known");
         end;
      end loop;
   end A_Rule_Is_Checked_Without_Being_Run;

   --  The fields Guard reads, joined by commas.
   function Read_By (Guard : String) return String is
      Fields : constant Synapse.Core.Text_Lists.Vector :=
        Data_Fields_Read (Rule (Guard));
      Joined : Unbounded_String;
   begin
      for Field of Fields loop
         if Length (Joined) > 0 then
            Append (Joined, ",");
         end if;
         Append (Joined, Field);
      end loop;
      return To_String (Joined);
   end Read_By;

   procedure Data_Fields_Read_Names_First_Segments
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Seen : constant String :=
        Read_By
          ("{""and"": [{""var"": ""data.x""}, "
           & "{""=="": [{""var"": [""data.y.z"", 0]}, 1]}, "
           & "{""!"": {""var"": ""data.x""}}]}");
   begin
      Assert (Seen = "x,y", "x and y, each once, says " & Seen);
   end Data_Fields_Read_Names_First_Segments;

   procedure Data_Fields_Read_Ignores_Outcome_And_Summary
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Seen : constant String :=
        Read_By
          ("{""and"": [" & Approved
           & ", {""=="": [{""var"": ""summary""}, ""s""]}, "
           & "{""=="": [{""var"": ""database.x""}, 1]}, "
           & "{""=="": [{""var"": ""data""}, 1]}]}");
   begin
      Assert (Seen = "", "no data field, says " & Seen);
   end Data_Fields_Read_Ignores_Outcome_And_Summary;

   procedure Data_Fields_Read_Skips_A_Non_Literal
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Seen : constant String :=
        Read_By
          ("{""and"": [{""var"": {""cat"": [""data."", ""x""]}}, "
           & "{""var"": [{""var"": ""outcome""}]}, "
           & "{""var"": ""data.w""}]}");
   begin
      Assert (Seen = "w", "only the literal path, says " & Seen);
   end Data_Fields_Read_Skips_A_Non_Literal;

   procedure Always_True_Needs_No_Result (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (Always_True (Rule ("{""=="": [1, 1]}")), "one is one");
      Assert (not Always_True (Rule ("{""=="": [1, 2]}")), "never true");
      Assert
        (not Always_True (Rule ("{""=="": [{""var"": ""data.x""}, null]}")),
         "a rule that reads the result, though it is true without one");
      Assert
        (not Always_True
               (Rule ("{""or"": [{""=="": [1, 1]}, {""missing"": [""x""]}]}")),
         "a rule with missing");
      Assert (not Always_True (Rule ("{""and"": [1, 2]}")), "a number");
   end Always_True_Needs_No_Result;

   procedure Patterns_Hold_When_They_Fit (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check
        (Guard : String; Of_Result : JSON.Value; Wanted : Boolean;
         Label : String)
      is
         R : constant Guard_Results.Result :=
           Holds (Pattern_Rule (Guard), Of_Result);
      begin
         Assert (Guard_Results.Is_Success (R), Label & ": evaluates");
         Assert (Guard_Results.Value (R) = Wanted, Label);
      end Check;

      Failing : constant String :=
        "[[:result, ""failing"", :count], [gt, :count, 0]]";
   begin
      Check (Failing, Result ("x", "{""failing"": 2}"), True, "two failing");
      Check (Failing, Result ("x", "{""failing"": 0}"), False, "none failing");
      Check (Failing, Result ("x"), False, "no such field");
      Check
        (Failing, Result ("x", "{""failing"": null}"), False, "a null field");
      Check (Failing, JSON.Null_Value, False, "no result");
      Check
        ("[[:result, outcome, [""Done"", ""Fixed""]]]", Result ("Fixed"), True,
         "one of two outcomes");
      Check
        ("[[:result, summary, ""a summary""]]", Result ("x"), True,
         "the summary");
      Check
        ("[[:result, ""secret"", :any]]",
         Rule ("{""outcome"": ""x"", ""secret"": 1, ""data"": {}}"), False,
         "another member is not there to read");
   end Patterns_Hold_When_They_Fit;

   procedure Patterns_That_Cannot_Run_Fail (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Many : Unbounded_String := To_Unbounded_String ("0");

      procedure Fails (Guard, Of_Result : JSON.Value; Message : String) is
         R : constant Guard_Results.Result := Holds (Guard, Of_Result);
      begin
         Assert (not Guard_Results.Is_Success (R), Message & ": fails");
         Assert
           (Ada.Strings.Fixed.Index
              (To_String (Guard_Results.Error (R)), Message) = 1,
            "says '" & Message & "', says "
            & To_String (Guard_Results.Error (R)));
      end Fails;
   begin
      for I in 1 .. 1_999 loop
         Append (Many, ", 0");
      end loop;
      Fails
        (Pattern_Rule
           ("[[:result, ""n"", :a], [:result, ""m"", :b], [gt, :b, :a]]"),
         Result
           ("x", "{""n"": [" & To_String (Many) & "], ""m"": ["
                 & To_String (Many) & "]}"),
         "the guard takes too long");
      Fails (Rule ("[1]"), Result ("x"), "the guard is no list of patterns: ");
      Assert
        (Problem (Pattern_Rule ("[[:result, outcome, ""Done""]]")).Found,
         "Problem is about JsonLogic and refuses patterns");
   end Patterns_That_Cannot_Run_Fail;

   procedure Data_Fields_Read_Names_The_Properties_Of_Patterns
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Fields : constant Synapse.Core.Text_Lists.Vector :=
        Data_Fields_Read
          (Pattern_Rule
             ("[[:result, outcome, ""x""], [:result, ""b"", :b], "
              & "[not, [:result, ""a"", :b], [:result, ""b"", 1]]]"));
   begin
      Assert
        (Natural (Fields.Length) = 2
         and then To_String (Fields (1)) = "b"
         and then To_String (Fields (2)) = "a",
         "b and a, each once, in the order first seen");
   end Data_Fields_Read_Names_The_Properties_Of_Patterns;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Guards");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Guard_Tests_The_Outcome_And_The_Data'Access,
         "A guard tests the outcome and the data");
      Register_Routine
        (T, A_Missing_Field_Reads_As_Null'Access,
         "A missing field reads as null");
      Register_Routine
        (T, A_Guard_Sees_Only_Outcome_Summary_And_Data'Access,
         "A guard sees only outcome, summary and data");
      Register_Routine
        (T, Only_A_Boolean_Is_An_Answer'Access,
         "Only a boolean is an answer");
      Register_Routine
        (T, A_Guard_That_Cannot_Run_Fails_And_Does_Not_Raise'Access,
         "A guard that cannot run fails and does not raise");
      Register_Routine
        (T, A_Rule_Is_Checked_Without_Being_Run'Access,
         "A rule is checked without being run");
      Register_Routine
        (T, Data_Fields_Read_Names_First_Segments'Access,
         "Data_Fields_Read names data.x and data.y.z as x and y");
      Register_Routine
        (T, Data_Fields_Read_Ignores_Outcome_And_Summary'Access,
         "Data_Fields_Read ignores outcome and summary");
      Register_Routine
        (T, Data_Fields_Read_Skips_A_Non_Literal'Access,
         "Data_Fields_Read skips a var that is not a literal");
      Register_Routine
        (T, Always_True_Needs_No_Result'Access,
         "Always_True needs no result to be true");
      Register_Routine
        (T, Patterns_Hold_When_They_Fit'Access,
         "Patterns hold when they fit");
      Register_Routine
        (T, Patterns_That_Cannot_Run_Fail'Access,
         "Patterns that cannot run fail");
      Register_Routine
        (T, Data_Fields_Read_Names_The_Properties_Of_Patterns'Access,
         "Data_Fields_Read names the properties of patterns");
   end Register_Tests;

end Synapse.Pipeline.Guards.Tests;
