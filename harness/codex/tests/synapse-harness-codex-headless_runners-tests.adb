with AUnit.Assertions;
with Ada.Strings.Unbounded;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Harness_Commands;
with Synapse.Pipeline.Harnesses;
with Synapse.Test_Commands;

package body Synapse.Harness.Codex.Headless_Runners.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Pipeline.Harness_Commands;
   use Synapse.Test_Commands;
   use type Synapse.Pipeline.Failures.Failure_Kind;

   package Failures renames Synapse.Pipeline.Failures;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   Harness : constant Harnesses.Harness_Kind :=
     Synapse.Pipeline.Harnesses.Codex;

   procedure Codex_Is_Run_In_A_Sandbox_That_Matches_The_Level
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Default : constant Command := Command_Of (Harness, Step_Of);
      Full    : constant String :=
        Joined
          (Command_Of
             (Harness, Step_Of (Permissions => "Full_Access"))
             .Arguments);
      Args    : constant String := Joined (Default.Arguments);
   begin
      Assert (To_String (Default.Program) = "codex", "the program");
      Assert
        (Has (Args, "exec --json --ephemeral --skip-git-repo-check -s "
              & "workspace-write"),
         "a step with no level may edit the working directory: " & Args);
      Assert (Has (Full, "-s danger-full-access"), "full access");
      Assert
        (To_String (Default.Standard_Input) = "PROMPT", "prompt on stdin");
   end Codex_Is_Run_In_A_Sandbox_That_Matches_The_Level;

   procedure A_Kept_Codex_Session_Is_Not_Ephemeral
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Args : constant String :=
        Joined
          (Command_Of
             (Harness, Step_Of,
              (Kept    => True, Session => Null_Unbounded_String,
               May_Ask => True)).Arguments);
   begin
      Assert
        (Has (Args, "exec --json --skip-git-repo-check -s workspace-write")
         and then not Has (Args, "--ephemeral")
         and then not Has (Args, "--output-schema"),
         "kept, and given no schema: " & Args);
   end A_Kept_Codex_Session_Is_Not_Ephemeral;

   procedure Codex_Resumes_With_The_Sandbox_As_A_Setting
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Command :=
        Resume_Of (Harness, Step_Of (Model => "gpt", Effort => "low"));
   begin
      Assert (To_String (Made.Program) = "codex", "the program");
      Assert
        (Joined (Made.Arguments) =
         "exec resume --json --skip-git-repo-check -c "
         & "sandbox_mode=""workspace-write"" -m gpt "
         & "-c model_reasoning_effort=""low"" ID - ",
         "the resume: " & Joined (Made.Arguments));
      Assert
        (To_String (Made.Standard_Input) = "ANSWER", "the answer on stdin");
   end Codex_Resumes_With_The_Sandbox_As_A_Setting;

   procedure Codex_Passes_Model_And_Effort (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Args : constant String :=
        Arguments_Of
          (Harness, Step_Of (Model => "gpt", Effort => "xhigh"));
   begin
      Assert
        (Has (Args, "-m gpt -c model_reasoning_effort=""xhigh"" "),
         "the model, then the effort as a setting: " & Args);
   end Codex_Passes_Model_And_Effort;

   procedure Codex_Passes_Effort_Only (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Args : constant String :=
        Arguments_Of (Harness, Step_Of (Effort => "minimal"));
   begin
      Assert
        (Has (Args, "-c model_reasoning_effort=""minimal"" ")
         and then not Has (Args, "-m "),
         "the effort and no model: " & Args);
   end Codex_Passes_Effort_Only;

   procedure Codex_Passes_Neither (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Args : constant String := Arguments_Of (Harness, Step_Of);
   begin
      Assert
        (not Has (Args, "-m ") and then not Has (Args, "-c ")
         and then not Has (Args, "model_reasoning_effort"),
         "no model or effort argument: " & Args);
   end Codex_Passes_Neither;

   Codex_Done : constant String :=
     J ("{'type':'thread.started','thread_id':'t'}" & LF
        & "{'type':'turn.started'}" & LF
        & "{'type':'item.completed','item':{'id':'item_0',"
        & "'type':'agent_message','text':'{\'outcome\':\'Done\',"
        & "\'summary\':\'hi\',\'data\':{}}'}}" & LF
        & "{'type':'turn.completed','usage':{'input_tokens':16406,"
        & "'output_tokens':24}}" & LF);

   procedure A_Codex_Answer_Is_Its_Last_Agent_Message
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Said : constant Reply := Interpret (Harness, Ended (Codex_Done));
   begin
      Assert (Said.Succeeded, "it succeeded");
      Assert
        (To_String (Said.Answer) =
         J ("{'outcome':'Done','summary':'hi','data':{}}"),
         "the message is the answer: " & To_String (Said.Answer));
      Assert
        (Said.Usage.Reported and then Said.Usage.Input_Tokens = 16406
         and then Said.Usage.Output_Tokens = 24,
         "with the usage it reported");
   end A_Codex_Answer_Is_Its_Last_Agent_Message;

   procedure A_Codex_Failure_Is_Read_From_Its_Events
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Invalid : constant Reply :=
        Interpret
          (Harness,
           Ended
             (J ("{'type':'turn.started'}" & LF
                 & "{'type':'turn.failed','error':{'message':"
                 & "'{\'type\':\'error\',\'error\':{\'message\':"
                 & "\'Invalid schema\'},\'status\':400}'}}" & LF),
              Code => 1));
      Limit   : constant Reply :=
        Interpret
          (Harness,
           Ended
             (J ("{'type':'error','message':'You have hit your usage limit. "
                 & "Try again later.'}" & LF),
              Code => 1));
      Silent  : constant Reply :=
        Interpret (Harness, Ended ("", Code => 2, Errors => "bad"));
   begin
      Assert
        (Invalid.Failure.Kind = Failures.Execution_Error
         and then To_String (Invalid.Failure.Message) = "Invalid schema",
         "the message inside the message is the one given: "
         & To_String (Invalid.Failure.Message));
      Assert
        (Limit.Failure.Kind = Failures.Quota_Exhausted,
         "a usage limit is a quota");
      Assert
        (Silent.Failure.Kind = Failures.Execution_Error
         and then Has (To_String (Silent.Failure.Message), "code 2"),
         "no events is a process that failed");
   end A_Codex_Failure_Is_Read_From_Its_Events;

   procedure The_Session_Id_Is_The_Thread_Id (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert
        (To_String (Interpret (Harness, Ended (Codex_Done)).Session) = "t",
         "the thread_id of thread.started");
      Assert
        (Length (Interpret (Harness, Ended ("", Code => 1)).Session) = 0,
         "an output without one leaves it empty");
   end The_Session_Id_Is_The_Thread_Id;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Codex.Headless_Runners");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Codex_Is_Run_In_A_Sandbox_That_Matches_The_Level'Access,
         "Codex is run in a sandbox that matches the level");
      Register_Routine
        (T, A_Kept_Codex_Session_Is_Not_Ephemeral'Access,
         "A kept Codex session is not ephemeral");
      Register_Routine
        (T, Codex_Resumes_With_The_Sandbox_As_A_Setting'Access,
         "Codex resumes with the sandbox as a setting");
      Register_Routine
        (T, Codex_Passes_Model_And_Effort'Access,
         "Codex: a step with a model and an effort passes both");
      Register_Routine
        (T, Codex_Passes_Effort_Only'Access,
         "Codex: a step with an effort only passes the effort");
      Register_Routine
        (T, Codex_Passes_Neither'Access,
         "Codex: a step with neither passes no model or effort argument "
         & "at all");
      Register_Routine
        (T, A_Codex_Answer_Is_Its_Last_Agent_Message'Access,
         "A Codex answer is its last agent message");
      Register_Routine
        (T, A_Codex_Failure_Is_Read_From_Its_Events'Access,
         "A Codex failure is read from its events");
      Register_Routine
        (T, The_Session_Id_Is_The_Thread_Id'Access,
         "the session id is the thread id");
   end Register_Tests;

end Synapse.Harness.Codex.Headless_Runners.Tests;
