with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Test_Environment;

package body Synapse.Pipeline.Commands.Result.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Synapse.Pipeline.Test_Environment;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   function Error_Lines (Text : String) return Natural is
     (Ada.Strings.Fixed.Count (Text, "error: "));

   --  A pipeline whose one step declares an outcome and two data fields.
   procedure Set_Up (F : in out Fixture) is
   begin
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_PATH", "/defs");
      F.Files.Add_File
        ("/defs/Handing.synapse",
         "Pipeline Handing { Work [Harness => Claude, Prompt => ""Do."","
         & " Outcomes => {""Done"": ""It is done.""},"
         & " Data => {""fields"": {""task_note"": {""type"": ""string"","
         & " ""required"": true, ""description"": ""The task note.""},"
         & " ""count"": {""type"": ""integer"", ""required"": true,"
         & " ""description"": ""How many.""}}}]; }");
   end Set_Up;

   --  The command refuses its input: code 1, nothing on standard output, and
   --  Problem on an error line.
   procedure Assert_Refused
     (Argv : Lists.Vector; Problem : String; Stdin : String := "")
   is
      F : aliased Fixture;
   begin
      Set_Up (F);
      F.Base.Console.Set_Stdin (Stdin);
      Assert (Run (Env (F), Argv) = 1, "code 1 for " & Problem);
      Assert (F.Base.Console.Out_Text = "", "no object for " & Problem);
      Assert
        (Has (F.Base.Console.Err_Text, "error: " & Problem),
         "says " & Problem & ": " & F.Base.Console.Err_Text);
   end Assert_Refused;

   procedure It_Prints_The_Result_On_One_Line (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Prints
        (Argv : Lists.Vector; Expected : String; Stdin : String := "")
      is
         F : aliased Fixture;
      begin
         F.Base.Console.Set_Stdin (Stdin);
         Assert (Run (Env (F), Argv) = 0, "it succeeds for " & Expected);
         Assert
           (F.Base.Console.Out_Text = Expected & LF
            and then F.Base.Console.Err_Text = "",
            "the object alone: " & F.Base.Console.Out_Text
            & F.Base.Console.Err_Text);
      end Prints;

      No_Summary : Lists.Vector := Args ("--outcome", "Done", "--summary");
   begin
      Prints
        (Args ("--outcome", "Done", "--summary", "all ""good"""),
         "{""outcome"":""Done"",""summary"":""all \""good\"""","
         & """data"":{}}");
      Prints
        (Args ("--data", "{""a"": [1, 2]}", "--summary", "s", "--outcome",
               "Done"),
         "{""outcome"":""Done"",""summary"":""s"","
         & """data"":{""a"":[1,2]}}");
      Prints
        (Args ("--outcome", "Done", "--summary", "two" & LF & "lines",
               "--data", "-"),
         "{""outcome"":""Done"",""summary"":""two\nlines"","
         & """data"":{""note"":""it's \""quoted\""""}}",
         Stdin => "{" & LF & "  ""note"": ""it's \""quoted\""""" & LF & "}"
         & LF);
      No_Summary.Append (Null_Unbounded_String);
      Prints
        (No_Summary, "{""outcome"":""Done"",""summary"":"""",""data"":{}}");
   end It_Prints_The_Result_On_One_Line;

   procedure Input_That_Makes_No_Result_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Bad_Byte : constant String := [1 => Character'Val (16#FF#)];
      Empty    : Lists.Vector := Args ("--summary", "s", "--outcome");
   begin
      Empty.Append (Null_Unbounded_String);
      Assert_Refused (Empty, "outcome: must not be empty");
      Assert_Refused
        (Args ("--outcome", Bad_Byte, "--summary", "s"),
         "outcome: not valid UTF-8");
      Assert_Refused
        (Args ("--outcome", "Done", "--summary", Bad_Byte),
         "summary: not valid UTF-8");
      Assert_Refused
        (Args ("--outcome", "Done", "--summary", "s", "--data", "{oops"),
         "data: not JSON: ");
      Assert_Refused
        (Args ("--outcome", "Done", "--summary", "s", "--data", "-"),
         "data: not JSON: ");
      Assert_Refused
        (Args ("--outcome", "Done", "--summary", "s", "--data", "-"),
         "data: expected an object", Stdin => "[1]");
      declare
         F    : aliased Fixture;
         Both : Lists.Vector := Args ("--summary", "s", "--data", "7",
                                      "--outcome");
      begin
         Both.Append (Null_Unbounded_String);
         Assert (Run (Env (F), Both) = 1, "two things wrong");
         Assert
           (F.Base.Console.Err_Text =
            "error: outcome: must not be empty" & LF
            & "error: data: expected an object" & LF,
            "a line for each: " & F.Base.Console.Err_Text);
      end;
   end Input_That_Makes_No_Result_Is_Refused;

   procedure Arguments_That_Are_Not_The_Commands_Are_A_Usage_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Rejects (Argv : Lists.Vector; Why : String) is
         F : aliased Fixture;
      begin
         Set_Up (F);
         Assert (Run (Env (F), Argv) = 2, "code 2: " & Why);
         Assert
           (F.Base.Console.Out_Text = ""
            and then F.Base.Console.Err_Text =
                     Usage.Synopsis (Usage.Result_Help),
            "the synopsis alone: " & Why);
      end Rejects;
   begin
      Rejects (Args, "nothing");
      Rejects (Args ("--stdin", "--stdin"), "standard input twice");
      Rejects
        (Args ("--stdin", "--outcome", "Done"), "standard input and a word");
      Rejects
        (Args ("--stdin", "--summary", "s"), "standard input and a summary");
      Rejects
        (Args ("--data", "{}", "--stdin"), "standard input and data");
      Rejects (Args ("--summary", "s"), "no outcome");
      Rejects (Args ("--outcome", "Done"), "no summary");
      Rejects
        (Args ("--outcome", "Done", "--summary", "s", "--pipeline",
               "Handing"),
         "a pipeline with no step");
      Rejects
        (Args ("--outcome", "Done", "--summary", "s", "--step", "Work"),
         "a step with no pipeline");
      Rejects
        (Args ("--outcome", "Done", "--summary", "s", "--outcome", "Done"),
         "an option twice");
      Rejects
        (Args ("--outcome", "Done", "--summary", "s", "--bogus", "x"),
         "an unknown option");
      Rejects
        (Args ("--outcome", "Done", "--summary", "s", "extra"),
         "another argument");
      Rejects
        (Args ("--outcome", "Done", "--summary", "s", "--data"),
         "an option with no value");
   end Arguments_That_Are_Not_The_Commands_Are_A_Usage_Error;

   function For_Step
     (Outcome, Data : String; Pipeline : String := "Handing";
      Step : String := "Work") return Lists.Vector is
     (Args ("--outcome", Outcome, "--summary", "s", "--data", Data,
            "--pipeline", Pipeline, "--step", Step));

   Good_Data : constant String := "{""task_note"": ""t"", ""count"": 2}";

   procedure A_Result_Is_Checked_Against_The_Step_Named
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
      G : aliased Fixture;
      H : aliased Fixture;
   begin
      Set_Up (F);
      Assert
        (Run (Env (F), For_Step ("Done", Good_Data)) = 0,
         "a result the step takes: " & F.Base.Console.Err_Text);
      Assert
        (F.Base.Console.Out_Text =
         "{""outcome"":""Done"",""summary"":""s"","
         & """data"":{""task_note"":""t"",""count"":2}}" & LF,
         "is printed: " & F.Base.Console.Out_Text);

      Set_Up (G);
      Assert
        (Run (Env (G), For_Step ("Done", "{""task_note"": 3, ""no"": 1}")) = 1,
         "data that breaks the declaration");
      declare
         Errors : constant String := G.Base.Console.Err_Text;
      begin
         Assert (G.Base.Console.Out_Text = "", "prints no object");
         Assert
           (Error_Lines (Errors) = 3
            and then Has (Errors, "error: data.task_note: ")
            and then Has
                       (Errors,
                        "error: data.count: required field is missing")
            and then Has (Errors, "error: data.no: "),
            "a line for every problem: " & Errors);
      end;

      Set_Up (H);
      Assert
        (Run (Env (H), For_Step ("Skipped", "{}")) = 1,
         "an outcome the step does not declare");
      Assert
        (H.Base.Console.Out_Text = ""
         and then H.Base.Console.Err_Text =
                  "error: the outcome 'Skipped' is not one this step "
                  & "declares: Done" & LF,
         "is the one problem: " & H.Base.Console.Err_Text);

      Assert_Refused
        (For_Step ("Done", Good_Data, Step => "Nope"),
         "pipeline Handing has no step Nope");
      Assert_Refused (For_Step ("Done", Good_Data, Pipeline => "Absent"), "");
   end A_Result_Is_Checked_Against_The_Step_Named;

   procedure The_Whole_Result_Is_Read_From_Standard_Input
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      F.Base.Console.Set_Stdin
        ("{""outcome"": ""Done"", ""summary"": ""it's 'done' `now`"","
         & LF & " ""data"": {""task_note"": ""t's"", ""count"": 2}}" & LF);
      Assert
        (Run (Env (F), Args ("--pipeline", "Handing", "--stdin", "--step",
                             "Work")) = 0,
         "it succeeds: " & F.Base.Console.Err_Text);
      Assert
        (F.Base.Console.Out_Text =
         "{""outcome"":""Done"",""summary"":""it's 'done' `now`"","
         & """data"":{""task_note"":""t's"",""count"":2}}" & LF,
         "the object on one line: " & F.Base.Console.Out_Text);

      Assert_Refused
        (Args ("--stdin"), "result: not JSON: ", Stdin => "{oops");
      Assert_Refused
        (Args ("--stdin"), "result: 'data' is missing",
         Stdin => "{""outcome"": ""Done"", ""summary"": ""s""}");
      Assert_Refused
        (Args ("--stdin"), "result: 'note' is not allowed",
         Stdin => "{""outcome"": ""Done"", ""summary"": ""s"", "
         & """data"": {}, ""note"": 1}");
      Assert_Refused
        (Args ("--pipeline", "Handing", "--step", "Work", "--stdin"),
         "data.count: required field is missing",
         Stdin => "{""outcome"": ""Done"", ""summary"": ""s"", "
         & """data"": {""task_note"": ""t""}}");
   end The_Whole_Result_Is_Read_From_Standard_Input;

   procedure Nothing_Is_Checked_Without_A_Pipeline
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Assert
        (Run (Env (F), Args ("--outcome", "Skipped", "--summary", "s")) = 0,
         "any outcome and no data: " & F.Base.Console.Err_Text);
   end Nothing_Is_Checked_Without_A_Pipeline;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Commands.Result");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, It_Prints_The_Result_On_One_Line'Access,
         "It prints the result on one line");
      Register_Routine
        (T, Input_That_Makes_No_Result_Is_Refused'Access,
         "Input that makes no result is refused");
      Register_Routine
        (T, Arguments_That_Are_Not_The_Commands_Are_A_Usage_Error'Access,
         "Arguments that are not the command's are a usage error");
      Register_Routine
        (T, A_Result_Is_Checked_Against_The_Step_Named'Access,
         "A result is checked against the step named");
      Register_Routine
        (T, The_Whole_Result_Is_Read_From_Standard_Input'Access,
         "The whole result is read from standard input");
      Register_Routine
        (T, Nothing_Is_Checked_Without_A_Pipeline'Access,
         "Nothing is checked without a pipeline");
   end Register_Tests;

end Synapse.Pipeline.Commands.Result.Tests;
