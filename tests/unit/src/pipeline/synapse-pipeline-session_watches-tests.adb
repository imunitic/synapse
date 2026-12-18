with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Fake_Files;
with Synapse.Pipeline.Fake_Process_Times;

package body Synapse.Pipeline.Session_Watches.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Ada.Calendar.Time;
   use type Escalations.Reply_Kind;
   use type Session_Process.Verdict;
   use type Waits.Wait_Kind;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := ASCII.LF;

   Minute : constant := 60;
   Hour   : constant := 60 * Minute;

   --  The fake clock, which only Pass moves.
   Start : constant Ada.Calendar.Time := Ada.Calendar.Time_Of (2026, 12, 17);
   Now   : Ada.Calendar.Time := Start;

   function Fake_Clock return Ada.Calendar.Time
   is (Now);

   package Wait_Vectors is new Ada.Containers.Vectors
     (Positive, Waits.Wait, Waits."=");

   --  A person who has said Next, which each look at the reply gives once.
   type Fake_Person is limited new Escalations.Escalation with record
      Asked     : Wait_Vectors.Vector;
      Withdrawn : Natural := 0;
      Next      : Escalations.Reply := (Kind   => Escalations.Not_Yet,
                                        others => <>);
   end record;

   overriding
   function Ask
     (E : in out Fake_Person; Wait : Waits.Wait) return Escalations.Reply
   is (raise Program_Error with "a watch does not wait for an answer");

   overriding
   procedure Put (E : in out Fake_Person; Wait : Waits.Wait);

   overriding
   function Reply_So_Far (E : in out Fake_Person) return Escalations.Reply;

   overriding
   procedure Withdraw (E : in out Fake_Person);

   overriding
   procedure Not_A_Result (E : in out Fake_Person; Reason : String) is null;

   overriding
   procedure Result_Taken (E : in out Fake_Person) is null;

   overriding
   procedure Put (E : in out Fake_Person; Wait : Waits.Wait) is
   begin
      E.Asked.Append (Wait);
   end Put;

   overriding
   function Reply_So_Far (E : in out Fake_Person) return Escalations.Reply is
      Said : constant Escalations.Reply := E.Next;
   begin
      E.Next := (Kind => Escalations.Not_Yet, others => <>);
      return Said;
   end Reply_So_Far;

   overriding
   procedure Withdraw (E : in out Fake_Person) is
   begin
      E.Withdrawn := E.Withdrawn + 1;
   end Withdraw;

   --  How often Person was asked and how often that was withdrawn.
   procedure Expect_Asked
     (Person : Fake_Person; Times, Withdrawn : Natural; What : String) is
   begin
      Assert
        (Natural (Person.Asked.Length) = Times
         and then Person.Withdrawn = Withdrawn,
         What & ": asked" & Person.Asked.Length'Image & ", withdrawn"
         & Person.Withdrawn'Image);
   end Expect_Asked;

   --  A watch with the limits a session has when nothing is set.
   function Watch_Of
     (Harness : Harnesses.Harness_Kind := Harnesses.Claude;
      Timeout : Natural := 0;
      Person  : access Escalations.Escalation'Class := null)
      return Session_Watch
   is (Watching
         (Harness         => Harness,
          Idle_Seconds    => 15 * Minute,
          Command_Seconds => 2 * Hour,
          Timeout_Seconds => Timeout,
          Clock           => Fake_Clock'Access,
          Escalation      => Person,
          About           =>
            (Step => To_Unbounded_String ("Build"), others => <>)));

   --  Lets Seconds pass, with a look every 5 of them, and the output Written
   --  at the first. Whether the watch let the process go on all the time.
   function Goes_On
     (W : in out Session_Watch; Seconds : Positive; Written : String := "")
      return Boolean is
   begin
      for I in 1 .. Seconds / 5 loop
         Now := Now + 5.0;
         if W.Look (1, (if I = 1 then Written else "")) = Session_Process.Stop
         then
            return False;
         end if;
      end loop;
      return True;
   end Goes_On;

   procedure Expect_Stopped
     (W : in out Session_Watch; Message : String; Transcript : String := "")
   is
   begin
      Assert
        (not Goes_On (W, 5), "it is stopped when the limit is reached");
      Assert
        (W.Why_Stopped (Transcript) = Message,
         "the message: " & W.Why_Stopped (Transcript));
   end Expect_Stopped;

   function Claude_Uses (Id, Tool, Input : String) return String
   is ("{""type"":""assistant"",""message"":{""content"":[{""type"":"
       & """tool_use"",""id"":""" & Id & """,""name"":""" & Tool
       & """,""input"":" & Input & "}]}}" & LF);

   function Claude_Result (Id : String) return String
   is ("{""type"":""user"",""message"":{""content"":[{""tool_use_id"":"""
       & Id & """,""type"":""tool_result"",""content"":""ok""}]}}" & LF);

   Claude_Heartbeat : constant String :=
     "{""type"":""tool_progress"",""tool_name"":""Bash"",""heartbeat"":true}"
     & LF;

   Claude_Edits : constant String :=
     Claude_Uses ("toolu_01", "Edit", "{""file_path"":""a.adb""}");

   Claude_Runs : constant String :=
     Claude_Uses ("toolu_02", "Bash", "{""command"":""just test""}");

   procedure Silence_Without_A_Command (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W    : Session_Watch := Watch_Of;
      Said : constant String := Claude_Edits & Claude_Result ("toolu_01");
   begin
      Assert (Goes_On (W, 5, Said), "output");
      Assert (Goes_On (W, 15 * Minute - 5), "just under 15 minutes");
      Assert (W.Why_Stopped (Said) = "", "there is no reason yet");
      Expect_Stopped
        (W,
         "stopped after 15 minutes without output and without a running "
         & "command; last action: editing a.adb",
         Said);
   end Silence_Without_A_Command;

   procedure Silence_From_The_Start (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : Session_Watch := Watch_Of;
   begin
      Assert (Goes_On (W, 15 * Minute - 5), "just under 15 minutes");
      Expect_Stopped
        (W,
         "stopped after 15 minutes without output and without a running "
         & "command");
   end Silence_From_The_Start;

   procedure Silence_With_A_Command (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : Session_Watch := Watch_Of;
   begin
      Assert (Goes_On (W, 5, Claude_Runs), "a command begins");
      Assert (Goes_On (W, 2 * Hour - 5), "just under 2 hours");
      Expect_Stopped
        (W,
         "stopped because the command ""just test"" ran for more than "
         & "2 hours",
         Claude_Runs);
   end Silence_With_A_Command;

   procedure Silence_With_Another_Call (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : Session_Watch := Watch_Of;
   begin
      Assert
        (Goes_On (W, 5, Claude_Uses ("toolu_03", "Agent", "{}")),
         "a subagent begins");
      Assert (Goes_On (W, 2 * Hour - 5), "just under 2 hours");
      Expect_Stopped
        (W,
         "stopped after 2 hours without output while a call had no result: "
         & "Agent");
   end Silence_With_Another_Call;

   procedure Output_Starts_The_Silence_Over (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : Session_Watch := Watch_Of;
   begin
      Assert (Goes_On (W, 14 * Minute), "14 minutes of silence");
      Assert (Goes_On (W, 14 * Minute, "a line" & LF), "14 after a line");
      Assert (Goes_On (W, Hour, Claude_Runs), "an hour of a command");
      Assert
        (Goes_On (W, 14 * Minute, Claude_Result ("toolu_02")),
         "14 minutes after its end");
      Assert
        (not Goes_On (W, 2 * Minute),
         "the limit without a command holds again after the command");
   end Output_Starts_The_Silence_Over;

   procedure A_Heartbeat_Is_Silence (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : Session_Watch := Watch_Of;
   begin
      Assert (Goes_On (W, 5, Claude_Runs), "a command begins");
      for I in 1 .. 2 * Hour / 30 - 1 loop
         Assert (Goes_On (W, 30, Claude_Heartbeat), "a heartbeat");
      end loop;
      Assert
        (not Goes_On (W, 30, Claude_Heartbeat),
         "the heartbeats did not start the silence over");
   end A_Heartbeat_Is_Silence;

   procedure A_Gap_Counts_For_Little (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : Session_Watch := Watch_Of (Timeout => 15 * Minute);
   begin
      Assert (Goes_On (W, 14 * Minute), "14 minutes of silence");
      Now := Now + Duration (Hour);
      Assert
        (W.Look (1, "") = Session_Process.Go_On,
         "an hour between two looks is at most 5 seconds");
      Now := Now - Duration (Hour);
      Assert
        (W.Look (1, "") = Session_Process.Go_On,
         "a clock that was set back adds nothing");
      Assert (Goes_On (W, 50), "5 seconds are left");
      Assert (not Goes_On (W, 5), "and then the limit is reached");
   end A_Gap_Counts_For_Little;

   procedure Opencode_Has_The_Command_Limit (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W    : Session_Watch := Watch_Of (Harnesses.Opencode);
      Said : constant String :=
        "{""type"":""tool_use"",""part"":{""tool"":""bash"",""state"":{"
        & """status"":""completed"",""input"":{""command"":""ls""}}}}" & LF;
   begin
      Assert (Goes_On (W, 5, Said), "a command and its result");
      Assert (Goes_On (W, 2 * Hour - 5), "just under 2 hours");
      Expect_Stopped
        (W, "stopped after 2 hours without output; last action: running ls",
         Said);
   end Opencode_Has_The_Command_Limit;

   procedure A_Timeout_Without_Silence (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : Session_Watch := Watch_Of (Timeout => 90);
   begin
      for I in 1 .. 17 loop
         Assert (Goes_On (W, 5, "a line" & LF), "a line every 5 seconds");
      end loop;
      Assert (not Goes_On (W, 5, "a line" & LF), "90 seconds are over");
      Assert
        (W.Why_Stopped ("") = "timed out after 90 seconds",
         "the message: " & W.Why_Stopped (""));
   end A_Timeout_Without_Silence;

   procedure A_Timeout_And_Silence (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      declare
         W : Session_Watch := Watch_Of (Timeout => Hour);
      begin
         Assert (Goes_On (W, 15 * Minute - 5), "just under 15 minutes");
         Expect_Stopped
           (W,
            "stopped after 15 minutes without output and without a running "
            & "command");
      end;
      declare
         W : Session_Watch := Watch_Of (Timeout => Hour);
      begin
         Assert (Goes_On (W, Hour - 5, Claude_Runs), "just under an hour");
         Expect_Stopped (W, "timed out after 3600 seconds", Claude_Runs);
      end;
   end A_Timeout_And_Silence;

   procedure Limits_In_Words (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      function Said (Idle : Positive) return String is
         W : Session_Watch :=
           Watching
             (Harnesses.Claude, Idle, 2 * Hour, 0, Fake_Clock'Access);
      begin
         Assert (not Goes_On (W, Idle + 5), "it is stopped");
         return W.Why_Stopped ("");
      end Said;

      Rest : constant String :=
        " without output and without a running command";
   begin
      Assert (Said (1) = "stopped after 1 second" & Rest, "a second");
      Assert (Said (90) = "stopped after 90 seconds" & Rest, "seconds");
      Assert (Said (60) = "stopped after 1 minute" & Rest, "a minute");
      Assert (Said (5_400) = "stopped after 90 minutes" & Rest, "minutes");
      Assert (Said (3_600) = "stopped after 1 hour" & Rest, "an hour");
   end Limits_In_Words;

   procedure A_Long_Command_Is_A_Question (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Person : aliased Fake_Person;
      W      : Session_Watch := Watch_Of (Person => Person'Unchecked_Access);
   begin
      Assert (Goes_On (W, 5, Claude_Runs), "a command begins");
      Assert (Goes_On (W, 2 * Hour - 5), "just under 2 hours");
      Expect_Asked (Person, 0, 0, "before the limit");
      Assert (Goes_On (W, 3 * Hour), "it goes on past the limit");
      Expect_Asked (Person, 1, 0, "3 hours past the limit");
      Assert
        (Person.Asked (1).Kind = Waits.Command
         and then To_String (Person.Asked (1).Step) = "Build"
         and then To_String (Person.Asked (1).Question) =
                  "The command ""just test"" has run for 2h00m. Wait longer, "
                  & "or stop it and tell the agent what to do instead?",
         "the question: " & To_String (Person.Asked (1).Question));
      Assert (Goes_On (W, 5, Claude_Result ("toolu_02")), "the command ends");
      Expect_Asked (Person, 1, 1, "after a new line");
      Assert (not Goes_On (W, 15 * Minute), "the idle limit holds again");
      W.Finish;
      Expect_Asked (Person, 1, 1, "nothing is left to withdraw");
      Assert
        (W.Reply_Of.Kind = Escalations.Not_Yet, "the person stopped nothing");
   end A_Long_Command_Is_A_Question;

   procedure A_Heartbeat_Withdraws_Nothing (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Person : aliased Fake_Person;
      W      : Session_Watch := Watch_Of (Person => Person'Unchecked_Access);
   begin
      Assert (Goes_On (W, 5, Claude_Runs), "a command begins");
      Assert (Goes_On (W, 2 * Hour), "2 hours");
      Assert (Goes_On (W, 30, Claude_Heartbeat), "a heartbeat");
      Expect_Asked (Person, 1, 0, "the question is still open");
      W.Finish;
      Expect_Asked (Person, 1, 1, "the end of the process withdraws it");
   end A_Heartbeat_Withdraws_Nothing;

   procedure A_Take_Waits_Longer (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Person : aliased Fake_Person;
      W      : Session_Watch :=
        Watch_Of
          (Timeout => 3 * Hour, Person => Person'Unchecked_Access);
   begin
      Assert (Goes_On (W, 5, Claude_Runs), "a command begins");
      Assert (Goes_On (W, 2 * Hour), "2 hours");
      Expect_Asked (Person, 1, 0, "at the limit");
      Person.Next := (Kind => Escalations.Took, others => <>);
      Assert
        (Goes_On (W, 2 * Hour),
         "it goes on past the time limit, which started over");
      Expect_Asked (Person, 1, 0, "before another 2 hours");
      Assert (Goes_On (W, 5), "2 hours after the yes");
      Expect_Asked (Person, 2, 0, "after another 2 hours");
      Assert
        (Index (Person.Asked (2).Question, "has run for 4h00m.") > 0,
         "it says how long in all: " & To_String (Person.Asked (2).Question));
      Assert (Goes_On (W, Hour - 5), "just under 3 hours after the yes");
      Expect_Stopped (W, "timed out after 10800 seconds");
      Expect_Asked (Person, 2, 1, "the time limit withdraws the question");
   end A_Take_Waits_Longer;

   procedure A_Text_Stops_It (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Person : aliased Fake_Person;
      W      : Session_Watch := Watch_Of (Person => Person'Unchecked_Access);
   begin
      Assert (Goes_On (W, 5, Claude_Runs), "a command begins");
      Assert (Goes_On (W, 2 * Hour), "2 hours");
      Person.Next :=
        (Kind => Escalations.Answered,
         By   => Synapse.Core.Optional_Text.Of_Value
                   (To_Unbounded_String ("claude")),
         Text => To_Unbounded_String ("run one test"));
      Assert
        (not Goes_On (W, 5, Claude_Result ("toolu_02")),
         "a text stops it, also when the command ends just then");
      Assert
        (W.Reply_Of.Kind = Escalations.Answered
         and then To_String (W.Reply_Of.Text) = "run one test"
         and then To_String (W.Reply_Of.By.Value) = "claude",
         "and the text is kept, with who gave it");
      Expect_Asked (Person, 1, 0, "an answered question is not withdrawn");
   end A_Text_Stops_It;

   procedure The_Wait_Limit_Stops_It (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Person : aliased Fake_Person;
      W      : Session_Watch := Watch_Of (Person => Person'Unchecked_Access);
   begin
      Assert (Goes_On (W, 5, Claude_Runs), "a command begins");
      Assert (Goes_On (W, 2 * Hour), "2 hours");
      Person.Next := (Kind => Escalations.Unanswered, others => <>);
      Assert (not Goes_On (W, 5), "it is stopped");
      Assert (W.Reply_Of.Kind = Escalations.Unanswered, "as unanswered");
      W.Finish;
      Expect_Asked (Person, 1, 0, "and the question is over");
   end The_Wait_Limit_Stops_It;

   procedure Silence_Without_A_Command_Is_No_Question
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Person : aliased Fake_Person;
      W      : Session_Watch := Watch_Of (Person => Person'Unchecked_Access);
   begin
      Assert (not Goes_On (W, 15 * Minute), "it is stopped");
      Expect_Asked (Person, 0, 0, "nobody is asked");
   end Silence_Without_A_Command_Is_No_Question;

   procedure The_Question_Of_Another_Silence (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check
        (Harness : Harnesses.Harness_Kind; Written, Expected : String)
      is
         Person : aliased Fake_Person;
         W      : Session_Watch :=
           Watch_Of (Harness, Person => Person'Unchecked_Access);
      begin
         Assert (Goes_On (W, 5, Written), "output");
         Assert (Goes_On (W, 2 * Hour), "2 hours");
         Expect_Asked (Person, 1, 0, Expected);
         Assert
           (To_String (Person.Asked (1).Question) = Expected,
            "the question: " & To_String (Person.Asked (1).Question));
      end Check;
   begin
      Check
        (Harnesses.Claude, Claude_Uses ("toolu_03", "Agent", "{}"),
         "A call of the agent has had no result for 2h00m: Agent. Wait "
         & "longer, or stop it and tell the agent what to do instead?");
      Check
        (Harnesses.Opencode, "a line" & LF,
         "The agent has printed nothing for 2h00m. Wait longer, or stop it "
         & "and tell it what to do instead?");
   end The_Question_Of_Another_Silence;

   procedure The_Length_In_The_Question (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check (Limit : Positive; Expected : String) is
         Person : aliased Fake_Person;
         W      : Session_Watch :=
           Watching
             (Harnesses.Opencode, 5, Limit, 0, Fake_Clock'Access,
              Person'Unchecked_Access);
      begin
         Assert (Goes_On (W, Limit), "the limit");
         Assert
           (Index (Person.Asked (1).Question, " for " & Expected & ".") > 0,
            "expected " & Expected & ": "
            & To_String (Person.Asked (1).Question));
      end Check;
   begin
      Check (5, "0m05s");
      Check (12 * Minute + 30, "12m30s");
      Check (Hour + 5 * Minute, "1h05m");
      Check (51 * Hour, "2d03h");
   end The_Length_In_The_Question;

   package Call_Vectors is new
     Ada.Containers.Vectors (Positive, Running_Call);

   --  Keeps what it is told.
   type Fake_Listener is limited new Call_Listener with record
      Calls   : Call_Vectors.Vector;
      Endings : Natural := 0;
   end record;

   overriding
   procedure Call_Open (L : in out Fake_Listener; Call : Running_Call);

   overriding
   procedure Call_Ended (L : in out Fake_Listener);

   overriding
   procedure Call_Open (L : in out Fake_Listener; Call : Running_Call) is
   begin
      L.Calls.Append (Call);
   end Call_Open;

   overriding
   procedure Call_Ended (L : in out Fake_Listener) is
   begin
      L.Endings := L.Endings + 1;
   end Call_Ended;

   --  A program that has used Used seconds of processor time and was started
   --  Age seconds ago.
   function Program
     (Used : Duration; Age : Duration := 0.0; Pid : Positive := 10)
      return Process_Times.Process_Info
   is ((Pid => Pid, Parent => 1, Used => Used, Age => Age));

   --  What a person is asked about `just test` after 2 hours, when each look
   --  at its programs finds the next of Samples, and the last one again, and
   --  a file changed Changed seconds before the end of the 2 hours, or never
   --  when that is below 0.
   function Question_With
     (Samples : Fake_Process_Times.Sample_Vectors.Vector;
      Changed : Duration := -1.0) return String
   is
      Person : aliased Fake_Person;
      Files  : aliased Fake_Files.Fake_Files;
      Reader : aliased Fake_Process_Times.Fake_Reader;
      W      : Session_Watch :=
        Watching
          (Harness         => Harnesses.Claude,
           Idle_Seconds    => 15 * Minute,
           Command_Seconds => 2 * Hour,
           Timeout_Seconds => 0,
           Clock           => Fake_Clock'Access,
           Escalation      => Person'Unchecked_Access,
           About           =>
             (Directory => To_Unbounded_String ("/work"), others => <>),
           Times           => Reader'Unchecked_Access,
           Files           => Files'Unchecked_Access);
   begin
      Reader.Samples := Samples;
      if Changed >= 0.0 then
         Files.Changed.Include
           ("/work", Now + Duration (2 * Hour + 5) - Changed);
      end if;
      Assert (Goes_On (W, 5, Claude_Runs), "a command begins");
      Assert (Goes_On (W, 2 * Hour), "2 hours");
      Expect_Asked (Person, 1, 0, "the question");
      Assert
        (Reader.Pid = 1 and then Reader.Asked = 2 * Hour / 30 + 1,
         "a look when the call begins and every 30 seconds:"
         & Reader.Asked'Image);
      return To_String (Person.Asked (1).Question);
   end Question_With;

   Plain_Question : constant String :=
     "The command ""just test"" has run for 2h00m. Wait longer, or stop it "
     & "and tell the agent what to do instead?";

   procedure The_Question_Has_Clues (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Got : constant String :=
        Question_With
          ([[Program (1.0)], [Program (2.0)], [Program (3.0)]],
           Changed => 4_500.0);
   begin
      Assert
        (Got =
         Plain_Question & LF
         & "The programs it started have used no processor time for 1h59m."
         & LF & "No file in the working folder has changed for 1h15m.",
         "both clues: " & Got);
   end The_Question_Has_Clues;

   procedure An_Unknown_Clue_Is_Left_Out (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Busy  : Fake_Process_Times.Sample_Vectors.Vector;
      Older : Fake_Process_Times.Sample_Vectors.Vector;
   begin
      for I in 1 .. 2 * Hour / 30 + 1 loop
         Busy.Append
           (Process_Times.Process_Vectors.Vector'([Program (Duration (I))]));
         Older.Append
           (Process_Times.Process_Vectors.Vector'
              ([Program (1.0, Age => Duration (30 + I * 30))]));
      end loop;
      Assert
        (Question_With (Busy) = Plain_Question, "programs that use some");
      Assert (Question_With ([]) = Plain_Question, "no programs");
      Assert
        (Question_With (Older) = Plain_Question,
         "only a program that was there before the command");
   end An_Unknown_Clue_Is_Left_Out;

   procedure Other_Programs_Do_Not_Count (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Samples : Fake_Process_Times.Sample_Vectors.Vector;
   begin
      for I in 0 .. 2 * Hour / 30 loop
         Samples.Append
           (Process_Times.Process_Vectors.Vector'
              ([Program
                  (Duration (I), Age => Duration (60 + I * 30), Pid => 11),
                Program (1.0, Age => Duration (I * 30))]));
      end loop;
      Assert
        (Question_With (Samples) =
         Plain_Question & LF
         & "The programs it started have used no processor time for 2h00m.",
         "a helper that works all the time is not the command");
   end Other_Programs_Do_Not_Count;

   procedure The_Open_Call_Is_Told (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Listener : aliased Fake_Listener;
      Reader   : aliased Fake_Process_Times.Fake_Reader;
      W        : Session_Watch :=
        Watching
          (Harness         => Harnesses.Claude,
           Idle_Seconds    => 15 * Minute,
           Command_Seconds => 2 * Hour,
           Timeout_Seconds => 0,
           Clock           => Fake_Clock'Access,
           Times           => Reader'Unchecked_Access,
           Listener        => Listener'Unchecked_Access);
      Began    : Ada.Calendar.Time;

      procedure Expect (Calls, Endings : Natural; Text, What : String) is
      begin
         Assert
           (Natural (Listener.Calls.Length) = Calls
            and then Listener.Endings = Endings
            and then To_String (Listener.Calls.Last_Element.Text) = Text,
            What & ": told" & Listener.Calls.Length'Image & ", ended"
            & Listener.Endings'Image);
      end Expect;
   begin
      Reader.Samples := [[Program (1.0)], [Program (1.0)], [Program (2.0)]];
      Assert (Goes_On (W, 5, "a line" & LF), "no call yet");
      Assert (Listener.Calls.Is_Empty, "nothing is told");
      Assert (Goes_On (W, 5, Claude_Runs), "a command begins");
      Began := Now;
      Expect (1, 0, "running just test", "a command");
      Assert
        (Listener.Calls (1).Since = Began
         and then not Listener.Calls (1).Idle_Since.Found,
         "since now");
      Assert (Goes_On (W, 30), "30 seconds");
      Expect (2, 0, "running just test", "it used nothing");
      Assert
        (Listener.Calls (2).Since = Began
         and then Listener.Calls (2).Idle_Since.Found
         and then Listener.Calls (2).Idle_Since.Value = Began,
         "since it began");
      Assert (Goes_On (W, 30), "another 30");
      Expect (3, 0, "running just test", "it used some");
      Assert (not Listener.Calls (3).Idle_Since.Found, "which is told");

      --  A second call beside the first one, which ends before it.
      Assert
        (Goes_On (W, 5, Claude_Uses ("toolu_03", "Agent", "{}")),
         "a second call");
      Expect (3, 0, "running just test", "the oldest call counts");
      Began := Now;
      Assert (Goes_On (W, 20), "20 seconds");
      Assert (Goes_On (W, 5, Claude_Result ("toolu_02")), "the first ends");
      Expect (4, 0, "Agent", "the second is the oldest now");
      Assert
        (Listener.Calls (4).Since = Began, "and began when it was printed");
      W.Finish;
      Expect (4, 1, "Agent", "the end of the process ends it");
      W.Finish;
      Expect (4, 1, "Agent", "once");
   end The_Open_Call_Is_Told;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Session_Watches");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Silence_Without_A_Command'Access,
         "Silence without a command is stopped at the idle limit");
      Register_Routine
        (T, Silence_From_The_Start'Access,
         "A session that never prints anything is stopped");
      Register_Routine
        (T, Silence_With_A_Command'Access,
         "A command has the command limit and is named");
      Register_Routine
        (T, Silence_With_Another_Call'Access,
         "Another open call has the command limit and is named");
      Register_Routine
        (T, Output_Starts_The_Silence_Over'Access,
         "Output starts the silence over");
      Register_Routine
        (T, A_Heartbeat_Is_Silence'Access,
         "A heartbeat does not start the silence over");
      Register_Routine
        (T, A_Gap_Counts_For_Little'Access,
         "A gap of an hour between two looks counts for little");
      Register_Routine
        (T, Opencode_Has_The_Command_Limit'Access,
         "OpenCode has the command limit for every silence");
      Register_Routine
        (T, A_Timeout_Without_Silence'Access,
         "A timeout is reached without silence");
      Register_Routine
        (T, A_Timeout_And_Silence'Access,
         "A timeout and silence: the first limit reached counts");
      Register_Routine
        (T, Limits_In_Words'Access, "The limits in words");
      Register_Routine
        (T, A_Long_Command_Is_A_Question'Access,
         "A command at its limit is a question until it prints a line");
      Register_Routine
        (T, A_Heartbeat_Withdraws_Nothing'Access,
         "A heartbeat leaves the question open and the end withdraws it");
      Register_Routine
        (T, A_Take_Waits_Longer'Access,
         "A yes waits for another limit and starts the timeout over");
      Register_Routine
        (T, A_Text_Stops_It'Access, "A text stops the process");
      Register_Routine
        (T, The_Wait_Limit_Stops_It'Access,
         "A question nobody answered stops the process");
      Register_Routine
        (T, Silence_Without_A_Command_Is_No_Question'Access,
         "Silence without a command asks nobody");
      Register_Routine
        (T, The_Question_Of_Another_Silence'Access,
         "The question about another call and about OpenCode");
      Register_Routine
        (T, The_Length_In_The_Question'Access,
         "The length of the silence in the question");
      Register_Routine
        (T, The_Question_Has_Clues'Access,
         "The question ends with the clues");
      Register_Routine
        (T, An_Unknown_Clue_Is_Left_Out'Access,
         "A clue that is not known is left out");
      Register_Routine
        (T, Other_Programs_Do_Not_Count'Access,
         "Programs that were there before the call do not count");
      Register_Routine
        (T, The_Open_Call_Is_Told'Access,
         "A listener is told of the open call and its programs");
   end Register_Tests;

end Synapse.Pipeline.Session_Watches.Tests;
