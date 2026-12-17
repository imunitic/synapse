with AUnit.Assertions;

with Synapse.Pipeline.Configs;
with Synapse.Pipeline.Descriptions;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Permission_Levels;
with Synapse.Pipeline.Recorders;

package body Synapse.Pipeline.Continuations.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Harnesses.Harness_Kind;
   use type States.Run_Status;
   use type States.State;
   use type Waits.Wait_Kind;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   package JSON renames Synapse.Core.JSON;
   package Optional_Text renames Synapse.Core.Optional_Text;
   package Text_Lists renames Synapse.Core.Text_Lists;

   LF : constant Character := Character'Val (10);

   No_Wait : Optional_Text.Option renames Optional_Text.None;

   function U (Text : String) return Unbounded_String renames
     To_Unbounded_String;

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

   --  A run at Review, its third visit, after two finished steps.
   function At_Review return States.State is
      Result : States.State;
   begin
      Result.Pipeline := U ("Ship");
      Result.Current_Step := U ("Review");
      Result.Initial_Input := JSON.Make_String ("build it");
      Result.Previous_Output := JSON.Make_String ("built");
      Result.Fired.Append (1);
      Result.Fired.Append (0);
      Result.Steps_Run := 2;
      return Result;
   end At_Review;

   function Failed_At_Review
     (Kind : Failures.Failure_Kind := Failures.Execution_Error)
      return States.State
   is
      Result : States.State := At_Review;
   begin
      Result.Status := States.Failed;
      Result.Failure :=
        (Kind    => Kind,
         Step    => U ("Review"),
         Message => U ("it stopped"),
         others  => <>);
      return Result;
   end Failed_At_Review;

   --  Review has finished, and the run asks whether to take its edge.
   function Asking_After_Review return States.State is
      Result : States.State := At_Review;
   begin
      Result.Status := States.Asking;
      Result.Steps_Run := 3;
      Result.Asked :=
        (Edge   => 2,
         From   => U ("Review"),
         To     => U ("Build"),
         Ask    => True,
         others => <>);
      return Result;
   end Asking_After_Review;

   --  The summary the recorder writes of the run exec-1 in the state Run.
   function Summary
     (Run   : States.State;
      Asked : Recorders.Open_Question := (Present => False))
      return JSON.Value
   is
     (Recorders.Summary
        ("exec-1", "t1", (if States.Is_Terminal (Run) then "t2" else ""), Run,
         Directory => "/work",
         Selection =>
           (Chosen  => True,
            Harness => Harnesses.Codex,
            Model   => Optional_Text.Of_Value (U ("m")),
            Effort  => Optional_Text.None),
         Parent    =>
           (Execution => U ("exec-0"), Step => U ("Call"), Visit => 4),
         Pid       => 42,
         Asked     => Asked));

   --  Item with the member Key left out or, when Put is given, replaced.
   function Changed
     (Item : JSON.Value;
      Key  : String;
      Put  : JSON.Member_Array := []) return JSON.Value
   is
      use type JSON.Member_Array;
      Kept : JSON.Member_Array (1 .. JSON.Length (Item));
      Last : Natural := 0;
   begin
      for I in Kept'Range loop
         if JSON.Member_Key (Item, I) /= Key then
            Last := Last + 1;
            Kept (Last) :=
              (Key  => U (JSON.Member_Key (Item, I)),
               Item => JSON.Member_At (Item, I));
         end if;
      end loop;
      return JSON.Make_Object (Kept (1 .. Last) & Put);
   end Changed;

   --  The line of one event.
   function Event
     (Sequence : Positive; Kind, Step : String; Detail : String := "null")
      return String
   is
     (J ("{'sequence':" & Sequence'Image & ",'kind':'" & Kind
         & "','step':'" & Step & "','detail':" & Detail & "}") & LF);

   --  The start of a session of Visit, with the snapshot Before.
   function Session
     (Sequence       : Positive;
      Step           : String;
      Visit, Attempt : Positive;
      Before         : String) return String
   is
     (Event
        (Sequence, "session.started", Step,
         "{'attempt':" & Attempt'Image & ",'visit':" & Visit'Image
         & ",'transcript':'/t','before':" & Before & "}"));

   --  Build in two attempts, without a snapshot before the first, then Test,
   --  then two attempts of Review.
   function Events return String is
     (Event (1, "run.started", "Build")
      & Session (2, "Build", 1, 1, "null")
      & Session (3, "Build", 1, 2, "'tree-1'")
      & Session (4, "Test", 2, 1, "'tree-2'")
      & Event (5, "step.started", "Review")
      & Session (6, "Review", 3, 1, "'tree-3'")
      & Session (7, "Review", 3, 2, "'tree-4'"));

   --  A wait for the answer to a question Review asked.
   function Waiting
     (Kind    : Waits.Wait_Kind := Waits.Question;
      Visit   : Positive := 3;
      Attempt : Positive := 2;
      Session : String := "s-1") return Optional_Text.Option
   is
      Wait : constant Waits.Wait :=
        (Kind        => Kind,
         Step        => U ("Review"),
         Visit       => Visit,
         Attempt     => Attempt,
         Question    => U ("Which colour?"),
         Harness     => Harnesses.Codex,
         Permissions => Permission_Levels.Default,
         Session     =>
           (if Session = "" then Optional_Text.None
            else Optional_Text.Of_Value (U (Session))),
         Directory   => U ("/work"),
         Home        => U ("/home"),
         Day         => U ("2026/12/17"),
         Since       => U ("t"),
         others      => <>);
   begin
      return Optional_Text.Of_Value
        (U (JSON.To_String (Waits.To_JSON (Wait))));
   end Waiting;

   --  What Read gives for a record no program holds.
   function Accepted
     (Summary : JSON.Value;
      Events  : String := "";
      Waiting : Optional_Text.Option := No_Wait) return Continuation
   is
      Given : constant Continuation_Results.Result :=
        Read (Summary, Events, Waiting, Held => False);
   begin
      if not Continuation_Results.Is_Success (Given) then
         Assert
           (False,
            "refused: " & To_String (Continuation_Results.Error (Given)));
      end if;
      return Continuation_Results.Value (Given);
   end Accepted;

   procedure Check_Refused
     (Summary : JSON.Value; Why : String; Held : Boolean := False)
   is
      Given : constant Continuation_Results.Result :=
        Read (Summary, "", No_Wait, Held);
   begin
      Assert
        (not Continuation_Results.Is_Success (Given), "refused: " & Why);
      Assert
        (To_String (Continuation_Results.Error (Given)) = Why,
         "expected '" & Why & "' and got '"
         & To_String (Continuation_Results.Error (Given)) & "'");
   end Check_Refused;

   procedure A_Failed_Run_Goes_On (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Seen : constant Continuation :=
        Accepted (Summary (Failed_At_Review), Events);
   begin
      Assert (To_String (Seen.Id) = "exec-1", "its id");
      Assert (To_String (Seen.Pipeline) = "Ship", "its pipeline");
      Assert (To_String (Seen.Directory) = "/work", "its folder");
      Assert (To_String (Seen.Started) = "t1", "when it started");
      Assert
        (Seen.Selection.Chosen
         and then Seen.Selection.Harness = Harnesses.Codex
         and then To_String (Seen.Selection.Model.Value) = "m"
         and then not Seen.Selection.Effort.Found,
         "its selection");
      Assert
        (To_String (Seen.Parent.Execution) = "exec-0"
         and then To_String (Seen.Parent.Step) = "Call"
         and then Seen.Parent.Visit = 4,
         "its parent");
      Assert
        (Seen.Run = At_Review,
         "the state before the failed step, running and without a failure");
   end A_Failed_Run_Goes_On;

   procedure An_Interrupted_Run_Goes_On (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Plain : constant JSON.Value :=
        Recorders.Summary
          ("exec-1", "t1", "", At_Review, Directory => "/work");
      Seen  : constant Continuation := Accepted (Plain);
   begin
      Assert (Seen.Run = At_Review, "the recorded state");
      Assert (not Seen.Selection.Chosen, "no selection");
      Assert (not Inspection.Has_Parent (Seen.Parent), "no parent");
      Assert
        (Seen.Last_Event = 0 and then Seen.Attempts = 0
         and then not Seen.First_Snapshot.Found and then not Seen.Child.Found,
         "a run without events");
   end An_Interrupted_Run_Goes_On;

   procedure A_Run_That_Is_Not_Over_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Done : States.State := At_Review;
   begin
      Done.Status := States.Completed;
      Done.Current_Step := Null_Unbounded_String;
      Check_Refused (Summary (Done), "exec-1 has completed");
      Check_Refused
        (Summary (At_Review), "exec-1 is still running", Held => True);
   end A_Run_That_Is_Not_Over_Is_Refused;

   procedure A_Missing_Member_Is_Named (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Whole : constant JSON.Value := Summary (At_Review);
      State : constant JSON.Value := JSON.Member_Value (Whole, "state");
      Start : constant String :=
        "exec-1 cannot be continued: its record has ";

      function With_State (Item : JSON.Value) return JSON.Value is
        (Changed (Whole, "state", [(Key => U ("state"), Item => Item)]));
   begin
      Check_Refused (Changed (Whole, "state"), Start & "no state");
      Check_Refused
        (With_State (Changed (State, "initial_input")), Start & "no input");
      Check_Refused (Changed (Whole, "directory"), Start & "no folder");
      Check_Refused
        (With_State (Changed (State, "steps_run")),
         Start & "a state that cannot be read: document: 'steps_run' is "
         & "missing");
      Check_Refused
        (Changed
           (Whole, "selection",
            [(Key  => U ("selection"),
              Item => JSON.Parse (J ("{'harness':'Other'}")).Item)]),
         Start & "a selection that cannot be used: 'Other' is not a harness");
   end A_Missing_Member_Is_Named;

   procedure An_Asking_Run_Asks_Again (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Asked : constant Recorders.Open_Question :=
        (Present => True,
         State   => Asking_After_Review,
         Before  => At_Review);

      procedure Check (Run : States.State; What : String) is
         Seen : constant Continuation :=
           Accepted (Summary (Run, Asked), Events, Waiting (Waits.Edge));
      begin
         Assert (Seen.Run = Asking_After_Review, What & ": it asks");
         Assert (Seen.Before = At_Review, What & ": the state before");
         Assert
           (Seen.Attempts = 2, What & ": attempts of the finished step");
         Assert
           (Seen.Pending.Found
            and then Seen.Pending.Value.Kind = Waits.Edge
            and then To_String (Seen.Pending.Value.Session.Value) = "s-1",
            What & ": the session of the finished step");
         Assert
           (To_String (Seen.Visit_Snapshot.Value) = "tree-4",
            What & ": the snapshot of its last attempt");
         Assert
           (not Accepted (Summary (Run, Asked), Events, Waiting).Pending.Found,
            What & ": no agent's question");
      end Check;
   begin
      Check (Asking_After_Review, "interrupted");
      Check (Failed_At_Review (Failures.Unanswered), "unanswered");
      Check_Refused
        (Summary (Asking_After_Review),
         "exec-1 cannot be continued: its record has no state before the "
         & "step Review");
   end An_Asking_Run_Asks_Again;

   procedure A_Waiting_Question_Is_Kept (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Run : constant JSON.Value := Summary (At_Review);

      procedure Check_None (Wait : Optional_Text.Option; What : String) is
      begin
         Assert
           (not Accepted (Run, Events, Wait).Pending.Found,
            "no question: " & What);
      end Check_None;

      Seen : constant Continuation := Accepted (Run, Events, Waiting);
   begin
      Assert
        (Seen.Pending.Found
         and then To_String (Seen.Pending.Value.Question) = "Which colour?"
         and then To_String (Seen.Pending.Value.Session.Value) = "s-1",
         "the question with its session");
      Check_None (No_Wait, "nothing was waited for");
      Check_None (Waiting (Session => ""), "no session to go on with");
      Check_None (Waiting (Visit => 2), "another visit");
      Check_None (Waiting (Attempt => 1), "an earlier attempt");
      Check_None
        (Optional_Text.Of_Value (U ("{""kind"":")), "not a whole document");
   end A_Waiting_Question_Is_Kept;

   procedure The_Events_Are_Counted (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Run     : constant JSON.Value := Summary (At_Review);
      Cut     : constant String := J ("{'sequence':8,'kind':'session.sta");
      Seen    : constant Continuation := Accepted (Run, Events & Cut);
      Parents : constant Continuation :=
        Accepted
          (Run,
           Event
             (1, "child.started", "Build",
              "{'child':'exec-a','visit':1,'attempt':3}")
           & Event
               (2, "child.started", "Review",
                "{'child':'exec-b','visit':3,'attempt':1}")
           & Event
               (3, "child.started", "Review",
                "{'child':'exec-c','visit':3,'attempt':2}"));
   begin
      Assert (Seen.Last_Event = 7, "the last whole event");
      Assert (Seen.Attempts = 2, "the attempts of the current visit");
      Assert
        (To_String (Seen.First_Snapshot.Value) = "tree-1",
         "the first snapshot that was taken");
      Assert (not Seen.Child.Found, "no child run");
      Assert (Parents.Attempts = 2, "an attempt that only started a child");
      Assert
        (To_String (Parents.Child.Value) = "exec-c",
         "the last child run of the visit");
      Assert
        (Accepted (Run, Session (1, "Build", 1, 1, "null")).Attempts = 0,
         "a visit that was not begun");
   end The_Events_Are_Counted;

   function Step (Name : String) return Resolved.Step is
     (Name => U (Name), Harness => Harnesses.Claude, others => <>);

   --  The steps Build and Review, with an edge each way and one from Review
   --  to itself.
   function Sample return Resolved.Pipeline is
      Result : Resolved.Pipeline;
   begin
      Result.Name := U ("Ship");
      Result.Steps.Append (Step ("Build"));
      Result.Steps.Append (Step ("Review"));
      Result.Edges.Append
        (Resolved.Edge'
           (From => U ("Build"), To => U ("Review"), others => <>));
      Result.Edges.Append
        (Resolved.Edge'
           (From => U ("Review"), To => U ("Build"), others => <>));
      Result.Edges.Append
        (Resolved.Edge'
           (From             => U ("Review"),
            To               => U ("Review"),
            While_Decreasing => U ("left"),
            others           => <>));
      return Result;
   end Sample;

   function Described return JSON.Value is
      Settings : Configs.Config;
   begin
      return Descriptions.Describe (Sample, Settings);
   end Described;

   procedure Check_Lines
     (Found : Text_Lists.Vector; Expected : String; What : String)
   is
      Joined : Unbounded_String;
   begin
      for Line of Found loop
         Append (Joined, Line & LF);
      end loop;
      Assert
        (To_String (Joined) = Expected, What & ": " & To_String (Joined));
   end Check_Lines;

   procedure The_Same_Steps_And_Edges_Fit (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Now : Resolved.Pipeline := Sample;
   begin
      Check_Lines (Differences (Described, Now), "", "the same pipeline");
      Now.Max_Steps := 7;
      Now.Steps (1).Harness := Harnesses.Codex;
      Now.Steps (1).Timeout_Seconds := 90;
      Now.Steps (2).Retries := 3;
      Now.Steps (2).Assignment := (Present => True, Text => U ("Look."));
      Now.Edges (2).Has_Guard := True;
      Now.Edges (2).Guard := JSON.Make_Boolean (True);
      Now.Edges (2).Max_Iterations := 5;
      Now.Edges (2).Ask := True;
      Check_Lines
        (Differences (Described, Now), "",
         "other prompts, limits, guards and harness");
   end The_Same_Steps_And_Edges_Fit;

   procedure Every_Difference_Has_A_Line (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Now : Resolved.Pipeline := Sample;
   begin
      Now.Steps.Replace_Element (2, Step ("Check"));
      Check_Lines
        (Differences (Described, Now),
         "step 2 was Review and is now Check" & LF, "a renamed step");

      Now := Sample;
      Now.Steps.Delete_Last;
      Now.Edges.Delete_Last;
      Now.Edges.Delete_Last;
      Check_Lines
        (Differences (Described, Now),
         "step 2 was Review and is now gone" & LF
         & "edge 2 was Review -> Build and is now gone" & LF
         & "edge 3 was Review -> Review with While_Decreasing left and is "
         & "now gone" & LF,
         "a step and edges that are gone");

      Now := Sample;
      Now.Steps.Append (Step ("Ship"));
      Now.Edges.Append
        (Resolved.Edge'
           (From => U ("Review"), To => U ("Ship"), others => <>));
      Check_Lines
        (Differences (Described, Now),
         "step 3 is new: Ship" & LF & "edge 4 is new: Review -> Ship" & LF,
         "a step and an edge that are new");

      Now := Sample;
      Now.Edges (1).To := U ("Build");
      Now.Edges (2).From := U ("Build");
      Now.Edges (3).While_Decreasing := Null_Unbounded_String;
      Check_Lines
        (Differences (Described, Now),
         "edge 1 was Build -> Review and is now Build -> Build" & LF
         & "edge 2 was Review -> Build and is now Build -> Build" & LF
         & "edge 3 was Review -> Review with While_Decreasing left and is "
         & "now Review -> Review" & LF,
         "edges with other ends or without While_Decreasing");

      Check_Lines
        (Differences (JSON.Null_Value, Sample),
         "the record does not say which steps and edges the pipeline had"
         & LF,
         "a record without a description");
   end Every_Difference_Has_A_Line;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Continuations");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Failed_Run_Goes_On'Access,
         "A failed run goes on from the state before the failed step");
      Register_Routine
        (T, An_Interrupted_Run_Goes_On'Access,
         "An interrupted run goes on from its recorded state");
      Register_Routine
        (T, A_Run_That_Is_Not_Over_Is_Refused'Access,
         "A completed run and one a program holds are refused");
      Register_Routine
        (T, A_Missing_Member_Is_Named'Access,
         "A record that misses something is refused with what it is");
      Register_Routine
        (T, An_Asking_Run_Asks_Again'Access,
         "A run that asked about an edge goes on asking");
      Register_Routine
        (T, A_Waiting_Question_Is_Kept'Access,
         "A question of the last attempt is kept when it has a session");
      Register_Routine
        (T, The_Events_Are_Counted'Access,
         "Attempts, snapshot, child run and last event come from the events");
      Register_Routine
        (T, The_Same_Steps_And_Edges_Fit'Access,
         "A pipeline with the same steps and edges has no difference");
      Register_Routine
        (T, Every_Difference_Has_A_Line'Access,
         "Each changed, missing and new step and edge has a line");
   end Register_Tests;

end Synapse.Pipeline.Continuations.Tests;
