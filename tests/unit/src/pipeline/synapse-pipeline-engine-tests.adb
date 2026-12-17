with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Child_Runs;
with Synapse.Pipeline.Choices;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Fake_Children;
with Synapse.Pipeline.Routing;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Scripted_Runners;
with Synapse.Pipeline.Scripts;
with Synapse.Pipeline.Sessions;

package body Synapse.Pipeline.Engine.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Failures.Failure_Kind;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   package JSON renames Synapse.Core.JSON;

   use type Child_Runs.Child_Ending;
   use type Choices.Pick_Source;
   use type JSON.Kind;
   use type Routing.Count_Vectors.Vector;

   --  What every scripted answer is made of.
   function Done (Outcome : String; Summary : String := "ok") return String is
     ("{""outcome"":""" & Outcome & """,""summary"":""" & Summary
      & """,""data"":{}}");

   procedure Add_Step
     (P : in out Resolved.Pipeline; Name : String; Retries : Natural := 0;
      Timeout : Natural := 0; Outcomes : String := "") is
   begin
      P.Steps.Append
        (Resolved.Step'
           (Name => To_Unbounded_String (Name), Harness => Harnesses.Claude,
            Retries => Retries, Timeout_Seconds => Timeout,
            Outcomes =>
              (if Outcomes = "" then JSON.Null_Value
               else JSON.Parse (Outcomes).Item),
            others => <>));
   end Add_Step;

   Two_Outcomes : constant String :=
     "{""Done"": ""It is done."", ""Blocked"": ""It cannot go on.""}";

   procedure Add_Edge
     (P : in out Resolved.Pipeline; From, To : String; Guard : String := "";
      Max : Natural := 0; Extensions : Natural := 0; Ask : Boolean := False)
   is
      Parsed : constant JSON.Parse_Result :=
        JSON.Parse (if Guard = "" then "null" else Guard);
   begin
      P.Edges.Append
        (Resolved.Edge'
           (From => To_Unbounded_String (From), To => To_Unbounded_String (To),
            Has_Guard => Guard /= "", Guard => Parsed.Item,
            Max_Iterations => Max, Max_Extensions => Extensions,
            Ask => Ask,
            While_Decreasing => Null_Unbounded_String));
   end Add_Edge;

   Changes_Requested : constant String :=
     "{""=="": [{""var"": ""outcome""}, ""Changes_Requested""]}";

   --  A runner answering from the script.
   function Runner_For (Text : String) return Scripted_Runners.Scripted_Runner
   is
      R : constant Scripted_Runners.Script_Results.Result :=
        Scripted_Runners.Parse (Text);
   begin
      Assert
        (Scripted_Runners.Script_Results.Is_Success (R),
         "the script parses: "
         & (if Scripted_Runners.Script_Results.Is_Success (R) then ""
            else To_String (Scripted_Runners.Script_Results.Error (R))));
      return Scripted_Runners.Create
        (Scripted_Runners.Script_Results.Value_Or (R, Scripts.Empty));
   end Runner_For;

   function Start (P : Resolved.Pipeline) return States.State is
     (States.Initial (P, JSON.Parse ("{""task"":""x""}").Item));

   Settings : constant Configs.Config := (others => <>);

   --  The names of the steps a run goes through, in order, to its end.
   function Trail
     (P      : Resolved.Pipeline;
      Runner : in out Session_Runner.Runner'Class;
      Final  : out States.State) return String
   is
      Visited : Unbounded_String;
      Run     : States.State := Start (P);
   begin
      for Guard in 1 .. 100 loop
         exit when States.Is_Terminal (Run);
         Append (Visited, To_String (Run.Current_Step) & " ");
         Run := Execute_Step (P, Run, Settings, Runner);
      end loop;
      Final := Run;
      return To_String (Visited);
   end Trail;

   procedure A_Pipeline_Runs_Its_Steps_In_Order (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
   begin
      P.Name := To_Unbounded_String ("Straight");
      Add_Step (P, "A");
      Add_Step (P, "B");
      Add_Step (P, "C");
      declare
         R : Scripted_Runners.Scripted_Runner :=
           Runner_For
             ("{""A"":[" & Done ("Done", "from A") & "],""B"":["
              & Done ("Done") & "],""C"":[" & Done ("Done", "last") & "]}");
         Run : States.State := Start (P);
      begin
         Run := Execute_Step (P, Run, Settings, R);
         Assert
           (Run.Status = States.Running
            and then To_String (Run.Current_Step) = "B"
            and then Run.Steps_Run = 1,
            "after A the run is at B");
         Assert
           (JSON.As_String (JSON.Member_Value (Run.Previous_Output, "summary"))
            = "from A",
            "holding A's result");
         Assert
           (JSON.Has_Member (Run.Initial_Input, "task"),
            "and the input it began with");
         Run := Execute_Step (P, Run, Settings, R);
         Run := Execute_Step (P, Run, Settings, R);
         Assert
           (Run.Status = States.Completed
            and then Length (Run.Current_Step) = 0
            and then Run.Steps_Run = 3,
            "past the last step it is completed");
         Assert
           (JSON.As_String (JSON.Member_Value (Run.Previous_Output, "summary"))
            = "last",
            "and its output is the last step's result");
      end;
   end A_Pipeline_Runs_Its_Steps_In_Order;

   procedure A_Review_Loop_Goes_Back_Then_Completes
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "Develop");
      Add_Step (P, "Test");
      Add_Step (P, "Review");
      Add_Edge (P, "Review", "Develop", Changes_Requested, 5);
      declare
         R : Scripted_Runners.Scripted_Runner :=
           Runner_For
             ("{""Develop"":[" & Done ("Done") & "," & Done ("Done")
              & "],""Test"":[" & Done ("Passed") & "," & Done ("Passed")
              & "],""Review"":[" & Done ("Changes_Requested") & ","
              & Done ("Approved") & "]}");
         Final : States.State;
         Path  : constant String := Trail (P, R, Final);
      begin
         Assert
           (Path = "Develop Test Review Develop Test Review ",
            "it goes back to Develop once: " & Path);
         Assert
           (Final.Status = States.Completed and then Final.Steps_Run = 6
            and then Final.Fired (1) = 1,
            "six steps in all, the edge fired once");
      end;
   end A_Review_Loop_Goes_Back_Then_Completes;

   procedure An_Edge_At_Its_Bound_Falls_Through (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "Develop");
      Add_Step (P, "Review");
      Add_Edge (P, "Review", "Develop", Changes_Requested, 1);
      declare
         R : Scripted_Runners.Scripted_Runner :=
           Runner_For
             ("{""Develop"":[" & Done ("Done") & "," & Done ("Done")
              & "],""Review"":[" & Done ("Changes_Requested") & ","
              & Done ("Changes_Requested") & "]}");
         Final : States.State;
         Path  : constant String := Trail (P, R, Final);
      begin
         Assert
           (Path = "Develop Review Develop Review ",
            "it goes back once: " & Path);
         Assert
           (Final.Status = States.Completed and then Final.Fired (1) = 1,
            "and the second time falls through, the last step, to completion");
      end;
   end An_Edge_At_Its_Bound_Falls_Through;

   procedure A_Step_Is_Retried_After_An_Error_Or_A_Bad_Result
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "A", Retries => 2);
      declare
         R : Scripted_Runners.Scripted_Runner :=
           Runner_For
             ("{""A"":[{""fail"":""timeout""},"
              & "{""fail"":""result_contract_failure""}," & Done ("Done")
              & "]}");
         Run : constant States.State :=
           Execute_Step (P, Start (P), Settings, R);
      begin
         Assert
           (Run.Status = States.Completed and then Run.Steps_Run = 1
            and then Scripted_Runners.Remaining (R, "A") = 0,
            "the third try gives a result, and one step is counted");
      end;
   end A_Step_Is_Retried_After_An_Error_Or_A_Bad_Result;

   procedure A_Step_Out_Of_Retries_Fails_The_Run (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "A", Retries => 1);
      Add_Step (P, "B");
      declare
         R : Scripted_Runners.Scripted_Runner :=
           Runner_For
             ("{""A"":[{""fail"":""timeout""},{""fail"":""execution_error"","
              & """message"":""crashed""}," & Done ("Done") & "]}");
         Before : constant States.State := Start (P);
         Run    : constant States.State :=
           Execute_Step (P, Before, Settings, R);
      begin
         Assert
           (Run.Status = States.Failed
            and then Run.Failure.Kind = Failures.Execution_Error
            and then To_String (Run.Failure.Step) = "A"
            and then To_String (Run.Failure.Message) = "crashed",
            "the last failure is the run's");
         Assert
           (To_String (Run.Current_Step) = "A" and then Run.Steps_Run = 0
            and then Run.Fired = Before.Fired
            and then JSON.Kind_Of (Run.Previous_Output) = JSON.JSON_Null,
            "and nothing moved: it is still at A with no output");
         Assert
           (Scripted_Runners.Remaining (R, "A") = 1,
            "two tries were made, no more");
      end;
   end A_Step_Out_Of_Retries_Fails_The_Run;

   procedure A_Used_Up_Quota_Is_Not_Retried (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "A", Retries => 3);
      declare
         R : Scripted_Runners.Scripted_Runner :=
           Runner_For
             ("{""A"":[{""fail"":""quota_exhausted"",""reset"":""09:00""},"
              & Done ("Done") & "]}");
         Run : constant States.State :=
           Execute_Step (P, Start (P), Settings, R);
      begin
         Assert
           (Run.Status = States.Failed
            and then Run.Failure.Kind = Failures.Quota_Exhausted
            and then Run.Failure.Reset.Found,
            "the run fails with the quota and when it resets");
         Assert
           (Scripted_Runners.Remaining (R, "A") = 1,
            "the runner was asked once, not four times");
      end;
   end A_Used_Up_Quota_Is_Not_Retried;

   procedure A_Changed_Repository_Is_Not_Retried
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "A", Retries => 3);
      declare
         R : Scripted_Runners.Scripted_Runner :=
           Runner_For
             ("{""A"":[{""fail"":""repository_changed"","
              & """message"":""a.txt changed""}," & Done ("Done") & "]}");
         Run : constant States.State :=
           Execute_Step (P, Start (P), Settings, R);
      begin
         Assert
           (Run.Status = States.Failed
            and then Run.Failure.Kind = Failures.Repository_Changed
            and then To_String (Run.Failure.Step) = "A"
            and then To_String (Run.Failure.Message) = "a.txt changed",
            "the run fails with the kind and the message");
         Assert
           (Scripted_Runners.Remaining (R, "A") = 1,
            "the runner was asked once, not four times");
      end;
   end A_Changed_Repository_Is_Not_Retried;

   procedure An_Unanswered_Question_Is_Not_Retried
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "A", Retries => 3);
      declare
         R : Scripted_Runners.Scripted_Runner :=
           Runner_For
             ("{""A"":[{""fail"":""unanswered"","
              & """message"":""nobody answered""}," & Done ("Done") & "]}");
         Run : constant States.State :=
           Execute_Step (P, Start (P), Settings, R);
      begin
         Assert
           (Run.Status = States.Failed
            and then Run.Failure.Kind = Failures.Unanswered,
            "the run fails as unanswered");
         Assert
           (Scripted_Runners.Remaining (R, "A") = 1,
            "the runner was asked once, not four times");
      end;
   end An_Unanswered_Question_Is_Not_Retried;

   procedure A_Guard_That_Fails_Fails_The_Run (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "A");
      Add_Step (P, "B");
      Add_Edge (P, "A", "B", "{""var"": ""outcome""}");
      declare
         R : Scripted_Runners.Scripted_Runner :=
           Runner_For ("{""A"":[" & Done ("Done") & "]}");
         Run : constant States.State :=
           Execute_Step (P, Start (P), Settings, R);
      begin
         Assert
           (Run.Status = States.Failed
            and then Run.Failure.Kind = Failures.Execution_Error
            and then Ada.Strings.Fixed.Index
                       (To_String (Run.Failure.Message),
                        "edge A -> B: the guard did not come to true or "
                        & "false") > 0,
            "the run fails, naming the edge");
         Assert
           (To_String (Run.Current_Step) = "A" and then Run.Steps_Run = 0
            and then JSON.Kind_Of (Run.Previous_Output) = JSON.JSON_Null,
            "and its result is not taken");
      end;
   end A_Guard_That_Fails_Fails_The_Run;

   procedure A_Run_Stops_At_The_Ceiling (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      P     : Resolved.Pipeline;
      Small : Configs.Config;
   begin
      Small.Step_Ceiling := 2;
      Add_Step (P, "A");
      Add_Edge (P, "A", "A");
      declare
         R : Scripted_Runners.Scripted_Runner :=
           Runner_For
             ("{""A"":[" & Done ("Done") & "," & Done ("Done") & ","
              & Done ("Done") & "]}");
         Run : States.State := Start (P);
      begin
         Run := Execute_Step (P, Run, Small, R);
         Run := Execute_Step (P, Run, Small, R);
         Assert
           (Run.Status = States.Running and then Run.Steps_Run = 2,
            "two steps are allowed");
         Run := Execute_Step (P, Run, Small, R);
         Assert
           (Run.Status = States.Failed
            and then Run.Failure.Kind = Failures.Ceiling_Reached
            and then Run.Steps_Run = 2
            and then Scripted_Runners.Remaining (R, "A") = 1,
            "the third is refused before its session is asked for");
      end;
   end A_Run_Stops_At_The_Ceiling;

   --  A runner that keeps what it is asked, and answers from a script.
   package Request_Vectors is new Ada.Containers.Vectors
     (Positive, Sessions.Session_Request, Sessions."=");

   type Recording_Runner is limited new Session_Runner.Runner with record
      Inner : Scripted_Runners.Scripted_Runner;
      Seen  : Request_Vectors.Vector;
   end record;

   overriding
   function Run_Session
     (R : in out Recording_Runner; Request : Sessions.Session_Request)
      return Sessions.Session_Result
   is
   begin
      R.Seen.Append (Request);
      return R.Inner.Run_Session (Request);
   end Run_Session;

   procedure The_Runner_Is_Asked_With_The_Step_The_State_And_The_Limits
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
      Limits : Configs.Config;
   begin
      Limits.Default_Timeout_Seconds := 600;
      Add_Step (P, "A", Retries => 1, Timeout => 90);
      Add_Step (P, "B");
      declare
         R : Recording_Runner :=
           (Inner =>
              Runner_For
                ("{""A"":[{""fail"":""timeout""}," & Done ("Done", "from A")
                 & "],""B"":[" & Done ("Done") & "]}"),
            Seen => <>);
         Run : States.State := Start (P);
      begin
         Run := Execute_Step (P, Run, Limits, R);
         Run := Execute_Step (P, Run, Limits, R);
         Assert (Natural (R.Seen.Length) = 3, "A twice, then B");
         Assert
           (R.Seen (1).Attempt = 1 and then R.Seen (2).Attempt = 2
            and then R.Seen (3).Attempt = 1,
            "the attempt number counts the retries");
         Assert
           (R.Seen (1).Visit = 1 and then R.Seen (2).Visit = 1
            and then R.Seen (3).Visit = 2,
            "every step of the run has a visit number of its own");
         Assert
           (R.Seen (1).Timeout_Seconds = 90
            and then R.Seen (3).Timeout_Seconds = 600,
            "a step's own timeout, else the configuration's");
         Assert
           (JSON.Kind_Of (R.Seen (2).Previous_Output) = JSON.JSON_Null
            and then JSON.Has_Member (R.Seen (3).Previous_Output, "summary")
            and then JSON.Has_Member (R.Seen (3).Initial_Input, "task"),
            "A's retry has no output before it; B is given A's result and "
            & "the input");
      end;
   end The_Runner_Is_Asked_With_The_Step_The_State_And_The_Limits;

   procedure A_State_At_A_Step_The_Pipeline_Lacks_Fails
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "A");
      declare
         R : Scripted_Runners.Scripted_Runner := Runner_For ("{}");
         Run : States.State := Start (P);
      begin
         Run.Current_Step := To_Unbounded_String ("Elsewhere");
         Run := Execute_Step (P, Run, Settings, R);
         Assert
           (Run.Status = States.Failed
            and then Ada.Strings.Fixed.Index
                       (To_String (Run.Failure.Message),
                        "which the pipeline does not have") > 0,
            "it fails and does not raise");
      end;
   end A_State_At_A_Step_The_Pipeline_Lacks_Fails;

   --  Develop, then Review, which sends the run back to Develop while it asks
   --  for changes.
   function Review_Loop return Resolved.Pipeline is
      P : Resolved.Pipeline;
   begin
      P.Name := To_Unbounded_String ("Loop");
      Add_Step (P, "Develop");
      Add_Step (P, "Review");
      Add_Edge (P, "Review", "Develop", Changes_Requested, Max => 2);
      return P;
   end Review_Loop;

   function Text_Of (Item : States.State) return String is
     (JSON.To_String (States.To_JSON (Item)));

   procedure Advance_Routes_As_A_Step_Does (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      P      : constant Resolved.Pipeline := Review_Loop;
      Output : constant String := Done ("Changes_Requested", "one issue");
      R      : Scripted_Runners.Scripted_Runner :=
        Runner_For ("{""Develop"":[" & Done ("Done") & "],""Review"":["
                    & Output & "]}");
      Run    : States.State := Start (P);
   begin
      Run := Execute_Step (P, Run, Settings, R);
      declare
         By_Step    : constant States.State :=
           Execute_Step (P, Run, Settings, R);
         By_Advance : constant States.State :=
           Advance (P, Run, JSON.Parse (Output).Item);
      begin
         Assert
           (Text_Of (By_Step) = Text_Of (By_Advance),
            "the state is the same: " & Text_Of (By_Advance));
         Assert
           (To_String (By_Advance.Current_Step) = "Develop"
            and then By_Advance.Fired.Last_Index = 1
            and then By_Advance.Fired (1) = 1
            and then By_Advance.Steps_Run = 2,
            "back to Develop along the edge, which has fired once");
      end;
   end Advance_Routes_As_A_Step_Does;

   procedure Advance_Falls_Through_Completes_And_Fails
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P    : constant Resolved.Pipeline := Review_Loop;
      Mine : Resolved.Pipeline := Review_Loop;
      Run  : States.State := Start (P);
   begin
      Run := Advance (P, Run, JSON.Parse (Done ("Done")).Item);
      Assert
        (To_String (Run.Current_Step) = "Review"
         and then Run.Fired (1) = 0,
         "no edge leaves Develop, so the next declared step");
      Run := Advance (P, Run, JSON.Parse (Done ("Approved")).Item);
      Assert
        (Run.Status = States.Completed and then Length (Run.Current_Step) = 0,
         "no guard holds after the last step, so the run completes");
      Assert
        (JSON.As_String (JSON.Member_Value (Run.Previous_Output, "outcome")) =
         "Approved",
         "holding the result that ended it");

      Mine.Edges.Clear;
      Add_Edge (Mine, "Develop", "Review", "{""nope"":[1]}");
      declare
         Failed : constant States.State :=
           Advance (Mine, Start (Mine), JSON.Parse (Done ("Done")).Item);
      begin
         Assert
           (Failed.Status = States.Failed
            and then Failed.Failure.Kind = Failures.Execution_Error
            and then Failed.Steps_Run = 0,
            "a guard that fails fails the run, which stays as it was");
      end;

      declare
         Lost : States.State := Start (P);
      begin
         Lost.Current_Step := To_Unbounded_String ("Gone");
         Assert
           (Advance (P, Lost, JSON.Parse (Done ("Done")).Item).Status =
            States.Failed,
            "a step the pipeline lacks fails the run");
      end;
   end Advance_Falls_Through_Completes_And_Fails;

   procedure Hold_To_Ceiling_Fails_Only_A_Run_That_Is_Over
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P     : constant Resolved.Pipeline := Review_Loop;
      Small : Configs.Config := Settings;
      Run   : States.State := Start (P);
   begin
      Small.Step_Ceiling := 2;
      Run.Steps_Run := 1;
      Assert
        (Text_Of (Hold_To_Ceiling (P, Run, Small)) = Text_Of (Run),
         "below the ceiling the run is unchanged");
      Run.Steps_Run := 2;
      declare
         Held : constant States.State := Hold_To_Ceiling (P, Run, Small);
      begin
         Assert
           (Held.Status = States.Failed
            and then Held.Failure.Kind = Failures.Ceiling_Reached
            and then To_String (Held.Failure.Step) = "Develop",
            "at the ceiling the step that would run next is the one that "
            & "fails");
      end;
      Run.Status := States.Completed;
      Assert
        (Hold_To_Ceiling (P, Run, Small).Status = States.Completed,
         "a run that is over is left as it is");
   end Hold_To_Ceiling_Fails_Only_A_Run_That_Is_Over;

   procedure A_Run_Without_A_Limit_Takes_Every_Step
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P    : Resolved.Pipeline;
      None : Configs.Config;
      Run  : States.State;
   begin
      Add_Step (P, "A");
      Run := Start (P);
      Run.Steps_Run := 100_000;
      Assert
        (Text_Of (Hold_To_Ceiling (P, Run, None)) = Text_Of (Run),
         "no limit by default");
      declare
         R : Scripted_Runners.Scripted_Runner :=
           Runner_For ("{""A"":[" & Done ("Done") & "]}");
      begin
         Run := Execute_Step (P, Run, None, R);
         Assert (Run.Status = States.Completed, "and the step runs");
      end;
   end A_Run_Without_A_Limit_Takes_Every_Step;

   --  A yes allows as many steps again as the limit, from the steps the run
   --  has taken, whatever the limit was before.
   procedure More_Steps_Are_Allowed_From_Where_The_Run_Is
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P     : Resolved.Pipeline;
      Small : Configs.Config;
      Run   : States.State;

      procedure Check (Steps : Natural; Over : Boolean; Label : String) is
         Now : States.State := Run;
      begin
         Now.Steps_Run := Steps;
         Assert
           ((Hold_To_Ceiling (P, Now, Small).Status = States.Failed) = Over,
            Label);
      end Check;
   begin
      Small.Step_Ceiling := 3;
      Add_Step (P, "A");
      Run := Start (P);
      Run.Steps_Run := 3;
      Check (3, True, "the limit is reached");
      Run := Allow_More_Steps (Run);
      Assert (Run.Extra_Steps = 3, "three more");
      Check (5, False, "below twice the limit");
      Check (6, True, "twice the limit is reached");
      Run.Steps_Run := 6;
      Run := Allow_More_Steps (Run);
      Check (8, False, "below three times the limit");
      Check (9, True, "three times the limit is reached");
      Run.Extra_Steps := 0;
      Run.Steps_Run := 20;
      Run := Allow_More_Steps (Run);
      Check (22, False, "a limit that was lowered is still three more");
      Check (23, True, "and not more than that");
   end More_Steps_Are_Allowed_From_Where_The_Run_Is;

   --  Check, then Build, with Check sending the run to End on Discussing.
   function Gate return Resolved.Pipeline is
      P : Resolved.Pipeline;
   begin
      P.Name := To_Unbounded_String ("Gate");
      Add_Step (P, "Check");
      Add_Step (P, "Build");
      Add_Edge
        (P, "Check", "End",
         "{""=="": [{""var"": ""outcome""}, ""Discussing""]}", Max => 1);
      return P;
   end Gate;

   procedure An_Edge_To_End_Completes_The_Run (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      P : constant Resolved.Pipeline := Gate;
   begin
      declare
         Ended : constant States.State :=
           Advance (P, Start (P), JSON.Parse (Done ("Discussing")).Item);
      begin
         Assert
           (Ended.Status = States.Completed
            and then Length (Ended.Current_Step) = 0
            and then Ended.Steps_Run = 1
            and then Ended.Fired (1) = 1,
            "the edge fires and the run is complete: " & Text_Of (Ended));
         Assert
           (JSON.As_String
              (JSON.Member_Value (Ended.Previous_Output, "outcome")) =
            "Discussing",
            "the result of the step that ended it");
      end;
      declare
         Open : constant States.State :=
           Advance (P, Start (P), JSON.Parse (Done ("Ready")).Item);
      begin
         Assert
           (Open.Status = States.Running
            and then To_String (Open.Current_Step) = "Build"
            and then Open.Fired (1) = 0,
            "a guard that does not hold falls to the next step");
      end;
      declare
         Spent : States.State := Start (P);
      begin
         Spent.Fired.Replace_Element (1, 1);
         Assert
           (To_String
              (Advance (P, Spent, JSON.Parse (Done ("Discussing")).Item)
                 .Current_Step) = "Build",
            "an edge to End at its bound is passed over like any other");
      end;
   end An_Edge_To_End_Completes_The_Run;

   procedure A_Run_Ends_At_End_Without_Running_The_Rest
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : constant Resolved.Pipeline := Gate;
      R : Scripted_Runners.Scripted_Runner :=
        Runner_For ("{""Check"":[" & Done ("Discussing") & "]}");
      Final : States.State;
   begin
      Assert
        (Trail (P, R, Final) = "Check ",
         "only Check ran, and Build, which has no answer, was not asked");
      Assert (Final.Status = States.Completed, "and the run is complete");
   end A_Run_Ends_At_End_Without_Running_The_Rest;

   procedure An_Undeclared_Outcome_Is_A_Bad_Result_And_Is_Retried
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "A", Retries => 1, Outcomes => Two_Outcomes);
      declare
         R : Scripted_Runners.Scripted_Runner :=
           Runner_For
             ("{""A"":[" & Done ("Dnoe") & "," & Done ("Blocked") & "]}");
         Run : constant States.State :=
           Execute_Step (P, Start (P), Settings, R);
      begin
         Assert
           (Run.Status = States.Completed
            and then Scripted_Runners.Remaining (R, "A") = 0,
            "the wrong word was tried again and the right one taken");
      end;
   end An_Undeclared_Outcome_Is_A_Bad_Result_And_Is_Retried;

   procedure A_Step_That_Keeps_Answering_Off_Its_Outcomes_Fails_The_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "A", Outcomes => Two_Outcomes);
      declare
         R : Scripted_Runners.Scripted_Runner :=
           Runner_For ("{""A"":[" & Done ("Approved") & "]}");
         Run : constant States.State :=
           Execute_Step (P, Start (P), Settings, R);
      begin
         Assert
           (Run.Status = States.Failed
            and then Run.Failure.Kind = Failures.Result_Contract_Failure
            and then To_String (Run.Failure.Step) = "A"
            and then Ada.Strings.Fixed.Index
                       (To_String (Run.Failure.Message),
                        "the outcome 'Approved' is not one this step "
                        & "declares: Done, Blocked") > 0,
            "the failure names the word and the ones there are");
      end;
   end A_Step_That_Keeps_Answering_Off_Its_Outcomes_Fails_The_Run;

   procedure A_Step_Without_Outcomes_Takes_Any_Word (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "A");
      declare
         R : Scripted_Runners.Scripted_Runner :=
           Runner_For ("{""A"":[" & Done ("Anything_At_All") & "]}");
         Run : constant States.State :=
           Execute_Step (P, Start (P), Settings, R);
      begin
         Assert (Run.Status = States.Completed, "any word will do");
      end;
   end A_Step_Without_Outcomes_Takes_Any_Word;

   procedure A_Result_Handed_In_From_Outside_Is_Held_To_The_Outcomes_Too
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "A", Outcomes => Two_Outcomes);
      declare
         Bad  : constant States.State :=
           Advance (P, Start (P), JSON.Parse (Done ("Approved")).Item);
         Good : constant States.State :=
           Advance (P, Start (P), JSON.Parse (Done ("Done")).Item);
      begin
         Assert
           (Bad.Status = States.Failed
            and then Bad.Failure.Kind = Failures.Result_Contract_Failure
            and then Bad.Steps_Run = 0,
            "an undeclared word fails the run without moving it");
         Assert (Good.Status = States.Completed, "a declared one goes on");
      end;
   end A_Result_Handed_In_From_Outside_Is_Held_To_The_Outcomes_Too;

   --  A scripted answer that ends with Outcome and holds Data.
   function With_Data (Outcome, Data : String) return String is
     ("{""outcome"":""" & Outcome & """,""summary"":""ok"",""data"":" & Data
      & "}");

   --  A step's `Data`: a required `item`.
   Item_Data : constant String :=
     "{""fields"": {""item"": {""type"": ""string"", ""required"": true, "
     & """description"": ""The item.""}}}";

   --  The member Name of Output's `data`, as text; "" when it has none.
   function Data_Text (Output : JSON.Value; Name : String) return String is
   begin
      if JSON.Kind_Of (Output) /= JSON.JSON_Object
        or else not JSON.Has_Member (Output, "data")
        or else not JSON.Has_Member (JSON.Member_Value (Output, "data"), Name)
      then
         return "";
      end if;
      return JSON.As_String
               (JSON.Member_Value (JSON.Member_Value (Output, "data"), Name));
   end Data_Text;

   procedure Data_That_Breaks_The_Declaration_Is_Retried_With_The_Problems
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "A", Retries => 1);
      P.Steps (1).Data := JSON.Parse (Item_Data).Item;
      declare
         R : Recording_Runner :=
           (Inner =>
              Runner_For
                ("{""A"":[" & Done ("Done") & ","
                 & With_Data ("Done", "{""item"":""one""}") & "]}"),
            Seen  => <>);
         Run : constant States.State :=
           Execute_Step (P, Start (P), Settings, R);
      begin
         Assert
           (Run.Status = States.Completed
            and then Data_Text (Run.Previous_Output, "item") = "one",
            "the second answer is taken");
         Assert
           (R.Seen (1).Refused.Is_Empty,
            "the first attempt has nothing refused");
         Assert
           (Natural (R.Seen (2).Refused.Length) = 1
            and then To_String (R.Seen (2).Refused (1)) =
                     "data.item: required field is missing",
            "the retry is told what was wrong with the first answer");
      end;
   end Data_That_Breaks_The_Declaration_Is_Retried_With_The_Problems;

   procedure Data_Still_Wrong_After_The_Retries_Fails_The_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "A", Retries => 1);
      P.Steps (1).Data := JSON.Parse (Item_Data).Item;
      declare
         R : Scripted_Runners.Scripted_Runner :=
           Runner_For
             ("{""A"":[" & Done ("Done") & ","
              & With_Data ("Done", "{""item"":1}") & "]}");
         Run : constant States.State :=
           Execute_Step (P, Start (P), Settings, R);
      begin
         Assert
           (Run.Status = States.Failed
            and then Run.Failure.Kind = Failures.Result_Contract_Failure
            and then To_String (Run.Failure.Step) = "A"
            and then Ada.Strings.Fixed.Index
                       (To_String (Run.Failure.Message), "data.item") > 0,
            "the run fails, naming the field: "
            & To_String (Run.Failure.Message));
         Assert
           (Run.Steps_Run = 0
            and then Scripted_Runners.Remaining (R, "A") = 0,
            "after both tries, without moving");
      end;
      declare
         Bad : constant States.State :=
           Advance (P, Start (P), JSON.Parse (Done ("Done")).Item);
      begin
         Assert
           (Bad.Status = States.Failed
            and then Bad.Failure.Kind = Failures.Result_Contract_Failure,
            "a result handed in from outside is held to the data too");
      end;
   end Data_Still_Wrong_After_The_Retries_Fails_The_Run;

   procedure A_Step_Without_Data_Is_Not_Checked (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "A");
      Add_Step (P, "B");
      declare
         R : Scripted_Runners.Scripted_Runner :=
           Runner_For
             ("{""A"":["
              & With_Data ("Done", "{""task_note"":""t.md"",""extra"":1}")
              & "],""B"":[" & Done ("Done") & "]}");
         Final : States.State;
      begin
         Assert
           (Trail (P, R, Final) = "A B "
            and then Final.Status = States.Completed,
            "A's undeclared extra field is not refused");
         Assert
           (Data_Text (Final.Previous_Output, "task_note") = "",
            "and B's result is held as given, without A's task_note");
      end;
   end A_Step_Without_Data_Is_Not_Checked;

   --  A pipeline of Work and Check: Work repeats while data.left decreases,
   --  then goes to Check, which may send it back twice.
   function Progress_Loop return Resolved.Pipeline is
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "Work");
      Add_Step (P, "Check");
      P.Edges.Append
        (Resolved.Edge'
           (From => To_Unbounded_String ("Work"),
            To => To_Unbounded_String ("Work"),
            While_Decreasing => To_Unbounded_String ("left"), others => <>));
      Add_Edge (P, "Work", "Check");
      Add_Edge (P, "Check", "Work", Max => 2);
      return P;
   end Progress_Loop;

   function Left (N : Integer) return String is
     ("{""outcome"":""x"",""summary"":""s"",""data"":{""left"":"
      & Ada.Strings.Fixed.Trim (Integer'Image (N), Ada.Strings.Left)
      & "}}");

   procedure A_Decreasing_Loop_Starts_Afresh_When_Reached_Again
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P   : constant Resolved.Pipeline := Progress_Loop;
      Run : States.State := Start (P);

      procedure Step (N : Integer; At_Step, Label : String) is
      begin
         Run := Advance (P, Run, JSON.Parse (Left (N)).Item);
         Assert
           (To_String (Run.Current_Step) = At_Step,
            Label & ": at " & To_String (Run.Current_Step));
      end Step;
   begin
      Step (3, "Work", "the first round");
      Step (2, "Work", "lower");
      Step (2, "Check", "no lower, so on");
      Assert (Run.Last_Values.Is_Empty, "nothing is compared elsewhere");
      Step (0, "Work", "sent back");
      Step (9, "Work", "a higher value than before, compared afresh");
      Step (8, "Work", "and then lower");
      Assert
        (Run.Fired (1) = 4 and then Run.Uncounted_Steps = 4,
         "each round the edge started is not counted");
   end A_Decreasing_Loop_Starts_Afresh_When_Reached_Again;

   procedure Rounds_Of_A_Decreasing_Loop_Are_Not_Held_To_The_Ceiling
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P     : constant Resolved.Pipeline := Progress_Loop;
      Small : Configs.Config;
      R     : Scripted_Runners.Scripted_Runner :=
        Runner_For
          ("{""Work"":[" & Left (3) & "," & Left (2) & "," & Left (1) & ","
           & Left (1) & "],""Check"":[" & Left (0) & "]}");
      Run   : States.State := Start (P);
   begin
      Small.Step_Ceiling := 1;
      for Round in 1 .. 4 loop
         Run := Execute_Step (P, Run, Small, R);
         Assert
           (Run.Status = States.Running,
            "round" & Integer'Image (Round) & " runs");
      end loop;
      Assert
        (To_String (Run.Current_Step) = "Check" and then Run.Steps_Run = 4,
         "four rounds under a ceiling of one");
      Run := Execute_Step (P, Run, Small, R);
      Assert
        (Run.Status = States.Failed
         and then Run.Failure.Kind = Failures.Ceiling_Reached
         and then Scripted_Runners.Remaining (R, "Check") = 1
         and then Ada.Strings.Fixed.Index
                    (To_String (Run.Failure.Message),
                     "steps that count") > 0,
         "any other step is held to it");
   end Rounds_Of_A_Decreasing_Loop_Are_Not_Held_To_The_Ceiling;

   procedure A_Pipelines_Max_Steps_Takes_The_Place_Of_The_Configurations
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P     : Resolved.Pipeline;
      Small : Configs.Config;

      --  The steps a run of P takes under Small before the ceiling fails it.
      function Allowed return Natural is
         Run : States.State := Start (P);
      begin
         while Run.Status = States.Running and then Run.Steps_Run < 20 loop
            Run := Hold_To_Ceiling
              (P, Advance (P, Run, JSON.Parse (Done ("Done")).Item), Small);
         end loop;
         Assert
           (Run.Status = States.Failed
            and then Run.Failure.Kind = Failures.Ceiling_Reached,
            "the ceiling ends it");
         return Run.Steps_Run;
      end Allowed;
   begin
      Add_Step (P, "A");
      Add_Edge (P, "A", "A");
      Small.Step_Ceiling := 3;
      Assert (Allowed = 3, "the configuration's without one");
      P.Max_Steps := 5;
      Assert (Allowed = 5, "a higher one");
      P.Max_Steps := 1;
      Assert (Allowed = 1, "a lower one");
   end A_Pipelines_Max_Steps_Takes_The_Place_Of_The_Configurations;

   --  Advances Run with a result of Outcome.
   procedure Give
     (P : Resolved.Pipeline; Run : in out States.State; Outcome : String;
      Summary : String := "ok") is
   begin
      Run := Advance (P, Run, JSON.Parse (Done (Outcome, Summary)).Item);
   end Give;

   --  Where Run has got to: its status, step, and, while asking, the edge
   --  and extension.
   function Where_Is (Run : States.State) return String is
      function Image (N : Natural) return String is
        (Ada.Strings.Fixed.Trim (Natural'Image (N), Ada.Strings.Left));
   begin
      return
        (case Run.Status is
           when States.Running   => "at " & To_String (Run.Current_Step),
           when States.Asking    =>
             "asking at " & To_String (Run.Current_Step) & " edge "
             & Image (Run.Asked.Edge) & " " & To_String (Run.Asked.From)
             & "->" & To_String (Run.Asked.To) & " "
             & Image (Run.Asked.Extension) & " of "
             & Image (Run.Asked.Max_Extensions),
           when States.Completed => "completed",
           when States.Failed    => "failed");
   end Where_Is;

   procedure Expect (Run : States.State; Wanted, Label : String) is
   begin
      Assert
        (Where_Is (Run) = Wanted, Label & ": " & Where_Is (Run));
   end Expect;

   --  Develop, Review and Report, where Review sends the run back to Develop
   --  once and twice more on a yes, and else ends it.
   function Extended_Loop return Resolved.Pipeline is
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "Develop");
      Add_Step (P, "Review");
      Add_Step (P, "Report");
      Add_Edge
        (P, "Review", "Develop", Changes_Requested, Max => 1, Extensions => 2);
      Add_Edge (P, "Review", "End", Changes_Requested);
      return P;
   end Extended_Loop;

   procedure A_Spent_Edge_Asks_One_Extension_At_A_Time
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P   : constant Resolved.Pipeline := Extended_Loop;
      Run : States.State := Start (P);

      --  Develop, then a Review that asks for changes.
      procedure Round is
      begin
         Give (P, Run, "Done");
         Give (P, Run, "Changes_Requested");
      end Round;
   begin
      Round;
      Expect (Run, "at Develop", "the edge's own firing asks nothing");
      Round;
      Expect
        (Run, "asking at Review edge 1 Review->Develop 1 of 2",
         "past its limit");
      Assert
        (Run.Steps_Run = 4 and then Run.Fired (1) = 1
         and then JSON.As_String
                    (JSON.Member_Value (Run.Previous_Output, "outcome"))
                  = "Changes_Requested",
         "the step has run and holds its result; no edge has fired");
      Run := Answer_Question (P, Run, Yes => True);
      Expect (Run, "at Develop", "a yes");
      Assert
        (Run.Fired (1) = 2 and then Run.Steps_Run = 4
         and then Run.Extensions.Is_Empty and then Run.Uncounted_Steps = 0,
         "the edge has fired; only a decreasing edge counts extensions");
      Round;
      Expect
        (Run, "asking at Review edge 1 Review->Develop 2 of 2",
         "the second");
      Run := Answer_Question (P, Run, Yes => True);
      Round;
      Expect (Run, "completed", "with none left it goes to End unasked");
      Assert
        (Run.Fired (1) = 3 and then Run.Fired (2) = 1,
         "along the later edge");
   end A_Spent_Edge_Asks_One_Extension_At_A_Time;

   procedure A_No_Goes_On_With_The_Later_Edges (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P   : Resolved.Pipeline := Extended_Loop;
      Run : States.State := Start (P);
   begin
      Give (P, Run, "Done");
      Give (P, Run, "Changes_Requested");
      Give (P, Run, "Done");
      Give (P, Run, "Done");
      Expect (Run, "at Report", "a guard that does not hold asks nothing");

      Run := Start (P);
      for Round in 1 .. 2 loop
         Give (P, Run, "Done");
         Give (P, Run, "Changes_Requested");
      end loop;
      declare
         Ended : constant States.State :=
           Answer_Question (P, Run, Yes => False);
      begin
         Expect (Ended, "completed", "no, and the later edge goes to End");
         Assert
           (Ended.Fired (1) = 1 and then Ended.Fired (2) = 1
            and then Ended.Steps_Run = Run.Steps_Run
            and then Length (Ended.Current_Step) = 0,
            "the edge asked about has not fired");
      end;

      --  A second edge that asks, and nothing after it.
      P.Edges.Clear;
      Add_Edge
        (P, "Review", "Develop", Changes_Requested, Max => 1, Extensions => 1);
      Add_Edge
        (P, "Review", "Review", Changes_Requested, Max => 1, Extensions => 1);
      Run := Start (P);
      Give (P, Run, "Done");
      Give (P, Run, "Changes_Requested");
      Give (P, Run, "Done");
      Give (P, Run, "Changes_Requested");
      Run := Answer_Question (P, Run, Yes => False);
      Expect (Run, "at Review", "no, and the later edge fires on its own");
      Give (P, Run, "Changes_Requested");
      Expect
        (Run, "asking at Review edge 1 Review->Develop 1 of 1",
         "both are spent");
      Run := Answer_Question (P, Run, Yes => False);
      Expect
        (Run, "asking at Review edge 2 Review->Review 1 of 1",
         "no, and the later edge asks");
      Run := Answer_Question (P, Run, Yes => False);
      Expect (Run, "at Report", "no again, so the next step declared");
      Assert
        (Run.Fired (1) = 1 and then Run.Fired (2) = 1
         and then Run.Steps_Run = 5,
         "nothing more has fired or run");

      --  Report sends the run back, and the question comes again.
      Add_Edge (P, "Report", "Review");
      Give (P, Run, "Done");
      Give (P, Run, "Changes_Requested");
      Expect
        (Run, "asking at Review edge 1 Review->Develop 1 of 1",
         "a later visit asks again");
   end A_No_Goes_On_With_The_Later_Edges;

   procedure A_No_Can_Fail_On_A_Later_Guard (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      P   : Resolved.Pipeline;
      Run : States.State;
   begin
      Add_Step (P, "A");
      Add_Edge (P, "A", "A", Max => 1, Extensions => 1);
      Add_Edge (P, "A", "End", "{""var"": ""outcome""}");
      Run := Start (P);
      Give (P, Run, "Done");
      Give (P, Run, "Done");
      Expect (Run, "asking at A edge 1 A->A 1 of 1", "spent");
      declare
         Failed : constant States.State :=
           Answer_Question (P, Run, Yes => False);
      begin
         Assert
           (Failed.Status = States.Failed
            and then Failed.Failure.Kind = Failures.Execution_Error
            and then Ada.Strings.Fixed.Index
                       (To_String (Failed.Failure.Message), "edge A -> End")
                     > 0,
            "the run fails, naming the edge");
         Assert
           (To_String (Failed.Current_Step) = "A"
            and then Failed.Steps_Run = 2 and then Failed.Fired (1) = 1,
            "as it was while asking");
      end;
   end A_No_Can_Fail_On_A_Later_Guard;

   procedure A_No_That_Fails_Returns_The_Run_As_Before_The_Step
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      --  A, whose edge back to itself is taken Max times, and the edge after
      --  it, whose guard gives the outcome, which is not true or false.
      function Loop_Of (Extensions : Natural) return Resolved.Pipeline is
         P : Resolved.Pipeline;
      begin
         Add_Step (P, "A");
         Add_Edge (P, "A", "A", Max => 1, Extensions => Extensions);
         Add_Edge (P, "A", "End", "{""var"": ""outcome""}");
         return P;
      end Loop_Of;

      Plain    : constant Resolved.Pipeline := Loop_Of (0);
      Extended : constant Resolved.Pipeline := Loop_Of (1);
      Without  : States.State := Start (Plain);
      Before   : States.State := Start (Extended);
   begin
      Give (Plain, Without, "Done", "first");
      Give (Plain, Without, "Done", "second");
      Give (Extended, Before, "Done", "first");
      declare
         Asking : States.State := Before;
      begin
         Give (Extended, Asking, "Done", "second");
         Expect (Asking, "asking at A edge 1 A->A 1 of 1", "spent");
         declare
            Failed : constant States.State :=
              Answer_Question
                (Extended, Asking, Yes => False, Before => Before);
         begin
            Assert
              (Text_Of (Failed) = Text_Of (Without),
               "the state is the one without the extensions: "
               & Text_Of (Failed));
         end;
         Assert
           (Answer_Question
              (Extended, Asking, Yes => True, Before => Before).Status
            = States.Running,
            "a yes is not changed by what came before");
      end;
   end A_No_That_Fails_Returns_The_Run_As_Before_The_Step;

   procedure An_Answer_To_A_Question_That_Does_Not_Fit_Fails
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P   : constant Resolved.Pipeline := Extended_Loop;
      Run : States.State := Start (P);

      procedure Refused (Asked : States.State; Said, Label : String) is
      begin
         for Yes in Boolean loop
            declare
               After : constant States.State :=
                 Answer_Question (P, Asked, Yes);
            begin
               Assert
                 (After.Status = States.Failed
                  and then Ada.Strings.Fixed.Index
                             (To_String (After.Failure.Message), Said) > 0,
                  Label);
            end;
         end loop;
      end Refused;
   begin
      Run.Status := States.Asking;
      Run.Asked.Edge := 1;
      Refused (Run, "does not leave step 'Develop'", "another step's edge");
      Run.Current_Step := To_Unbounded_String ("Review");
      Run.Asked.Edge := 3;
      Refused (Run, "does not leave step 'Review'", "no such edge");
      Run.Current_Step := To_Unbounded_String ("Elsewhere");
      Refused (Run, "which the pipeline does not have", "no such step");
   end An_Answer_To_A_Question_That_Does_Not_Fit_Fails;

   --  Work repeats while data.left decreases, Max times on its own when Max
   --  is not 0 and twice more on a yes, then goes to Check.
   function Extended_Progress
     (Max : Natural := 0) return Resolved.Pipeline
   is
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "Work");
      Add_Step (P, "Check");
      P.Edges.Append
        (Resolved.Edge'
           (From => To_Unbounded_String ("Work"),
            To => To_Unbounded_String ("Work"),
            Max_Iterations => Max, Max_Extensions => 2, Ask => False,
            While_Decreasing => To_Unbounded_String ("left"), others => <>));
      return P;
   end Extended_Progress;

   procedure Give_Left
     (P : Resolved.Pipeline; Run : in out States.State; N : Integer) is
   begin
      Run := Advance (P, Run, JSON.Parse (Left (N)).Item);
   end Give_Left;

   procedure A_Yes_On_A_Decreasing_Edge_Compares_With_What_Was_Reported
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P   : constant Resolved.Pipeline := Extended_Progress;
      Run : States.State := Start (P);
   begin
      Give_Left (P, Run, 3);
      Give_Left (P, Run, 5);
      Expect (Run, "asking at Work edge 1 Work->Work 1 of 2", "higher");
      Assert
        (Run.Last_Values (1).Value = 3,
         "the value compared with is kept while asking");
      Run := Answer_Question (P, Run, Yes => True);
      Expect (Run, "at Work", "a yes");
      Assert
        (Run.Fired (1) = 2 and then Run.Extensions (1) = 1
         and then Run.Last_Values (1).Value = 5
         and then Run.Uncounted_Steps = 1,
         "counted, compared with 5, and the step it starts counts");
      Give_Left (P, Run, 4);
      Expect (Run, "at Work", "lower than what was reported");
      Assert (Run.Uncounted_Steps = 2, "on its own, so not counted");
      Give_Left (P, Run, 4);
      Expect (Run, "asking at Work edge 1 Work->Work 2 of 2", "no lower");
      Run := Answer_Question (P, Run, Yes => True);
      Give_Left (P, Run, 3);
      Expect (Run, "at Work", "with none left it fires while the value falls");
      Give_Left (P, Run, 3);
      Expect (Run, "at Check", "and else is passed over");
      Assert
        (Run.Extensions (1) = 2 and then Run.Last_Values.Is_Empty,
         "nothing is compared at another step");

      Run := Start (P);
      Give_Left (P, Run, 3);
      Give_Left (P, Run, 3);
      Run := Answer_Question (P, Run, Yes => False);
      Expect (Run, "at Check", "no goes on to the next step");
      Assert
        (Run.Extensions.Is_Empty and then Run.Last_Values.Is_Empty
         and then Run.Fired (1) = 1,
         "uses no extension and compares afresh later");
   end A_Yes_On_A_Decreasing_Edge_Compares_With_What_Was_Reported;

   procedure A_No_Keeps_The_Compared_Values_While_The_Step_Is_Asked_About
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P   : Resolved.Pipeline := Extended_Progress;
      Run : States.State;
   begin
      declare
         Same : constant Resolved.Edge := P.Edges (1);
      begin
         P.Edges.Append (Same);
      end;
      Run := Start (P);
      Give_Left (P, Run, 3);
      Give_Left (P, Run, 5);
      Run := Answer_Question (P, Run, Yes => False);
      Expect (Run, "at Work", "no, and the second edge fires on its own");
      Give_Left (P, Run, 9);
      Expect (Run, "asking at Work edge 1 Work->Work 1 of 2", "the first");
      Run := Answer_Question (P, Run, Yes => False);
      Expect (Run, "asking at Work edge 2 Work->Work 1 of 2", "the second");
      Assert
        (Run.Last_Values (1).Value = 3 and then Run.Last_Values (2).Value = 5,
         "both edges' values are kept");
      Run := Answer_Question (P, Run, Yes => True);
      Assert
        (Run.Last_Values (1).Value = 3 and then Run.Last_Values (2).Value = 9
         and then Run.Extensions (1) = 0 and then Run.Extensions (2) = 1,
         "each edge keeps its own");
   end A_No_Keeps_The_Compared_Values_While_The_Step_Is_Asked_About;

   procedure A_Decreasing_Edge_With_A_Number_Asks_Once_It_Is_Spent
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P   : constant Resolved.Pipeline := Extended_Progress (Max => 1);
      Run : States.State := Start (P);
   begin
      Give_Left (P, Run, 5);
      Expect (Run, "at Work", "on its own");
      Give_Left (P, Run, 4);
      Expect
        (Run, "asking at Work edge 1 Work->Work 1 of 2",
         "spent although the value falls");
      Run := Answer_Question (P, Run, Yes => True);
      Give_Left (P, Run, 3);
      Expect
        (Run, "asking at Work edge 1 Work->Work 2 of 2",
         "a yes does not give back the number");
      Run := Answer_Question (P, Run, Yes => True);
      Give_Left (P, Run, 2);
      Expect (Run, "at Check", "spent, with none left");
   end A_Decreasing_Edge_With_A_Number_Asks_Once_It_Is_Spent;

   procedure A_Yes_Counts_Against_The_Step_Ceiling
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P     : constant Resolved.Pipeline := Extended_Progress;
      Small : Configs.Config;
      Run   : States.State := Start (P);
   begin
      Small.Step_Ceiling := 1;
      Give_Left (P, Run, 3);
      Give_Left (P, Run, 3);
      Expect
        (Hold_To_Ceiling (P, Run, Small),
         "asking at Work edge 1 Work->Work 1 of 2",
         "the ceiling is not applied to a run that is asking");
      declare
         Refused : constant States.State :=
           Hold_To_Ceiling
             (P, Answer_Question (P, Run, Yes => True), Small);
      begin
         Assert
           (Refused.Status = States.Failed
            and then Refused.Failure.Kind = Failures.Ceiling_Reached,
            "the step a yes starts is counted");
      end;
      Expect
        (Hold_To_Ceiling
           (P, Advance (P, Start (P), JSON.Parse (Left (3)).Item), Small),
         "at Work", "while a step the edge started on its own is not");
   end A_Yes_Counts_Against_The_Step_Ceiling;

   Blocked : constant String :=
     "{""=="": [{""var"": ""outcome""}, ""Blocked""]}";

   --  Implement, which ends the run on Blocked after asking, then Report.
   function Ask_Pipeline return Resolved.Pipeline is
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "Implement", Outcomes => Two_Outcomes);
      Add_Step (P, "Report");
      Add_Edge (P, "Implement", "End", Blocked, Ask => True);
      return P;
   end Ask_Pipeline;

   function Summary_Of (Output : JSON.Value) return String is
     (JSON.As_String (JSON.Member_Value (Output, "summary")));

   procedure An_Ask_Edge_Asks_And_A_Yes_Takes_It (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P   : constant Resolved.Pipeline := Ask_Pipeline;
      R   : Scripted_Runners.Scripted_Runner :=
        Runner_For ("{""Implement"":[" & Done ("Blocked", "stuck") & "]}");
      Run : constant States.State := Execute_Step (P, Start (P), Settings, R);
   begin
      Assert
        (Run.Status = States.Asking and then Run.Asked.Ask
         and then Run.Asked.Edge = 1
         and then To_String (Run.Asked.From) = "Implement"
         and then To_String (Run.Asked.To) = "End"
         and then To_String (Run.Current_Step) = "Implement"
         and then Run.Steps_Run = 1 and then Run.Fired (1) = 0,
         "the run asks about the Ask edge, at the step it has finished: "
         & Where_Is (Run));
      Assert (Question_Problem (P, Run) = "", "a question P can ask");
      declare
         Taken : constant States.State := Answer_Question (P, Run, True);
      begin
         Expect (Taken, "completed", "a yes takes the edge to End");
         Assert
           (Taken.Fired (1) = 1 and then Taken.Extensions.Is_Empty
            and then Taken.Uncounted_Steps = 0,
            "the edge has fired, and no extension is counted");
      end;
      declare
         Refused : constant States.State := Answer_Question (P, Run, False);
      begin
         Assert
           (Refused.Status = States.Failed
            and then Refused.Failure.Kind = Failures.Execution_Error
            and then To_String (Refused.Failure.Message)
                     = "an Ask question is answered by taking the edge or "
                       & "with instructions",
            "an Ask question is not answered with no");
      end;
   end An_Ask_Edge_Asks_And_A_Yes_Takes_It;

   procedure Instructions_Continue_The_Step_In_The_Same_Visit
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P      : constant Resolved.Pipeline := Ask_Pipeline;
      R      : Recording_Runner :=
        (Inner =>
           Runner_For
             ("{""Implement"":[" & Done ("Blocked", "stuck") & ","
              & Done ("Blocked", "still stuck") & ","
              & Done ("Done", "done") & "]}"),
         Seen  => <>);
      Before : constant States.State := Start (P);
      Run    : States.State := Execute_Step (P, Before, Settings, R);
   begin
      declare
         Instructed : constant States.State := Instruct (P, Run);
      begin
         Assert
           (Instructed.Status = States.Running
            and then To_String (Instructed.Current_Step) = "Implement"
            and then Instructed.Steps_Run = Run.Steps_Run - 1
            and then Instructed.Instructed = 1
            and then not Instructed.Asked.Ask
            and then Summary_Of (Instructed.Previous_Output) = "stuck",
            "running at the same step, the visit not counted again, one set "
            & "of instructions counted");
      end;

      Run := Continue_Step (P, Run, Before, "use the branch", 1, Settings, R);
      Assert
        (Run.Status = States.Asking and then Run.Asked.Ask
         and then Run.Steps_Run = 1 and then Run.Instructed = 1
         and then Summary_Of (Run.Previous_Output) = "still stuck",
         "a second Blocked asks again, in the same visit: " & Where_Is (Run));
      declare
         Continued : constant Sessions.Session_Request := R.Seen (2);
      begin
         Assert
           (Continued.Instructions.Found
            and then To_String (Continued.Instructions.Value)
                     = "use the branch",
            "the session is told the instructions");
         Assert
           (Summary_Of (Continued.Last_Result) = "stuck",
            "and the result they answer");
         Assert
           (Continued.Visit = R.Seen (1).Visit
            and then Continued.Attempt = 1,
            "in the visit of the first session");
         Assert
           (JSON.Kind_Of (Continued.Previous_Output)
            = JSON.Kind_Of (Before.Previous_Output)
            and then JSON.Has_Member (Continued.Initial_Input, "task"),
            "with what the step was run from");
         Assert
           (not R.Seen (1).Instructions.Found
            and then JSON.Kind_Of (R.Seen (1).Last_Result) = JSON.JSON_Null,
            "an ordinary session has neither");
      end;

      Run := Continue_Step (P, Run, Before, "try again", 1, Settings, R);
      Expect (Run, "at Report", "a Done routes on");
      Assert
        (Run.Steps_Run = 1 and then Run.Instructed = 2
         and then Run.Fired (1) = 0,
         "still one visit, two sets of instructions");
   end Instructions_Continue_The_Step_In_The_Same_Visit;

   procedure Instructions_Count_Against_The_Step_Ceiling
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P      : Resolved.Pipeline := Ask_Pipeline;
      R      : Scripted_Runners.Scripted_Runner :=
        Runner_For
          ("{""Implement"":[" & Done ("Blocked") & "," & Done ("Blocked")
           & "," & Done ("Done") & "]}");
      Before : States.State;
      Run    : States.State;
   begin
      P.Max_Steps := 2;
      Before := Start (P);
      Run := Execute_Step (P, Before, Settings, R);
      Run := Continue_Step (P, Run, Before, "first", 1, Settings, R);
      Assert
        (Run.Status = States.Asking,
         "the first set of instructions is within the ceiling: "
         & Where_Is (Run));
      Run := Continue_Step (P, Run, Before, "second", 1, Settings, R);
      Assert
        (Run.Status = States.Failed
         and then Run.Failure.Kind = Failures.Ceiling_Reached
         and then Scripted_Runners.Remaining (R, "Implement") = 1,
         "the second is over it, and no session is started");
      Assert
        (JSON.Kind_Of (Run.Previous_Output) = JSON.JSON_Null
         and then Run.Steps_Run = 0 and then Run.Instructed = 2,
         "and the run is as it was before the step, to be continued there");
   end Instructions_Count_Against_The_Step_Ceiling;

   procedure A_Continued_Step_That_Fails_To_Route_Returns_Before
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P      : Resolved.Pipeline := Ask_Pipeline;
      R      : Scripted_Runners.Scripted_Runner :=
        Runner_For
          ("{""Implement"":[" & Done ("Blocked", "stuck") & ","
           & Done ("Done", "done") & "]}");
      Before : States.State;
      Run    : States.State;
   begin
      Add_Edge (P, "Implement", "Report", "{""var"": ""outcome""}");
      Before := Start (P);
      Run := Execute_Step (P, Before, Settings, R);
      Assert (Run.Status = States.Asking, "Blocked asks: " & Where_Is (Run));
      Run := Continue_Step (P, Run, Before, "go on", 1, Settings, R);
      Assert
        (Run.Status = States.Failed
         and then Run.Failure.Kind = Failures.Execution_Error
         and then Ada.Strings.Fixed.Index
                    (To_String (Run.Failure.Message),
                     "edge Implement -> Report") > 0,
         "a guard that fails on the new result fails the run, naming the "
         & "edge: " & Where_Is (Run));
      Assert
        (To_String (Run.Current_Step) = "Implement"
         and then Run.Steps_Run = Before.Steps_Run
         and then Run.Instructed = Before.Instructed
         and then JSON.Kind_Of (Run.Previous_Output) = JSON.JSON_Null,
         "and the run is as before the step, not as instructed");
   end A_Continued_Step_That_Fails_To_Route_Returns_Before;

   procedure A_Question_Must_Fit_Whether_Its_Edge_Asks
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P   : Resolved.Pipeline := Ask_Pipeline;
      Run : States.State := Start (P);
   begin
      Add_Edge (P, "Implement", "Report", Max => 1, Extensions => 1);
      Run.Status := States.Asking;
      Run.Asked :=
        (Edge => 2, From => To_Unbounded_String ("Implement"),
         To => To_Unbounded_String ("Report"), Extension => 1,
         Max_Extensions => 1, Ask => True);
      Assert
        (Question_Problem (P, Run) = "edge 1 does not have Ask",
         "an Ask question about an edge without Ask: "
         & Question_Problem (P, Run));
      Run.Asked :=
        (Edge => 1, From => To_Unbounded_String ("Implement"),
         To => To_Unbounded_String ("End"), Extension => 1,
         Max_Extensions => 1, Ask => False);
      Assert
        (Question_Problem (P, Run) = "edge 0 has Ask, so it has no extensions",
         "an extension question about an Ask edge: "
         & Question_Problem (P, Run));
      Run.Asked.Ask := True;
      Run.Asked.To := To_Unbounded_String ("Report");
      Assert
        (Question_Problem (P, Run) = "edge 0 leads to 'End', not to 'Report'",
         "an Ask question with the wrong end: " & Question_Problem (P, Run));
   end A_Question_Must_Fit_Whether_Its_Edge_Asks;

   procedure A_Yes_On_A_Decreasing_Ask_Edge_Is_Not_Counted
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P   : Resolved.Pipeline;
      Run : States.State;
   begin
      Add_Step (P, "Work");
      Add_Step (P, "Check");
      P.Edges.Append
        (Resolved.Edge'
           (From => To_Unbounded_String ("Work"),
            To => To_Unbounded_String ("Work"),
            Max_Iterations => 0, Max_Extensions => 0, Ask => True,
            While_Decreasing => To_Unbounded_String ("left"), others => <>));
      Run := Start (P);
      Give_Left (P, Run, 3);
      Assert
        (Run.Status = States.Asking and then Run.Asked.Ask,
         "the edge asks first: " & Where_Is (Run));
      Run := Answer_Question (P, Run, Yes => True);
      Expect (Run, "at Work", "a yes takes it");
      Assert
        (Run.Uncounted_Steps = 1 and then Run.Extensions.Is_Empty
         and then Run.Fired (1) = 1 and then Run.Last_Values (1).Value = 3,
         "taken as the routing takes it: the step it starts is not counted");
   end A_Yes_On_A_Decreasing_Ask_Edge_Is_Not_Counted;

   --  A pipeline whose step Build runs the pipeline Build_Task as a child
   --  run, then Report.
   Built_Outcomes : constant String :=
     "{""Built"": ""The child built it."", "
     & """Child_Failed"": ""The child failed.""}";

   function Child_Pipeline
     (Retries : Natural := 0; On_Fail_Continue : Boolean := False)
      return Resolved.Pipeline
   is
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "Build", Retries => Retries, Outcomes => Built_Outcomes);
      P.Steps (1).Pipeline := To_Unbounded_String ("Build_Task");
      P.Steps (1).On_Fail_Continue := On_Fail_Continue;
      Add_Step (P, "Report");
      Add_Edge
        (P, "Build", "End",
         "{""=="": [{""var"": ""outcome""}, ""Child_Failed""]}");
      return P;
   end Child_Pipeline;

   function Completed_Child (Id : String) return Child_Runs.Child_Result is
     (Ending       => Child_Runs.Child_Completed,
      Pipeline     => To_Unbounded_String ("Build_Task"),
      Execution_Id => To_Unbounded_String (Id),
      Output       => JSON.Parse (Done ("All_Implemented", "built")).Item);

   function Failed_Child
     (Id   : String; Step : String := "Review";
      Kind : Failures.Failure_Kind := Failures.Execution_Error;
      Message : String := "it took too long";
      Reset : Synapse.Core.Optional_Text.Option :=
        Synapse.Core.Optional_Text.None)
      return Child_Runs.Child_Result is
     (Ending       => Child_Runs.Child_Failed,
      Pipeline     => To_Unbounded_String ("Build_Task"),
      Execution_Id => To_Unbounded_String (Id),
      Failure      =>
        (Kind    => Kind, Step => To_Unbounded_String (Step),
         Message => To_Unbounded_String (Message), Reset => Reset));

   function Recording (Script : String) return Recording_Runner is
     (Inner => Runner_For (Script), Seen => <>);

   procedure A_Completed_Child_Goes_To_The_Conversion_Session
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P        : constant Resolved.Pipeline := Child_Pipeline;
      R        : Recording_Runner :=
        Recording ("{""Build"":[" & Done ("Built", "mapped") & "]}");
      Children : aliased Fake_Children.Fake_Children;
      Before   : States.State := Start (P);
   begin
      Children.Results.Append (Completed_Child ("exec-c"));
      Before.Previous_Output :=
        JSON.Parse
          ("{""outcome"":""Done"",""summary"":""s"","
           & """data"":{""task"":""from before""}}").Item;
      declare
         Run : constant States.State :=
           Execute_Step (P, Before, Settings, R, Children'Access);
      begin
         Expect (Run, "at Report", "the conversion session's result routes");
         Assert
           (Summary_Of (Run.Previous_Output) = "mapped",
            "the run holds the conversion session's result");
      end;
      Assert
        (Natural (Children.Requests.Length) = 1,
         "one child run is asked for");
      declare
         Asked : constant Child_Runs.Child_Request := Children.Requests (1);
      begin
         Assert
           (To_String (Asked.Pipeline) = "Build_Task"
            and then To_String (Asked.Step) = "Build"
            and then Asked.Visit = 1 and then Asked.Attempt = 1,
            "the child request has the pipeline, step, visit and attempt");
         Assert
           (Asked.Picked_By = Choices.No_Choice and then Asked.Position = 0,
            "a single pipeline is not picked by a choice");
         Assert
           (JSON.As_String (JSON.Member_Value (Asked.Data, "task"))
            = "from before",
            "and the data of the previous output");
      end;
      Assert
        (Natural (R.Seen.Length) = 1 and then R.Seen (1).Child.Present,
         "one session is asked, with the child");
      declare
         Ended : constant Child_Runs.Child_Result := R.Seen (1).Child.Ended;
      begin
         Assert
           (Ended.Ending = Child_Runs.Child_Completed
            and then To_String (Ended.Execution_Id) = "exec-c"
            and then Summary_Of (Ended.Output) = "built",
            "the session is told the child's id and output");
      end;
   end A_Completed_Child_Goes_To_The_Conversion_Session;

   procedure A_First_Steps_Child_Gets_The_Runs_Input
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P        : constant Resolved.Pipeline := Child_Pipeline;
      R        : Recording_Runner :=
        Recording ("{""Build"":[" & Done ("Built") & "]}");
      Children : aliased Fake_Children.Fake_Children;
      Run      : States.State;
   begin
      Children.Results.Append (Completed_Child ("exec-c"));
      Run := Execute_Step (P, Start (P), Settings, R, Children'Access);
      Expect (Run, "at Report", "the step routes on");
      Assert
        (JSON.As_String
           (JSON.Member_Value (Children.Requests (1).Data, "task")) = "x",
         "the child's data is the run's input");
   end A_First_Steps_Child_Gets_The_Runs_Input;

   procedure A_Failed_Child_Fails_The_Step (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      P        : constant Resolved.Pipeline := Child_Pipeline;
      R        : Recording_Runner :=
        Recording ("{""Build"":[" & Done ("Built") & "]}");
      Children : aliased Fake_Children.Fake_Children;
      Run      : States.State;
   begin
      Children.Results.Append (Failed_Child ("exec-c"));
      Run := Execute_Step (P, Start (P), Settings, R, Children'Access);
      Assert
        (Run.Status = States.Failed
         and then Run.Failure.Kind = Failures.Execution_Error
         and then To_String (Run.Failure.Step) = "Build"
         and then To_String (Run.Failure.Message) =
                  "child run exec-c of Build_Task failed at step Review: "
                  & "execution_error: it took too long",
         "the step fails naming the child: "
         & To_String (Run.Failure.Message));
      Assert (R.Seen.Is_Empty, "and no session is asked");

      Children.Results.Clear;
      Children.Results.Append
        (Failed_Child ("", Step => "", Kind => Failures.Execution_Error,
         Message => "input refused"));
      Run := Execute_Step (P, Start (P), Settings, R, Children'Access);
      Assert
        (To_String (Run.Failure.Message) =
           "child run of Build_Task did not start: input refused",
         "a child that did not start says so: "
         & To_String (Run.Failure.Message));
   end A_Failed_Child_Fails_The_Step;

   procedure A_Retry_Starts_A_New_Child_Run (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      P        : constant Resolved.Pipeline := Child_Pipeline (Retries => 1);
      R        : Recording_Runner :=
        Recording ("{""Build"":[" & Done ("Built") & "]}");
      Children : aliased Fake_Children.Fake_Children;
      Run      : States.State;
   begin
      Children.Results.Append (Failed_Child ("exec-1"));
      Children.Results.Append (Completed_Child ("exec-2"));
      Run := Execute_Step (P, Start (P), Settings, R, Children'Access);
      Expect (Run, "at Report", "the second child completes");
      Assert
        (Natural (Children.Requests.Length) = 2
         and then Children.Requests (2).Attempt = 2,
         "two child runs, the second in attempt 2");
      Assert
        (Natural (R.Seen.Length) = 1
         and then To_String (R.Seen (1).Child.Ended.Execution_Id) = "exec-2",
         "one session, told of the second child");
   end A_Retry_Starts_A_New_Child_Run;

   procedure A_Continued_Visit_Numbers_Its_Attempts_On
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P   : Resolved.Pipeline;
      R   : Recording_Runner :=
        Recording
          ("{""A"":[{""fail"":""timeout""},{""fail"":""timeout""},"
           & "{""fail"":""timeout""}," & Done ("Done") & "]}");
      Run : States.State;
   begin
      Add_Step (P, "A", Retries => 2);
      Run := Execute_Step (P, Start (P), Settings, R, First_Attempt => 3);
      Assert
        (Run.Status = States.Failed and then Run.Steps_Run = 0,
         "the step fails after its last retry");
      Assert
        (Natural (R.Seen.Length) = 3
         and then R.Seen (1).Attempt = 3
         and then R.Seen (2).Attempt = 4
         and then R.Seen (3).Attempt = 5
         and then (for all Request of R.Seen => Request.Visit = 1),
         "the third attempt is numbered 3, and all retries follow it");
   end A_Continued_Visit_Numbers_Its_Attempts_On;

   procedure A_Continued_Visit_Retries_A_Failed_Child
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P        : constant Resolved.Pipeline := Child_Pipeline (Retries => 1);
      R        : Recording_Runner :=
        Recording ("{""Build"":[" & Done ("Built") & "]}");
      Children : aliased Fake_Children.Fake_Children;
      Run      : States.State;
   begin
      Children.Results.Append (Failed_Child ("exec-3"));
      Children.Results.Append (Completed_Child ("exec-4"));
      Run := Execute_Step
        (P, Start (P), Settings, R, Children'Access, First_Attempt => 3);
      Expect (Run, "at Report", "the second child completes");
      Assert
        (Natural (Children.Requests.Length) = 2
         and then Children.Requests (1).Attempt = 3
         and then Children.Requests (2).Attempt = 4,
         "a child that fails in attempt 3 is run again in attempt 4");
   end A_Continued_Visit_Retries_A_Failed_Child;

   procedure A_Reported_Child_Is_Not_Run_Again
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P        : constant Resolved.Pipeline :=
        Child_Pipeline (Retries => 1, On_Fail_Continue => True);
      Children : aliased Fake_Children.Fake_Children;

      --  Runs the step as a continued run whose session of attempt 2 was told
      --  of Child, with a session that fails and then one that does not.
      function Told_Of (Child : Child_Runs.Child_Result)
         return Request_Vectors.Vector
      is
         R   : Recording_Runner :=
           Recording
             ("{""Build"":[{""fail"":""timeout""}," & Done ("Built") & "]}");
         Run : constant States.State :=
           Execute_Step
             (P, Start (P), Settings, R, Children'Access,
              First_Attempt => 2,
              Reported      => (Present => True, Ended => Child));
      begin
         Expect (Run, "at Report", "the second session's result routes");
         Assert
           (Natural (R.Seen.Length) = 2 and then R.Seen (1).Attempt = 2
            and then R.Seen (1).Child.Ended.Execution_Id
                     = Child.Execution_Id,
            "attempt 2 has its session, told of the child it knows");
         return R.Seen;
      end Told_Of;
   begin
      Assert
        (Told_Of (Completed_Child ("exec-c")) (2).Child.Ended.Execution_Id
         = "exec-c"
         and then Children.Requests.Is_Empty,
         "a completed child is kept for the retry");
      Children.Results.Append (Completed_Child ("exec-d"));
      Assert
        (Told_Of (Failed_Child ("exec-c")) (2).Child.Ended.Execution_Id
         = "exec-d"
         and then Natural (Children.Requests.Length) = 1
         and then Children.Requests (1).Attempt = 3,
         "after a failed one only the retry starts a new child");
   end A_Reported_Child_Is_Not_Run_Again;

   procedure A_Retried_Conversion_Session_Keeps_The_Child
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P        : constant Resolved.Pipeline := Child_Pipeline (Retries => 1);
      R        : Recording_Runner :=
        Recording
          ("{""Build"":[" & Done ("Undeclared") & "," & Done ("Built")
           & "]}");
      Children : aliased Fake_Children.Fake_Children;
      Run      : States.State;
   begin
      Children.Results.Append (Completed_Child ("exec-c"));
      Run := Execute_Step (P, Start (P), Settings, R, Children'Access);
      Expect (Run, "at Report", "the second session's result routes");
      Assert
        (Natural (Children.Requests.Length) = 1,
         "one child run is asked for");
      Assert
        (Natural (R.Seen.Length) = 2
         and then R.Seen (2).Child.Present
         and then To_String (R.Seen (2).Child.Ended.Execution_Id) = "exec-c"
         and then not R.Seen (2).Refused.Is_Empty,
         "two sessions, the second with the same child and the problems");
   end A_Retried_Conversion_Session_Keeps_The_Child;

   procedure A_Child_Out_Of_Quota_Is_Not_Retried (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P        : constant Resolved.Pipeline := Child_Pipeline (Retries => 1);
      R        : Recording_Runner :=
        Recording ("{""Build"":[" & Done ("Built") & "]}");
      Children : aliased Fake_Children.Fake_Children;
      Run      : States.State;
   begin
      Children.Results.Append
        (Failed_Child ("exec-c", Kind => Failures.Quota_Exhausted,
         Message => "quota used up",
         Reset => Synapse.Core.Optional_Text.Of_Value
                    (To_Unbounded_String ("2026-12-11T21:00:00Z"))));
      Run := Execute_Step (P, Start (P), Settings, R, Children'Access);
      Assert
        (Run.Status = States.Failed
         and then Run.Failure.Kind = Failures.Quota_Exhausted
         and then To_String (Run.Failure.Step) = "Build",
         "the step fails with quota_exhausted");
      Assert
        (Run.Failure.Reset.Found
         and then To_String (Run.Failure.Reset.Value)
                  = "2026-12-11T21:00:00Z",
         "with the child's reset");
      Assert
        (Natural (Children.Requests.Length) = 1 and then R.Seen.Is_Empty,
         "without another child run or a session");
   end A_Child_Out_Of_Quota_Is_Not_Retried;

   procedure On_Fail_Continue_Sends_A_Failed_Child_To_The_Session
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P        : constant Resolved.Pipeline :=
        Child_Pipeline (On_Fail_Continue => True);
      R        : Recording_Runner :=
        Recording ("{""Build"":[" & Done ("Child_Failed") & "]}");
      Children : aliased Fake_Children.Fake_Children;
      Run      : States.State;
   begin
      Children.Results.Append (Failed_Child ("exec-c"));
      Run := Execute_Step (P, Start (P), Settings, R, Children'Access);
      Assert
        (Run.Status = States.Completed and then Run.Fired (1) = 1,
         "the session's Child_Failed takes its edge to End: "
         & Where_Is (Run));
      Assert
        (Natural (R.Seen.Length) = 1
         and then R.Seen (1).Child.Present
         and then R.Seen (1).Child.Ended.Ending = Child_Runs.Child_Failed
         and then To_String (R.Seen (1).Child.Ended.Failure.Step) = "Review",
         "the session is told the failure");
   end On_Fail_Continue_Sends_A_Failed_Child_To_The_Session;

   procedure A_Pipeline_Step_Needs_A_Child_Runner
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P   : constant Resolved.Pipeline := Child_Pipeline;
      R   : Recording_Runner :=
        Recording ("{""Build"":[" & Done ("Built") & "]}");
      Run : constant States.State := Execute_Step (P, Start (P), Settings, R);
   begin
      Assert
        (Run.Status = States.Failed
         and then Run.Failure.Kind = Failures.Execution_Error
         and then To_String (Run.Failure.Message) =
                  "this run cannot start a child run",
         "without a child runner the step fails: "
         & To_String (Run.Failure.Message));
      Assert (R.Seen.Is_Empty, "and no session is asked");
   end A_Pipeline_Step_Needs_A_Child_Runner;

   procedure A_Continued_Step_Keeps_Its_Child (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P      : constant Resolved.Pipeline := Ask_Pipeline;
      R      : Recording_Runner :=
        Recording
          ("{""Implement"":[" & Done ("Blocked", "stuck") & ","
           & Done ("Done", "done") & "]}");
      Before : constant States.State := Start (P);
      Run    : States.State := Execute_Step (P, Before, Settings, R);
   begin
      Run :=
        Continue_Step
          (P, Run, Before, "go on", 1, Settings, R,
           Child => (Present => True, Ended => Completed_Child ("exec-c")));
      Expect (Run, "at Report", "the continued step routes on");
      Assert
        (Natural (R.Seen.Length) = 2
         and then not R.Seen (1).Child.Present
         and then R.Seen (2).Child.Present
         and then To_String (R.Seen (2).Child.Ended.Execution_Id) = "exec-c",
         "the continued session's request has the child");
   end A_Continued_Step_Keeps_Its_Child;

   Handler_Outcomes : constant String :=
     "{""Fixed"": ""The cause is fixed."", ""Gave_Up"": ""It cannot be "
     & "fixed.""}";

   Fixed : constant String := "{""=="": [{""var"": ""outcome""}, ""Fixed""]}";

   Small_Or_Docs : constant String :=
     "{""cases"": [{""when"": {""=="": [{""var"": ""data.kind""}, ""docs""]}, "
     & """pipeline"": ""Docs_Change""}, "
     & "{""when"": {""=="": [{""var"": ""data.kind""}, ""small""]}, "
     & """pipeline"": ""Small_Fix""}], ""else"": ""Full_Feature""}";

   --  Child_Pipeline, whose step Build chooses the pipeline it runs.
   function Choosing_Pipeline
     (Choice : String := Small_Or_Docs; Retries : Natural := 0)
      return Resolved.Pipeline
   is
      P : Resolved.Pipeline := Child_Pipeline (Retries => Retries);
   begin
      P.Steps (1).Pipeline := Null_Unbounded_String;
      P.Steps (1).Choice := Choices.From_JSON (JSON.Parse (Choice).Item);
      return P;
   end Choosing_Pipeline;

   --  A run of P at its first step, whose input is of Kind.
   function Start_With_Kind
     (P : Resolved.Pipeline; Kind : String) return States.State is
     (States.Initial
        (P, JSON.Parse ("{""kind"":""" & Kind & """}").Item));

   --  What a step is given by a step before it whose data is of Kind.
   function Result_With_Kind (Kind : String) return String is
     ("{""outcome"":""Built"",""summary"":""s"",""data"":{""kind"":"""
      & Kind & """}}");

   --  That Asked is for Pipeline, picked as said.
   procedure Expect_Picked
     (Asked    : Child_Runs.Child_Request;
      Pipeline : String;
      Source   : Choices.Pick_Source;
      Position : Natural;
      Label    : String) is
   begin
      Assert
        (To_String (Asked.Pipeline) = Pipeline
         and then Asked.Picked_By = Source
         and then Asked.Position = Position,
         Label & ": " & To_String (Asked.Pipeline) & " "
         & Asked.Picked_By'Image & Asked.Position'Image);
   end Expect_Picked;

   procedure A_Choosing_Step_Runs_The_Case_That_Is_True
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P        : constant Resolved.Pipeline := Choosing_Pipeline;
      R        : Recording_Runner :=
        Recording
          ("{""Build"":[" & Done ("Built", "mapped") & "," & Done ("Built")
           & "]}");
      Children : aliased Fake_Children.Fake_Children;
      Before   : States.State := Start_With_Kind (P, "docs");
      Run      : States.State;
   begin
      Children.Results.Append (Completed_Child ("exec-1"));
      Children.Results.Append (Completed_Child ("exec-2"));
      Before.Previous_Output := JSON.Parse (Result_With_Kind ("small")).Item;
      Run := Execute_Step (P, Before, Settings, R, Children'Access);
      Expect (Run, "at Report", "the session's result routes");
      Assert
        (Summary_Of (Run.Previous_Output) = "mapped"
         and then Natural (R.Seen.Length) = 1
         and then To_String (R.Seen (1).Child.Ended.Execution_Id) = "exec-1",
         "the one session is told of the child, and the run holds its result");
      Assert
        (Natural (Children.Requests.Length) = 1,
         "one child run is asked for");
      Expect_Picked
        (Children.Requests (1), "Small_Fix", Choices.By_Case, 2,
         "the second case is true for the previous output");

      Before.Previous_Output := JSON.Parse (Result_With_Kind ("large")).Item;
      Run := Execute_Step (P, Before, Settings, R, Children'Access);
      Expect (Run, "at Report", "the else routes the same way");
      Expect_Picked
        (Children.Requests (2), "Full_Feature", Choices.By_Else, 0,
         "no case is true");
   end A_Choosing_Step_Runs_The_Case_That_Is_True;

   procedure A_First_Step_Chooses_From_The_Runs_Input
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P        : constant Resolved.Pipeline := Choosing_Pipeline;
      R        : Recording_Runner :=
        Recording ("{""Build"":[" & Done ("Built") & "]}");
      Children : aliased Fake_Children.Fake_Children;
      Run      : States.State;
   begin
      Children.Results.Append (Completed_Child ("exec-c"));
      Run :=
        Execute_Step
          (P, Start_With_Kind (P, "docs"), Settings, R, Children'Access);
      Expect (Run, "at Report", "the step routes on");
      Expect_Picked
        (Children.Requests (1), "Docs_Change", Choices.By_Case, 1,
         "the run's input is the data the case reads");
   end A_First_Step_Chooses_From_The_Runs_Input;

   procedure A_Retry_Runs_The_Picked_Pipeline_Again
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P        : constant Resolved.Pipeline :=
        Choosing_Pipeline (Retries => 1);
      R        : Recording_Runner :=
        Recording ("{""Build"":[" & Done ("Built") & "]}");
      Children : aliased Fake_Children.Fake_Children;
      Run      : States.State;
   begin
      Children.Results.Append (Failed_Child ("exec-1"));
      Children.Results.Append (Completed_Child ("exec-2"));
      Run :=
        Execute_Step
          (P, Start_With_Kind (P, "small"), Settings, R, Children'Access);
      Expect (Run, "at Report", "the second child completes");
      Assert
        (Natural (Children.Requests.Length) = 2
         and then Children.Requests (2).Attempt = 2,
         "two child runs, the second in attempt 2");
      for Asked of Children.Requests loop
         Expect_Picked
           (Asked, "Small_Fix", Choices.By_Case, 2, "the same pick");
      end loop;
   end A_Retry_Runs_The_Picked_Pipeline_Again;

   procedure A_Failed_Childs_Message_Names_The_Picked_Pipeline
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : constant Resolved.Pipeline := Choosing_Pipeline;

      --  That a child failing with Kind names Small_Fix in the step's failure.
      procedure Expect_Named (Kind : Failures.Failure_Kind) is
         R        : Recording_Runner :=
           Recording ("{""Build"":[" & Done ("Built") & "]}");
         Children : aliased Fake_Children.Fake_Children;
         Run      : States.State;
      begin
         Children.Results.Append (Failed_Child ("exec-c", Kind => Kind));
         Run :=
           Execute_Step
             (P, Start_With_Kind (P, "small"), Settings, R, Children'Access);
         Assert
           (Run.Status = States.Failed and then Run.Failure.Kind = Kind
            and then To_String (Run.Failure.Message) =
                     "child run exec-c of Small_Fix failed at step Review: "
                     & Failures.Name_Of (Kind) & ": it took too long",
            "the failure names the pipeline: "
            & To_String (Run.Failure.Message));
      end Expect_Named;
   begin
      Expect_Named (Failures.Execution_Error);
      Expect_Named (Failures.Quota_Exhausted);
   end A_Failed_Childs_Message_Names_The_Picked_Pipeline;

   procedure A_Condition_That_Fails_Fails_The_Step
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P        : Resolved.Pipeline :=
        Choosing_Pipeline
          ("{""cases"": [{""when"": {""var"": ""data.n""}, "
           & """pipeline"": ""Docs_Change""}], ""else"": ""Full_Feature""}",
           Retries => 1);
      R        : Recording_Runner :=
        Recording ("{""Build"":[" & Done ("Built") & "]}");
      Children : aliased Fake_Children.Fake_Children;
      Before   : States.State;
      Run      : States.State;
      Expected : constant String := "the condition of case 1 failed: ";
   begin
      Before := States.Initial (P, JSON.Parse ("{""n"":3}").Item);
      Run := Execute_Step (P, Before, Settings, R, Children'Access);
      Assert
        (Run.Status = States.Failed
         and then Run.Failure.Kind = Failures.Execution_Error
         and then To_String (Run.Failure.Step) = "Build"
         and then Ada.Strings.Fixed.Index
                    (To_String (Run.Failure.Message), Expected) = 1,
         "a condition that gives a number fails the step: "
         & To_String (Run.Failure.Message));

      Add_Step (P, "Diagnose", Outcomes => Handler_Outcomes);
      P.Steps (3).Is_Handler := True;
      P.Steps (1).On_Fail := To_Unbounded_String ("Diagnose");
      Before := States.Initial (P, JSON.Parse ("{""n"":3}").Item);
      Run := Execute_Step (P, Before, Settings, R, Children'Access);
      Expect (Run, "at Diagnose", "a handler catches it");
      Assert
        (Ada.Strings.Fixed.Index
           (To_String (Run.Caught.Failure.Message), Expected) = 1,
         "holding the same failure");
      Assert
        (Children.Requests.Is_Empty and then R.Seen.Is_Empty,
         "and neither a child run nor a session is asked");
   end A_Condition_That_Fails_Fails_The_Step;

   procedure Each_Visit_Chooses_Again (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      P        : Resolved.Pipeline := Choosing_Pipeline;
      R        : Recording_Runner :=
        Recording
          ("{""Build"":[" & Result_With_Kind ("small") & "," & Done ("Built")
           & "]}");
      Children : aliased Fake_Children.Fake_Children;
      Run      : States.State;
   begin
      Add_Edge
        (P, "Build", "Build",
         "{""=="": [{""var"": ""outcome""}, ""Built""]}", Max => 1);
      Children.Results.Append (Completed_Child ("exec-1"));
      Children.Results.Append (Completed_Child ("exec-2"));
      Run :=
        Execute_Step
          (P, Start_With_Kind (P, "docs"), Settings, R, Children'Access);
      Expect (Run, "at Build", "the step goes back to itself");
      Run := Execute_Step (P, Run, Settings, R, Children'Access);
      Expect (Run, "at Report", "and then on");
      Expect_Picked
        (Children.Requests (1), "Docs_Change", Choices.By_Case, 1,
         "the first visit");
      Expect_Picked
        (Children.Requests (2), "Small_Fix", Choices.By_Case, 2,
         "the second visit, given other data");
   end Each_Visit_Chooses_Again;
   Gave_Up : constant String :=
     "{""=="": [{""var"": ""outcome""}, ""Gave_Up""]}";

   --  Build, the handler Diagnose and Report, in that order. Build's own
   --  On_Fail is Own, the pipeline's Whole; Triage is a second handler when
   --  either names it.
   function Handled
     (Own      : String := "Diagnose";
      Whole    : String := "";
      Retries  : Natural := 0;
      Outcomes : String := "") return Resolved.Pipeline
   is
      P : Resolved.Pipeline;
   begin
      Add_Step (P, "Build", Retries => Retries, Outcomes => Outcomes);
      P.Steps (1).On_Fail := To_Unbounded_String (Own);
      Add_Step (P, "Diagnose", Outcomes => Handler_Outcomes);
      P.Steps (2).Is_Handler := True;
      Add_Step (P, "Report");
      Add_Step (P, "Triage", Outcomes => Handler_Outcomes);
      P.Steps (4).Is_Handler := True;
      P.On_Fail := To_Unbounded_String (Whole);
      return P;
   end Handled;

   --  The run of P, given the result "given", after Build ends with Answer.
   function After_Build
     (P : Resolved.Pipeline; Answer : String) return States.State
   is
      R      : Scripted_Runners.Scripted_Runner :=
        Runner_For ("{""Build"":[" & Answer & "]}");
      Before : States.State := Start (P);
   begin
      Before.Previous_Output := JSON.Parse (Done ("Done", "given")).Item;
      return Execute_Step (P, Before, Settings, R);
   end After_Build;

   Crashed : constant String :=
     "{""fail"":""execution_error"",""message"":""crashed""}";

   procedure A_Failed_Step_Goes_To_Its_Handler (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Run : constant States.State := After_Build (Handled, Crashed);
   begin
      Expect (Run, "at Diagnose", "the run goes on at the handler");
      Assert
        (Run.Caught.Present
         and then To_String (Run.Caught.Failure.Step) = "Build"
         and then Run.Caught.Failure.Kind = Failures.Execution_Error
         and then To_String (Run.Caught.Failure.Message) = "crashed"
         and then Run.Caught.Visit = 1
         and then Length (Run.Caught.Child) = 0,
         "holding the failure of Build's first visit");
      Assert
        (Summary_Of (Run.Previous_Output) = "given",
         "and the result Build was given");
      Assert
        (Run.Steps_Run = 1, "the failed visit counts as a step run");
   end A_Failed_Step_Goes_To_Its_Handler;

   procedure The_Pipelines_On_Fail_Catches_A_Step_Without_One
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Expect
        (After_Build (Handled (Own => "", Whole => "Diagnose"), Crashed),
         "at Diagnose", "the pipeline's handler catches it");
      Expect
        (After_Build (Handled (Own => "Triage", Whole => "Diagnose"), Crashed),
         "at Triage", "a step's own handler comes first");
      Expect
        (After_Build (Handled (Own => ""), Crashed),
         "failed", "with no handler the run fails");
   end The_Pipelines_On_Fail_Catches_A_Step_Without_One;

   procedure Retries_Come_Before_The_Handler (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P   : constant Resolved.Pipeline :=
        Handled (Retries => 1, Outcomes => Two_Outcomes);
      R   : Scripted_Runners.Scripted_Runner :=
        Runner_For
          ("{""Build"":[" & Done ("Undeclared") & "," & Done ("Undeclared")
           & "," & Done ("Done") & "]}");
      Run : constant States.State := Execute_Step (P, Start (P), Settings, R);
   begin
      Expect (Run, "at Diagnose", "a bad result after the retries is caught");
      Assert
        (Run.Caught.Failure.Kind = Failures.Result_Contract_Failure
         and then Run.Caught.Visit = 1,
         "once, as result_contract_failure");
      Assert
        (Scripted_Runners.Remaining (R, "Build") = 1,
         "after two sessions");
   end Retries_Come_Before_The_Handler;

   procedure Only_Some_Failures_Are_Caught (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Changed : constant States.State :=
        After_Build
          (Handled,
           "{""fail"":""repository_changed"",""message"":""a.txt""}");
      Quota   : constant States.State :=
        After_Build
          (Handled, "{""fail"":""quota_exhausted"",""reset"":""09:00""}");
      P       : Resolved.Pipeline := Handled (Own => "", Whole => "Diagnose");
   begin
      Expect (Changed, "at Diagnose", "repository_changed is caught");
      Assert
        (Changed.Caught.Failure.Kind = Failures.Repository_Changed,
         "with its kind");
      Assert
        (Quota.Status = States.Failed
         and then Quota.Failure.Kind = Failures.Quota_Exhausted
         and then not Quota.Caught.Present,
         "quota_exhausted fails the run");

      P.Max_Steps := 1;
      declare
         R   : Scripted_Runners.Scripted_Runner :=
           Runner_For
             ("{""Build"":[" & Done ("Done") & "],""Report"":["
              & Done ("Done") & "]}");
         Run : States.State := Execute_Step (P, Start (P), Settings, R);
      begin
         Expect (Run, "at Report", "Build goes on past the handler");
         Run := Execute_Step (P, Run, Settings, R);
         Assert
           (Run.Status = States.Failed
            and then Run.Failure.Kind = Failures.Ceiling_Reached
            and then not Run.Caught.Present,
            "ceiling_reached fails the run: " & Where_Is (Run));
      end;
   end Only_Some_Failures_Are_Caught;

   procedure A_Failing_Handler_Fails_The_Run (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      P   : constant Resolved.Pipeline := Handled (Whole => "Triage");
      R   : Scripted_Runners.Scripted_Runner :=
        Runner_For
          ("{""Build"":[" & Crashed & "],""Diagnose"":[{""fail"":"
           & """execution_error"",""message"":""no idea""}]}");
      Run : States.State := Execute_Step (P, Start (P), Settings, R);
   begin
      Expect (Run, "at Diagnose", "Build's failure is caught");
      Run := Execute_Step (P, Run, Settings, R);
      Assert
        (Run.Status = States.Failed
         and then To_String (Run.Failure.Step) = "Diagnose"
         and then To_String (Run.Failure.Message) = "no idea",
         "the handler's own failure fails the run, not caught again: "
         & Where_Is (Run));
   end A_Failing_Handler_Fails_The_Run;

   procedure A_Handler_Routes_By_Its_Edges (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      P : Resolved.Pipeline := Handled;
   begin
      Add_Edge (P, "Diagnose", "Build", Fixed, Max => 2);
      Add_Edge (P, "Diagnose", "End", Gave_Up);
      declare
         R     : Scripted_Runners.Scripted_Runner :=
           Runner_For
             ("{""Build"":[" & Crashed & "," & Done ("Done") & "],"
              & """Diagnose"":[" & Done ("Fixed") & "],""Report"":["
              & Done ("Done", "last") & "]}");
         Final : States.State;
         Path  : constant String := Trail (P, R, Final);
      begin
         Assert
           (Path = "Build Diagnose Build Report ",
            "Fixed leads back to Build, which goes on past the handler: "
            & Path);
         Assert
           (Final.Status = States.Completed and then Final.Steps_Run = 4
            and then Summary_Of (Final.Previous_Output) = "last",
            "and the last step that is not a handler completes the run");
      end;
      declare
         R   : Scripted_Runners.Scripted_Runner :=
           Runner_For
             ("{""Build"":[" & Crashed & "],""Diagnose"":["
              & Done ("Fixed") & "]}");
         Run : States.State := Execute_Step (P, Start (P), Settings, R);
      begin
         Run := Execute_Step (P, Run, Settings, R);
         Expect (Run, "at Build", "the edge out of the handler is taken");
         Assert (not Run.Caught.Present, "and the caught failure is let go");
      end;
      declare
         R   : Scripted_Runners.Scripted_Runner :=
           Runner_For
             ("{""Build"":[" & Crashed & "],""Diagnose"":["
              & Done ("Gave_Up", "cannot") & "]}");
         Run : States.State := Execute_Step (P, Start (P), Settings, R);
      begin
         Run := Execute_Step (P, Run, Settings, R);
         Expect (Run, "completed", "Diagnose -> End completes the run");
         Assert
           (Summary_Of (Run.Previous_Output) = "cannot",
            "with the handler's result");
      end;
   end A_Handler_Routes_By_Its_Edges;

   procedure A_Handler_That_Takes_No_Edge_Fails_With_The_Caught_Failure
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : Resolved.Pipeline := Handled;
   begin
      Add_Edge (P, "Diagnose", "Build", Fixed, Max => 2);
      declare
         R   : Scripted_Runners.Scripted_Runner :=
           Runner_For
             ("{""Build"":[" & Crashed & "],""Diagnose"":["
              & Done ("Gave_Up") & "]}");
         Run : States.State := Execute_Step (P, Start (P), Settings, R);
      begin
         Run := Execute_Step (P, Run, Settings, R);
         Assert
           (Run.Status = States.Failed
            and then Run.Failure.Kind = Failures.Execution_Error
            and then To_String (Run.Failure.Step) = "Build"
            and then To_String (Run.Failure.Message) = "crashed",
            "the run fails with Build's failure: " & Where_Is (Run) & " "
            & To_String (Run.Failure.Step) & " "
            & To_String (Run.Failure.Message));
      end;
   end A_Handler_That_Takes_No_Edge_Fails_With_The_Caught_Failure;

   procedure A_Failed_Child_Is_Caught_With_Its_Id
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P        : Resolved.Pipeline := Child_Pipeline;
      R        : Recording_Runner :=
        Recording ("{""Build"":[" & Done ("Built") & "]}");
      Children : aliased Fake_Children.Fake_Children;
      Run      : States.State;
   begin
      Add_Step (P, "Diagnose", Outcomes => Handler_Outcomes);
      P.Steps (3).Is_Handler := True;
      P.Steps (1).On_Fail := To_Unbounded_String ("Diagnose");
      Children.Results.Append (Failed_Child ("exec-c"));
      Run := Execute_Step (P, Start (P), Settings, R, Children'Access);
      Expect (Run, "at Diagnose", "the failed child is caught");
      Assert
        (To_String (Run.Caught.Child) = "exec-c"
         and then To_String (Run.Caught.Failure.Message) =
                  "child run exec-c of Build_Task failed at step Review: "
                  & "execution_error: it took too long",
         "with the child's id and the step's failure");
      Assert (R.Seen.Is_Empty, "and no conversion session is asked");
   end A_Failed_Child_Is_Caught_With_Its_Id;

   procedure A_Continued_Step_That_Fails_Is_Caught
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P      : Resolved.Pipeline := Ask_Pipeline;
      R      : Scripted_Runners.Scripted_Runner :=
        Runner_For
          ("{""Implement"":[" & Done ("Blocked") & "," & Crashed & "]}");
      Before : States.State;
      Run    : States.State;
   begin
      Add_Step (P, "Diagnose", Outcomes => Handler_Outcomes);
      P.Steps (3).Is_Handler := True;
      P.On_Fail := To_Unbounded_String ("Diagnose");
      Before := Start (P);
      Run := Execute_Step (P, Before, Settings, R);
      Run := Continue_Step (P, Run, Before, "go on", 1, Settings, R);
      Expect (Run, "at Diagnose", "the continued session's failure is caught");
      Assert
        (To_String (Run.Caught.Failure.Step) = "Implement"
         and then To_String (Run.Caught.Failure.Message) = "crashed"
         and then Run.Caught.Visit = 1,
         "in the visit it continued");
   end A_Continued_Step_That_Fails_Is_Caught;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Engine");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Pipeline_Runs_Its_Steps_In_Order'Access,
         "A pipeline runs its steps in order");
      Register_Routine
        (T, A_Review_Loop_Goes_Back_Then_Completes'Access,
         "A review loop goes back then completes");
      Register_Routine
        (T, An_Edge_At_Its_Bound_Falls_Through'Access,
         "An edge at its bound falls through");
      Register_Routine
        (T, A_Step_Is_Retried_After_An_Error_Or_A_Bad_Result'Access,
         "A step is retried after an error or a bad result");
      Register_Routine
        (T, An_Undeclared_Outcome_Is_A_Bad_Result_And_Is_Retried'Access,
         "An undeclared outcome is a bad result and is retried");
      Register_Routine
        (T, A_Step_That_Keeps_Answering_Off_Its_Outcomes_Fails_The_Run'Access,
         "A step that keeps answering off its outcomes fails the run");
      Register_Routine
        (T, A_Step_Without_Outcomes_Takes_Any_Word'Access,
         "A step without outcomes takes any word");
      Register_Routine
        (T, A_Result_Handed_In_From_Outside_Is_Held_To_The_Outcomes_Too'Access,
         "A result handed in from outside is held to the outcomes too");
      Register_Routine
        (T, A_Step_Out_Of_Retries_Fails_The_Run'Access,
         "A step out of retries fails the run");
      Register_Routine
        (T, A_Used_Up_Quota_Is_Not_Retried'Access,
         "A used-up quota is not retried");
      Register_Routine
        (T, A_Changed_Repository_Is_Not_Retried'Access,
         "A changed repository is not retried");
      Register_Routine
        (T, An_Unanswered_Question_Is_Not_Retried'Access,
         "An unanswered question is not retried");
      Register_Routine
        (T, A_Guard_That_Fails_Fails_The_Run'Access,
         "A guard that fails fails the run");
      Register_Routine
        (T, A_Run_Stops_At_The_Ceiling'Access, "A run stops at the ceiling");
      Register_Routine
        (T, A_Run_Without_A_Limit_Takes_Every_Step'Access,
         "A run without a limit takes every step");
      Register_Routine
        (T, More_Steps_Are_Allowed_From_Where_The_Run_Is'Access,
         "More steps are allowed from where the run is");
      Register_Routine
        (T, The_Runner_Is_Asked_With_The_Step_The_State_And_The_Limits'Access,
         "The runner is asked with the step, the state and the limits");
      Register_Routine
        (T, A_State_At_A_Step_The_Pipeline_Lacks_Fails'Access,
         "A state at a step the pipeline lacks fails");
      Register_Routine
        (T, Advance_Routes_As_A_Step_Does'Access,
         "Advance routes as a step does");
      Register_Routine
        (T, Advance_Falls_Through_Completes_And_Fails'Access,
         "Advance falls through, completes and fails");
      Register_Routine
        (T, Hold_To_Ceiling_Fails_Only_A_Run_That_Is_Over'Access,
         "Hold_To_Ceiling fails only a run that is over");
      Register_Routine
        (T, An_Edge_To_End_Completes_The_Run'Access,
         "An edge to End completes the run");
      Register_Routine
        (T, A_Run_Ends_At_End_Without_Running_The_Rest'Access,
         "A run ends at End without running the rest");
      Register_Routine
        (T,
         Data_That_Breaks_The_Declaration_Is_Retried_With_The_Problems'Access,
         "Data that breaks the step's declaration is retried with the "
         & "problems in the request");
      Register_Routine
        (T, Data_Still_Wrong_After_The_Retries_Fails_The_Run'Access,
         "Data still wrong after the retries fails the run with "
         & "result_contract_failure");
      Register_Routine
        (T, A_Step_Without_Data_Is_Not_Checked'Access,
         "A step without Data is not checked");
      Register_Routine
        (T, A_Decreasing_Loop_Starts_Afresh_When_Reached_Again'Access,
         "A decreasing loop starts afresh when its step is reached again");
      Register_Routine
        (T, Rounds_Of_A_Decreasing_Loop_Are_Not_Held_To_The_Ceiling'Access,
         "Rounds of a decreasing loop are not held to the ceiling");
      Register_Routine
        (T, A_Pipelines_Max_Steps_Takes_The_Place_Of_The_Configurations'Access,
         "A pipeline's Max_Steps takes the place of the configuration's");
      Register_Routine
        (T, A_Spent_Edge_Asks_One_Extension_At_A_Time'Access,
         "A spent edge asks one extension at a time");
      Register_Routine
        (T, A_No_Goes_On_With_The_Later_Edges'Access,
         "A no goes on with the later edges");
      Register_Routine
        (T, A_No_Can_Fail_On_A_Later_Guard'Access,
         "A no can fail on a later guard");
      Register_Routine
        (T, A_No_That_Fails_Returns_The_Run_As_Before_The_Step'Access,
         "A no that fails returns the run as before the step");
      Register_Routine
        (T, An_Answer_To_A_Question_That_Does_Not_Fit_Fails'Access,
         "An answer to a question that does not fit fails the run");
      Register_Routine
        (T,
         A_Yes_On_A_Decreasing_Edge_Compares_With_What_Was_Reported'Access,
         "A yes on a decreasing edge compares with what was reported");
      Register_Routine
        (T,
         A_No_Keeps_The_Compared_Values_While_The_Step_Is_Asked_About'Access,
         "A no keeps the compared values while the step is asked about");
      Register_Routine
        (T, A_Decreasing_Edge_With_A_Number_Asks_Once_It_Is_Spent'Access,
         "A decreasing edge with a number asks once it is spent");
      Register_Routine
        (T, A_Yes_Counts_Against_The_Step_Ceiling'Access,
         "A yes counts against the step ceiling");
      Register_Routine
        (T, An_Ask_Edge_Asks_And_A_Yes_Takes_It'Access,
         "An Ask edge asks, and a yes takes it");
      Register_Routine
        (T, Instructions_Continue_The_Step_In_The_Same_Visit'Access,
         "Instructions continue the step in the same visit");
      Register_Routine
        (T, Instructions_Count_Against_The_Step_Ceiling'Access,
         "Instructions count against the step ceiling");
      Register_Routine
        (T, A_Continued_Step_That_Fails_To_Route_Returns_Before'Access,
         "A continued step that fails to route returns Before");
      Register_Routine
        (T, A_Question_Must_Fit_Whether_Its_Edge_Asks'Access,
         "A question must fit whether its edge asks");
      Register_Routine
        (T, A_Yes_On_A_Decreasing_Ask_Edge_Is_Not_Counted'Access,
         "A yes on a decreasing Ask edge is not counted");
      Register_Routine
        (T, A_Completed_Child_Goes_To_The_Conversion_Session'Access,
         "A completed child goes to the conversion session");
      Register_Routine
        (T, A_First_Steps_Child_Gets_The_Runs_Input'Access,
         "A first step's child gets the run's input");
      Register_Routine
        (T, A_Failed_Child_Fails_The_Step'Access,
         "A failed child fails the step");
      Register_Routine
        (T, A_Retry_Starts_A_New_Child_Run'Access,
         "A retry starts a new child run");
      Register_Routine
        (T, A_Reported_Child_Is_Not_Run_Again'Access,
         "A reported child is not run again");
      Register_Routine
        (T, A_Retried_Conversion_Session_Keeps_The_Child'Access,
         "A retried conversion session keeps the child");
      Register_Routine
        (T, A_Child_Out_Of_Quota_Is_Not_Retried'Access,
         "A child out of quota is not retried");
      Register_Routine
        (T, On_Fail_Continue_Sends_A_Failed_Child_To_The_Session'Access,
         "On_Fail => Continue sends a failed child to the session");
      Register_Routine
        (T, A_Pipeline_Step_Needs_A_Child_Runner'Access,
         "A pipeline step needs a child runner");
      Register_Routine
        (T, A_Continued_Step_Keeps_Its_Child'Access,
         "A continued step keeps its child");
      Register_Routine
        (T, A_Choosing_Step_Runs_The_Case_That_Is_True'Access,
         "A choosing step runs the case that is true");
      Register_Routine
        (T, A_First_Step_Chooses_From_The_Runs_Input'Access,
         "A first step chooses from the run's input");
      Register_Routine
        (T, A_Retry_Runs_The_Picked_Pipeline_Again'Access,
         "A retry runs the picked pipeline again");
      Register_Routine
        (T, A_Failed_Childs_Message_Names_The_Picked_Pipeline'Access,
         "A failed child's message names the picked pipeline");
      Register_Routine
        (T, A_Condition_That_Fails_Fails_The_Step'Access,
         "A condition that fails fails the step");
      Register_Routine
        (T, Each_Visit_Chooses_Again'Access,
         "Each visit chooses again");
      Register_Routine
        (T, A_Continued_Visit_Numbers_Its_Attempts_On'Access,
         "A continued visit numbers its attempts on");
      Register_Routine
        (T, A_Continued_Visit_Retries_A_Failed_Child'Access,
         "A continued visit retries a failed child");
      Register_Routine
        (T, A_Failed_Step_Goes_To_Its_Handler'Access,
         "A failed step goes to its handler");
      Register_Routine
        (T, The_Pipelines_On_Fail_Catches_A_Step_Without_One'Access,
         "The pipeline's On_Fail catches a step without one");
      Register_Routine
        (T, Retries_Come_Before_The_Handler'Access,
         "Retries come before the handler");
      Register_Routine
        (T, Only_Some_Failures_Are_Caught'Access,
         "Only some failures are caught");
      Register_Routine
        (T, A_Failing_Handler_Fails_The_Run'Access,
         "A failing handler fails the run");
      Register_Routine
        (T, A_Handler_Routes_By_Its_Edges'Access,
         "A handler routes by its edges");
      Register_Routine
        (T, A_Handler_That_Takes_No_Edge_Fails_With_The_Caught_Failure'Access,
         "A handler that takes no edge fails with the caught failure");
      Register_Routine
        (T, A_Failed_Child_Is_Caught_With_Its_Id'Access,
         "A failed child is caught with its id");
      Register_Routine
        (T, A_Continued_Step_That_Fails_Is_Caught'Access,
         "A continued step that fails is caught");
   end Register_Tests;

end Synapse.Pipeline.Engine.Tests;
