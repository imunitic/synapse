with AUnit.Assertions;
with Ada.Strings.Unbounded;
with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Fake_Files;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Interactive_Harnesses;
with Synapse.Test_Commands;

package body Synapse.Harness.Claude.Interactive_Runners.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Pipeline.Interactive_Harnesses;
   use Synapse.Test_Commands;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   No_Files : Synapse.Pipeline.Fake_Files.Fake_Files;

   subtype Commands_Result is Commands.Command_Results.Result;

   function Command_Results_Ok (Made : Commands_Result) return Boolean is
     (Commands.Command_Results.Is_Success (Made));

   function Command_Of (Made : Commands_Result) return Commands.Command is
     (Commands.Command_Results.Value (Made));

   function Arguments_Of
     (Made : Commands_Result) return Synapse.Core.Text_Lists.Vector is
     (Command_Of (Made).Arguments);

   Subject : constant Runner := (null record);

   function Step_Of
     (Permissions : String := "";
      Model       : String := "";
      Effort      : String := "") return Resolved.Step
   is
      Result : Resolved.Step :=
        Synapse.Test_Commands.Step_Of (Permissions, Model, Effort);
   begin
      Result.Harness := Synapse.Pipeline.Harnesses.Claude;
      return Result;
   end Step_Of;

   --  A prompt of the person.
   function Prompt (Text : String) return String is
     (J ("{'type':'user','isSidechain':false,"
         & "'message':{'role':'user','content':'" & Text & "'}}") & LF);

   --  The result of a tool call, which is also a `user` record.
   function Tool_Result return String is
     (J ("{'type':'user','isSidechain':false,"
         & "'message':{'role':'user','content':[{'type':'tool_result',"
         & "'tool_use_id':'t1','content':'ok'}]}}") & LF);

   --  One block of an assistant message. Stop is the message's stop_reason.
   function Block
     (Id, Content, Stop : String; Aside : Boolean := False) return String is
     (J ("{'type':'assistant','isSidechain':"
         & (if Aside then "true" else "false") & ",'message':{'id':'" & Id
         & "','role':'assistant','content':[" & Content & "],'stop_reason':"
         & (if Stop = "" then "null" else "'" & Stop & "'") & "}}") & LF);

   function Text (Words : String) return String is
     (J ("{'type':'text','text':'" & Words & "'}"));

   Thinking : constant String := J ("{'type':'thinking','thinking':''}");
   Tool_Use : constant String :=
     J ("{'type':'tool_use','id':'t1','name':'Bash','input':{}}");

   function Turns_Of (Transcript : String) return Turn_State is
     (Subject.Read_Turns (Transcript));

   function Kept (Id : String) return Session_Handle is
     (Session_Of (Id => Id, Harness_Id => True));

   procedure Claude_Is_Started_Interactive_With_A_Session_Id
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Commands_Result :=
        Subject.Build
          (Step_Of (Model => "m1"), "PROMPT", Session_Of (Id => "abc"));
      Args : constant String :=
        (if Command_Results_Ok (Made) then Joined (Arguments_Of (Made))
         else "");
   begin
      Assert (Command_Results_Ok (Made), "the command is built");
      Assert
        (To_String (Command_Of (Made).Program) = "claude", "the program");
      Assert
        (Has (Args, "--session-id abc ") and then Has (Args, "--model m1 "),
         "the runner's id and the model: " & Args);
      Assert
        (not Has (Args, "-p ") and then not Has (Args, "--json-schema")
         and then not Has (Args, "--no-session-persistence")
         and then not Has (Args, "--output-format"),
         "interactive, with the session kept for its transcript: " & Args);
      Assert
        (Length (Command_Of (Made).Standard_Input) = 0,
         "the harness reads the terminal, not standard input");
      Assert
        (Has
           (Joined (Command_Of (Made).Environment),
            "CLAUDE_CODE_FORCE_SESSION_PERSISTENCE=1 "),
         "and its session is kept even when Claude started this program");
   end Claude_Is_Started_Interactive_With_A_Session_Id;

   procedure The_Prompt_Is_Set_Apart_From_The_Options
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Commands_Result :=
        Subject.Build
          (Step_Of (Permissions => "Read_Only"), "- do it", Session_Of);
      Args : constant String := Joined (Arguments_Of (Made));
   begin
      Assert
        (Has (Args, "--permission-mode auto -- - do it "),
         "the prompt follows `--` after the options: " & Args);
   end The_Prompt_Is_Set_Apart_From_The_Options;

   procedure Permissions_Are_The_Same_As_Headless (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      function Args_Of (Level : String) return String is
        (Joined
           (Arguments_Of
              (Subject.Build
                 (Step_Of (Permissions => Level), "P", Session_Of))));
   begin
      Assert
        (Has (Args_Of (""), "--permission-mode auto "),
         "a step with no level is left to the auto mode");
      Assert
        (Has (Args_Of ("Full_Access"), "--permission-mode bypassPermissions "),
         "a full-access one is not asked");
   end Permissions_Are_The_Same_As_Headless;

   procedure A_Claude_Step_Is_Never_Started_With_Add_Dir
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Check (Level : String) is
         Args : constant String :=
           Joined
             (Arguments_Of
                (Subject.Build
                   (Step_Of (Permissions => Level), "P", Session_Of)));
      begin
         Assert
           (not Has (Args, "--add-dir"),
            "no directory is added for " & Level & ": " & Args);
      end Check;
   begin
      Check ("Read_Only");
      Check ("Workspace_Write");
      Check ("Full_Access");
   end A_Claude_Step_Is_Never_Started_With_Add_Dir;

   procedure The_Transcript_Is_In_The_Folder_Named_After_The_Directory
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Plain : constant Transcript_Source :=
        Subject.Locate (Session_Of, No_Files);
      Odd   : constant Transcript_Source :=
        Subject.Locate
          (Session_Of (Directory => "/a b/my_repo.v2", Id => "x"), No_Files);
   begin
      Assert
        (Plain.Kind = From_File
         and then To_String (Plain.Path) =
                  "/home/u/.claude/projects/-work-repo/s-1.jsonl",
         "the folder is the directory with slashes as dashes");
      Assert
        (Odd.Kind = From_File
         and then To_String (Odd.Path) =
                  "/home/u/.claude/projects/-a-b-my-repo-v2/x.jsonl",
         "and so is every other character that is not a letter or a digit");
   end The_Transcript_Is_In_The_Folder_Named_After_The_Directory;

   procedure A_Turn_With_No_Answer_Yet_Is_Not_Finished
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert (not Turns_Of ("").Finished, "an empty transcript");
      Assert
        (not Turns_Of (Prompt ("go")).Finished, "only the prompt");
      Assert
        (not Turns_Of (Prompt ("go") & Block ("m1", Thinking, "")).Finished,
         "an answer that has not begun");
   end A_Turn_With_No_Answer_Yet_Is_Not_Finished;

   procedure A_Turn_Ends_With_The_Message_That_Stops
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Thought : constant String :=
        Prompt ("go") & Block ("m1", Thinking, "end_turn");
      Said    : constant Turn_State :=
        Turns_Of (Thought & Block ("m1", Text ("All done."), "end_turn"));
   begin
      Assert
        (not Turns_Of (Thought).Finished,
         "thinking that stops is not an answer yet, so a read between the "
         & "two records does not report an empty final message");
      Assert (Said.Finished, "the message that stops with end_turn");
      Assert (To_String (Said.Final) = "All done.", "its text is the final");
   end A_Turn_Ends_With_The_Message_That_Stops;

   procedure Work_Before_The_Last_Message_Is_Not_The_Final_Message
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Working : constant String :=
        Prompt ("go") & Block ("m1", Text ("Looking."), "tool_use")
        & Block ("m1", Tool_Use, "tool_use") & Tool_Result;
      Said    : constant Turn_State :=
        Turns_Of (Working & Block ("m2", Text ("The answer."), "end_turn"));
   begin
      Assert
        (not Turns_Of (Working).Finished,
         "a message that stopped to use a tool and its result");
      Assert
        (Said.Finished and then To_String (Said.Final) = "The answer.",
         "only the last message is the final one");
   end Work_Before_The_Last_Message_Is_Not_The_Final_Message;

   procedure A_New_Prompt_Starts_A_New_Turn (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Done : constant String :=
        Prompt ("go") & Block ("m1", Text ("Which one?"), "end_turn");
      Next : constant Turn_State :=
        Turns_Of (Done & Prompt ("the second"));
      Last : constant Turn_State :=
        Turns_Of
          (Done & Prompt ("the second")
           & Block ("m2", Text ("Done."), "end_turn"));
   begin
      Assert (Turns_Of (Done).Finished, "the question ends the first turn");
      Assert
        (not Next.Finished and then Length (Next.Final) = 0,
         "the person's answer starts another");
      Assert
        (Last.Finished and then To_String (Last.Final) = "Done.",
         "which ends with the next message that stops");
   end A_New_Prompt_Starts_A_New_Turn;

   procedure A_Subagent_Does_Not_End_The_Turn (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Said : constant Turn_State :=
        Turns_Of
          (Prompt ("go") & Block ("m1", Tool_Use, "tool_use")
           & Block ("a1", Text ("Sub."), "end_turn", Aside => True));
   begin
      Assert
        (not Said.Finished,
         "the end of a subagent's message is not the end of the agent's turn");
   end A_Subagent_Does_Not_End_The_Turn;

   procedure A_Line_Still_Being_Written_Is_Ignored
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Done : constant String :=
        Prompt ("go") & Block ("m1", Text ("Done."), "end_turn");
      Cut  : constant String := J ("{'type':'user','isSidechain':fal");
   begin
      Assert
        (Turns_Of (Done & Cut).Finished,
         "a partial line after the end of a turn changes nothing");
      Assert
        (not Turns_Of
               (Prompt ("go")
                & Block ("m1", Text ("Done."), "end_turn")(1 .. 60)).Finished,
         "a partial line that would have ended it does not");
   end A_Line_Still_Being_Written_Is_Ignored;

   procedure Claude_Resumes_The_Session_With_The_Instructions
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Commands_Result :=
        Subject.Resume
          (Step_Of (Model => "m1"), "use the branch", Session_Of (Id => "abc"),
           No_Files);
   begin
      Assert (Command_Results_Ok (Made), "the command is built");
      Assert
        (To_String (Command_Of (Made).Program) = "claude", "the program");
      Assert
        (Joined (Arguments_Of (Made))
         = "--resume abc --permission-mode auto --model m1 -- use the branch ",
         "the same session, permissions and model as the first session, then "
         & "the instructions: " & Joined (Arguments_Of (Made)));
      Assert
        (Joined (Command_Of (Made).Environment)
         = "CLAUDE_CODE_FORCE_SESSION_PERSISTENCE=1 ",
         "and the session is kept as the first one was");
   end Claude_Resumes_The_Session_With_The_Instructions;

   procedure Instructions_That_Begin_With_A_Dash_Follow_The_Options
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Args : constant String :=
        Joined
          (Arguments_Of
             (Subject.Resume
                (Step_Of, "-rebase first", Session_Of (Id => "abc"),
                 No_Files)));
   begin
      Assert
        (Has (Args, "--permission-mode auto -- -rebase first "),
         "the instructions follow `--`: " & Args);
   end Instructions_That_Begin_With_A_Dash_Follow_The_Options;

   procedure Claude_Counts_Its_Finished_Turns (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      First  : constant String :=
        Prompt ("go") & Block ("m1", Thinking, "end_turn")
        & Block ("m1", Text ("Done."), "end_turn")
        & Block ("m1", Text (" Really."), "end_turn");
      Second : constant String :=
        Prompt ("again") & Block ("m2", Tool_Use, "tool_use") & Tool_Result
        & Block ("a1", Text ("Sub."), "end_turn", Aside => True)
        & Block ("m3", Text ("Again."), "end_turn");
   begin
      Assert (Turns_Of ("").Finished_Turns = 0, "an empty transcript");
      Assert
        (Turns_Of (Prompt ("go") & Block ("m1", Thinking, "end_turn"))
           .Finished_Turns = 0,
         "a message that has said nothing has not finished a turn");
      Assert
        (Turns_Of (First).Finished_Turns = 1,
         "a message written as several records is one turn");
      Assert
        (Turns_Of (First & Prompt ("again")).Finished_Turns = 1,
         "a new prompt keeps the count");
      Assert
        (Turns_Of (First & Second).Finished_Turns = 2,
         "a second finished turn, and a subagent's message is none");
   end Claude_Counts_Its_Finished_Turns;

   procedure The_Interactive_Claude_Session_Gets_Effort
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Args : constant String :=
        Joined
          (Arguments_Of
             (Subject.Build
                (Step_Of (Model => "m1", Effort => "high"), "PROMPT",
                 Session_Of)));
   begin
      Assert
        (Has (Args, "--model m1 --effort high ")
         and then Has (Args, "--effort high -- PROMPT"),
         "the effort follows the model, before the prompt: " & Args);
   end The_Interactive_Claude_Session_Gets_Effort;

   procedure Claude_Reopens_A_Kept_Session_With_No_Message
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Commands.Command :=
        Command_Of
          (Subject.Reopen
             (Step_Of (Model => "m1", Effort => "high"), Kept ("abc")));
   begin
      Assert
        (To_String (Made.Program) = "claude"
         and then Joined (Made.Arguments)
                  = "--resume abc --permission-mode auto --model m1 "
                    & "--effort high ",
         "Claude: " & Joined (Made.Arguments));
      Assert
        (Joined (Made.Environment)
         = "CLAUDE_CODE_FORCE_SESSION_PERSISTENCE=1 ",
         "and its session stays kept");
   end Claude_Reopens_A_Kept_Session_With_No_Message;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Claude.Interactive_Runners");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Claude_Is_Started_Interactive_With_A_Session_Id'Access,
         "Claude is started interactive with a session id");
      Register_Routine
        (T, The_Prompt_Is_Set_Apart_From_The_Options'Access,
         "The prompt is set apart from the options");
      Register_Routine
        (T, Permissions_Are_The_Same_As_Headless'Access,
         "Permissions are the same as headless");
      Register_Routine
        (T, A_Claude_Step_Is_Never_Started_With_Add_Dir'Access,
         "A Claude step is never started with --add-dir");
      Register_Routine
        (T, The_Transcript_Is_In_The_Folder_Named_After_The_Directory'Access,
         "The transcript is in the folder named after the directory");
      Register_Routine
        (T, A_Turn_With_No_Answer_Yet_Is_Not_Finished'Access,
         "A turn with no answer yet is not finished");
      Register_Routine
        (T, A_Turn_Ends_With_The_Message_That_Stops'Access,
         "A turn ends with the message that stops");
      Register_Routine
        (T, Work_Before_The_Last_Message_Is_Not_The_Final_Message'Access,
         "Work before the last message is not the final message");
      Register_Routine
        (T, A_New_Prompt_Starts_A_New_Turn'Access,
         "A new prompt starts a new turn");
      Register_Routine
        (T, A_Subagent_Does_Not_End_The_Turn'Access,
         "A subagent does not end the turn");
      Register_Routine
        (T, A_Line_Still_Being_Written_Is_Ignored'Access,
         "A line still being written is ignored");
      Register_Routine
        (T, Claude_Resumes_The_Session_With_The_Instructions'Access,
         "Claude resumes the session with the instructions");
      Register_Routine
        (T, Instructions_That_Begin_With_A_Dash_Follow_The_Options'Access,
         "Instructions that begin with a dash follow the options");
      Register_Routine
        (T, Claude_Counts_Its_Finished_Turns'Access,
         "Claude counts its finished turns");
      Register_Routine
        (T, The_Interactive_Claude_Session_Gets_Effort'Access,
         "the interactive Claude session gets --effort");
      Register_Routine
        (T, Claude_Reopens_A_Kept_Session_With_No_Message'Access,
         "Claude reopens a kept session with no message");
   end Register_Tests;

end Synapse.Harness.Claude.Interactive_Runners.Tests;
