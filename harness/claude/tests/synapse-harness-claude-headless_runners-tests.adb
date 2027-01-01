with AUnit.Assertions;
with Ada.Strings.Unbounded;
with Synapse.Core.JSON;
with Synapse.Pipeline.Envelopes;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Harness_Commands;
with Synapse.Pipeline.Harnesses;
with Synapse.Test_Commands;

package body Synapse.Harness.Claude.Headless_Runners.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Pipeline.Harness_Commands;
   use Synapse.Test_Commands;
   use type Synapse.Pipeline.Failures.Failure_Kind;

   package JSON renames Synapse.Core.JSON;
   package Envelopes renames Synapse.Pipeline.Envelopes;
   package Failures renames Synapse.Pipeline.Failures;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   Harness : constant Harnesses.Harness_Kind :=
     Synapse.Pipeline.Harnesses.Claude;

   Plain_Schema    : constant String :=
     JSON.To_String (Envelopes.Schema);
   Question_Schema : constant String :=
     JSON.To_String (Envelopes.Schema_With_Question);

   procedure Claude_Is_Run_Headless_With_The_Envelope_Schema
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Command :=
        Command_Of (Harness, Step_Of (Model => "m1"));
      Args : constant String := Joined (Made.Arguments);
   begin
      Assert (To_String (Made.Program) = "claude", "the program");
      Assert
        (Has (Args, "-p ")
         and then Has (Args, "--output-format stream-json --verbose ")
         and then Has (Args, "--json-schema {""type"":""object""")
         and then Has (Args, "--no-session-persistence")
         and then Has (Args, "--model m1"),
         "headless, structured, nothing kept: " & Args);
      Assert
        (To_String (Made.Standard_Input) = "PROMPT",
         "the prompt goes in on standard input, not in the arguments");
      Assert (not Has (Args, "PROMPT"), "and nowhere else");
   end Claude_Is_Run_Headless_With_The_Envelope_Schema;

   procedure Claude_Permissions_Follow_The_Level (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Default : constant String :=
        Joined (Command_Of (Harness, Step_Of).Arguments);
      Full    : constant String :=
        Joined
          (Command_Of
             (Harness, Step_Of (Permissions => "Full_Access"))
             .Arguments);
   begin
      Assert
        (Has (Default, "--permission-mode auto")
         and then not Has (Default, "--tools"),
         "a step with no level is left to Claude's auto mode: " & Default);
      Assert
        (Has (Full, "--permission-mode bypassPermissions"),
         "a full-access one is not asked: " & Full);
   end Claude_Permissions_Follow_The_Level;

   procedure A_Claude_Step_Is_Never_Started_With_Add_Dir
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Check (Level : String) is
         Args : constant String :=
           Joined
             (Command_Of (Harness, Step_Of (Permissions => Level))
                .Arguments);
      begin
         Assert
           (not Has (Args, "--add-dir"),
            "no directory is added for " & Level & ": " & Args);
         Assert
           (not Has (Args, "--allowedTools"),
            "no tool is allowed beyond what the level gives: " & Args);
      end Check;
   begin
      Check ("Read_Only");
      Check ("Workspace_Write");
      Check ("Full_Access");
   end A_Claude_Step_Is_Never_Started_With_Add_Dir;

   procedure A_Kept_Claude_Session_Is_Given_Its_Id
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Kept   : constant String :=
        Joined (Command_Of (Harness, Step_Of, Kept_As_Id).Arguments);
      Asking : constant String :=
        Joined
          (Command_Of
             (Harness, Step_Of,
              (Kept    => True, Session => To_Unbounded_String ("ID"),
               May_Ask => True)).Arguments);
   begin
      Assert
        (Has (Kept, "--session-id ID ")
         and then not Has (Kept, "--no-session-persistence"),
         "kept under the id it is given: " & Kept);
      Assert
        (Has (Kept, "--json-schema " & Plain_Schema & " "),
         "the plain schema when it may not ask: " & Kept);
      Assert
        (Has (Asking, "--json-schema " & Question_Schema & " "),
         "the question schema when it may: " & Asking);
   end A_Kept_Claude_Session_Is_Given_Its_Id;

   procedure Claude_Resumes_With_The_Answer_On_Standard_Input
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made   : constant Command :=
        Resume_Of (Harness, Step_Of (Model => "m1", Effort => "high"));
      Asking : constant Command :=
        Resume_Of (Harness, Step_Of, May_Ask => True);
   begin
      Assert (To_String (Made.Program) = "claude", "the program");
      Assert
        (Joined (Made.Arguments) =
         "-p --resume ID --output-format stream-json --verbose --json-schema "
         & Plain_Schema & " --permission-mode auto --model m1 --effort high ",
         "the resume: " & Joined (Made.Arguments));
      Assert
        (To_String (Made.Standard_Input) = "ANSWER", "the answer on stdin");
      Assert
        (Has (Joined (Asking.Arguments),
              "--json-schema " & Question_Schema & " "),
         "the question schema when it may ask");
   end Claude_Resumes_With_The_Answer_On_Standard_Input;

   procedure Claude_Passes_Model_And_Effort (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Args : constant String :=
        Arguments_Of
          (Harness, Step_Of (Model => "m1", Effort => "high"));
   begin
      Assert
        (Has (Args, "--model m1 --effort high "),
         "the model, then the effort: " & Args);
   end Claude_Passes_Model_And_Effort;

   procedure Claude_Passes_Effort_Only (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Args : constant String :=
        Arguments_Of (Harness, Step_Of (Effort => "max"));
   begin
      Assert
        (Has (Args, "--effort max ") and then not Has (Args, "--model"),
         "the effort and no model: " & Args);
   end Claude_Passes_Effort_Only;

   procedure Claude_Passes_Neither (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Args : constant String := Arguments_Of (Harness, Step_Of);
   begin
      Assert
        (not Has (Args, "--model") and then not Has (Args, "--effort"),
         "no model or effort argument: " & Args);
   end Claude_Passes_Neither;

   Claude_Done : constant String :=
     J ("{'type':'result','subtype':'success','is_error':false,"
        & "'api_error_status':null,'result':'{\'outcome\':\'Done\'}',"
        & "'structured_output':{'outcome':'Done','summary':'hi','data':{}},"
        & "'usage':{'input_tokens':2,'cache_creation_input_tokens':66509,"
        & "'cache_read_input_tokens':1,'output_tokens':99}}");

   procedure A_Claude_Answer_Is_Its_Structured_Output
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Said : constant Reply := Interpret (Harness, Ended (Claude_Done));
   begin
      Assert (Said.Succeeded, "it succeeded");
      Assert
        (To_String (Said.Answer) =
         J ("{'outcome':'Done','summary':'hi','data':{}}"),
         "the answer is the structured output: " & To_String (Said.Answer));
      Assert
        (Said.Usage.Reported and then Said.Usage.Input_Tokens = 66512
         and then Said.Usage.Output_Tokens = 99,
         "the input tokens include what was cached");
   end A_Claude_Answer_Is_Its_Structured_Output;

   --  The events Claude writes before its result are not the answer, whatever
   --  they hold.
   procedure A_Claude_Answer_Is_Read_From_The_Result_Of_A_Stream
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Stream : constant String :=
        J ("{'type':'system','subtype':'init'}") & LF
        & J ("{'type':'assistant','message':{'content':[{'type':'tool_use',"
             & "'name':'Read','input':{'file_path':'a'}}]}}") & LF
        & J ("{'type':'user','is_error':true,'message':{'content':[]}}") & LF
        & Claude_Done & LF;
      Said   : constant Reply := Interpret (Harness, Ended (Stream));
      Cut    : constant Reply :=
        Interpret
          (Harness,
           Ended (J ("{'type':'system','subtype':'init'}") & LF, Code => 1));
   begin
      Assert (Said.Succeeded, "it succeeded");
      Assert
        (To_String (Said.Answer) =
         J ("{'outcome':'Done','summary':'hi','data':{}}"),
         "the answer is that of the result: " & To_String (Said.Answer));
      Assert (not Cut.Succeeded, "a stream with no result is a failure");
   end A_Claude_Answer_Is_Read_From_The_Result_Of_A_Stream;

   procedure Without_Structured_Output_The_Result_Text_Is_The_Answer
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Said : constant Reply :=
        Interpret
          (Harness,
           Ended (J ("{'type':'result',"
             & "'is_error':false,'result':'the text'}")));
   begin
      Assert
        (Said.Succeeded and then To_String (Said.Answer) = "the text",
         "it is used");
   end Without_Structured_Output_The_Result_Text_Is_The_Answer;

   procedure A_Claude_Error_Is_A_Quota_When_It_Says_So
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Limit  : constant Reply :=
        Interpret
          (Harness,
           Ended
             (J ("{'type':'result',"
               & "'is_error':true,'subtype':'error_during_execution',"
                 & "'result':'You have hit your limit - resets 3pm "
                 & "(Europe/Zagreb)'}")));
      Status : constant Reply :=
        Interpret
          (Harness,
           Ended (J ("{'type':'result',"
             & "'is_error':true,'api_error_status':429,'result':'x'}")));
      Other  : constant Reply :=
        Interpret
          (Harness,
           Ended (J ("{'type':'result',"
             & "'is_error':true,'result':'the model broke'}")));
   begin
      Assert
        (not Limit.Succeeded
         and then Limit.Failure.Kind = Failures.Quota_Exhausted
         and then Limit.Failure.Reset.Found
         and then To_String (Limit.Failure.Reset.Value) =
                  "3pm (Europe/Zagreb)",
         "a limit is a quota, with when it resets");
      Assert
        (Status.Failure.Kind = Failures.Quota_Exhausted,
         "so is a status of 429");
      Assert
        (Other.Failure.Kind = Failures.Execution_Error
         and then To_String (Other.Failure.Message) = "the model broke",
         "anything else is an execution error");
   end A_Claude_Error_Is_A_Quota_When_It_Says_So;

   procedure A_Claude_Process_That_Printed_Nothing_Usable_Fails
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Crashed : constant Reply :=
        Interpret
          (Harness, Ended ("", Code => 1, Errors => "boom" & LF));
      Empty   : constant Reply := Interpret (Harness, Ended (""));
   begin
      Assert
        (not Crashed.Succeeded
         and then To_String (Crashed.Failure.Message) =
                  "claude exited with code 1: boom",
         "it says how it ended: " & To_String (Crashed.Failure.Message));
      Assert
        (not Empty.Succeeded
         and then Has
           (To_String (Empty.Failure.Message), "finished without an answer"),
         "or that it ended without an answer");
   end A_Claude_Process_That_Printed_Nothing_Usable_Fails;

   procedure The_Session_Id_Is_That_Of_The_Result
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Kept : constant String :=
        J ("{'type':'system','subtype':'init','session_id':'early'}") & LF
        & J ("{'type':'result','is_error':false,'session_id':'c-1',"
             & "'result':'x'}") & LF;
   begin
      Assert
        (To_String (Interpret (Harness, Ended (Kept)).Session) = "c-1",
         "the session_id of the result");
      Assert
        (Length (Interpret (Harness, Ended (Claude_Done)).Session) = 0,
         "an output without one leaves it empty");
   end The_Session_Id_Is_That_Of_The_Result;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Claude.Headless_Runners");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Claude_Is_Run_Headless_With_The_Envelope_Schema'Access,
         "Claude is run headless with the envelope schema");
      Register_Routine
        (T, Claude_Permissions_Follow_The_Level'Access,
         "Claude's permissions follow the level");
      Register_Routine
        (T, A_Claude_Step_Is_Never_Started_With_Add_Dir'Access,
         "A Claude step is never started with --add-dir");
      Register_Routine
        (T, A_Kept_Claude_Session_Is_Given_Its_Id'Access,
         "A kept Claude session is given its id");
      Register_Routine
        (T, Claude_Resumes_With_The_Answer_On_Standard_Input'Access,
         "Claude resumes with the answer on standard input");
      Register_Routine
        (T, Claude_Passes_Model_And_Effort'Access,
         "Claude: a step with a model and an effort passes both");
      Register_Routine
        (T, Claude_Passes_Effort_Only'Access,
         "Claude: a step with an effort only passes the effort");
      Register_Routine
        (T, Claude_Passes_Neither'Access,
         "Claude: a step with neither passes no model or effort argument "
         & "at all");
      Register_Routine
        (T, A_Claude_Answer_Is_Its_Structured_Output'Access,
         "A Claude answer is its structured output");
      Register_Routine
        (T, A_Claude_Answer_Is_Read_From_The_Result_Of_A_Stream'Access,
         "A Claude answer is read from the result of a stream");
      Register_Routine
        (T, Without_Structured_Output_The_Result_Text_Is_The_Answer'Access,
         "Without structured output the result text is the answer");
      Register_Routine
        (T, A_Claude_Error_Is_A_Quota_When_It_Says_So'Access,
         "A Claude error is a quota when it says so");
      Register_Routine
        (T, A_Claude_Process_That_Printed_Nothing_Usable_Fails'Access,
         "A Claude process that printed nothing usable fails");
      Register_Routine
        (T, The_Session_Id_Is_That_Of_The_Result'Access,
         "the session id is that of the result");
   end Register_Tests;

end Synapse.Harness.Claude.Headless_Runners.Tests;
