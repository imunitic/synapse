with AUnit.Assertions;
with Ada.Strings.Unbounded;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Harness_Commands;
with Synapse.Pipeline.Harnesses;
with Synapse.Test_Commands;

package body Synapse.Harness.Opencode.Headless_Runners.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Pipeline.Harness_Commands;
   use Synapse.Test_Commands;
   use type Synapse.Pipeline.Failures.Failure_Kind;

   package Failures renames Synapse.Pipeline.Failures;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   Harness : constant Harnesses.Harness_Kind :=
     Synapse.Pipeline.Harnesses.Opencode;

   procedure OpenCode_Is_Run_Alone_With_Its_Permissions_In_The_Environment
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Default : constant Command := Command_Of (Harness, Step_Of);
      Full    : constant Command :=
        Command_Of
          (Harness, Step_Of (Permissions => "Full_Access"));
      Args    : constant String := Joined (Default.Arguments);
   begin
      Assert
        (Has (Args, "run --standalone --format json --auto --archived PROMPT"),
         "a private server that reads this environment: " & Args);
      Assert
        (Joined (Default.Environment) =
         "OPENCODE_CONFIG_CONTENT="
         & J ("{'permission':{'external_directory':'deny'}} "),
         "file tools stay in the working directory: "
         & Joined (Default.Environment));
      Assert (Full.Environment.Is_Empty, "full access adds no settings");
   end OpenCode_Is_Run_Alone_With_Its_Permissions_In_The_Environment;

   procedure A_Kept_OpenCode_Session_Is_Started_As_Today
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert
        (Joined (Command_Of (Harness, Step_Of, Kept_As_Id)
                   .Arguments)
         = Joined (Command_Of (Harness, Step_Of).Arguments),
         "OpenCode keeps every session already");
   end A_Kept_OpenCode_Session_Is_Started_As_Today;

   procedure OpenCode_Resumes_The_Session_With_Its_Permissions
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Command :=
        Resume_Of (Harness, Step_Of (Model => "p/m"));
   begin
      Assert (To_String (Made.Program) = "opencode", "the program");
      Assert
        (Joined (Made.Arguments) =
         "run --standalone --session ID --format json --auto -m p/m -- "
         & "ANSWER ",
         "the resume: " & Joined (Made.Arguments));
      Assert
        (Joined (Made.Environment) =
         "OPENCODE_CONFIG_CONTENT="
         & J ("{'permission':{'external_directory':'deny'}} "),
         "with the permissions of a fresh session");
   end OpenCode_Resumes_The_Session_With_Its_Permissions;

   procedure Opencode_Passes_Model_And_Effort (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Args : constant String :=
        Arguments_Of
          (Harness,
           Step_Of (Model => "provider/model", Effort => "High"));
   begin
      Assert
        (Has (Args, "-m provider/model#High PROMPT"),
         "the variant is part of the model, as written: " & Args);
   end Opencode_Passes_Model_And_Effort;

   procedure Opencode_Passes_Neither (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Args : constant String := Arguments_Of (Harness, Step_Of);
   begin
      Assert
        (not Has (Args, "-m ") and then not Has (Args, "#"),
         "no model or variant argument: " & Args);
   end Opencode_Passes_Neither;

   procedure Opencode_Config_Model_Holds_No_Variant
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Step   : Resolved.Step :=
        Step_Of (Model => "provider/model", Effort => "high");
   begin
      Step.Harness := Harness;
      declare
         Said : constant String := Config (Step, With_Model => True);
      begin
         Assert
           (Has (Said, """model"":""provider/model""")
            and then not Has (Said, "#"),
            "the root model keeps no variant: " & Said);
      end;
   end Opencode_Config_Model_Holds_No_Variant;

   Opencode_Done : constant String :=
     J ("{'type':'step_start','part':{'type':'step-start'}}" & LF
        & "{'type':'text','part':{'messageID':'m1','type':'text',"
        & "'text':'working'}}" & LF
        & "{'type':'step_finish','part':{'tokens':{'input':3,'output':4,"
        & "'cache':{'read':1,'write':2}}}}" & LF
        & "{'type':'text','part':{'messageID':'m2','type':'text',"
        & "'text':'{\'outcome\':\'Done\','}}" & LF
        & "{'type':'text','part':{'messageID':'m2','type':'text',"
        & "'text':'\'summary\':\'hi\',\'data\':{}}'}}" & LF
        & "{'type':'step_finish','part':{'tokens':{'input':5,'output':6,"
        & "'cache':{'read':0,'write':0}}}}" & LF);

   procedure An_OpenCode_Answer_Is_The_Text_Of_Its_Last_Message
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Said : constant Reply :=
        Interpret (Harness, Ended (Opencode_Done));
   begin
      Assert (Said.Succeeded, "it succeeded");
      Assert
        (To_String (Said.Answer) =
         J ("{'outcome':'Done','summary':'hi','data':{}}"),
         "the last message's parts are put together: "
         & To_String (Said.Answer));
      Assert
        (Said.Usage.Input_Tokens = 3 + 1 + 2 + 5
         and then Said.Usage.Output_Tokens = 10,
         "and every step's tokens are counted");
   end An_OpenCode_Answer_Is_The_Text_Of_Its_Last_Message;

   procedure An_OpenCode_Error_Is_A_Failure
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Said : constant Reply :=
        Interpret
          (Harness,
           Ended
             (J ("{'type':'error','error':{'name':'APIError','data':"
                 & "{'message':'rate limit exceeded'}}}" & LF)));
   begin
      Assert
        (not Said.Succeeded
         and then Said.Failure.Kind = Failures.Quota_Exhausted
         and then To_String (Said.Failure.Message) = "rate limit exceeded",
         "an error event is the failure, and a rate limit a quota");
   end An_OpenCode_Error_Is_A_Failure;

   procedure The_Session_Id_Is_That_Of_The_Events
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Kept : constant String :=
        J ("{'type':'step_start','sessionID':'ses_1',"
           & "'part':{'type':'step-start'}}") & LF
        & J ("{'type':'text','sessionID':'ses_1','part':{'messageID':'m',"
             & "'type':'text','text':'x'}}") & LF;
   begin
      Assert
        (To_String (Interpret (Harness, Ended (Kept)).Session) = "ses_1",
         "the sessionID of the events");
      Assert
        (Length (Interpret (Harness, Ended (Opencode_Done)).Session) = 0,
         "an output without one leaves it empty");
   end The_Session_Id_Is_That_Of_The_Events;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Opencode.Headless_Runners");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T,
         OpenCode_Is_Run_Alone_With_Its_Permissions_In_The_Environment'Access,
         "OpenCode is run alone with its permissions in the environment");
      Register_Routine
        (T, A_Kept_OpenCode_Session_Is_Started_As_Today'Access,
         "A kept OpenCode session is started as today");
      Register_Routine
        (T, OpenCode_Resumes_The_Session_With_Its_Permissions'Access,
         "OpenCode resumes the session with its permissions");
      Register_Routine
        (T, Opencode_Passes_Model_And_Effort'Access,
         "OpenCode: a step with a model and an effort passes both");
      Register_Routine
        (T, Opencode_Passes_Neither'Access,
         "OpenCode: a step with neither passes no model or effort argument "
         & "at all");
      Register_Routine
        (T, Opencode_Config_Model_Holds_No_Variant'Access,
         "OpenCode's config model holds no variant");
      Register_Routine
        (T, An_OpenCode_Answer_Is_The_Text_Of_Its_Last_Message'Access,
         "An OpenCode answer is the text of its last message");
      Register_Routine
        (T, An_OpenCode_Error_Is_A_Failure'Access,
         "An OpenCode error is a failure");
      Register_Routine
        (T, The_Session_Id_Is_That_Of_The_Events'Access,
         "the session id is that of the events");
   end Register_Tests;

end Synapse.Harness.Opencode.Headless_Runners.Tests;
