with Ada.Containers.Indefinite_Vectors;
with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Configs;
with Synapse.Pipeline.Escalations;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Fake_Files;
with Synapse.Pipeline.Fake_Process;
with Synapse.Pipeline.Fake_Registry;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Harness_Commands;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Prompts;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Session_Support;
with Synapse.Pipeline.Waits;

package body Synapse.Pipeline.Process_Runners.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Registry_Store.Create_Result;
   use type Session_Process.Watcher_Access;
   use type Failures.Failure_Kind;
   use type Harnesses.Harness_Kind;
   use type Waits.Wait_Kind;

   package JSON renames Synapse.Core.JSON;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function J (Text : String) return String is
      Result : String := Text;
   begin
      for C of Result loop
         if C = ''' then
            C := '"';
         end if;
      end loop;
      return Result;
   end J;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   --  A clock on which 5 seconds pass between any two readings, so a watched
   --  process takes 5 seconds for each piece it writes.
   Now : Ada.Calendar.Time := Ada.Calendar.Time_Of (2026, 12, 17);

   function Ticking return Ada.Calendar.Time is
      use type Ada.Calendar.Time;
   begin
      Now := Now + 5.0;
      return Now;
   end Ticking;

   --  Count pieces of output, each empty.
   function Silence (Count : Positive) return Synapse.Core.Text_Lists.Vector
   is
      Result : Synapse.Core.Text_Lists.Vector;
   begin
      for I in 1 .. Count loop
         Result.Append (Null_Unbounded_String);
      end loop;
      return Result;
   end Silence;

   --  What Claude prints for a session that ended well with Outcome.
   function Claude_Said (Outcome : String) return String is
     (J ("{'type':'result','is_error':false,"
         & "'structured_output':{'outcome':'" & Outcome
         & "','summary':'did it','data':{'n':1}},'usage':{'input_tokens':1,"
         & "'output_tokens':2}}"));

   function Prompt_Step
     (Harness : Harnesses.Harness_Kind := Harnesses.Claude)
      return Resolved.Step
   is
      Result : Resolved.Step;
   begin
      Result.Name := To_Unbounded_String ("Develop");
      Result.Harness := Harness;
      Result.Role :=
        (Present => True,
         Text => To_Unbounded_String ("You are a developer."));
      Result.Assignment :=
        (Present => True,
         Text => To_Unbounded_String ("Implement the feature."));
      return Result;
   end Prompt_Step;

   function Request_Of
     (Step : Resolved.Step; Settings : Configs.Config := (others => <>))
      return Sessions.Session_Request
   is
      Result : Sessions.Session_Request;
   begin
      Result.Step := Step;
      Result.Settings := Settings;
      Result.Initial_Input := JSON.Parse (J ("{'task':'x'}")).Item;
      Result.Previous_Output :=
        JSON.Parse (J ("{'outcome':'Earlier','summary':'s','data':{}}")).Item;
      Result.Timeout_Seconds := 90;
      return Result;
   end Request_Of;

   procedure A_Session_Is_Run_As_A_Process_Of_The_Harness
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
      Settings : Configs.Config;
   begin
      Settings.Working_Directory := To_Unbounded_String ("/work/tree");
      Settings.Environment.Insert ("SYNAPSE_WORK_DIR", "/work");
      Settings.Environment.Insert ("SYNAPSE_BRAIN", "on");
      Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Request_Of (Prompt_Step, Settings));
      begin
         Assert (Got.Succeeded, "it succeeded");
         Assert
           (To_String (Got.Result.Outcome) = "Done"
            and then To_String (Got.Result.Summary) = "did it"
            and then JSON.To_String (Got.Result.Data) = J ("{'n':1}"),
            "with the result the harness gave");
         Assert
           (Got.Usage.Reported and then Got.Usage.Input_Tokens = 1
            and then Got.Usage.Output_Tokens = 2,
            "and the usage it reported");
      end;
      Assert (Natural (Process.Requests.Length) = 1, "one process was run");
      declare
         Ran    : constant Session_Process.Process_Request :=
           Process.Requests (1);
         Prompt : constant String := To_String (Ran.Standard_Input);
      begin
         Assert (To_String (Ran.Program) = "claude", "the harness's program");
         Assert
           (To_String (Ran.Directory) = "/work/tree"
            and then Ran.Watch /= null
            and then Ran.Timeout_Seconds = Positive'Last,
            "in the working directory, watched and with no limit of its own");
         Assert
           (Ran.Environment.Contains
              (To_Unbounded_String ("SYNAPSE_WORK_DIR=/work")),
            "given the configuration's environment");
         Assert
           (To_String (Ran.Environment.Last_Element) = "SYNAPSE_BRAIN=off",
            "and last the brain switched off, over the configured value");
         Assert
           (Length (Ran.Output_Path) = 0,
            "no output path without an execution to keep a transcript in");
         Assert
           (Has (Prompt, "You are a developer.")
            and then Has (Prompt, "Implement the feature.")
            and then Has (Prompt, "step Develop")
            and then Has (Prompt, J ("{'task':'x'}"))
            and then Has (Prompt, J ("'outcome':'Earlier'")),
            "the prompt has the role, task, step and what came before");
      end;
   end A_Session_Is_Run_As_A_Process_Of_The_Harness;

   procedure A_Sessions_Output_Is_Kept_As_Its_Transcript
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
      Asked    : Sessions.Session_Request := Request_Of (Prompt_Step);
   begin
      Assert (Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Asked.Execution_Id := To_Unbounded_String ("exec-1");
      Asked.Attempt := 2;
      Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
      declare
         Got : constant Sessions.Session_Result := Runner.Run_Session (Asked);
      begin
         Assert (Got.Succeeded, "the session succeeded");
         Assert
           (Got.Transcript.Found
            and then To_String (Got.Transcript.Value) =
                     "memory:exec-1/transcripts/1-Develop-2.jsonl",
            "and says where its transcript is");
      end;
      Assert
        (Registry.Held.Element ("exec-1").Transcripts.Element
           ("1-Develop-2.jsonl") = Claude_Said ("Done"),
         "which holds what the harness printed, as it printed it");
      Assert
        (To_String (Process.Requests (1).Output_Path) =
         "memory:exec-1/transcripts/1-Develop-2.jsonl",
         "the process was told to write its output to that transcript");
   end A_Sessions_Output_Is_Kept_As_Its_Transcript;

   procedure A_Session_That_Fails_Keeps_Its_Transcript_Too
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
      Asked    : Sessions.Session_Request := Request_Of (Prompt_Step);
   begin
      Assert (Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Asked.Execution_Id := To_Unbounded_String ("exec-1");
      Process.Outcomes.Append (Fake_Process.Exited ("not an answer"));
      declare
         Got : constant Sessions.Session_Result := Runner.Run_Session (Asked);
      begin
         Assert (not Got.Succeeded, "the session failed");
         Assert (Got.Transcript.Found, "and its transcript was kept");
      end;
   end A_Session_That_Fails_Keeps_Its_Transcript_Too;

   procedure Nothing_Is_Kept_Without_A_Record_To_Keep_It_In
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
   begin
      Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Request_Of (Prompt_Step));
      begin
         Assert (Got.Succeeded and then not Got.Transcript.Found,
                 "a request with no execution has no transcript");
      end;
      Assert (Registry.Held.Is_Empty, "and nothing is written");

      Assert (Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Registry.Fail (Fake_Registry.Transcript_Op);
      Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
      declare
         Asked : Sessions.Session_Request := Request_Of (Prompt_Step);
      begin
         Asked.Execution_Id := To_Unbounded_String ("exec-1");
         declare
            Got : constant Sessions.Session_Result :=
              Runner.Run_Session (Asked);
         begin
            Assert
              (Got.Succeeded and then not Got.Transcript.Found,
               "a transcript that cannot be written is left out and the "
               & "session is as it was");
         end;
      end;
   end Nothing_Is_Kept_Without_A_Record_To_Keep_It_In;

   procedure A_Prompt_Definition_Is_Sent_As_Its_Text
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
      Step     : Resolved.Step := Prompt_Step;
   begin
      --  What resolution leaves of `Prompt => Review_Code`: the text of the
      --  Prompt definition.
      Step.Assignment :=
        (Present => True,
         Text => To_Unbounded_String ("Review it carefully."));
      Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
      declare
         Got  : constant Sessions.Session_Result :=
           Runner.Run_Session (Request_Of (Step));
         Ran  : constant Session_Process.Process_Request :=
           Process.Requests (1);
         Text : constant String := To_String (Ran.Standard_Input);
         Args : Unbounded_String;
      begin
         for A of Ran.Arguments loop
            Append (Args, To_String (A) & " ");
         end loop;
         Assert (Got.Succeeded, "it succeeded");
         Assert
           (Has (Text, "Review it carefully."),
            "the prompt's text is in the prompt: " & Text);
         Assert
           (not Has (To_String (Args), "--add-dir"),
            "and no directory is added: " & To_String (Args));
      end;
   end A_Prompt_Definition_Is_Sent_As_Its_Text;

   function Fails
     (Outcome : Session_Process.Process_Outcome;
      Harness : Harnesses.Harness_Kind := Harnesses.Claude)
      return Sessions.Session_Result
   is
      Process : aliased Fake_Process.Fake_Process;
      Files   : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
   begin
      Process.Outcomes.Append (Outcome);
      return Runner.Run_Session (Request_Of (Prompt_Step (Harness)));
   end Fails;

   procedure A_Harness_That_Is_Not_Installed_Is_An_Execution_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Got : constant Sessions.Session_Result :=
        Fails
          ((Started => False,
            Problem => To_Unbounded_String ("'codex' was not found"),
            others  => <>),
           Harnesses.Codex);
   begin
      Assert
        (not Got.Succeeded
         and then Got.Failure.Kind = Failures.Execution_Error
         and then To_String (Got.Failure.Message) =
                  "cannot run Codex: 'codex' was not found",
         "it names the harness and why");
   end A_Harness_That_Is_Not_Installed_Is_An_Execution_Error;

   procedure A_Session_Past_Its_Limit_Fails_And_Says_How_Long
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
   begin
      Runner.Clock := Ticking'Access;
      --  90 seconds are 18 pieces.
      Process.Written.Append (Silence (17));
      Process.Written.Append (Silence (18));
      Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
      Assert
        (Runner.Run_Session (Request_Of (Prompt_Step)).Succeeded,
         "a session that ends before its limit succeeds");
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Request_Of (Prompt_Step));
      begin
         Assert
           (not Got.Succeeded
            and then Got.Failure.Kind = Failures.Execution_Error
            and then To_String (Got.Failure.Message) =
                     "timed out after 90 seconds",
            "the limit is the session's");
      end;
   end A_Session_Past_Its_Limit_Fails_And_Says_How_Long;

   procedure A_Silent_Session_Fails_And_Says_Its_Last_Action
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
      Asked    : Sessions.Session_Request := Request_Of (Prompt_Step);
      Edits    : constant String :=
        J ("{'type':'assistant','message':{'content':[{'type':'tool_use',"
           & "'id':'t1','name':'Edit','input':{'file_path':'a.adb'}}]}}")
        & Character'Val (10);
      Edited   : constant String :=
        J ("{'type':'user','message':{'content':[{'type':'tool_result',"
           & "'tool_use_id':'t1','content':'ok'}]}}") & Character'Val (10);
      Written  : Synapse.Core.Text_Lists.Vector;

      --  Runs the session with what Written holds and 20 seconds of silence,
      --  and expects it to fail with Message.
      procedure Expect_Failure (Message : String) is
      begin
         for Piece of Silence (4) loop
            Written.Append (Piece);
         end loop;
         Process.Written.Append (Written);
         declare
            Got : constant Sessions.Session_Result :=
              Runner.Run_Session (Asked);
         begin
            Assert
              (not Got.Succeeded
               and then Got.Failure.Kind = Failures.Execution_Error
               and then To_String (Got.Failure.Message) = Message,
               "it says why: " & To_String (Got.Failure.Message));
            Assert (Got.Transcript.Found, "its transcript was kept");
         end;
      end Expect_Failure;
   begin
      Assert (Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Runner.Clock := Ticking'Access;
      Asked.Execution_Id := To_Unbounded_String ("exec-1");
      Asked.Timeout_Seconds := 0;
      Asked.Idle_Seconds := 10;
      Asked.Command_Seconds := 20;
      Written.Append (To_Unbounded_String (Edits));
      Written.Append (To_Unbounded_String (Edited));
      Expect_Failure
        ("stopped after 10 seconds without output and without a running "
         & "command; last action: editing a.adb");

      Written.Clear;
      Written.Append (To_Unbounded_String (Edits));
      Expect_Failure
        ("stopped after 20 seconds without output while a call had no "
         & "result: editing a.adb");
   end A_Silent_Session_Fails_And_Says_Its_Last_Action;

   procedure A_Quota_Is_Reported_As_One_With_When_It_Resets
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Got : constant Sessions.Session_Result :=
        Fails
          (Fake_Process.Exited
             (J ("{'type':'result',"
               & "'is_error':true,'result':'You have hit your limit. "
                 & "resets 9am'}"),
              Code => 1));
   begin
      Assert
        (not Got.Succeeded
         and then Got.Failure.Kind = Failures.Quota_Exhausted
         and then Got.Failure.Reset.Found
         and then To_String (Got.Failure.Reset.Value) = "9am",
         "a quota, with when it resets");
      Assert
        (To_String (Got.Failure.Step) = "Develop", "in the step it hit it");
   end A_Quota_Is_Reported_As_One_With_When_It_Resets;

   procedure An_Answer_That_Is_Not_A_Result_Is_A_Contract_Failure
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Prose : constant Sessions.Session_Result :=
        Fails
          (Fake_Process.Exited (J ("{'type':'result',"
            & "'is_error':false,'result':'Sure!'}")));
      Extra : constant Sessions.Session_Result :=
        Fails
          (Fake_Process.Exited
             (J ("{'type':'result',"
               & "'is_error':false,'structured_output':{'outcome':'D',"
                 & "'summary':'s','data':{},'x':1}}")));
   begin
      Assert
        (not Prose.Succeeded
         and then Prose.Failure.Kind = Failures.Result_Contract_Failure,
         "prose is not a result");
      Assert
        (not Extra.Succeeded
         and then Extra.Failure.Kind = Failures.Result_Contract_Failure,
         "nor is a result with another member");
   end An_Answer_That_Is_Not_A_Result_Is_A_Contract_Failure;

   procedure A_Result_Wrapped_In_A_Code_Fence_Is_Accepted
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Fence : constant String := "```";
      Got   : constant Sessions.Session_Result :=
        Fails
          (Fake_Process.Exited
             (J ("{'type':'result','is_error':false,'result':'")
              & Fence & "json\n"
              & J ("{\'outcome\':\'Done\',\'summary\':\'s\',\'data\':{}}")
              & "\n" & Fence & J ("'}")));
   begin
      Assert
        (Got.Succeeded and then To_String (Got.Result.Outcome) = "Done",
         "the fence is taken off");
   end A_Result_Wrapped_In_A_Code_Fence_Is_Accepted;

   --  What Claude prints when it refuses a session it was started for.
   function Claude_Refused return Session_Process.Process_Outcome is
     (Fake_Process.Exited
        (J ("{'type':'result','is_error':true,"
            & "'result':'invalid effort'}"),
         Code => 1));

   function Run_Failing (Step : Resolved.Step) return Sessions.Session_Result
   is
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
   begin
      Process.Outcomes.Append (Claude_Refused);
      return Runner.Run_Session (Request_Of (Step));
   end Run_Failing;

   procedure A_Failed_Session_With_An_Effort_Names_The_Effort
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Step : Resolved.Step := Prompt_Step;
   begin
      Step.Effort :=
        Synapse.Core.Optional_Text.Of_Value (To_Unbounded_String ("high"));
      declare
         Got : constant Sessions.Session_Result := Run_Failing (Step);
      begin
         Assert
           (not Got.Succeeded
            and then Got.Failure.Kind = Failures.Execution_Error,
            "it is an execution error, which is retried as before");
         Assert
           (To_String (Got.Failure.Message) =
            "invalid effort (effort: high)",
            "the message names the effort asked for: "
            & To_String (Got.Failure.Message));
      end;
   end A_Failed_Session_With_An_Effort_Names_The_Effort;

   procedure A_Failed_Session_Without_An_Effort_Is_As_Before
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Got : constant Sessions.Session_Result := Run_Failing (Prompt_Step);
   begin
      Assert
        (not Got.Succeeded
         and then Got.Failure.Kind = Failures.Execution_Error
         and then To_String (Got.Failure.Message) = "invalid effort",
         "the message is the harness's own: "
         & To_String (Got.Failure.Message));
   end A_Failed_Session_Without_An_Effort_Is_As_Before;

   ---------------------------------------------------------------------------
   --  A step that asks
   ---------------------------------------------------------------------------

   LF : constant Character := Character'Val (10);

   package Reply_Vectors is new Ada.Containers.Vectors
     (Positive, Escalations.Reply, Escalations."=");

   package Wait_Vectors is new Ada.Containers.Vectors
     (Positive, Waits.Wait, Waits."=");

   package Texts is new Ada.Containers.Indefinite_Vectors (Positive, String);

   --  An escalation that answers with the replies it was given, in order,
   --  and then Unanswered; it records what it was asked and told.
   type Fake_Escalation is limited new Escalations.Escalation with record
      Replies : Reply_Vectors.Vector;
      Next    : Positive := 1;
      Asked   : Wait_Vectors.Vector;
      Refused : Texts.Vector;
      Taken   : Natural := 0;

      --  How long each Ask takes, as a person does.
      Pause   : Duration := 0.0;

      --  What was put to the person without waiting, how often that was
      --  withdrawn, and what each look at the reply finds, in order, and then
      --  Not_Yet.
      Put_To    : Wait_Vectors.Vector;
      Withdrawn : Natural := 0;
      Looks     : Reply_Vectors.Vector;
   end record;

   overriding
   function Ask
     (E : in out Fake_Escalation; Wait : Waits.Wait)
      return Escalations.Reply;

   overriding
   procedure Put (E : in out Fake_Escalation; Wait : Waits.Wait);

   overriding
   function Reply_So_Far
     (E : in out Fake_Escalation) return Escalations.Reply;

   overriding
   procedure Withdraw (E : in out Fake_Escalation);

   overriding
   procedure Not_A_Result (E : in out Fake_Escalation; Reason : String);

   overriding
   procedure Result_Taken (E : in out Fake_Escalation);

   overriding
   function Ask
     (E : in out Fake_Escalation; Wait : Waits.Wait)
      return Escalations.Reply
   is
   begin
      E.Asked.Append (Wait);
      delay E.Pause;
      if E.Next > Natural (E.Replies.Length) then
         return (Kind => Escalations.Unanswered, others => <>);
      end if;
      E.Next := E.Next + 1;
      return E.Replies (E.Next - 1);
   end Ask;

   overriding
   procedure Put (E : in out Fake_Escalation; Wait : Waits.Wait) is
   begin
      E.Put_To.Append (Wait);
   end Put;

   overriding
   function Reply_So_Far
     (E : in out Fake_Escalation) return Escalations.Reply is
   begin
      if E.Looks.Is_Empty then
         return (Kind => Escalations.Not_Yet, others => <>);
      end if;
      return Said : constant Escalations.Reply := E.Looks.First_Element do
         E.Looks.Delete_First;
      end return;
   end Reply_So_Far;

   overriding
   procedure Withdraw (E : in out Fake_Escalation) is
   begin
      E.Withdrawn := E.Withdrawn + 1;
   end Withdraw;

   overriding
   procedure Not_A_Result (E : in out Fake_Escalation; Reason : String) is
   begin
      E.Refused.Append (Reason);
   end Not_A_Result;

   overriding
   procedure Result_Taken (E : in out Fake_Escalation) is
   begin
      E.Taken := E.Taken + 1;
   end Result_Taken;

   function Answered (Text : String) return Escalations.Reply is
     (Kind   => Escalations.Answered,
      Text   => To_Unbounded_String (Text),
      others => <>);

   function Final (Text : String) return Escalations.Reply is
     (Kind   => Escalations.Final,
      Said   => To_Unbounded_String (Text),
      others => <>);

   --  A process that takes a while, as a harness does.
   type Slow_Process is limited new Session_Process.Process with record
      Inner : Fake_Process.Fake_Process;
      Pause : Duration := 0.0;
   end record;

   overriding
   function Run
     (P       : in out Slow_Process;
      Request : Session_Process.Process_Request)
      return Session_Process.Process_Outcome
   is
   begin
      delay P.Pause;
      return P.Inner.Run (Request);
   end Run;

   --  What Claude prints for a session in which the agent asked Question.
   function Claude_Asked (Question, Session : String) return String is
     (J ("{'type':'result','is_error':false,'session_id':'" & Session
         & "','structured_output':{'question':'" & Question
         & "'},'usage':{'input_tokens':1,'output_tokens':2}}"));

   --  What Codex prints for a turn whose last message is Message.
   function Codex_Said (Message, Thread : String) return String is
     (J ("{'type':'thread.started','thread_id':'" & Thread & "'}") & LF
      & J ("{'type':'item.completed','item':{'type':'agent_message',"
           & "'text':'") & Message & J ("'}}") & LF
      & J ("{'type':'turn.completed','usage':{'input_tokens':3,"
           & "'output_tokens':4}}") & LF);

   --  What OpenCode prints for a turn whose last message is Message.
   function Opencode_Said (Message, Session : String) return String is
     (J ("{'type':'text','sessionID':'" & Session & "','part':{"
         & "'messageID':'m','text':'") & Message & J ("'}}") & LF);

   Codex_Question : constant String :=
     "{\""question\"":\""Which branch?\""}";
   Codex_Done     : constant String :=
     "{\""outcome\"":\""Done\"",\""summary\"":\""s\"",\""data\"":{}}";

   function Line_Of (Text : String) return String is
     (J ("{'type':'synapse.answer','text':'" & Text & "'}") & LF);

   --  The line of a message the run itself gave the session.
   function Run_Line_Of (Text : String) return String is
     (J ("{'type':'synapse.message','text':'" & Text & "'}") & LF);

   function Arguments_Of (Item : Session_Process.Process_Request)
      return String
   is
      Result : Unbounded_String;
   begin
      for A of Item.Arguments loop
         Append (Result, To_String (A) & " ");
      end loop;
      return To_String (Result);
   end Arguments_Of;

   --  Whether Ran is exactly Made: program, arguments and standard input.
   function Is_Command
     (Ran  : Session_Process.Process_Request;
      Made : Harness_Commands.Command_Results.Result) return Boolean
   is
      Command : constant Harness_Commands.Command :=
        Harness_Commands.Command_Results.Value (Made);
   begin
      return Ran.Program = Command.Program
        and then Arguments_Of (Ran)
                 = Arguments_Of
                     ((Arguments => Command.Arguments, others => <>))
        and then Ran.Standard_Input = Command.Standard_Input;
   end Is_Command;

   function Recorded_Request
     (Step : Resolved.Step := Prompt_Step) return Sessions.Session_Request
   is
      Result : Sessions.Session_Request := Request_Of (Step);
   begin
      Result.Execution_Id := To_Unbounded_String ("exec-1");
      return Result;
   end Recorded_Request;

   function Transcript_Of (Registry : Fake_Registry.Fake_Registry)
      return String is
     (Registry.Held.Element ("exec-1").Transcripts.Element
        ("1-Develop-1.jsonl"));

   procedure An_Answered_Question_Continues_The_Claude_Session
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Person   : aliased Fake_Escalation;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
   begin
      Runner.Escalation := Person'Unchecked_Access;
      Runner.Home := To_Unbounded_String ("/home/me");
      Assert (Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Person.Replies.Append (Answered ("use main"));
      Process.Outcomes.Append
        (Fake_Process.Exited (Claude_Asked ("Which branch?", "sess-1")));
      Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Recorded_Request);
      begin
         Assert
           (Got.Succeeded and then To_String (Got.Result.Outcome) = "Done",
            "the session ends with the result given after the answer");
         Assert
           (Got.Usage.Input_Tokens = 2 and then Got.Usage.Output_Tokens = 4,
            "its usage is both processes'");
      end;
      Assert (Natural (Process.Requests.Length) = 2, "two processes ran");
      declare
         First  : constant Session_Process.Process_Request :=
           Process.Requests (1);
         Second : constant Session_Process.Process_Request :=
           Process.Requests (2);
      begin
         Assert
           (Has (Arguments_Of (First), "--session-id ")
            and then not Has (Arguments_Of (First), "--no-session-persistence")
            and then Has (Arguments_Of (First), "question"),
            "the first keeps the session and offers the question form: "
            & Arguments_Of (First));
         Assert
           (Has
              (To_String (First.Standard_Input),
               "{""question"": ""<text>""}"),
            "and the prompt says to ask with a question");
         Assert
           (not First.Append_Output, "the first truncates the transcript");
         Assert
           (Is_Command
              (Second,
               Harness_Commands.For_Harness (Harnesses.Claude).Resume
                 (Prompt_Step, "sess-1", "use main", May_Ask => True)),
            "the second is Claude's resume of the session with the answer: "
            & Arguments_Of (Second));
         Assert
           (Second.Append_Output
            and then Second.Output_Path = First.Output_Path,
            "and adds to the same transcript");
         Assert
           (To_String (First.Environment.Last_Element) = "SYNAPSE_BRAIN=off"
            and then To_String (Second.Environment.Last_Element) =
                     "SYNAPSE_BRAIN=off",
            "both run with the brain switched off");
      end;
      Assert (Natural (Person.Asked.Length) = 1, "the person was asked once");
      declare
         Wait : constant Waits.Wait := Person.Asked (1);
      begin
         Assert
           (Wait.Kind = Waits.Question
            and then To_String (Wait.Question) = "Which branch?"
            and then To_String (Wait.Step) = "Develop"
            and then Wait.Visit = 1 and then Wait.Attempt = 1
            and then Wait.Harness = Harnesses.Claude
            and then Wait.Session.Found
            and then To_String (Wait.Session.Value) = "sess-1"
            and then To_String (Wait.Home) = "/home/me"
            and then Length (Wait.Day) = 10,
            "with the question, the step and the session it came from");
      end;
      Assert
        (Transcript_Of (Registry)
         = Claude_Asked ("Which branch?", "sess-1") & LF
           & Line_Of ("use main") & Claude_Said ("Done"),
         "the transcript holds both outputs with the answer between: "
         & Transcript_Of (Registry));
   end An_Answered_Question_Continues_The_Claude_Session;

   procedure An_Answered_Question_Continues_The_Codex_Thread
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Person   : aliased Fake_Escalation;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
      Step     : constant Resolved.Step := Prompt_Step (Harnesses.Codex);
   begin
      Runner.Escalation := Person'Unchecked_Access;
      Assert (Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Person.Replies.Append (Answered ("use main"));
      Process.Outcomes.Append
        (Fake_Process.Exited (Codex_Said (Codex_Question, "t-9")));
      Process.Outcomes.Append
        (Fake_Process.Exited (Codex_Said (Codex_Done, "t-9")));
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Recorded_Request (Step));
      begin
         Assert
           (Got.Succeeded and then To_String (Got.Result.Outcome) = "Done",
            "the session ends with the result given after the answer");
      end;
      Assert
        (not Has (Arguments_Of (Process.Requests (1)), "--ephemeral"),
         "the thread is kept: " & Arguments_Of (Process.Requests (1)));
      Assert
        (Is_Command
           (Process.Requests (2),
            Harness_Commands.For_Harness (Harnesses.Codex).Resume
              (Step, "t-9", "use main", May_Ask => True)),
         "the resume names the thread of thread.started: "
         & Arguments_Of (Process.Requests (2)));
      Assert
        (To_String (Person.Asked (1).Session.Value) = "t-9",
         "and the person is told it");
      Assert
        (Transcript_Of (Registry)
         = Codex_Said (Codex_Question, "t-9") & Line_Of ("use main")
           & Codex_Said (Codex_Done, "t-9"),
         "the transcript holds both outputs with the answer between");
   end An_Answered_Question_Continues_The_Codex_Thread;

   --  What the agent is told, and the line in the transcript, when claude
   --  gave "use main" for the person.
   Told_By_Claude : constant String :=
     "Answered by claude, an agent that watches this run for the person:"
     & LF & LF & "use main";

   Line_By_Claude : constant String :=
     J ("{'type':'synapse.answer','text':'Answered by claude, an agent that "
        & "watches this run for the person:\n\nuse main','by':'claude'}")
     & LF;

   procedure An_Answer_Given_For_The_Person_Says_So
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Person   : aliased Fake_Escalation;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
   begin
      Runner.Escalation := Person'Unchecked_Access;
      Assert (Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Person.Replies.Append
        (Escalations.Reply'
           (Kind => Escalations.Answered,
            By   => Synapse.Core.Optional_Text.Of_Value
                      (To_Unbounded_String ("claude")),
            Text => To_Unbounded_String ("use main")));
      Process.Outcomes.Append
        (Fake_Process.Exited (Claude_Asked ("Which branch?", "sess-1")));
      Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
      Assert (Runner.Run_Session (Recorded_Request).Succeeded, "it ends");
      Assert
        (Is_Command
           (Process.Requests (2),
            Harness_Commands.For_Harness (Harnesses.Claude).Resume
              (Prompt_Step, "sess-1", Told_By_Claude, May_Ask => True)),
         "the agent is told who answered: "
         & Arguments_Of (Process.Requests (2)));
      Assert
        (Transcript_Of (Registry)
         = Claude_Asked ("Which branch?", "sess-1") & LF
           & Line_By_Claude & Claude_Said ("Done"),
         "and the transcript's line has it: " & Transcript_Of (Registry));
   end An_Answer_Given_For_The_Person_Says_So;

   procedure A_Question_Nobody_Answers_Fails_As_Unanswered
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Person   : aliased Fake_Escalation;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
   begin
      Runner.Escalation := Person'Unchecked_Access;
      Process.Outcomes.Append
        (Fake_Process.Exited (Claude_Asked ("Which branch?", "sess-1")));
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Request_Of (Prompt_Step));
      begin
         Assert
           (not Got.Succeeded
            and then Got.Failure.Kind = Failures.Unanswered
            and then To_String (Got.Failure.Message)
                     = "nobody answered the question of step Develop "
                       & "within the wait limit",
            "it fails as unanswered: " & To_String (Got.Failure.Message));
      end;
      Assert (Natural (Process.Requests.Length) = 1, "no process follows");
   end A_Question_Nobody_Answers_Fails_As_Unanswered;

   procedure An_Attached_Turn_Is_Checked_As_The_Result
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Person   : aliased Fake_Escalation;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
      Step     : Resolved.Step := Prompt_Step;
   begin
      Step.Outcomes :=
        JSON.Parse (J ("{'Done':'All done.','Blocked':'Stuck.'}")).Item;
      Runner.Escalation := Person'Unchecked_Access;
      Person.Replies.Append
        (Final (J ("{'outcome':'Nope','summary':'s','data':{}}")));
      Person.Replies.Append
        (Final (J ("{'outcome':'Done','summary':'by hand','data':{}}")));
      Process.Outcomes.Append
        (Fake_Process.Exited (Claude_Asked ("Which branch?", "sess-1")));
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Request_Of (Step));
      begin
         Assert
           (Got.Succeeded
            and then To_String (Got.Result.Summary) = "by hand",
            "the valid turn is the result");
      end;
      Assert
        (Natural (Person.Refused.Length) = 1
         and then Has (Person.Refused (1), "the result was refused: ")
         and then Has (Person.Refused (1), "Nope"),
         "the turn that is not a result is reported");
      Assert (Person.Taken = 1, "the result taken is reported");
      Assert
        (Natural (Person.Asked.Length) = 2,
         "the wait went on after the refused turn");
      Assert
        (Natural (Process.Requests.Length) = 1, "and no further process ran");
   end An_Attached_Turn_Is_Checked_As_The_Result;

   procedure A_Question_Without_An_Escalation_Is_No_Result
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Got : constant Sessions.Session_Result :=
        Fails (Fake_Process.Exited (Claude_Asked ("Which branch?", "s")));
   begin
      Assert
        (not Got.Succeeded
         and then Got.Failure.Kind = Failures.Result_Contract_Failure,
         "a question is a contract failure when nobody answers");
   end A_Question_Without_An_Escalation_Is_No_Result;

   procedure Without_An_Escalation_The_Session_Is_Thrown_Away
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
      Prompt   : constant String :=
        Session_Support.Prompt_Of
          (Request_Of (Prompt_Step), Answering => Prompts.Nobody);
   begin
      Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Request_Of (Prompt_Step));
         pragma Unreferenced (Got);
      begin
         null;
      end;
      Assert
        (Is_Command
           (Process.Requests (1),
            Harness_Commands.For_Harness (Harnesses.Claude).Build
              (Prompt_Step, Prompt, Harness_Commands.Throwaway)),
         "the command is today's: " & Arguments_Of (Process.Requests (1)));
   end Without_An_Escalation_The_Session_Is_Thrown_Away;

   procedure The_Time_Limit_Starts_Over_With_An_Answer
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Slow_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Person   : aliased Fake_Escalation;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
      Asked    : Sessions.Session_Request := Request_Of (Prompt_Step);
   begin
      Runner.Escalation := Person'Unchecked_Access;
      --  Each process takes 5 seconds on the runner's clock, together the
      --  whole limit.
      Runner.Clock := Ticking'Access;
      Asked.Timeout_Seconds := 10;
      Process.Inner.Written.Append (Silence (1));
      Process.Inner.Written.Append (Silence (1));
      Process.Pause := 1.1;
      Person.Pause := 1.5;
      Person.Replies.Append (Answered ("use main"));
      Process.Inner.Outcomes.Append
        (Fake_Process.Exited (Claude_Asked ("Which branch?", "sess-1")));
      Process.Inner.Outcomes.Append
        (Fake_Process.Exited (Claude_Said ("Done")));
      declare
         Got : constant Sessions.Session_Result := Runner.Run_Session (Asked);
      begin
         Assert (Got.Succeeded, "the session goes on after the answer");
         Assert
           (Got.Usage.Elapsed_Seconds in 2 .. 3,
            "the usage has the time of both processes and not the wait:"
            & Natural'Image (Got.Usage.Elapsed_Seconds));
      end;
      Assert
        (Natural (Process.Inner.Requests.Length) = 2,
         "the process after the answer had the whole limit");
   end The_Time_Limit_Starts_Over_With_An_Answer;

   procedure A_Session_Without_A_Limit_Is_Not_Held_To_One
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
      Asked    : Sessions.Session_Request := Request_Of (Prompt_Step);
      Busy     : Synapse.Core.Text_Lists.Vector;
   begin
      Runner.Clock := Ticking'Access;
      Asked.Timeout_Seconds := 0;
      --  A line every 5 seconds for more than a day.
      for I in 1 .. 20_000 loop
         Busy.Append (To_Unbounded_String ("a line" & Character'Val (10)));
      end loop;
      Process.Written.Append (Busy);
      Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
      Assert (Runner.Run_Session (Asked).Succeeded, "the session succeeded");
   end A_Session_Without_A_Limit_Is_Not_Held_To_One;

   procedure Without_An_Answer_The_Time_Limit_Does_Not_Start_Over
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Person   : aliased Fake_Escalation;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
   begin
      Runner.Escalation := Person'Unchecked_Access;
      Person.Replies.Append (Answered ("use main"));
      Runner.Clock := Ticking'Access;
      Process.Written.Append (Silence (18));
      Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Request_Of (Prompt_Step));
      begin
         Assert
           (not Got.Succeeded
            and then Got.Failure.Kind = Failures.Execution_Error
            and then To_String (Got.Failure.Message)
                     = "timed out after 90 seconds",
            "it fails at its limit: " & To_String (Got.Failure.Message));
      end;
      Assert
        (Natural (Process.Requests.Length) = 1 and then Person.Asked.Is_Empty,
         "no process follows and nobody is asked");
   end Without_An_Answer_The_Time_Limit_Does_Not_Start_Over;

   ---------------------------------------------------------------------------
   --  A command that runs very long
   ---------------------------------------------------------------------------

   Claude_Runs : constant String :=
     J ("{'type':'assistant','message':{'content':[{'type':'tool_use',"
        & "'id':'t1','name':'Bash','input':{'command':'just test'}}]}}") & LF;

   Codex_Runs : constant String :=
     J ("{'type':'item.started','item':{'id':'i1',"
        & "'type':'command_execution','command':'just test'}}") & LF;

   --  Said and then 20 seconds of silence, the limit of Long_Request for a
   --  command, and More pieces of it.
   function Runs_Long
     (Said : String; More : Natural := 0) return Synapse.Core.Text_Lists.Vector
   is
      Result : Synapse.Core.Text_Lists.Vector := Silence (4 + More);
   begin
      Result.Prepend (To_Unbounded_String (Said));
      return Result;
   end Runs_Long;

   function Long_Request
     (Step : Resolved.Step := Prompt_Step) return Sessions.Session_Request
   is
      Result : Sessions.Session_Request := Recorded_Request (Step);
   begin
      Result.Timeout_Seconds := 0;
      Result.Idle_Seconds := 10;
      Result.Command_Seconds := 20;
      return Result;
   end Long_Request;

   procedure A_Command_That_Ends_First_Needs_No_Answer
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Person   : aliased Fake_Escalation;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
   begin
      Assert (Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Runner.Clock := Ticking'Access;
      Runner.Escalation := Person'Unchecked_Access;
      Runner.Home := To_Unbounded_String ("/home/me");
      Process.Written.Append (Runs_Long (Claude_Runs));
      Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
      Assert
        (Runner.Run_Session (Long_Request).Succeeded,
         "the session ends with its result");
      Assert
        (Natural (Person.Put_To.Length) = 1 and then Person.Withdrawn = 1
         and then Person.Asked.Is_Empty,
         "the person was asked without waiting, and it was withdrawn");
      declare
         Wait : constant Waits.Wait := Person.Put_To (1);
      begin
         Assert
           (Wait.Kind = Waits.Command
            and then To_String (Wait.Question) =
                     "The command ""just test"" has run for 0m20s. Wait "
                     & "longer, or stop it and tell the agent what to do "
                     & "instead?"
            and then To_String (Wait.Step) = "Develop"
            and then Wait.Visit = 1 and then Wait.Attempt = 1
            and then Wait.Harness = Harnesses.Claude
            and then Wait.Session.Found
            and then To_String (Wait.Home) = "/home/me"
            and then Length (Wait.Day) = 10,
            "with the question, the step and its session: "
            & To_String (Wait.Question));
      end;
   end A_Command_That_Ends_First_Needs_No_Answer;

   procedure A_Yes_Lets_A_Command_Go_On (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Person   : aliased Fake_Escalation;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
   begin
      Assert (Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Runner.Clock := Ticking'Access;
      Runner.Escalation := Person'Unchecked_Access;
      Person.Looks.Append
        (Escalations.Reply'(Kind => Escalations.Took, others => <>));
      Process.Written.Append (Runs_Long (Claude_Runs, More => 3));
      Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
      Assert
        (Runner.Run_Session (Long_Request).Succeeded,
         "the session ends with its result");
      Assert
        (Natural (Person.Put_To.Length) = 1 and then Person.Withdrawn = 0
         and then Natural (Process.Requests.Length) = 1,
         "asked once, in one process");
   end A_Yes_Lets_A_Command_Go_On;

   --  Runs a session of Harness whose command Said is stopped with the text
   --  "run one test", and checks that the session Session is continued with
   --  it. Any id will do when Session is empty.
   procedure Check_Text_Resumes
     (Harness : Harnesses.Harness_Kind; Said, Session, Result : String)
   is
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Person   : aliased Fake_Escalation;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
      Step     : constant Resolved.Step := Prompt_Step (Harness);
   begin
      Assert (Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Runner.Clock := Ticking'Access;
      Runner.Escalation := Person'Unchecked_Access;
      Person.Looks.Append (Answered ("run one test"));
      Process.Written.Append (Runs_Long (Said, More => 1));
      --  The first run is stopped, so it takes none of these.
      Process.Outcomes.Append (Fake_Process.Exited ("not reached"));
      Process.Outcomes.Append (Fake_Process.Exited (Result));
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Long_Request (Step));
      begin
         Assert
           (Got.Succeeded and then To_String (Got.Result.Outcome) = "Done",
            "the session ends with the result given after the text");
      end;
      Assert (Natural (Process.Requests.Length) = 2, "two processes ran");
      Assert
        (Is_Command
           (Process.Requests (2),
            Harness_Commands.For_Harness (Harness).Resume
              (Step,
               (if Session = ""
                then To_String (Person.Put_To (1).Session.Value)
                else Session),
               "run one test", May_Ask => True)),
         "the second continues the session with the text: "
         & Arguments_Of (Process.Requests (2)));
      Assert
        (Transcript_Of (Registry) = Said & Line_Of ("run one test") & Result,
         "the transcript has both, with the text between: "
         & Transcript_Of (Registry));
      Assert (Person.Withdrawn = 0, "nothing was withdrawn");
   end Check_Text_Resumes;

   procedure A_Text_Stops_A_Command_And_Resumes
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Check_Text_Resumes
        (Harnesses.Claude, Claude_Runs, "", Claude_Said ("Done"));
      Check_Text_Resumes
        (Harnesses.Codex,
         J ("{'type':'thread.started','thread_id':'t-9'}") & LF & Codex_Runs,
         "t-9", Codex_Said (Codex_Done, "t-9"));
   end A_Text_Stops_A_Command_And_Resumes;

   --  Runs a session whose command Said reaches its limit, with Reply from
   --  the person when Attended, and expects one process and this failure.
   procedure Check_Long_Failure
     (Harness  : Harnesses.Harness_Kind;
      Said     : String;
      Attended : Boolean;
      Reply    : Escalations.Reply;
      Kind     : Failures.Failure_Kind;
      Message  : String)
   is
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Person   : aliased Fake_Escalation;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
   begin
      Assert (Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Runner.Clock := Ticking'Access;
      if Attended then
         Runner.Escalation := Person'Unchecked_Access;
      end if;
      Person.Looks.Append (Reply);
      Process.Written.Append (Runs_Long (Said, More => 1));
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Long_Request (Prompt_Step (Harness)));
      begin
         Assert
           (not Got.Succeeded and then Got.Failure.Kind = Kind
            and then To_String (Got.Failure.Message) = Message,
            "expected " & Message & ": " & To_String (Got.Failure.Message));
         Assert (Got.Transcript.Found, "its transcript was kept");
      end;
      Assert (Natural (Process.Requests.Length) = 1, "no process follows");
      Assert
        (Natural (Person.Put_To.Length) = (if Attended then 1 else 0),
         "asked:" & Person.Put_To.Length'Image);
   end Check_Long_Failure;

   Ran_Too_Long : constant String :=
     "stopped because the command ""just test"" ran for more than 20 seconds";

   procedure A_Text_Without_A_Session_Fails (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Long_Failure
        (Harnesses.Codex, Codex_Runs, True, Answered ("run one test"),
         Failures.Execution_Error, Ran_Too_Long);
   end A_Text_Without_A_Session_Fails;

   procedure An_Unattended_Command_Is_Stopped (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Long_Failure
        (Harnesses.Claude, Claude_Runs, False,
         (Kind => Escalations.Not_Yet, others => <>),
         Failures.Execution_Error, Ran_Too_Long);
   end An_Unattended_Command_Is_Stopped;

   procedure A_Command_Nobody_Answers_For_Is_Unanswered
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Check_Long_Failure
        (Harnesses.Claude, Claude_Runs, True,
         (Kind => Escalations.Unanswered, others => <>),
         Failures.Unanswered,
         "nobody answered the question of step Develop within the wait "
         & "limit");
   end A_Command_Nobody_Answers_For_Is_Unanswered;

   --  Runs a session of Step that gives a result, then the request that
   --  continues it with instructions, and checks the second process resumes
   --  the session named Session (the drawn one, when empty).
   procedure Check_Instructions_Resume
     (Step : Resolved.Step; First, Second, Session : String)
   is
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Person   : aliased Fake_Escalation;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
      Asked    : Sessions.Session_Request := Recorded_Request (Step);
      Name     : constant String := Harnesses.Name_Of (Step.Harness);
   begin
      Runner.Escalation := Person'Unchecked_Access;
      Assert (Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Process.Outcomes.Append (Fake_Process.Exited (First));
      Process.Outcomes.Append (Fake_Process.Exited (Second));
      Assert (Runner.Run_Session (Asked).Succeeded, Name & ": the first");
      Asked.Instructions :=
        Synapse.Core.Optional_Text.Of_Value
          (To_Unbounded_String ("also add tests"));
      Assert (Runner.Run_Session (Asked).Succeeded, Name & ": the second");
      declare
         Ran  : constant Session_Process.Process_Request :=
           Process.Requests (2);
         Args : constant String := Arguments_Of (Process.Requests (1));
         Id   : constant String :=
           (if Session /= "" then Session
            else Args
                   (Ada.Strings.Fixed.Index (Args, "--session-id ") + 13
                    .. Ada.Strings.Fixed.Index (Args, "--session-id ") + 48));
      begin
         Assert
           (Is_Command
              (Ran,
               Harness_Commands.For_Harness (Step.Harness).Resume
                 (Step, Id, "also add tests", May_Ask => True)),
            Name & ": the instructions resume the session " & Id & ": "
            & Arguments_Of (Ran));
         Assert
           (Ran.Append_Output, Name & ": into the same transcript");
         Assert
           (Has (Transcript_Of (Registry), Line_Of ("also add tests")),
            Name & ": which has the instructions as an answer line");
      end;
   end Check_Instructions_Resume;

   procedure Instructions_After_A_Result_Resume_The_Session
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Check_Instructions_Resume
        (Prompt_Step (Harnesses.Claude), Claude_Said ("Done"),
         Claude_Said ("Done"), "");
      Check_Instructions_Resume
        (Prompt_Step (Harnesses.Codex), Codex_Said (Codex_Done, "t-1"),
         Codex_Said (Codex_Done, "t-1"), "t-1");
      Check_Instructions_Resume
        (Prompt_Step (Harnesses.Opencode), Opencode_Said (Codex_Done, "ses_1"),
         Opencode_Said (Codex_Done, "ses_1"), "ses_1");
   end Instructions_After_A_Result_Resume_The_Session;

   --  What the last program of a continued run waited for, in the first
   --  attempt of Develop's first visit.
   function Recorded_Wait
     (Kind : Waits.Wait_Kind := Waits.Question) return Waits.Wait
   is (Kind     => Kind,
       Step     => To_Unbounded_String ("Develop"),
       Visit    => 1,
       Attempt  => 1,
       Question => To_Unbounded_String ("Which branch?"),
       Harness  => Harnesses.Claude,
       Session  =>
         Synapse.Core.Optional_Text.Of_Value (To_Unbounded_String ("sess-1")),
       Day      => To_Unbounded_String ("2026/12/16"),
       others   => <>);

   --  The transcript the record has of that session.
   Recorded_Transcript : constant String := "asked" & LF;

   procedure Add_Transcript (Files : in out Fake_Files.Fake_Files) is
   begin
      Files.Add_File
        ("memory:exec-1/transcripts/1-Develop-1.jsonl", Recorded_Transcript);
   end Add_Transcript;

   procedure A_Pending_Question_Is_Asked_Again (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Person   : aliased Fake_Escalation;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
   begin
      Runner.Escalation := Person'Unchecked_Access;
      Assert (Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Add_Transcript (Files);
      Person.Replies.Append (Answered ("use main"));
      Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
      Runner.Go_On_With ("exec-1", Recorded_Wait);
      Assert
        (Runner.Run_Session (Recorded_Request).Succeeded,
         "it ends with the result given after the answer");
      Assert
        (Natural (Person.Asked.Length) = 1
         and then Person.Asked (1).Kind = Waits.Question
         and then To_String (Person.Asked (1).Question) = "Which branch?"
         and then To_String (Person.Asked (1).Session.Value) = "sess-1"
         and then To_String (Person.Asked (1).Day) = "2026/12/16",
         "the same is asked, with the recorded session");
      Assert
        (Natural (Process.Requests.Length) = 1
         and then Is_Command
                    (Process.Requests (1),
                     Harness_Commands.For_Harness (Harnesses.Claude).Resume
                       (Prompt_Step, "sess-1", "use main",
                        May_Ask => True)),
         "the one process resumes it with the answer");
      Assert
        (Process.Requests (1).Append_Output
         and then Transcript_Of (Registry)
                  = Recorded_Transcript & Line_Of ("use main")
                    & Claude_Said ("Done"),
         "and its transcript goes on: " & Transcript_Of (Registry));

      Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
      Assert (Runner.Run_Session (Recorded_Request).Succeeded, "another");
      Assert
        (Natural (Person.Asked.Length) = 1, "only the first session asks it");
   end A_Pending_Question_Is_Asked_Again;

   procedure A_Pending_Question_Can_End_The_Session
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      --  Runs the session whose question gets Reply, which starts no process.
      function Ended (Reply : Escalations.Reply)
         return Sessions.Session_Result
      is
         Process  : aliased Fake_Process.Fake_Process;
         Files    : aliased Fake_Files.Fake_Files;
         Registry : aliased Fake_Registry.Fake_Registry;
         Person   : aliased Fake_Escalation;
         Runner   : Process_Runner
           (Process'Access, Files'Access, Registry'Access);
      begin
         Runner.Escalation := Person'Unchecked_Access;
         Person.Replies.Append (Reply);
         Runner.Go_On_With ("exec-1", Recorded_Wait);
         return Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Recorded_Request)
         do
            Assert (Process.Requests.Is_Empty, "no process ran");
            Assert
              (Got.Transcript.Found
               and then To_String (Got.Transcript.Value)
                        = "memory:exec-1/transcripts/1-Develop-1.jsonl",
               "its transcript is the recorded one");
         end return;
      end Ended;

      Nobody   : constant Sessions.Session_Result :=
        Ended ((Kind => Escalations.Unanswered, others => <>));
      Attached : constant Sessions.Session_Result :=
        Ended (Final (J ("{'outcome':'Done','summary':'s','data':{}}")));
   begin
      Assert
        (not Nobody.Succeeded
         and then Nobody.Failure.Kind = Failures.Unanswered,
         "a wait nobody answers fails it as unanswered");
      Assert
        (Attached.Succeeded
         and then To_String (Attached.Result.Outcome) = "Done",
         "a turn ended in an attached terminal is its result");
   end A_Pending_Question_Can_End_The_Session;

   procedure A_Pending_Question_Is_Only_For_Its_Attempt
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Person   : aliased Fake_Escalation;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
      Asked    : Sessions.Session_Request := Recorded_Request;
   begin
      Runner.Escalation := Person'Unchecked_Access;
      Assert (Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
      Runner.Go_On_With ("exec-1", Recorded_Wait);
      Asked.Attempt := 2;
      Assert (Runner.Run_Session (Asked).Succeeded, "another attempt runs");
      Assert
        (Person.Asked.Is_Empty
         and then Has
                    (Arguments_Of (Process.Requests (1)), "--session-id "),
         "in a session of its own, and nothing is asked");
   end A_Pending_Question_Is_Only_For_Its_Attempt;

   procedure Instructions_Resume_The_Session_Of_A_Pending_Edge
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Person   : aliased Fake_Escalation;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
      Asked    : Sessions.Session_Request := Recorded_Request;
   begin
      Runner.Escalation := Person'Unchecked_Access;
      Assert (Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Add_Transcript (Files);
      Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
      Runner.Go_On_With ("exec-1", Recorded_Wait (Waits.Edge));
      Assert (not Runner.Pending.Found, "an edge is no question of a session");
      Asked.Instructions :=
        Synapse.Core.Optional_Text.Of_Value
          (To_Unbounded_String ("also add tests"));
      Assert (Runner.Run_Session (Asked).Succeeded, "the step goes on");
      Assert
        (Person.Asked.Is_Empty
         and then Is_Command
                    (Process.Requests (1),
                     Harness_Commands.For_Harness (Harnesses.Claude).Resume
                       (Prompt_Step, "sess-1", "also add tests",
                        May_Ask => True))
         and then Has
                    (Transcript_Of (Registry),
                     Recorded_Transcript & Line_Of ("also add tests")),
         "in the recorded session and its transcript");
   end Instructions_Resume_The_Session_Of_A_Pending_Edge;

   --  Runs a session of Step whose quota is used up, then the request that
   --  goes on after it, twice, in a run a person can answer or in one that
   --  only keeps its sessions. Limit is what the harness prints then, in the
   --  session named Session (the drawn one, when empty).
   procedure Check_Quota_Resumes
     (Step : Resolved.Step; Limit, Last, Session : String; Asks : Boolean)
   is
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Person   : aliased Fake_Escalation;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
      Asked    : Sessions.Session_Request := Recorded_Request (Step);
      Label    : constant String :=
        Harnesses.Name_Of (Step.Harness) & (if Asks then "" else ", kept");
   begin
      if Asks then
         Runner.Escalation := Person'Unchecked_Access;
      else
         Runner.Keeps_Sessions := True;
      end if;
      Assert (Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Process.Outcomes.Append (Fake_Process.Exited (Limit, 1));
      Process.Outcomes.Append (Fake_Process.Exited (Limit, 1));
      Process.Outcomes.Append (Fake_Process.Exited (Last));
      declare
         First : constant Sessions.Session_Result :=
           Runner.Run_Session (Asked);
      begin
         Assert
           (not First.Succeeded
            and then First.Failure.Kind = Failures.Quota_Exhausted,
            Label & ": the quota is used up");
      end;
      --  The message is not the instructions the session was given before.
      Asked.Instructions :=
        Synapse.Core.Optional_Text.Of_Value
          (To_Unbounded_String ("also add tests"));
      Asked.After_Quota := True;
      Assert (not Runner.Run_Session (Asked).Succeeded, Label & ": still");
      Assert (Runner.Run_Session (Asked).Succeeded, Label & ": it goes on");
      declare
         Args : constant String := Arguments_Of (Process.Requests (1));
         Id   : constant String :=
           (if Session /= "" then Session
            else Args
                   (Ada.Strings.Fixed.Index (Args, "--session-id ") + 13
                    .. Ada.Strings.Fixed.Index (Args, "--session-id ") + 48));
      begin
         for I in 2 .. 3 loop
            Assert
              (Is_Command
                 (Process.Requests (I),
                  Harness_Commands.For_Harness (Step.Harness).Resume
                    (Step, Id, Quota_Message, May_Ask => Asks)),
               Label & ": the session " & Id & " is resumed: "
               & Arguments_Of (Process.Requests (I)));
         end loop;
         Assert
           (Transcript_Of (Registry)
            = Limit & (if Limit (Limit'Last) = LF then "" else [1 => LF])
              & Run_Line_Of (Quota_Message)
              & Limit & (if Limit (Limit'Last) = LF then "" else [1 => LF])
              & Run_Line_Of (Quota_Message) & Last,
            Label & ": one transcript: " & Transcript_Of (Registry));
      end;
   end Check_Quota_Resumes;

   Claude_Limit : constant String :=
     J ("{'type':'result','is_error':true,"
        & "'result':'You have hit your limit. resets 3pm'}");

   procedure After_A_Quota_The_Session_Is_Resumed
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      for Asks in Boolean loop
         Check_Quota_Resumes
           (Prompt_Step (Harnesses.Claude), Claude_Limit,
            Claude_Said ("Done"), "", Asks);
         Check_Quota_Resumes
           (Prompt_Step (Harnesses.Codex),
            J ("{'type':'thread.started','thread_id':'t-1'}") & LF
            & J ("{'type':'turn.failed','error':{'message':"
                 & "'You have hit your usage limit.'}}") & LF,
            Codex_Said (Codex_Done, "t-1"), "t-1", Asks);
      end loop;
   end After_A_Quota_The_Session_Is_Resumed;

   procedure An_Answer_After_A_Quota_Is_The_Persons
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Process  : aliased Fake_Process.Fake_Process;
      Files    : aliased Fake_Files.Fake_Files;
      Registry : aliased Fake_Registry.Fake_Registry;
      Person   : aliased Fake_Escalation;
      Runner   : Process_Runner
        (Process'Access, Files'Access, Registry'Access);
      Asked    : Sessions.Session_Request :=
        Recorded_Request (Prompt_Step (Harnesses.Codex));
      Limit    : constant String :=
        J ("{'type':'thread.started','thread_id':'t-1'}") & LF
        & J ("{'type':'turn.failed','error':{'message':"
             & "'You have hit your usage limit.'}}") & LF;
   begin
      Runner.Escalation := Person'Unchecked_Access;
      Assert (Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Process.Outcomes.Append (Fake_Process.Exited (Limit, 1));
      Process.Outcomes.Append
        (Fake_Process.Exited (Codex_Said (Codex_Question, "t-1")));
      Process.Outcomes.Append
        (Fake_Process.Exited (Codex_Said (Codex_Done, "t-1")));
      Person.Replies.Append (Answered ("use main"));
      Assert (not Runner.Run_Session (Asked).Succeeded, "the quota");
      Asked.After_Quota := True;
      Assert (Runner.Run_Session (Asked).Succeeded, "it goes on");
      Assert
        (Transcript_Of (Registry)
         = Limit & Run_Line_Of (Quota_Message)
           & Codex_Said (Codex_Question, "t-1") & Line_Of ("use main")
           & Codex_Said (Codex_Done, "t-1"),
         "the run's message, then the person's: " & Transcript_Of (Registry));
   end An_Answer_After_A_Quota_Is_The_Persons;

   procedure After_A_Quota_Without_A_Session_A_New_One_Starts
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      --  Runs the session whose quota is used up for First, and then Second.
      procedure Check
        (First, Second : Sessions.Session_Request; Keeps : Boolean)
      is
         Process  : aliased Fake_Process.Fake_Process;
         Files    : aliased Fake_Files.Fake_Files;
         Registry : aliased Fake_Registry.Fake_Registry;
         Runner   : Process_Runner
           (Process'Access, Files'Access, Registry'Access);
      begin
         Runner.Keeps_Sessions := Keeps;
         Process.Outcomes.Append (Fake_Process.Exited (Claude_Limit, 1));
         Process.Outcomes.Append (Fake_Process.Exited (Claude_Said ("Done")));
         Assert
           (not Runner.Run_Session (First).Succeeded
            and then Runner.Run_Session (Second).Succeeded,
            "the quota, then a result");
         Assert
           (Has (To_String (Process.Requests (2).Standard_Input),
                 "Implement the feature.")
            and then not Has
                           (Arguments_Of (Process.Requests (2)), "--resume"),
            "the step's prompt starts a new session");
      end Check;

      Request : constant Sessions.Session_Request := Request_Of (Prompt_Step);
      After   : Sessions.Session_Request := Request;
      Another : Sessions.Session_Request := Request;
   begin
      After.After_Quota := True;
      Another.Attempt := 2;
      Check (Request, After, Keeps => False);
      Check (Another, After, Keeps => True);
   end After_A_Quota_Without_A_Session_A_New_One_Starts;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Process_Runners");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Session_Is_Run_As_A_Process_Of_The_Harness'Access,
         "A session is run as a process of the harness");
      Register_Routine
        (T, A_Sessions_Output_Is_Kept_As_Its_Transcript'Access,
         "A session's output is kept as its transcript");
      Register_Routine
        (T, A_Session_That_Fails_Keeps_Its_Transcript_Too'Access,
         "A session that fails keeps its transcript too");
      Register_Routine
        (T, Nothing_Is_Kept_Without_A_Record_To_Keep_It_In'Access,
         "Nothing is kept without a record to keep it in");
      Register_Routine
        (T, A_Prompt_Definition_Is_Sent_As_Its_Text'Access,
         "A step whose prompt came from a Prompt definition is sent that "
         & "text");
      Register_Routine
        (T, A_Harness_That_Is_Not_Installed_Is_An_Execution_Error'Access,
         "A harness that is not installed is an execution error");
      Register_Routine
        (T, A_Session_Past_Its_Limit_Fails_And_Says_How_Long'Access,
         "A session past its limit fails and says how long");
      Register_Routine
        (T, A_Silent_Session_Fails_And_Says_Its_Last_Action'Access,
         "A silent session fails and says its last action");
      Register_Routine
        (T, A_Quota_Is_Reported_As_One_With_When_It_Resets'Access,
         "A quota is reported as one, with when it resets");
      Register_Routine
        (T, An_Answer_That_Is_Not_A_Result_Is_A_Contract_Failure'Access,
         "An answer that is not a result is a contract failure");
      Register_Routine
        (T, A_Result_Wrapped_In_A_Code_Fence_Is_Accepted'Access,
         "A result wrapped in a code fence is accepted");
      Register_Routine
        (T, A_Failed_Session_With_An_Effort_Names_The_Effort'Access,
         "a failed session of a step with an effort names the effort");
      Register_Routine
        (T, A_Failed_Session_Without_An_Effort_Is_As_Before'Access,
         "a failed session of a step without an effort is reported as "
         & "before");
      Register_Routine
        (T, An_Answered_Question_Continues_The_Claude_Session'Access,
         "An answered question continues the Claude session");
      Register_Routine
        (T, An_Answered_Question_Continues_The_Codex_Thread'Access,
         "An answered question continues the Codex thread");
      Register_Routine
        (T, An_Answer_Given_For_The_Person_Says_So'Access,
         "An answer given for the person says so");
      Register_Routine
        (T, A_Question_Nobody_Answers_Fails_As_Unanswered'Access,
         "A question nobody answers fails as unanswered");
      Register_Routine
        (T, An_Attached_Turn_Is_Checked_As_The_Result'Access,
         "An attached turn is checked as the result");
      Register_Routine
        (T, A_Question_Without_An_Escalation_Is_No_Result'Access,
         "A question without an escalation is no result");
      Register_Routine
        (T, Without_An_Escalation_The_Session_Is_Thrown_Away'Access,
         "Without an escalation the session is thrown away");
      Register_Routine
        (T, The_Time_Limit_Starts_Over_With_An_Answer'Access,
         "The time limit starts over with an answer");
      Register_Routine
        (T, A_Session_Without_A_Limit_Is_Not_Held_To_One'Access,
         "A session without a limit is not held to one");
      Register_Routine
        (T, Without_An_Answer_The_Time_Limit_Does_Not_Start_Over'Access,
         "Without an answer the time limit does not start over");
      Register_Routine
        (T, A_Command_That_Ends_First_Needs_No_Answer'Access,
         "A long command is asked about, and not any more when it ends");
      Register_Routine
        (T, A_Yes_Lets_A_Command_Go_On'Access,
         "A yes lets a long command go on");
      Register_Routine
        (T, A_Text_Stops_A_Command_And_Resumes'Access,
         "A text stops a long command and continues the session");
      Register_Routine
        (T, A_Text_Without_A_Session_Fails'Access,
         "A text for a session without an id fails it");
      Register_Routine
        (T, An_Unattended_Command_Is_Stopped'Access,
         "A long command nobody is asked about is stopped");
      Register_Routine
        (T, A_Command_Nobody_Answers_For_Is_Unanswered'Access,
         "A question about a command nobody answers fails as unanswered");
      Register_Routine
        (T, Instructions_After_A_Result_Resume_The_Session'Access,
         "Instructions after a result resume the session");
      Register_Routine
        (T, A_Pending_Question_Is_Asked_Again'Access,
         "A pending question is asked again");
      Register_Routine
        (T, A_Pending_Question_Can_End_The_Session'Access,
         "A pending question can end the session");
      Register_Routine
        (T, A_Pending_Question_Is_Only_For_Its_Attempt'Access,
         "A pending question is only for its attempt");
      Register_Routine
        (T, Instructions_Resume_The_Session_Of_A_Pending_Edge'Access,
         "Instructions resume the session of a pending edge");
      Register_Routine
        (T, After_A_Quota_The_Session_Is_Resumed'Access,
         "After a quota the session is resumed");
      Register_Routine
        (T, An_Answer_After_A_Quota_Is_The_Persons'Access,
         "An answer after a quota is the person's");
      Register_Routine
        (T, After_A_Quota_Without_A_Session_A_New_One_Starts'Access,
         "After a quota without a session a new one starts");
   end Register_Tests;

end Synapse.Pipeline.Process_Runners.Tests;
