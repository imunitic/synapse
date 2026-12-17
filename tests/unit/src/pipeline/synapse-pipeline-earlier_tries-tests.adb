with AUnit.Assertions;

package body Synapse.Pipeline.Earlier_Tries.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  An event of the step Build as a line, each ' in Detail a ".
   function Event (Kind : String; Detail : String := "null") return String is
      Quoted : String := Detail;
   begin
      for C of Quoted loop
         if C = ''' then
            C := '"';
         end if;
      end loop;
      return "{""sequence"":1,""kind"":""" & Kind
        & """,""step"":""Build"",""detail"":" & Quoted & "}" & LF;
   end Event;

   function Started (Visit, Attempt : String) return String is
     (Event
        ("session.started",
         "{'attempt':" & Attempt & ",'visit':" & Visit & "}"));

   function Asks (Question : String) return String is
     (Event
        ("session.waiting",
         "{'reason':'" & Question & "','kind':'question'}"));

   function Answers (Answer : String) return String is
     (Event ("session.answered", "{'answer':'" & Answer & "'}"));

   Finished : constant String := Event ("session.finished");

   --  The questions of Item, each as `question=answer` with `(by)` after it
   --  when someone answered for the person.
   function Told (Item : Report) return String is
      Text : Unbounded_String;
   begin
      for Asked of Item.Questions loop
         Append (Text, Asked.Question & "=" & Asked.Answer);
         if Asked.By.Found then
            Append (Text, "(" & Asked.By.Value & ")");
         end if;
         Append (Text, "|");
      end loop;
      return To_String (Text);
   end Told;

   procedure Check (Events, Expected, Which : String; Cut : Boolean := False)
   is
      Seen : constant Report := Read (Events, 2);
   begin
      Assert (Told (Seen) = Expected, Which & "; got: " & Told (Seen));
      Assert (Seen.Interrupted = Cut, Which & ": whether it was interrupted");
   end Check;

   procedure The_Questions_Come_With_Their_Answers
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Check
        (Started ("2", "1") & Asks ("Which branch?") & Answers ("main")
         & Asks ("Which port?")
         & Event ("session.answered", "{'answer':'80','by':'claude'}")
         & Finished,
         "Which branch?=main|Which port?=80(claude)|",
         "both questions of one session, with who answered for the person");
      Check
        (Started ("2", "1") & Asks ("a") & Answers ("b") & Finished
         & Started ("2", "2") & Asks ("c") & Answers ("d") & Finished,
         "a=b|c=d|", "the questions of two attempts, oldest first");
   end The_Questions_Come_With_Their_Answers;

   procedure A_Question_Without_An_Answer_Is_Left_Out
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Check
        (Started ("2", "1") & Asks ("a") & Finished
         & Started ("2", "2") & Asks ("c") & Answers ("d"),
         "c=d|", "a question of a try that ended unanswered");
      Check
        (Started ("2", "1")
         & Event ("session.waiting", "{'reason':'Shall I?'}")
         & Event ("session.resumed"),
         "", "what a person answered in the terminal, which is not recorded");
   end A_Question_Without_An_Answer_Is_Left_Out;

   procedure A_Text_For_A_Long_Command_Is_Told (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Runs_Long : constant String :=
        Event ("session.waiting", "{'reason':'Wait?','kind':'command'}");
      Withdrawn : constant String := Event ("session.withdrawn");
      Taken     : constant String :=
        Event ("session.answered", "{'take':true}");
   begin
      Check
        (Started ("2", "1") & Runs_Long
         & Event ("session.answered", "{'answer':'skip it','by':'claude'}")
         & Finished,
         "Wait?=skip it(claude)|", "a text for a long command");
      Check
        (Started ("2", "1") & Runs_Long & Taken & Finished,
         "", "a command that was given more time");
      Check
        (Started ("2", "1") & Runs_Long & Taken & Asks ("a") & Answers ("b"),
         "a=b|", "a question after a command was given more time");
      Check
        (Started ("2", "1") & Runs_Long & Withdrawn & Asks ("a")
         & Answers ("b"),
         "a=b|", "a question after one that was withdrawn");
      Check
        (Started ("2", "1") & Runs_Long & Withdrawn & Finished
         & Event ("session.waiting", "{'reason':'Take it?','kind':'edge'}")
         & Answers ("fix it first"),
         "", "a later answer is not for a question that was withdrawn");
   end A_Text_For_A_Long_Command_Is_Told;

   procedure Only_The_Visit_s_Sessions_Count (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check
        (Started ("1", "1") & Asks ("a") & Answers ("b") & Finished
         & Started ("2", "1") & Asks ("c") & Answers ("d") & Finished
         & Started ("3", "1") & Asks ("e") & Answers ("f"),
         "c=d|", "the questions of other visits are not this one's");
      Check
        (Started ("2", "1") & Finished
         & Event
             ("session.waiting",
              "{'reason':'Take it?','kind':'edge'}")
         & Answers ("fix it first"),
         "", "an edge's question is no session's");
      Check ("", "", "a run with no events");
   end Only_The_Visit_s_Sessions_Count;

   procedure The_First_Wait_Has_The_Question (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check
        (Started ("2", "1") & Asks ("a") & Event ("session.attached")
         & Asks ("the result was refused") & Event ("session.detached")
         & Answers ("b"),
         "a=b|", "a refused result in between is not the question");
   end The_First_Wait_Has_The_Question;

   procedure A_Continued_Run_Interrupted_Its_Visit
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Continued : constant String :=
        Event ("run.continued", "{'after':'interrupted'}");
   begin
      Check
        (Started ("2", "1") & Asks ("a") & Answers ("b") & Continued,
         "a=b|", "continued after a session of the visit began", Cut => True);
      Check
        (Started ("2", "1") & Asks ("a") & Continued & Answers ("b"),
         "", "a question is not open across the continuation", Cut => True);
      Check
        (Started ("1", "1") & Finished & Continued & Started ("2", "1"),
         "", "continued before the visit's first session");
   end A_Continued_Run_Interrupted_Its_Visit;

   procedure Instructions_Are_Told_After_The_Continuation
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      Continued : constant String :=
        Event ("run.continued", "{'after':'interrupted'}");

      function Instructs (Text : String) return String is
        (Event
           ("edge.answered",
            "{'answer':'instructions','instructions':'" & Text & "'}"));

      procedure Check_Instructions (Events, Expected, Which : String) is
         Seen : constant Report := Read (Events, 2);
         Text : Unbounded_String;
      begin
         for Item of Seen.Instructions loop
            Append (Text, Item.Text);
            if Item.By.Found then
               Append (Text, "(" & Item.By.Value & ")");
            end if;
            Append (Text, "|");
         end loop;
         Assert
           (To_String (Text) = Expected, Which & "; got: " & To_String (Text));
      end Check_Instructions;
   begin
      Check_Instructions
        (Started ("2", "1") & Finished & Instructs ("fix it") & Continued,
         "fix it|", "given, and then the program was gone");
      Check_Instructions
        (Started ("2", "1") & Finished & Instructs ("fix it")
         & Started ("2", "1") & Finished
         & Event
             ("edge.answered",
              "{'answer':'instructions','instructions':'and test it',"
              & "'by':'claude'}")
         & Started ("2", "1") & Continued,
         "fix it|and test it(claude)|", "given twice, oldest first");
      Check_Instructions
        (Started ("2", "1") & Finished & Continued & Instructs ("fix it"),
         "", "given since: the session that goes on with them tells them");
      Check_Instructions
        (Started ("1", "1") & Finished & Instructs ("fix it")
         & Started ("2", "1") & Finished
         & Event ("edge.answered", "{'answer':'take'}") & Continued,
         "", "another visit's, and an edge that was taken");
   end Instructions_Are_Told_After_The_Continuation;

   procedure A_Cut_Last_Line_Is_Skipped (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Last : constant String := Answers ("d");
   begin
      Check
        (Started ("2", "1") & Asks ("a") & Answers ("b") & Asks ("c")
         & Last (Last'First .. Last'Last - 5),
         "a=b|", "an answer that was not written whole");
   end A_Cut_Last_Line_Is_Skipped;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Earlier_Tries");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, The_Questions_Come_With_Their_Answers'Access,
         "The questions come with their answers");
      Register_Routine
        (T, A_Question_Without_An_Answer_Is_Left_Out'Access,
         "A question without an answer is left out");
      Register_Routine
        (T, A_Text_For_A_Long_Command_Is_Told'Access,
         "A text for a long command is told");
      Register_Routine
        (T, Only_The_Visit_s_Sessions_Count'Access,
         "Only the visit's sessions count");
      Register_Routine
        (T, The_First_Wait_Has_The_Question'Access,
         "The first wait has the question");
      Register_Routine
        (T, A_Continued_Run_Interrupted_Its_Visit'Access,
         "A continued run interrupted its visit");
      Register_Routine
        (T, Instructions_Are_Told_After_The_Continuation'Access,
         "Instructions are told after the continuation");
      Register_Routine
        (T, A_Cut_Last_Line_Is_Skipped'Access,
         "A cut last line is skipped");
   end Register_Tests;

end Synapse.Pipeline.Earlier_Tries.Tests;
