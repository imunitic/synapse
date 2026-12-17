with AUnit.Assertions;

package body Synapse.Pipeline.News.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   package JSON renames Synapse.Core.JSON;

   LF : constant Character := Character'Val (10);

   --  Text with every ' as a ".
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

   --  The summary of the run exec-1 with Status and the members Rest, which
   --  starts with a comma when there are any.
   function Summary (Status : String; Rest : String := "") return JSON.Value
   is
      Parsed : constant JSON.Parse_Result :=
        JSON.Parse
          (J ("{'id':'exec-1','pipeline':'Ship','status':'" & Status & "'"
              & Rest & "}"));
   begin
      Assert (Parsed.Ok, "the sample is JSON: " & Rest);
      return Parsed.Item;
   end Summary;

   --  The line of one event.
   function Event
     (Sequence : Positive; Kind, Step : String; Detail : String := "null")
      return String
   is
     (J ("{'sequence':" & Sequence'Image & ",'kind':'" & Kind
         & "','step':'" & Step & "','detail':" & Detail & "}") & LF);

   Working : constant String :=
     ",'current_step':'Build','attention':{'state':'running',"
     & "'reason':null,'since':'t'}";

   Asking : constant String :=
     ",'current_step':'Build','attention':{'state':'waiting',"
     & "'reason':'Which colour?','since':'t','kind':'question'}";

   --  A run whose first step asks a question with its third event.
   function Asked return String is
     (Event (1, "run.started", "Build")
      & Event (2, "step.started", "Build")
      & Event
          (3, "session.waiting", "Build",
           "{'reason':'Which colour?','kind':'question'}"));

   --  A run that finished two steps, with its third and fifth event.
   function Two_Steps return String is
     (Event (1, "run.started", "Build")
      & Event (2, "step.started", "Build")
      & Event
          (3, "step.finished", "Build", "{'outcome':'Built','next':'Test'}")
      & Event (4, "step.started", "Test")
      & Event
          (5, "step.finished", "Test", "{'outcome':'Passed','next':'Ship'}"));

   procedure Check
     (Seen     : News;
      Kind     : News_Kind;
      Step     : String;
      Text     : String;
      Sequence : Natural;
      What     : String) is
   begin
      Assert
        (Seen.Kind = Kind, What & ": the kind is " & Seen.Kind'Image);
      Assert
        (To_String (Seen.Step) = Step,
         What & ": the step is " & To_String (Seen.Step));
      Assert
        (To_String (Seen.Text) = Text,
         What & ": the text is " & To_String (Seen.Text));
      Assert
        (Seen.Sequence = Sequence,
         What & ": the event is" & Seen.Sequence'Image);
   end Check;

   procedure A_Question_Is_Reported (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Seen : constant News :=
        Next
          (Summary ("running", Asking), Asked,
           Answered => False, Alive => True, Name => "the blue one");
   begin
      Check (Seen, Question, "Build", "Which colour?", 3, "a question");
      Assert (To_String (Seen.Id) = "exec-1", "it has the run's id");
      Assert
        (To_String (Seen.Name) = "the blue one", "it has the run's name");
      Check
        (Next
           (Summary
              ("running",
               ",'current_step':'Build','attention':{'state':'waiting',"
               & "'reason':'Your turn','since':'t'}"),
            Asked, Answered => False, Alive => True),
         Question, "Build", "Your turn", 3,
         "a session that waits in the run's own terminal");
      Check
        (Next
           (Summary ("running", Working), Event (1, "run.started", "Build"),
            Answered => False, Alive => True),
         Nothing, "", "", 0, "a run that works");
   end A_Question_Is_Reported;

   procedure An_Answered_Question_Is_Not (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Answer : constant String :=
        Event (4, "session.answered", "Build", "{'answer':'Blue'}");
   begin
      Check
        (Next
           (Summary ("running", Asking), Asked,
            Answered => True, Alive => True),
         Nothing, "", "", 0, "an answer the run has not read");
      Check
        (Next
           (Summary ("running", Asking), Asked,
            Answered => False, Alive => True, After => 3),
         Nothing, "", "", 3, "a question that was seen before");
      Check
        (Next
           (Summary ("running", Asking), Asked & Answer,
            Answered => False, Alive => True),
         Nothing, "", "", 0,
         "a summary that is not written yet after the answer");
      Check
        (Next
           (Summary ("running", Working), Asked,
            Answered => False, Alive => True),
         Nothing, "", "", 0, "a result taken in an attached session");
      Check
        (Next
           (Summary ("running", Asking),
            Asked & Answer
            & Event
                (5, "session.waiting", "Build",
                 "{'reason':'Which colour?','kind':'question'}"),
            Answered => False, Alive => True, After => 3),
         Question, "Build", "Which colour?", 5,
         "the same question asked again");
   end An_Answered_Question_Is_Not;

   procedure A_Question_Is_Open_After_A_Detach
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Attached : constant String :=
        Asked & Event (4, "session.attached", "Build", "{'pid':42}");
   begin
      Check
        (Next
           (Summary ("running", Asking), Attached,
            Answered => True, Alive => True, After => 3),
         Nothing, "", "", 3, "a terminal that holds the session");
      Check
        (Next
           (Summary ("running", Asking),
            Attached & Event (5, "session.detached", "Build"),
            Answered => False, Alive => True, After => 3),
         Question, "Build", "Which colour?", 5, "a terminal that let go");
   end A_Question_Is_Open_After_A_Detach;

   procedure An_Edge_Is_Reported (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Before : constant String :=
        Event (1, "run.started", "Review")
        & Event (2, "step.started", "Review")
        & Event (3, "edge.asked", "Review", "{'from':'Review','to':'Ship'}");
   begin
      Check
        (Next
           (Summary
              ("running",
               ",'current_step':'Review','attention':{'state':'waiting',"
               & "'reason':'Take it?','since':'t','kind':'edge'}"),
            Before
            & Event
                (4, "session.waiting", "Review",
                 "{'reason':'Take it?','kind':'edge'}"),
            Answered => False, Alive => True),
         Edge, "Review", "Take it?", 4, "an edge with Ask");
      Check
        (Next
           (Summary
              ("running",
               ",'current_step':'Review','state':{'status':'asking'},"
               & "'attention':{'state':'waiting','reason':'Take it?',"
               & "'since':'t'}"),
            Before, Answered => False, Alive => True),
         Edge, "Review", "Take it?", 3,
         "an edge asked about in the run's own terminal");
   end An_Edge_Is_Reported;

   procedure A_Long_Command_Is_Reported (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Long  : constant JSON.Value :=
        Summary
          ("running",
           ",'current_step':'Build','attention':{'state':'waiting',"
           & "'reason':'Wait longer?','since':'t','kind':'command'}");
      Began : constant String :=
        Event (1, "run.started", "Build")
        & Event (2, "step.started", "Build")
        & Event
            (3, "session.waiting", "Build",
             "{'reason':'Wait longer?','kind':'command'}");
   begin
      Check
        (Next (Long, Began, Answered => False, Alive => True),
         Command, "Build", "Wait longer?", 3, "a command that runs long");
      Check
        (Next
           (Long, Began & Event (4, "session.withdrawn", "Build"),
            Answered => False, Alive => True),
         Nothing, "", "", 0, "a question that was withdrawn");
      Check
        (Next
           (Long,
            Began & Event (4, "session.answered", "Build", "{'take':true}")
            & Event
                (5, "session.waiting", "Build",
                 "{'reason':'Wait longer?','kind':'command'}"),
            Answered => False, Alive => True, After => 3),
         Command, "Build", "Wait longer?", 5, "asked again after a yes");
   end A_Long_Command_Is_Reported;

   procedure A_Run_That_Asks_For_Steps_Is_Reported
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Check
        (Next
           (Summary
              ("running",
               ",'current_step':'Build','attention':{'state':'waiting',"
               & "'reason':'More?','since':'t','kind':'steps'}"),
            Event
              (1, "session.waiting", "Build",
               "{'reason':'More?','kind':'steps'}"),
            Answered => False, Alive => True),
         Steps, "Build", "More?", 1, "a run that may take no more steps");
   end A_Run_That_Asks_For_Steps_Is_Reported;

   procedure A_Pause_Is_Reported (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Holding : constant JSON.Value :=
        Summary
          ("running",
           ",'current_step':'Ship','attention':{'state':'paused',"
           & "'reason':null,'since':'t'}");
      Held    : constant String :=
        Two_Steps & Event (6, "run.paused", "Ship", "{'by':'claude'}");
   begin
      Check
        (Next
           (Holding, Held, Answered => False, Alive => True, After => 5),
         Paused, "Ship", "", 6, "a pause");
      Check
        (Next
           (Holding, Held, Answered => False, Alive => True, After => 6),
         Nothing, "", "", 6, "a pause that was seen before");
      Check
        (Next
           (Holding, Held & Event (7, "run.resumed", "Ship"),
            Answered => False, Alive => True, After => 5),
         Resumed, "Ship", "", 7, "a pause that is over");
      Check
        (Next
           (Summary ("running", Working),
            Held & Event (7, "run.resumed", "Ship")
            & Event (8, "step.finished", "Ship", "{'outcome':'Shipped'}"),
            Answered => False, Alive => True, After => 6),
         Resumed, "Ship", "", 7, "a pause that ended before a step did");
   end A_Pause_Is_Reported;

   procedure A_Wait_For_A_Quota_Is_Reported (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Ends    : constant String := "2026-12-17T15:01:00+01:00";
      Waiting : constant String :=
        ",'current_step':'Build','attention':{'state':'quota',"
        & "'reason':'limit','since':'t','until':'" & Ends & "'}";
      Events  : constant String :=
        Event (1, "run.started", "Build")
        & Event (2, "step.started", "Build")
        & Event
            (3, "quota.waiting", "Build",
             "{'reset':'3pm','until':'" & Ends & "'}");
   begin
      Check
        (Next
           (Summary ("running", Waiting), Events,
            Answered => False, Alive => True),
         Quota, "Build", Ends, 3, "a wait");
      Check
        (Next
           (Summary ("running", Waiting), Events,
            Answered => False, Alive => True, After => 3),
         Nothing, "", "", 3, "a wait that was seen before");
      Check
        (Next
           (Summary ("running", Waiting),
            Events & Event (4, "quota.over", "Build"),
            Answered => False, Alive => True),
         Nothing, "", "", 0, "a wait that is over");
      Check
        (Next
           (Summary ("running", Working), Events,
            Answered => False, Alive => True),
         Nothing, "", "", 0, "a summary that is ahead of the events");
      Check
        (Next
           (Summary
              ("running",
               ",'current_step':'Build','attention':{'state':'paused'}"),
            Events & Event (4, "run.paused", "Build"),
            Answered => False, Alive => True),
         Paused, "Build", "", 4, "a wait that was paused");
      Check
        (Next
           (Summary ("running", Waiting), Events,
            Answered => False, Alive => False),
         Interrupted, "Build", "", 3, "a program that is gone");
   end A_Wait_For_A_Quota_Is_Reported;

   procedure Every_Finished_Step_Is_Reported (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Going  : constant JSON.Value := Summary ("running", Working);
      Events : constant String :=
        Two_Steps
        & Event (6, "step.started", "Ship")
        & Event
            (7, "failure.caught", "Ship",
             "{'kind':'timeout','message':'too slow','handler':'Repair'}")
        & Event (8, "step.started", "Repair");

      function After (Sequence : Natural) return News is
        (Next
           (Going, Events,
            Answered => False, Alive => True, After => Sequence));
   begin
      Check
        (After (2), Step_Finished, "Build", "outcome: Built", 3,
         "the first of two steps finished since the last call");
      Check
        (After (3), Step_Finished, "Test", "outcome: Passed", 5,
         "the second of them");
      Check
        (After (5), Step_Finished, "Ship", "failure: timeout: too slow", 7,
         "a step whose failure was caught");
      Check (After (7), Nothing, "", "", 7, "no step since");
      Check
        (Next
           (Summary ("running", Asking),
            Two_Steps
            & Event (6, "session.waiting", "Ship", "{'reason':'Which?'}"),
            Answered => False, Alive => True, After => 3),
         Step_Finished, "Test", "outcome: Passed", 5,
         "a finished step comes before the question after it");
   end Every_Finished_Step_Is_Reported;

   procedure The_End_Is_Reported (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Done   : constant JSON.Value :=
        Summary
          ("completed",
           ",'current_step':null,'state':{'status':'completed',"
           & "'current_step':'','previous_output':{'outcome':'Passed',"
           & "'summary':'All is well.','data':{}},'failure':null}");
      Broken : constant JSON.Value :=
        Summary
          ("failed",
           ",'current_step':null,'state':{'status':'failed',"
           & "'current_step':'Ship','failure':{'kind':'timeout',"
           & "'step':'Ship','message':'too slow','reset':null}}");
      Ended  : constant String :=
        Two_Steps & Event (6, "run.completed", "Test");
      Said   : constant String :=
        "outcome: Passed" & LF & "summary: All is well.";
   begin
      Check
        (Next (Done, Ended, Answered => False, Alive => True, After => 3),
         Step_Finished, "Test", "outcome: Passed", 5,
         "the last step comes before the end");
      Check
        (Next (Done, Ended, Answered => False, Alive => True, After => 5),
         Completed, "Test", Said, 6, "a completed run");
      Check
        (Next (Done, Ended, Answered => False, Alive => False, After => 6),
         Completed, "Test", Said, 6, "a completed run seen before");
      Check
        (Next
           (Done, Two_Steps, Answered => False, Alive => True, After => 5),
         Nothing, "", "", 5, "a run that is still writing its last events");
      Check
        (Next
           (Done, Two_Steps, Answered => False, Alive => False, After => 5),
         Completed, "Test", Said, 5,
         "a completed run whose last event is missing");
      Check
        (Next
           (Broken, Two_Steps & Event (6, "run.failed", "Ship"),
            Answered => False, Alive => False, After => 5),
         Failed, "Ship", "timeout: too slow", 6, "a failed run");
   end The_End_Is_Reported;

   procedure A_Run_That_Died_Is_Interrupted (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check
        (Next
           (Summary ("running", Asking), Asked,
            Answered => False, Alive => False),
         Interrupted, "Build", "", 3, "a run that died while it asked");
      Check
        (Next
           (Summary ("running", Working), Asked,
            Answered => True, Alive => False, After => 3),
         Interrupted, "Build", "", 3, "a run that died after that");
   end A_Run_That_Died_Is_Interrupted;

   procedure A_Broken_Record_Is_Read (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Cut : constant String := J ("{'sequence':4,'kind':'step.fini");
   begin
      Check
        (Next
           (Summary ("running", Asking), Asked & Cut,
            Answered => False, Alive => True),
         Question, "Build", "Which colour?", 3,
         "a last line that is cut off");
      Check
        (Next
           (Summary ("running", Asking), Asked & Cut,
            Answered => False, Alive => False),
         Interrupted, "Build", "", 3, "the same when the run died");
      Check
        (Next
           (JSON.Null_Value, "", Answered => False, Alive => False),
         Nothing, "", "", 0, "a record without a summary");
   end A_Broken_Record_Is_Read;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.News");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Question_Is_Reported'Access,
         "A question is reported with its run, step and text");
      Register_Routine
        (T, An_Answered_Question_Is_Not'Access,
         "A question is not reported again right after its answer");
      Register_Routine
        (T, A_Question_Is_Open_After_A_Detach'Access,
         "A question is open again once a terminal lets go of the session");
      Register_Routine
        (T, An_Edge_Is_Reported'Access,
         "An edge is reported with its question");
      Register_Routine
        (T, A_Long_Command_Is_Reported'Access,
         "A command that runs long is reported until it is withdrawn");
      Register_Routine
        (T, A_Run_That_Asks_For_Steps_Is_Reported'Access,
         "A run that asks for more steps is reported");
      Register_Routine
        (T, A_Wait_For_A_Quota_Is_Reported'Access,
         "A wait for a quota is reported");
      Register_Routine
        (T, A_Pause_Is_Reported'Access,
         "A pause and its end are reported once each");
      Register_Routine
        (T, Every_Finished_Step_Is_Reported'Access,
         "Steps that finished between two calls are reported one by one");
      Register_Routine
        (T, The_End_Is_Reported'Access,
         "A completed and a failed run are reported after their last step");
      Register_Routine
        (T, A_Run_That_Died_Is_Interrupted'Access,
         "A run whose program is gone is interrupted");
      Register_Routine
        (T, A_Broken_Record_Is_Read'Access,
         "A last event that is cut off is left out");
   end Register_Tests;

end Synapse.Pipeline.News.Tests;
