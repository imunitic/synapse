with AUnit.Assertions;
with Ada.Strings.Unbounded;
with Synapse.Pipeline.Fake_Files;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Interactive_Harnesses;
with Synapse.Test_Commands;

package body Synapse.Harness.Opencode.Interactive_Runners.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Pipeline.Interactive_Harnesses;
   use Synapse.Test_Commands;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   No_Files : Synapse.Pipeline.Fake_Files.Fake_Files;

   subtype Commands_Result is Commands.Command_Results.Result;

   function Command_Results_Ok (Made : Commands_Result) return Boolean is
     (Commands.Command_Results.Is_Success (Made));

   function Command_Of (Made : Commands_Result) return Commands.Command is
     (Commands.Command_Results.Value (Made));

   Subject : constant Runner := (null record);

   function Step_Of
     (Permissions : String := "";
      Model       : String := "";
      Effort      : String := "") return Resolved.Step
   is
      Result : Resolved.Step :=
        Synapse.Test_Commands.Step_Of (Permissions, Model, Effort);
   begin
      Result.Harness := Synapse.Pipeline.Harnesses.Opencode;
      return Result;
   end Step_Of;

   function Text (Words : String) return String is
     (J ("{'type':'text','text':'" & Words & "'}"));

   function Opencode_Command_Of
     (Permissions : String := ""; Model : String := "";
      Prompt      : String := "PROMPT"; Effort : String := "")
      return Commands.Command is
     (Command_Of
        (Subject.Build
           (Step_Of
              (Permissions => Permissions, Model => Model, Effort => Effort),
            Prompt, Session_Of (Id => "ab-12-cd"))));

   function Environment_Of (Made : Commands.Command) return String is
     (Joined (Made.Environment));

   --  The export of a session, from its messages.
   function Export (Messages : String) return String is
     (J ("{'info':{'id':'ses_x'},'messages':[" & Messages & "]}"));

   function Asked (Words : String) return String is
     (J ("{'type':'user','text':'" & Words & "','files':[]}"));

   function Answered (Content : String) return String is
     (J ("{'type':'assistant','agent':'build','content':[" & Content
         & "],'finish':'stop'}"));

   Idle : constant String := J ("{'type':'idle','outcome':'succeeded'}");

   function Kept (Id : String) return Session_Handle is
     (Session_Of (Id => Id, Harness_Id => True));

   procedure OpenCode_Is_Started_On_A_Private_Server_With_The_Session_Id
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Commands.Command := Opencode_Command_Of;
      Args : constant String := Joined (Made.Arguments);
   begin
      Assert (To_String (Made.Program) = "opencode", "the program");
      Assert
        (Has (Args, "--standalone --session ses_ab12cd "),
         "a private server that reads the environment, and the runner's id as "
         & "OpenCode takes one, without dashes: " & Args);
      Assert
        (not Has (Args, "run ") and then not Has (Args, "--auto")
         and then not Has (Args, "--archived")
         and then not Has (Args, "--format"),
         "interactive, and the person is asked what is not decided: " & Args);
      Assert
        (Length (Made.Standard_Input) = 0,
         "the harness reads the terminal, not standard input");
   end OpenCode_Is_Started_On_A_Private_Server_With_The_Session_Id;

   procedure The_OpenCode_Prompt_Is_One_Argument
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Args : constant String :=
        Joined (Opencode_Command_Of (Prompt => "- do it").Arguments);
   begin
      Assert
        (Has (Args, "--prompt=- do it "),
         "a prompt that begins with a dash is not read as an option: " & Args);
   end The_OpenCode_Prompt_Is_One_Argument;

   procedure OpenCode_Permissions_And_Model_Are_In_The_Environment
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Read  : constant String :=
        Environment_Of
          (Opencode_Command_Of (Permissions => "Read_Only", Model => "p/m"));
      Plain : constant String := Environment_Of (Opencode_Command_Of);
      Full  : constant String :=
        Environment_Of (Opencode_Command_Of (Permissions => "Full_Access"));
      Named : constant String :=
        Environment_Of
          (Opencode_Command_Of (Permissions => "Full_Access", Model => "p/m"));
   begin
      Assert
        (Has (Read, "OPENCODE_CONFIG_CONTENT=")
         and then Has (Read, """external_directory"":""deny""")
         and then Has (Read, """model"":""p/m""")
         and then not Has (Read, """bash""")
         and then not Has (Read, """edit"""),
         "a read-only step may edit and run commands, and names its model: "
         & Read);
      Assert
        (Has (Plain, """external_directory"":""deny""")
         and then not Has (Plain, "model"),
         "the default level keeps file tools in the directory: " & Plain);
      Assert (Full = "", "a full-access step with no model sets nothing");
      Assert
        (Has (Named, "{""model"":""p/m""}"),
         "a full-access step with a model sets only the model: " & Named);
   end OpenCode_Permissions_And_Model_Are_In_The_Environment;

   procedure The_OpenCode_Transcript_Is_The_Export_Of_The_Session
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Source : constant Transcript_Source :=
        Subject.Locate (Session_Of (Id => "ab-12-cd"), No_Files);
   begin
      Assert
        (Source.Kind = From_Command
         and then To_String (Source.Run.Program) = "opencode"
         and then Joined (Source.Run.Arguments) = "session export ses_ab12cd ",
         "the transcript is what `opencode session export` prints");
   end The_OpenCode_Transcript_Is_The_Export_Of_The_Session;

   procedure An_OpenCode_Turn_Ends_At_Idle (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Working : constant String :=
        Asked ("go") & "," & Answered (Text (Words => "Done."));
      Done    : constant Turn_State :=
        Subject.Read_Turns (Export (Working & "," & Idle));
   begin
      Assert (not Subject.Read_Turns ("").Finished, "nothing yet");
      Assert
        (not Subject.Read_Turns (Export (Asked ("go"))).Finished
         and then not Subject.Read_Turns (Export (Working)).Finished,
         "a message of the agent is not the end of the turn");
      Assert
        (Done.Finished and then To_String (Done.Final) = "Done.",
         "the idle record ends it, with the text of the last message");
   end An_OpenCode_Turn_Ends_At_Idle;

   procedure The_Last_OpenCode_Message_Is_The_Final_One
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Said : constant Turn_State :=
        Subject.Read_Turns
          (Export
             (Asked ("go") & ","
              & Answered
                  (J ("{'type':'text','text':'Looking.'},"
                      & "{'type':'tool','name':'bash'}"))
              & "," & Answered (J ("{'type':'reasoning','text':''},")
                                & Text ("The answer."))
              & "," & Idle));
   begin
      Assert
        (Said.Finished and then To_String (Said.Final) = "The answer.",
         "only the last message counts, and only its text blocks");
   end The_Last_OpenCode_Message_Is_The_Final_One;

   procedure An_OpenCode_Prompt_Starts_Another_Turn
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Asked_It : constant String :=
        Asked ("go") & "," & Answered (Text ("Which?")) & "," & Idle;
      Next     : constant Turn_State :=
        Subject.Read_Turns (Export (Asked_It & "," & Asked ("the second")));
   begin
      Assert
        (Subject.Read_Turns (Export (Asked_It)).Finished,
         "the question ends a turn");
      Assert
        (not Next.Finished and then Length (Next.Final) = 0,
         "and the person's answer starts the next");
   end An_OpenCode_Prompt_Starts_Another_Turn;

   procedure An_Export_That_Is_Not_Whole_Is_Not_Read
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Whole : constant String :=
        Export (Asked ("go") & "," & Answered (Text ("Done.")) & "," & Idle);
   begin
      Assert
        (Subject.Read_Turns (Whole).Finished, "the whole document is read");
      Assert
        (not Subject.Read_Turns (Whole (Whole'First .. Whole'Last - 3))
               .Finished
         and then not Subject.Read_Turns ("Session not found").Finished,
         "a document that is cut, or an error, says nothing");
   end An_Export_That_Is_Not_Whole_Is_Not_Read;

   procedure OpenCode_Counts_Its_Finished_Turns
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      First : constant String :=
        Asked ("go") & "," & Answered (Text ("Done.")) & "," & Idle;
   begin
      Assert (Subject.Read_Turns ("").Finished_Turns = 0, "nothing yet");
      Assert
        (Subject.Read_Turns (Export (Asked ("go"))).Finished_Turns = 0,
         "a turn that has begun");
      Assert
        (Subject.Read_Turns (Export (First)).Finished_Turns = 1,
         "one finished turn");
      Assert
        (Subject.Read_Turns (Export (First & "," & Idle)).Finished_Turns = 1,
         "a second idle record with nothing between is the same turn");
      Assert
        (Subject.Read_Turns (Export (First & "," & First)).Finished_Turns = 2,
         "a second finished turn");
   end OpenCode_Counts_Its_Finished_Turns;

   procedure The_Interactive_OpenCode_Session_Gets_Model_With_Variant
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Commands.Command :=
        Opencode_Command_Of (Model => "provider/model", Effort => "high");
      Args : constant String := Joined (Made.Arguments);
   begin
      Assert
        (Has (Args, "--model provider/model#high --prompt=PROMPT"),
         "the variant is given with the model, before the prompt: " & Args);
      Assert
        (not Has (Environment_Of (Made), "#"),
         "the configuration keeps no variant: " & Environment_Of (Made));
   end The_Interactive_OpenCode_Session_Gets_Model_With_Variant;

   procedure An_Interactive_OpenCode_Step_Without_Effort_Gets_No_Model
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Args : constant String :=
        Joined (Opencode_Command_Of (Model => "provider/model").Arguments);
   begin
      Assert
        (not Has (Args, "--model"),
         "the model stays in the configuration alone: " & Args);
   end An_Interactive_OpenCode_Step_Without_Effort_Gets_No_Model;

   procedure The_OpenCode_Export_Takes_Its_Own_Id
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Source : constant Transcript_Source :=
        Subject.Locate (Kept ("ses_0a1b"), No_Files);
   begin
      Assert
        (Source.Kind = From_Command
         and then Joined (Source.Run.Arguments) = "session export ses_0a1b ",
         "the harness's own id is exported as it is");
   end The_OpenCode_Export_Takes_Its_Own_Id;

   procedure OpenCode_Cannot_Reopen_A_Session (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Commands_Result :=
        Subject.Resume (Step_Of, "go on", Session_Of, No_Files);
   begin
      Assert
        (not Command_Results_Ok (Made)
         and then To_String (Commands.Command_Results.Error (Made))
                  = "cannot reopen a session",
         "OpenCode was not checked, so the runner starts a new session");
   end OpenCode_Cannot_Reopen_A_Session;

   procedure OpenCode_Reopens_A_Kept_Session_With_No_Message
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Commands.Command :=
        Command_Of
          (Subject.Reopen
             (Step_Of (Permissions => "Read_Only", Model => "p/m"),
              Kept ("ses_0a1b")));
   begin
      Assert
        (To_String (Made.Program) = "opencode"
         and then Joined (Made.Arguments)
                  = "--standalone --session ses_0a1b ",
         "OpenCode, its own id as it is: " & Joined (Made.Arguments));
      Assert
        (Has (Environment_Of (Made), "OPENCODE_CONFIG_CONTENT=")
         and then Has (Environment_Of (Made), """model"":""p/m"""),
         "and the configuration the step gets: " & Environment_Of (Made));
   end OpenCode_Reopens_A_Kept_Session_With_No_Message;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Opencode.Interactive_Runners");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, OpenCode_Is_Started_On_A_Private_Server_With_The_Session_Id'Access,
         "OpenCode is started on a private server with the session id");
      Register_Routine
        (T, The_OpenCode_Prompt_Is_One_Argument'Access,
         "The OpenCode prompt is one argument");
      Register_Routine
        (T, OpenCode_Permissions_And_Model_Are_In_The_Environment'Access,
         "OpenCode's permissions and model are in the environment");
      Register_Routine
        (T, The_OpenCode_Transcript_Is_The_Export_Of_The_Session'Access,
         "The OpenCode transcript is the export of the session");
      Register_Routine
        (T, An_OpenCode_Turn_Ends_At_Idle'Access,
         "An OpenCode turn ends at idle");
      Register_Routine
        (T, The_Last_OpenCode_Message_Is_The_Final_One'Access,
         "The last OpenCode message is the final one");
      Register_Routine
        (T, An_OpenCode_Prompt_Starts_Another_Turn'Access,
         "An OpenCode prompt starts another turn");
      Register_Routine
        (T, An_Export_That_Is_Not_Whole_Is_Not_Read'Access,
         "An export that is not whole is not read");
      Register_Routine
        (T, OpenCode_Counts_Its_Finished_Turns'Access,
         "OpenCode counts its finished turns");
      Register_Routine
        (T, The_Interactive_OpenCode_Session_Gets_Model_With_Variant'Access,
         "the interactive OpenCode session gets --model "
         & "provider/model#variant");
      Register_Routine
        (T, An_Interactive_OpenCode_Step_Without_Effort_Gets_No_Model'Access,
         "an interactive OpenCode step without an effort gets no --model "
         & "argument");
      Register_Routine
        (T, The_OpenCode_Export_Takes_Its_Own_Id'Access,
         "The OpenCode export takes its own id");
      Register_Routine
        (T, OpenCode_Cannot_Reopen_A_Session'Access,
         "OpenCode cannot reopen a session");
      Register_Routine
        (T, OpenCode_Reopens_A_Kept_Session_With_No_Message'Access,
         "OpenCode reopens a kept session with no message");
   end Register_Tests;

end Synapse.Harness.Opencode.Interactive_Runners.Tests;
