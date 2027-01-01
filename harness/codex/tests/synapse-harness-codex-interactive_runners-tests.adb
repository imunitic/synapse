with AUnit.Assertions;
with Ada.Strings.Unbounded;
with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Fake_Files;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Interactive_Harnesses;
with Synapse.Test_Commands;

package body Synapse.Harness.Codex.Interactive_Runners.Tests is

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
      Result.Harness := Synapse.Pipeline.Harnesses.Codex;
      return Result;
   end Step_Of;

   function Codex_Args
     (Permissions : String := ""; Model : String := "";
      Prompt      : String := "PROMPT"; Effort : String := "") return String is
     (Joined
        (Arguments_Of
           (Subject.Build
              (Step_Of
                 (Permissions => Permissions, Model => Model,
                  Effort => Effort),
               Prompt, Session_Of (Id => "u-1")))));

   Rollouts : constant String := "/home/u/.codex/sessions/2026/11/15/";

   --  A line of a rollout: the person's message, with its text.
   function Said_By (Role, Words : String) return String is
     (J ("{'type':'response_item','payload':{'type':'message','role':'"
         & Role & "','content':[{'type':'input_text','text':'" & Words
         & "'}]}}") & LF);

   function Event (What, More : String := "") return String is
     (J ("{'type':'event_msg','payload':{'type':'" & What & "'"
         & (if More = "" then "" else "," & More) & "}}") & LF);

   --  The rollout of the harness check (Codex 0.177.1): a session started by
   --  `codex exec`, which asked a question, and continued by
   --  `codex exec resume` with the answer. Trimmed to the lines that hold
   --  the prompts, the agent's messages and the turns.
   Resumed_Rollout : constant String :=
     J ("{'type':'session_meta','payload':{'id':"
        & "'01a2674e-b7e0-7462-bc9a-566039300b65'}}") & LF
     & J ("{'timestamp':'2026-12-11T22:52:22.761Z','type':'event_msg',"
          & "'payload':{'type':'task_started',"
          & "'turn_id':'01a2674e-bb35-7fa2-826c-35b7a19fe1e3'}}") & LF
     & J ("{'timestamp':'2026-12-11T22:52:23.362Z','type':'response_item',"
          & "'payload':{'type':'message','role':'user','content':[{'type':"
          & "'input_text','text':'You must ask me a question first: answer "
          & "with only {\'question\': \'What colour?\'} now and do nothing "
          & "else.\n'}]}}") & LF
     & J ("{'timestamp':'2026-12-11T22:52:24.331Z','type':'response_item',"
          & "'payload':{'type':'message','role':'assistant','content':[{"
          & "'type':'output_text','text':'{\'question\':\'What colour?\'}'}]"
          & "}}") & LF
     & J ("{'timestamp':'2026-12-11T22:52:24.362Z','type':'event_msg',"
          & "'payload':{'type':'task_complete',"
          & "'turn_id':'01a2674e-bb35-7fa2-826c-35b7a19fe1e3',"
          & "'last_agent_message':'{\'question\':\'What colour?\'}'}}") & LF
     & J ("{'timestamp':'2026-12-11T22:52:31.478Z','type':'event_msg',"
          & "'payload':{'type':'task_started',"
          & "'turn_id':'01a2674e-dd6b-76f1-a351-5a5770755e8b'}}") & LF
     & J ("{'timestamp':'2026-12-11T22:52:32.222Z','type':'response_item',"
          & "'payload':{'type':'message','role':'user','content':[{'type':"
          & "'input_text','text':'Blue.'}]}}") & LF
     & J ("{'timestamp':'2026-12-11T22:52:33.144Z','type':'response_item',"
          & "'payload':{'type':'message','role':'assistant','content':[{"
          & "'type':'output_text','text':'{\'outcome\':\'Done\',\'summary\':"
          & "\'Blue\',\'data\':{}}'}]}}") & LF
     & J ("{'timestamp':'2026-12-11T22:52:33.168Z','type':'event_msg',"
          & "'payload':{'type':'task_complete',"
          & "'turn_id':'01a2674e-dd6b-76f1-a351-5a5770755e8b',"
          & "'last_agent_message':'{\'outcome\':\'Done\',\'summary\':"
          & "\'Blue\',\'data\':{}}'}}") & LF;

   function Kept (Id : String) return Session_Handle is
     (Session_Of (Id => Id, Harness_Id => True));

   procedure Codex_Is_Started_Interactive_In_The_Sandbox_Of_The_Level
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Commands_Result :=
        Subject.Build
          (Step_Of, "PROMPT", Session_Of);
   begin
      Assert
        (To_String (Command_Of (Made).Program) = "codex", "the program");
      Assert
        (Has (Codex_Args, "-s workspace-write "),
         "a step with no level is given the workspace: " & Codex_Args);
      Assert
        (Has (Codex_Args (Permissions => "Full_Access"),
              "-s danger-full-access "),
         "a full-access one its own sandbox");
      Assert
        (Has (Codex_Args (Model => "m1"), "-m m1 "), "the model");
      Assert
        (not Has (Codex_Args, "exec") and then not Has (Codex_Args, "--json")
         and then not Has (Codex_Args, "--ephemeral"),
         "interactive, with the session kept for its rollout");
      Assert
        (Length (Command_Of (Made).Standard_Input) = 0,
         "the harness reads the terminal, not standard input");
   end Codex_Is_Started_Interactive_In_The_Sandbox_Of_The_Level;

   procedure The_Codex_Prompt_Carries_The_Session_Marker
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Args : constant String := Codex_Args (Prompt => "- do it");
   begin
      Assert
        (Has (Args, "-- - do it" & LF & LF & "pipeline-session: u-1 "),
         "the prompt follows `--` and ends with the session's marker: "
         & Args);
   end The_Codex_Prompt_Carries_The_Session_Marker;

   procedure The_Rollout_Is_The_One_Whose_Prompt_Holds_The_Marker
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files : Synapse.Pipeline.Fake_Files.Fake_Files;
      Meta  : constant String :=
        J ("{'type':'session_meta','payload':{'id':'x'}}") & LF;
   begin
      Files.Add_File
        (Rollouts & "rollout-2026-11-15T10-00-00-a.jsonl",
         Meta & Said_By ("user", "Fix it" & "\n\npipeline-session: u-1"));
      Files.Add_File
        (Rollouts & "rollout-2026-11-15T10-00-05-b.jsonl",
         Meta & Said_By ("user", "Fix it" & "\n\npipeline-session: u-2"));
      declare
         First  : constant Transcript_Source :=
           Subject.Locate (Session_Of (Id => "u-1"), Files);
         Second : constant Transcript_Source :=
           Subject.Locate (Session_Of (Id => "u-2"), Files);
         Other  : constant Transcript_Source :=
           Subject.Locate (Session_Of (Id => "u-3"), Files);
      begin
         Assert
           (First.Kind = From_File
            and then To_String (First.Path) =
                     Rollouts & "rollout-2026-11-15T10-00-00-a.jsonl",
            "two sessions in one directory are told apart by the marker");
         Assert
           (Second.Kind = From_File
            and then To_String (Second.Path) =
                     Rollouts & "rollout-2026-11-15T10-00-05-b.jsonl",
            "each finds its own");
         Assert
           (Other.Kind = Not_Yet, "a session that has not started has none");
      end;
   end The_Rollout_Is_The_One_Whose_Prompt_Holds_The_Marker;

   procedure Only_A_Message_Of_The_Person_Can_Hold_The_Marker
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files : Synapse.Pipeline.Fake_Files.Fake_Files;
   begin
      Files.Add_File
        (Rollouts & "rollout-2026-11-15T10-00-00-a.jsonl",
         Said_By ("assistant", "I saw pipeline-session: u-1")
         & Said_By ("developer", "pipeline-session: u-1"));
      Assert
        (Subject.Locate (Session_Of (Id => "u-1"), Files).Kind = Not_Yet,
         "the agent quoting a marker is not the person's prompt");
      Assert
        (Subject.Locate
           (Session_Of (Id => "u-1", Directory => "/x"), No_Files).Kind =
         Not_Yet,
         "and no folder for the day means no rollout");
   end Only_A_Message_Of_The_Person_Can_Hold_The_Marker;

   procedure A_Codex_Turn_Ends_At_Task_Complete (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Started : constant String := Event ("task_started");
      Done    : constant String :=
        Started & Said_By ("assistant", "Working.")
        & Event ("task_complete", "'last_agent_message':'All done.'");
   begin
      Assert (not Subject.Read_Turns ("").Finished, "an empty rollout");
      Assert
        (not Subject.Read_Turns (Started).Finished, "a turn that has begun");
      Assert
        (not Subject.Read_Turns
                   (Started & Said_By ("assistant", "Working.")).Finished,
         "an agent message is not the end of the turn");
      Assert
        (Subject.Read_Turns (Done).Finished
         and then To_String (Subject.Read_Turns (Done).Final) = "All done.",
         "task_complete ends it with the agent's last message");
   end A_Codex_Turn_Ends_At_Task_Complete;

   procedure A_Codex_Prompt_Starts_Another_Turn
     (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Asked : constant String :=
        Event ("task_started")
        & Event ("task_complete", "'last_agent_message':'Which?'");
      Next  : constant Turn_State :=
        Subject.Read_Turns (Asked & Event ("task_started"));
   begin
      Assert (Subject.Read_Turns (Asked).Finished, "the question ends a turn");
      Assert
        (not Next.Finished and then Length (Next.Final) = 0,
         "and the person's answer starts the next");
   end A_Codex_Prompt_Starts_Another_Turn;

   procedure Codex_Counts_Its_Finished_Turns (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      First : constant String :=
        Event ("task_started")
        & Event ("task_complete", "'last_agent_message':'Done.'");
   begin
      Assert (Subject.Read_Turns ("").Finished_Turns = 0, "an empty rollout");
      Assert
        (Subject.Read_Turns (Event ("task_started")).Finished_Turns = 0,
         "a turn that has begun");
      Assert
        (Subject.Read_Turns (First).Finished_Turns = 1, "one finished turn");
      Assert
        (Subject.Read_Turns (First & Event ("task_started"))
           .Finished_Turns = 1,
         "a new turn keeps the count");
      Assert
        (Subject.Read_Turns (First & First).Finished_Turns = 2,
         "a second finished turn");
   end Codex_Counts_Its_Finished_Turns;

   procedure The_Interactive_Codex_Session_Gets_Model_Reasoning_Effort
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Args : constant String := Codex_Args (Model => "m1", Effort => "xhigh");
   begin
      Assert
        (Has (Args, "-m m1 -c model_reasoning_effort=""xhigh"" -- "),
         "the effort as a setting, before the prompt: " & Args);
   end The_Interactive_Codex_Session_Gets_Model_Reasoning_Effort;

   procedure A_Codex_Rollout_Is_Found_By_Its_Own_Id
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files : Synapse.Pipeline.Fake_Files.Fake_Files;
      Next  : constant String := "/home/u/.codex/sessions/2026/11/16/";
   begin
      Files.Add_File
        (Rollouts & "rollout-2026-11-15T09-00-00-id-10.jsonl", "");
      Files.Add_File (Rollouts & "rollout-2026-11-15T10-00-00-id-1.jsonl", "");
      Files.Add_File (Rollouts & "rollout-2026-11-15T11-00-00-id-2.jsonl", "");
      Files.Add_File (Next & "rollout-2026-11-16T00-00-03-id-3.jsonl", "");
      declare
         Same_Day  : constant Transcript_Source :=
           Subject.Locate (Kept ("id-1"), Files);
         Next_Day  : constant Transcript_Source :=
           Subject.Locate (Kept ("id-3"), Files);
         Not_There : constant Transcript_Source :=
           Subject.Locate (Kept ("id-4"), Files);
      begin
         Assert
           (Same_Day.Kind = From_File
            and then To_String (Same_Day.Path)
                     = Rollouts & "rollout-2026-11-15T10-00-00-id-1.jsonl",
            "the file whose name ends with the id, not one that only "
            & "contains it");
         Assert
           (Next_Day.Kind = From_File
            and then To_String (Next_Day.Path)
                     = Next & "rollout-2026-11-16T00-00-03-id-3.jsonl",
            "or in the folder of the next day");
         Assert (Not_There.Kind = Not_Yet, "a session with no file has none");
      end;
   end A_Codex_Rollout_Is_Found_By_Its_Own_Id;

   procedure The_Next_Day_Crosses_A_Month_And_A_Year
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files : Synapse.Pipeline.Fake_Files.Fake_Files;
   begin
      Files.Add_File
        ("/home/u/.codex/sessions/2027/01/01/rollout-2027-01-01T00-00-01-y"
         & ".jsonl", "");
      Assert
        (Subject.Locate
           (Session_Of (Id => "y", Day => "2026/12/31", Harness_Id => True),
            Files).Kind = From_File,
         "the day after the last of the year");
      Assert
        (Subject.Locate
           (Session_Of (Id => "y", Day => "not a day", Harness_Id => True),
            Files).Kind = Not_Yet,
         "and a day that is no date finds nothing");
   end The_Next_Day_Crosses_A_Month_And_A_Year;

   procedure A_Resumed_Codex_Rollout_Counts_Both_Turns
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Turns : constant Turn_State := Subject.Read_Turns (Resumed_Rollout);
   begin
      Assert
        (Turns.Finished and then Turns.Finished_Turns = 2,
         "the question and the answer's turn are both counted:"
         & Turns.Finished_Turns'Image);
      Assert
        (To_String (Turns.Final)
         = "{""outcome"":""Done"",""summary"":""Blue"",""data"":{}}",
         "and the last is the result: " & To_String (Turns.Final));
   end A_Resumed_Codex_Rollout_Counts_Both_Turns;

   procedure Codex_Cannot_Reopen_A_Session (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Commands_Result :=
        Subject.Resume (Step_Of, "go on", Session_Of, No_Files);
   begin
      Assert
        (not Command_Results_Ok (Made)
         and then To_String (Commands.Command_Results.Error (Made))
                  = "cannot reopen a session",
         "Codex was not checked, so the runner starts a new session");
   end Codex_Cannot_Reopen_A_Session;

   procedure Codex_Reopens_A_Kept_Session_With_No_Message
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Commands.Command :=
        Command_Of
          (Subject.Reopen
             (Step_Of
                (Permissions => "Full_Access", Model => "m1",
                 Effort => "xhigh"),
              Kept ("01a2-b7e0")));
   begin
      Assert
        (To_String (Made.Program) = "codex"
         and then Joined (Made.Arguments)
                  = "resume 01a2-b7e0 -s danger-full-access -m m1 "
                    & "-c model_reasoning_effort=""xhigh"" ",
         "Codex: " & Joined (Made.Arguments));
   end Codex_Reopens_A_Kept_Session_With_No_Message;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Codex.Interactive_Runners");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Codex_Is_Started_Interactive_In_The_Sandbox_Of_The_Level'Access,
         "Codex is started interactive in the sandbox of the level");
      Register_Routine
        (T, The_Codex_Prompt_Carries_The_Session_Marker'Access,
         "The Codex prompt carries the session marker");
      Register_Routine
        (T, The_Rollout_Is_The_One_Whose_Prompt_Holds_The_Marker'Access,
         "The rollout is the one whose prompt holds the marker");
      Register_Routine
        (T, Only_A_Message_Of_The_Person_Can_Hold_The_Marker'Access,
         "Only a message of the person can hold the marker");
      Register_Routine
        (T, A_Codex_Turn_Ends_At_Task_Complete'Access,
         "A Codex turn ends at task_complete");
      Register_Routine
        (T, A_Codex_Prompt_Starts_Another_Turn'Access,
         "A Codex prompt starts another turn");
      Register_Routine
        (T, Codex_Counts_Its_Finished_Turns'Access,
         "Codex counts its finished turns");
      Register_Routine
        (T, The_Interactive_Codex_Session_Gets_Model_Reasoning_Effort'Access,
         "the interactive Codex session gets model_reasoning_effort");
      Register_Routine
        (T, A_Codex_Rollout_Is_Found_By_Its_Own_Id'Access,
         "A Codex rollout is found by its own id");
      Register_Routine
        (T, The_Next_Day_Crosses_A_Month_And_A_Year'Access,
         "The next day crosses a month and a year");
      Register_Routine
        (T, A_Resumed_Codex_Rollout_Counts_Both_Turns'Access,
         "A resumed Codex rollout counts both turns");
      Register_Routine
        (T, Codex_Cannot_Reopen_A_Session'Access,
         "Codex cannot reopen a session");
      Register_Routine
        (T, Codex_Reopens_A_Kept_Session_With_No_Message'Access,
         "Codex reopens a kept session with no message");
   end Register_Tests;

end Synapse.Harness.Codex.Interactive_Runners.Tests;
