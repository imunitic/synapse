with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Fake_Registry;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Inspection;
with Synapse.Pipeline.Recording_Observers;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Timestamps;

package body Synapse.Pipeline.Recorders.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Registry_Store.Create_Result;
   use type States.Run_Status;
   use type Synapse.Core.JSON.Kind;

   package JSON renames Synapse.Core.JSON;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   --  A clock that says a different time each time it is asked.
   Ticks : Natural := 0;

   type Counting_Clock is limited new Synapse.Ports.Clock.Clock
   with null record;

   overriding
   function Timestamp (C : Counting_Clock) return String;

   overriding
   function Timestamp (C : Counting_Clock) return String is
      pragma Unreferenced (C);
   begin
      Ticks := Ticks + 1;
      return "2026-11-04T12:00:0" & Character'Val (48 + Ticks mod 10)
        & "+00:00";
   end Timestamp;

   function Initial_State return States.State is
      Pipeline : Resolved.Pipeline;
   begin
      Pipeline.Name := To_Unbounded_String ("P");
      Pipeline.Steps.Append
        (Resolved.Step'
           (Name => To_Unbounded_String ("A"), Harness => Harnesses.Claude,
            others => <>));
      return States.Initial (Pipeline, JSON.Null_Value);
   end Initial_State;

   function Summary_Of
     (F : Fake_Registry.Fake_Registry; Id : String) return JSON.Value
   is
      Held : constant Registry_Store.Maybe_Content := F.Read_Summary (Id);
   begin
      Assert (Held.Found, "there is a summary");
      return JSON.Parse (To_String (Held.Value)).Item;
   end Summary_Of;

   function Text (V : JSON.Value; Key : String) return String is
     (if JSON.Kind_Of (JSON.Member_Value (V, Key)) = JSON.JSON_String
      then JSON.As_String (JSON.Member_Value (V, Key))
      else "<" & JSON.Kind_Of (JSON.Member_Value (V, Key))'Image & ">");

   procedure A_Run_Is_Recorded_From_Its_Start (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
   begin
      Ticks := 0;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      declare
         S : constant JSON.Value := Summary_Of (Store, "exec-1");
      begin
         Assert (Text (S, "format") = Format, "the format");
         Assert
           (Text (S, "id") = "exec-1" and then Text (S, "pipeline") = "P",
            "who it is");
         Assert
           (Text (S, "status") = "running"
            and then Text (S, "current_step") = "A",
            "where it is");
         Assert
           (Text (S, "started") = "2026-11-04T12:00:01+00:00"
            and then JSON.Kind_Of (JSON.Member_Value (S, "ended")) =
                     JSON.JSON_Null,
            "when it began, and it has not ended");
         Assert
           (Text (JSON.Member_Value (S, "state"), "status") = "running",
            "with the state beside it");
      end;
      Assert
        (To_String (Context.Current.Execution_Id) = "exec-1",
         "the context knows the run too");
   end A_Run_Is_Recorded_From_Its_Start;

   procedure A_Run_Records_The_Folder_Its_Steps_Work_In
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
   begin
      Ticks := 0;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start ("exec-1", True, JSON.Null_Value, Initial_State, "/work/widget");
      Assert
        (Text (Summary_Of (Store, "exec-1"), "directory") = "/work/widget",
         "the summary has the folder");
      R.Publish (Initial_State);
      Assert
        (Text (Summary_Of (Store, "exec-1"), "directory") = "/work/widget",
         "and keeps it when the summary is written again");
      Assert
        (Text (Summary_Of (Store, "exec-1"), "pipeline") = "P"
         and then Text (Summary_Of (Store, "exec-1"), "started") /= "",
         "beside the rest");
   end A_Run_Records_The_Folder_Its_Steps_Work_In;

   function Is_Interactive (V : JSON.Value) return Boolean is
     (JSON.Has_Member (V, "interactive")
      and then JSON.Kind_Of (JSON.Member_Value (V, "interactive"))
               = JSON.JSON_Boolean
      and then JSON.As_Boolean (JSON.Member_Value (V, "interactive")));

   function Says_Not_Interactive (V : JSON.Value) return Boolean is
     (JSON.Has_Member (V, "interactive")
      and then JSON.Kind_Of (JSON.Member_Value (V, "interactive"))
               = JSON.JSON_Boolean
      and then not JSON.As_Boolean (JSON.Member_Value (V, "interactive")));

   procedure A_Run_Records_Whether_It_Is_Interactive
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
      Plain_Context : aliased Contexts.Execution_Context;
      Plain_Store   : aliased Fake_Registry.Fake_Registry;
      Plain         : Recorder
        (Plain_Context'Access, Plain_Store'Access, Clock'Access);
   begin
      Ticks := 0;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start
        ("exec-1", True, JSON.Null_Value, Initial_State,
         Answering => Prompts.In_Terminal);
      Assert
        (Is_Interactive (Summary_Of (Store, "exec-1")),
         "an interactive run says so after Start");
      R.Publish (Initial_State);
      Assert
        (Is_Interactive (Summary_Of (Store, "exec-1")),
         "and after Publish");
      Assert (Plain_Store.Create ("exec-2") = Registry_Store.Created, "made");
      Plain.Start ("exec-2", True, JSON.Null_Value, Initial_State);
      Assert
        (Says_Not_Interactive (Summary_Of (Plain_Store, "exec-2")),
         "a run started without it says false after Start");
      Plain.Publish (Initial_State);
      Assert
        (Says_Not_Interactive (Summary_Of (Plain_Store, "exec-2")),
         "and after Publish");
   end A_Run_Records_Whether_It_Is_Interactive;

   procedure A_Run_Told_No_Folder_Records_None (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
   begin
      Ticks := 0;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      Assert
        (not JSON.Has_Member (Summary_Of (Store, "exec-1"), "directory"),
         "a summary of a run told no folder has none");
   end A_Run_Told_No_Folder_Records_None;

   procedure A_Run_Records_The_Selection_Chosen_For_It
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      package Option renames Synapse.Core.Optional_Text;
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
      Only_Context : aliased Contexts.Execution_Context;
      Only_Store   : aliased Fake_Registry.Fake_Registry;
      Only         : Recorder
        (Only_Context'Access, Only_Store'Access, Clock'Access);
      Plain_Context : aliased Contexts.Execution_Context;
      Plain_Store   : aliased Fake_Registry.Fake_Registry;
      Plain         : Recorder
        (Plain_Context'Access, Plain_Store'Access, Clock'Access);
   begin
      Ticks := 0;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start
        ("exec-1", True, JSON.Null_Value, Initial_State,
         Selection =>
           (Chosen  => True, Harness => Harnesses.Codex,
            Model   => Option.Of_Value (To_Unbounded_String ("m")),
            Effort  => Option.Of_Value (To_Unbounded_String ("high"))));
      R.Publish (Initial_State);
      declare
         Held : constant JSON.Value :=
           JSON.Member_Value (Summary_Of (Store, "exec-1"), "selection");
      begin
         Assert (Text (Held, "harness") = "Codex", "the harness");
         Assert (Text (Held, "model") = "m", "the model");
         Assert (Text (Held, "effort") = "high", "the effort");
      end;

      Assert
        (Only_Store.Create ("exec-2") = Registry_Store.Created, "made");
      Only.Start
        ("exec-2", True, JSON.Null_Value, Initial_State,
         Selection =>
           (Chosen => True, Harness => Harnesses.Claude,
            Model  => Option.None, Effort => Option.None));
      declare
         Held : constant JSON.Value :=
           JSON.Member_Value (Summary_Of (Only_Store, "exec-2"), "selection");
      begin
         Assert (Text (Held, "harness") = "Claude", "a harness alone");
         Assert
           (not JSON.Has_Member (Held, "model")
            and then not JSON.Has_Member (Held, "effort"),
            "has neither a model nor an effort");
      end;

      Assert
        (Plain_Store.Create ("exec-3") = Registry_Store.Created, "made");
      Plain.Start ("exec-3", True, JSON.Null_Value, Initial_State);
      Assert
        (not JSON.Has_Member (Summary_Of (Plain_Store, "exec-3"), "selection"),
         "a run with no selection has no member");
   end A_Run_Records_The_Selection_Chosen_For_It;

   procedure A_Patch_Is_Kept_Only_For_A_Run_That_Is_Recorded
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
   begin
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start ("exec-1", False, JSON.Null_Value, Initial_State);
      R.Record_Patch ("1-A-1.patch", "diff");
      Assert
        (not Store.Read_Patch ("exec-1", "1-A-1.patch").Found,
         "a run that is not recorded keeps no patch");
      R.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      R.Record_Patch ("1-A-1.patch", "diff");
      Assert
        (Store.Read_Patch ("exec-1", "1-A-1.patch").Found,
         "one that is has it");
   end A_Patch_Is_Kept_Only_For_A_Run_That_Is_Recorded;

   procedure An_Output_Is_Kept_Only_For_A_Run_That_Is_Recorded
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
      Result  : constant String := "{""outcome"":""Approved""}";
   begin
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start ("exec-1", False, JSON.Null_Value, Initial_State);
      R.Record_Output ("1-Review-1.json", Result);
      Assert
        (not Store.Read_Output ("exec-1", "1-Review-1.json").Found,
         "a run that is not recorded keeps no output");
      R.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      R.Record_Output ("1-Review-1.json", Result);
      declare
         Kept : constant Registry_Store.Maybe_Content :=
           Store.Read_Output ("exec-1", "1-Review-1.json");
      begin
         Assert (Kept.Found, "one that is has it");
         Assert (To_String (Kept.Value) = Result, "as it was reported");
      end;
   end An_Output_Is_Kept_Only_For_A_Run_That_Is_Recorded;

   procedure An_Output_The_Store_Refuses_Does_Not_Stop_The_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
   begin
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      Store.Fail (Fake_Registry.Output_Op);
      R.Record_Output ("1-Review-1.json", "{}");
      Assert
        (not Store.Read_Output ("exec-1", "1-Review-1.json").Found,
         "a refused output is left out, and nothing is raised");
   end An_Output_The_Store_Refuses_Does_Not_Stop_The_Run;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   function Q (Word : String) return String is
     (Character'Val (34) & Word & Character'Val (34));

   function Answer (Seen : Inspection.Snapshot; Rule : String) return String is
     (Inspection.Respond
        (Seen,
         "{""command"":""query"",""expression"":" & Rule & "}"));

   procedure A_Run_That_Waits_For_A_Person_Says_So
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
      Done    : States.State := Initial_State;
   begin
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      Assert
        (not Has (Answer (Context.Current, "{""var"":""attention""}"),
                  "state")
         and then JSON.Kind_Of
                    (JSON.Member_Value (Summary_Of (Store, "exec-1"), "state"))
                  = JSON.JSON_Object
         and then not JSON.Has_Member
                        (Summary_Of (Store, "exec-1"), "attention"),
         "a run that is not interactive has no attention");

      R.Attend ("A", Inspection.Running);
      Assert
        (Has (Answer (Context.Current, "{""var"":""attention.state""}"),
              Q ("running"))
         and then Context.Current.Events.Is_Empty,
         "it works, which is not an event");

      R.Attend ("A", Inspection.Waiting, "Which one?");
      Assert
        (Has (Answer (Context.Current, "{""var"":""attention.state""}"),
              Q ("waiting"))
         and then Has
                    (Answer
                       (Context.Current, "{""var"":""attention.reason""}"),
                     "Which one?"),
         "it waits, and says what the agent said");
      Assert
        (Text (JSON.Member_Value (Summary_Of (Store, "exec-1"), "attention"),
               "state") = "waiting",
         "the summary says so too");
      Assert
        (Context.Current.Events.Last_Element.Kind = "session.waiting"
         and then Has
                    (JSON.To_String
                       (Context.Current.Events.Last_Element.Detail),
                     "Which one?"),
         "and an event");

      R.Attend ("A", Inspection.Running);
      Assert
        (Has (Answer (Context.Current, "{""var"":""attention.state""}"),
              Q ("running"))
         and then Context.Current.Events.Last_Element.Kind =
                  "session.resumed",
         "it works again, which is an event after waiting");

      R.Attend ("A", Inspection.Waiting, "Again?");
      Done.Status := States.Completed;
      R.Publish (Done);
      Assert
        (not Has (JSON.To_String (Inspection.Info (Context.Current)),
                  "attention")
         and then not JSON.Has_Member
                        (Summary_Of (Store, "exec-1"), "attention"),
         "a run that is over is waiting for nobody");
   end A_Run_That_Waits_For_A_Person_Says_So;

   procedure A_Run_That_Asks_By_Question_Has_Attention
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
      Plain_Context : aliased Contexts.Execution_Context;
      Plain_Store   : aliased Fake_Registry.Fake_Registry;
      Plain         : Recorder
        (Plain_Context'Access, Plain_Store'Access, Clock'Access);
   begin
      Ticks := 0;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start
        ("exec-1", True, JSON.Null_Value, Initial_State,
         Answering => Prompts.By_Question);
      Assert
        (Says_Not_Interactive (Summary_Of (Store, "exec-1")),
         "a run that asks by question is not interactive");
      Assert
        (JSON.Has_Member (Summary_Of (Store, "exec-1"), "attention")
         and then Text
                    (JSON.Member_Value
                       (Summary_Of (Store, "exec-1"), "attention"),
                     "state") = "running",
         "but has attention, running");

      R.Attend
        ("A", Inspection.Waiting, "Once more?", Kind => Inspection.Edge);
      Assert
        (Context.Current.Events.Last_Element.Kind = "session.waiting"
         and then Has
                    (JSON.To_String
                       (Context.Current.Events.Last_Element.Detail),
                     """kind"":""edge"""),
         "its session.waiting event says it waits for an edge");
      Assert
        (Text (JSON.Member_Value (Summary_Of (Store, "exec-1"), "attention"),
               "kind") = "edge",
         "and so does its summary");

      Assert (Plain_Store.Create ("exec-2") = Registry_Store.Created, "made");
      Plain.Start
        ("exec-2", True, JSON.Null_Value, Initial_State,
         Answering => Prompts.Nobody);
      Assert
        (not JSON.Has_Member (Summary_Of (Plain_Store, "exec-2"), "attention"),
         "a run nobody can answer has no attention");
   end A_Run_That_Asks_By_Question_Has_Attention;

   procedure A_Run_That_Is_Asking_Is_Recorded_As_Running
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
      Open    : States.State := Initial_State;
   begin
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start ("exec-1", True, JSON.Null_Value, Open);
      R.Attend ("A", Inspection.Waiting, "Once more?");
      Open.Status := States.Asking;
      Open.Asked.From := To_Unbounded_String ("A");
      Open.Asked.To := To_Unbounded_String ("A");
      R.Publish (Open);
      declare
         S : constant JSON.Value := Summary_Of (Store, "exec-1");
      begin
         Assert
           (Text (S, "status") = "running"
            and then Text (S, "current_step") = "A",
            "it is running, at the step it asks after");
         Assert
           (JSON.Kind_Of (JSON.Member_Value (S, "ended")) = JSON.JSON_Null,
            "and has not ended");
         Assert
           (Text (JSON.Member_Value (S, "state"), "status") = "asking",
            "the state says it is asking");
         Assert
           (JSON.Has_Member (S, "attention")
            and then Text (JSON.Member_Value (S, "attention"), "state") =
                     "waiting",
            "the summary keeps the attention");
      end;
      Assert
        (Has (JSON.To_String (Inspection.Info (Context.Current)),
              Q ("waiting")),
         "and so does the context");
   end A_Run_That_Is_Asking_Is_Recorded_As_Running;

   procedure What_A_Run_Asks_Is_Kept_Until_The_Next_State
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
      Before  : constant States.State := Initial_State;
      Asking  : States.State := Before;
      Failed  : States.State := Before;

      function Asks_Again return Boolean is
         Asked : constant JSON.Value :=
           JSON.Member_Value (Summary_Of (Store, "exec-1"), "asked");
      begin
         return JSON.To_String (JSON.Member_Value (Asked, "state"))
             = States.To_Text (Asking)
           and then JSON.To_String (JSON.Member_Value (Asked, "before"))
             = States.To_Text (Before);
      end Asks_Again;

      function Asks_Nothing return Boolean is
        (not JSON.Has_Member (Summary_Of (Store, "exec-1"), "asked"));
   begin
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start ("exec-1", True, JSON.Null_Value, Before);
      Assert (Asks_Nothing, "a run that asks nothing says nothing");

      Asking.Status := States.Asking;
      Asking.Steps_Run := 1;
      Asking.Asked.From := To_Unbounded_String ("A");
      Asking.Asked.To := To_Unbounded_String ("A");
      R.Publish
        (Asking, (Present => True, State => Asking, Before => Before));
      Assert (Asks_Again, "the asking state and the one before its step");
      R.Attend ("A", Inspection.Waiting, "Once more?");
      Assert (Asks_Again, "kept when only the attention changes");

      Failed.Status := States.Failed;
      R.Publish
        (Failed, (Present => True, State => Asking, Before => Before));
      Assert
        (Asks_Again
         and then Text (Summary_Of (Store, "exec-1"), "status") = "failed",
         "and kept by a run that failed unanswered");

      R.Publish (Before);
      Assert (Asks_Nothing, "gone with the next state");
   end What_A_Run_Asks_Is_Kept_Until_The_Next_State;

   procedure Events_Are_Kept_As_The_Socket_Gives_Them
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
      LF      : constant Character := Character'Val (10);
      Seen    : Inspection.Event_Vectors.Vector;
   begin
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      R.Record_Event ("run.started", "A", JSON.Null_Value);
      R.Record_Event ("step.started", "A", JSON.Null_Value);
      Seen := Context.Current.Events;
      declare
         Held : constant Registry_Store.Maybe_Content :=
           Store.Read_Events ("exec-1");
      begin
         Assert (Held.Found, "the events are kept");
         Assert
           (To_String (Held.Value) =
            JSON.To_String (Inspection.Event_JSON (Seen (1))) & LF
            & JSON.To_String (Inspection.Event_JSON (Seen (2))) & LF,
            "one line each, in order, as the socket would give them: "
            & To_String (Held.Value));
      end;
   end Events_Are_Kept_As_The_Socket_Gives_Them;

   procedure A_Run_That_Ends_Is_Recorded_As_Ended
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
      Done    : States.State := Initial_State;
   begin
      Ticks := 0;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start ("exec-1", True, JSON.Null_Value, Done);
      Done.Status := States.Completed;
      Done.Current_Step := Null_Unbounded_String;
      R.Publish (Done);
      declare
         S : constant JSON.Value := Summary_Of (Store, "exec-1");
      begin
         Assert
           (Text (S, "status") = "completed"
            and then JSON.Kind_Of (JSON.Member_Value (S, "current_step")) =
                     JSON.JSON_Null,
            "it is completed and has no step");
         Assert
           (Text (S, "started") = "2026-11-04T12:00:01+00:00"
            and then Text (S, "ended") = "2026-11-04T12:00:02+00:00",
            "it began and ended at the times the clock gave");
      end;
      Assert
        (Context.Current.Run.Status = States.Completed
         and then Context.Current.Started = "2026-11-04T12:00:01+00:00"
         and then Context.Current.Ended = "2026-11-04T12:00:02+00:00",
         "and the context has the new state and the same times");
   end A_Run_That_Ends_Is_Recorded_As_Ended;

   procedure A_Continued_Run_Goes_On_With_Its_Record
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Again   : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
      Next    : Recorder (Again'Access, Store'Access, Clock'Access);
      Failed  : States.State := Initial_State;
      LF      : constant Character := Character'Val (10);
   begin
      Ticks := 0;
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start
        ("exec-1", True, JSON.Make_String ("as it was"), Initial_State,
         "/work", Pid => 11);
      R.Record_Event ("run.started", "A", JSON.Null_Value);
      R.Record_Event ("step.started", "A", JSON.Null_Value);
      Failed.Status := States.Failed;
      R.Publish (Failed);
      Assert
        (Text (Summary_Of (Store, "exec-1"), "ended") /= "<JSON_NULL>",
         "the run has ended");

      Next.Continue
        ("exec-1", JSON.Make_String ("as it is now"), Initial_State,
         Started    => "2026-11-04T12:00:01+00:00",
         Last_Event => 2,
         Failure    =>
           Synapse.Core.Optional_Text.Of_Value
             (To_Unbounded_String ("execution_error: it took too long")),
         Directory  => "/work",
         Answering  => Prompts.By_Question,
         Pid        => 22);
      Next.Record_Event ("step.started", "A", JSON.Null_Value);
      declare
         S : constant JSON.Value := Summary_Of (Store, "exec-1");
      begin
         Assert
           (Text (S, "started") = "2026-11-04T12:00:01+00:00",
            "it still began when it first did: " & Text (S, "started"));
         Assert
           (Text (S, "status") = "running"
            and then Text (S, "current_step") = "A"
            and then Text (S, "ended") = "<JSON_NULL>",
            "it runs again and has not ended");
         Assert
           (Again.Current.Started = "2026-11-04T12:00:01+00:00"
            and then Length (Again.Current.Ended) = 0,
            "and its context says the same");
         Assert
           (JSON.As_Integer (JSON.Member_Value (S, "pid")) = 22
            and then Text (S, "directory") = "/work",
            "with the new process id and the same folder");
         Assert
           (Text (JSON.Member_Value (S, "attention"), "state") = "running"
            and then Text (JSON.Member_Value (S, "attention"), "since")
                     /= "2026-11-04T12:00:01+00:00",
            "its attention begins now");
      end;
      Assert
        (To_String (Store.Read_Description ("exec-1").Value)
         = """as it is now""",
         "the description is the new one");
      Assert
        (To_String (Store.Read_Events ("exec-1").Value)
         = "{""sequence"":1,""kind"":""run.started"",""step"":""A"","
           & """detail"":null}" & LF
           & "{""sequence"":2,""kind"":""step.started"",""step"":""A"","
           & """detail"":null}" & LF
           & "{""sequence"":3,""kind"":""run.continued"",""step"":""A"","
           & """detail"":{""after"":""failed"","
           & """failure"":""execution_error: it took too long""}}" & LF
           & "{""sequence"":4,""kind"":""step.started"",""step"":""A"","
           & """detail"":null}" & LF,
         "the events go on after the last one: "
         & To_String (Store.Read_Events ("exec-1").Value));
   end A_Continued_Run_Goes_On_With_Its_Record;

   procedure An_Interrupted_Run_Is_Continued_After_A_Cut_Line
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
      LF      : constant Character := Character'Val (10);
      Asking  : States.State := Initial_State;
   begin
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      Store.Held ("exec-1").Events :=
        To_Unbounded_String ("{""sequence"":1}" & LF & "{""sequ");
      Store.Held ("exec-1").Has_Events := True;
      Asking.Status := States.Asking;
      Asking.Asked.From := To_Unbounded_String ("A");
      Asking.Asked.To := To_Unbounded_String ("A");
      R.Continue
        ("exec-1", JSON.Null_Value, Asking,
         Started    => "2026-11-04T12:00:01+00:00",
         Last_Event => 1,
         Failure    => Synapse.Core.Optional_Text.None,
         Asked      =>
           (Present => True, State => Asking, Before => Initial_State));
      Assert
        (To_String (Store.Read_Events ("exec-1").Value)
         = "{""sequence"":1}" & LF & "{""sequ" & LF
           & "{""sequence"":2,""kind"":""run.continued"",""step"":""A"","
           & """detail"":{""after"":""interrupted"",""failure"":null}}" & LF,
         "the event has a line of its own: "
         & To_String (Store.Read_Events ("exec-1").Value));
      Assert
        (JSON.Has_Member (Summary_Of (Store, "exec-1"), "asked"),
         "and what the run asks is kept");
   end An_Interrupted_Run_Is_Continued_After_A_Cut_Line;

   procedure A_Run_Without_A_Directory_Is_Only_Held_By_The_Context
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
   begin
      R.Start ("exec-1", False, JSON.Null_Value, Initial_State);
      R.Record_Event ("run.started", "A", JSON.Null_Value);
      Assert (Store.Held.Is_Empty, "nothing is written");
      Assert
        (Natural (Context.Current.Events.Length) = 1,
         "and the context has the event");
   end A_Run_Without_A_Directory_Is_Only_Held_By_The_Context;

   procedure A_Registry_That_Cannot_Write_Does_Not_Stop_The_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
      Later   : States.State := Initial_State;
   begin
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      Store.Fail (Fake_Registry.Replace_Op);
      Store.Fail (Fake_Registry.Append_Op);
      R.Start ("exec-1", True, JSON.Null_Value, Later);
      R.Record_Event ("run.started", "A", JSON.Null_Value);
      Later.Status := States.Failed;
      R.Publish (Later);
      Assert
        (not Store.Read_Summary ("exec-1").Found
         and then not Store.Read_Events ("exec-1").Found,
         "nothing was written");
      Assert
        (Context.Current.Run.Status = States.Failed
         and then Natural (Context.Current.Events.Length) = 1,
         "and the context is as if it had been");
   end A_Registry_That_Cannot_Write_Does_Not_Stop_The_Run;

   procedure What_The_Run_Ran_Is_Kept_With_Its_Record
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
   begin
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start
        ("exec-1", True, JSON.Parse ("{""name"":""P""}").Item,
         Initial_State);
      R.Record_Definition ("synapse-pipeline/P.synapse", "Pipeline P {}");
      Assert
        (Store.Read_Description ("exec-1").Found
         and then To_String (Store.Read_Description ("exec-1").Value) =
                  "{""name"":""P""}",
         "the description is kept as the run began with it");
      Assert
        (Store.Read_Definition ("exec-1", "synapse-pipeline/P.synapse").Found
         and then To_String
                    (Store.Read_Definition
                       ("exec-1", "synapse-pipeline/P.synapse").Value) =
                  "Pipeline P {}",
         "and so is a definition file");
   end What_The_Run_Ran_Is_Kept_With_Its_Record;

   procedure A_Run_Without_A_Directory_Keeps_Nothing_Of_What_It_Ran
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
   begin
      R.Start
        ("exec-1", False, JSON.Parse ("{""name"":""P""}").Item,
         Initial_State);
      R.Record_Definition ("synapse-pipeline/P.synapse", "Pipeline P {}");
      Assert
        (Store.Held.Is_Empty
         and then Store.Attempts (Fake_Registry.Description_Op) = 0
         and then Store.Attempts (Fake_Registry.Definition_Op) = 0,
         "nothing is written and nothing is tried");
   end A_Run_Without_A_Directory_Keeps_Nothing_Of_What_It_Ran;

   procedure A_Registry_That_Cannot_Keep_What_The_Run_Ran_Does_Not_Stop_It
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
   begin
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      Store.Fail (Fake_Registry.Description_Op);
      Store.Fail (Fake_Registry.Definition_Op);
      R.Start ("exec-1", True, JSON.Null_Value, Initial_State);
      R.Record_Definition ("synapse-pipeline/P.synapse", "Pipeline P {}");
      Assert
        (not Store.Read_Description ("exec-1").Found
         and then not Store.Read_Definition
                        ("exec-1", "synapse-pipeline/P.synapse").Found,
         "nothing was written");
      Assert
        (Store.Read_Summary ("exec-1").Found
         and then Context.Current.Run.Status = States.Running,
         "and the summary and the run are as they would have been");
   end A_Registry_That_Cannot_Keep_What_The_Run_Ran_Does_Not_Stop_It;

   procedure A_Run_Records_Its_Parent_And_Process
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : Recorder (Context'Access, Store'Access, Clock'Access);
      Plain   : Recorder (Context'Access, Store'Access, Clock'Access);
      Parent  : constant Inspection.Parent_Link :=
        (Execution => To_Unbounded_String ("exec-0"),
         Step      => To_Unbounded_String ("Build"),
         Visit     => 2);
   begin
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start
        ("exec-1", True, JSON.Null_Value, Initial_State,
         Parent => Parent, Pid => 4321);
      R.Publish (Initial_State);
      declare
         S : constant JSON.Value := Summary_Of (Store, "exec-1");
         P : constant JSON.Value := JSON.Member_Value (S, "parent");
      begin
         Assert
           (JSON.Kind_Of (JSON.Member_Value (S, "pid")) = JSON.JSON_Integer
            and then JSON.As_Integer (JSON.Member_Value (S, "pid")) = 4321,
            "the summary has the process id");
         Assert
           (Text (P, "execution") = "exec-0" and then Text (P, "step") = "Build"
            and then JSON.As_Integer (JSON.Member_Value (P, "visit")) = 2,
            "and the parent");
      end;
      Assert (Store.Create ("exec-2") = Registry_Store.Created, "made");
      Plain.Start ("exec-2", True, JSON.Null_Value, Initial_State);
      declare
         S : constant JSON.Value := Summary_Of (Store, "exec-2");
      begin
         Assert
           (not JSON.Has_Member (S, "pid")
            and then not JSON.Has_Member (S, "parent"),
            "a run without either has neither member");
      end;
   end A_Run_Records_Its_Parent_And_Process;

   procedure A_Run_That_Is_Paused_Says_So (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      package Option renames Synapse.Core.Optional_Text;

      --  A run that Answering can answer, paused by claude and let go on by
      --  the person; After is the state of its attention then, "" for none.
      procedure Check (Answering : Prompts.Answer_Mode; After : String) is
         Context : aliased Contexts.Execution_Context;
         Store   : aliased Fake_Registry.Fake_Registry;
         Clock   : aliased Counting_Clock;
         R       : Recorder (Context'Access, Store'Access, Clock'Access);
      begin
         Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
         R.Start
           ("exec-1", True, JSON.Null_Value, Initial_State,
            Answering => Answering);

         R.Pause ("A", Option.Of_Value (To_Unbounded_String ("claude")));
         declare
            S    : constant JSON.Value := Summary_Of (Store, "exec-1");
            Last : constant Inspection.Event :=
              Context.Current.Events.Last_Element;
         begin
            Assert
              (Text (S, "status") = "running"
               and then Text (JSON.Member_Value (S, "attention"), "state")
                        = "paused"
               and then Text (JSON.Member_Value (S, "attention"), "reason")
                        = "<JSON_NULL>",
               "the summary has a running run that is paused");
            Assert
              (Has (JSON.To_String (Inspection.Info (Context.Current)),
                    """state"":""paused"""),
               "and so has the brief");
            Assert
              (Last.Kind = "run.paused" and then Last.Step = "A"
               and then JSON.To_String (Last.Detail) = "{""by"":""claude""}",
               "the event has the step that comes next and who asked");
         end;

         R.Resume ("A", Option.None);
         declare
            S    : constant JSON.Value := Summary_Of (Store, "exec-1");
            Last : constant Inspection.Event :=
              Context.Current.Events.Last_Element;
         begin
            if After = "" then
               Assert
                 (not JSON.Has_Member (S, "attention"),
                  "a run nobody can answer has no attention again");
            else
               Assert
                 (Text (JSON.Member_Value (S, "attention"), "state") = After,
                  "the run works again");
            end if;
            Assert
              (Last.Kind = "run.resumed" and then Last.Step = "A"
               and then JSON.Kind_Of (Last.Detail) = JSON.JSON_Null,
               "the event names nobody when it was the person");
            Assert
              (Natural (Context.Current.Events.Length) = 2,
               "and there is no event of a session");
         end;
      end Check;
   begin
      Check (Prompts.In_Terminal, "running");
      Check (Prompts.By_Question, "running");
      Check (Prompts.Nobody, "");
   end A_Run_That_Is_Paused_Says_So;

   procedure A_Run_That_Waits_For_A_Quota_Says_So
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      package Option renames Synapse.Core.Optional_Text;

      Ends : constant String := "2026-11-04T15:01:00+00:00";

      --  A run that Answering can answer waits; After is the state of its
      --  attention once the wait is over, "" for none.
      procedure Check (Answering : Prompts.Answer_Mode; After : String) is
         Context : aliased Contexts.Execution_Context;
         Store   : aliased Fake_Registry.Fake_Registry;
         Clock   : aliased Counting_Clock;
         R       : Recorder (Context'Access, Store'Access, Clock'Access);
      begin
         Ticks := 0;
         Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
         R.Start
           ("exec-1", True, JSON.Null_Value, Initial_State,
            Answering => Answering);

         R.Wait_For_Quota
           ("A", "limit reached",
            Option.Of_Value (To_Unbounded_String ("3pm")), Ends);
         declare
            S         : constant JSON.Value := Summary_Of (Store, "exec-1");
            Attention : constant String :=
              "{""state"":""quota"",""reason"":""limit reached"","
              & """since"":""2026-11-04T12:00:02+00:00"",""until"":"""
              & Ends & """}";
            Last      : constant Inspection.Event :=
              Context.Current.Events.Last_Element;
         begin
            Assert
              (Text (S, "status") = "running"
               and then JSON.To_String (JSON.Member_Value (S, "attention"))
                        = Attention,
               "the summary has the wait: " & JSON.To_String (S));
            Assert
              (Has (JSON.To_String (Inspection.Info (Context.Current)),
                    Attention),
               "and so has the brief");
            Assert
              (Last.Kind = "quota.waiting" and then Last.Step = "A"
               and then JSON.To_String (Last.Detail)
                        = "{""reset"":""3pm"",""until"":""" & Ends & """}",
               "the event: " & JSON.To_String (Last.Detail));
         end;

         R.Quota_Over ("A", Option.None);
         declare
            S    : constant JSON.Value := Summary_Of (Store, "exec-1");
            Last : constant Inspection.Event :=
              Context.Current.Events.Last_Element;
         begin
            Assert
              ((if After = ""
                then not JSON.Has_Member (S, "attention")
                else Text (JSON.Member_Value (S, "attention"), "state")
                     = After),
               "the run works again");
            Assert
              (Last.Kind = "quota.over" and then Last.Step = "A"
               and then JSON.Kind_Of (Last.Detail) = JSON.JSON_Null,
               "the event names nobody");
         end;

         R.Wait_For_Quota ("A", "limit reached", Option.None, Ends);
         Assert
           (JSON.Kind_Of
              (JSON.Member_Value
                 (Context.Current.Events.Last_Element.Detail, "reset"))
            = JSON.JSON_Null,
            "a reset that was not given is null");
         R.Quota_Over ("A", Option.Of_Value (To_Unbounded_String ("claude")));
         Assert
           (JSON.To_String (Context.Current.Events.Last_Element.Detail)
            = "{""by"":""claude""}",
            "who ended it for the person is named");
      end Check;
   begin
      Check (Prompts.By_Question, "running");
      Check (Prompts.Nobody, "");
   end A_Run_That_Waits_For_A_Quota_Says_So;

   procedure The_Open_Call_Is_In_The_Record (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use type Timestamps.Time_Options.Option;
      Context : aliased Contexts.Execution_Context;
      Store   : aliased Fake_Registry.Fake_Registry;
      Clock   : aliased Counting_Clock;
      R       : aliased Recorder (Context'Access, Store'Access, Clock'Access);
      O       : Recording_Observers.Recording_Observer (R'Access);
      Began   : constant Timestamps.Time_Options.Option :=
        Timestamps.Time_Of ("2026-12-17T12:00:00Z");
      Run     : States.State := Initial_State;

      --  Whether the summary and the context have an open call, or neither.
      function Has_Command return Boolean is
         Recorded : constant Boolean :=
           JSON.Has_Member (Summary_Of (Store, "exec-1"), "command");
      begin
         Assert
           (Recorded = Inspection.Is_Running (Context.Current.Command),
            "the summary and the context say the same");
         return Recorded;
      end Has_Command;
   begin
      Assert (Store.Create ("exec-1") = Registry_Store.Created, "made");
      R.Start ("exec-1", True, JSON.Null_Value, Run);
      Assert (not Has_Command, "no call is open");
      O.Call_Open
        ((Text       => To_Unbounded_String ("running just test"),
          Since      => Began.Value,
          Idle_Since => Began));
      Assert (Has_Command, "a call is open");
      declare
         Command : constant JSON.Value :=
           JSON.Member_Value (Summary_Of (Store, "exec-1"), "command");
      begin
         Assert
           (Text (Command, "text") = "running just test"
            and then Timestamps.Time_Of (Text (Command, "since")) = Began
            and then Timestamps.Time_Of (Text (Command, "cpu_idle_since")) =
                     Began,
            "with its times: " & JSON.To_String (Command));
      end;
      O.Call_Ended;
      Assert (not Has_Command, "and no more when it has ended");
      O.Call_Open
        ((Text       => To_Unbounded_String ("Agent"),
          Since      => Began.Value,
          Idle_Since => Timestamps.Time_Options.None));
      Assert (Has_Command, "another one");
      Run.Status := States.Completed;
      R.Publish (Run);
      Assert (not Has_Command, "a run that is over has none");
   end The_Open_Call_Is_In_The_Record;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Recorders");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Run_That_Asks_By_Question_Has_Attention'Access,
         "A run that asks by question has attention");
      Register_Routine
        (T, A_Run_Records_The_Folder_Its_Steps_Work_In'Access,
         "A run records the folder its steps work in");
      Register_Routine
        (T, A_Run_Records_The_Selection_Chosen_For_It'Access,
         "A run records the selection chosen for it");
      Register_Routine
        (T, A_Run_Records_Whether_It_Is_Interactive'Access,
         "A run records whether it is interactive");
      Register_Routine
        (T, A_Run_Records_Its_Parent_And_Process'Access,
         "A run records its parent and process");
      Register_Routine
        (T, A_Run_Told_No_Folder_Records_None'Access,
         "A run told no folder records none");
      Register_Routine
        (T, A_Patch_Is_Kept_Only_For_A_Run_That_Is_Recorded'Access,
         "A patch is kept only for a run that is recorded");
      Register_Routine
        (T, An_Output_Is_Kept_Only_For_A_Run_That_Is_Recorded'Access,
         "An output is kept only for a run that is recorded");
      Register_Routine
        (T, An_Output_The_Store_Refuses_Does_Not_Stop_The_Run'Access,
         "An output the store refuses does not stop the run");
      Register_Routine
        (T, A_Run_Is_Recorded_From_Its_Start'Access,
         "A run is recorded from its start");
      Register_Routine
        (T, A_Run_That_Waits_For_A_Person_Says_So'Access,
         "A run that waits for a person says so");
      Register_Routine
        (T, A_Run_That_Is_Asking_Is_Recorded_As_Running'Access,
         "A run that is asking is recorded as running");
      Register_Routine
        (T, What_A_Run_Asks_Is_Kept_Until_The_Next_State'Access,
         "What a run asks is kept until the next state");
      Register_Routine
        (T, Events_Are_Kept_As_The_Socket_Gives_Them'Access,
         "Events are kept as the socket gives them");
      Register_Routine
        (T, A_Run_That_Ends_Is_Recorded_As_Ended'Access,
         "A run that ends is recorded as ended");
      Register_Routine
        (T, A_Continued_Run_Goes_On_With_Its_Record'Access,
         "A continued run goes on with its record");
      Register_Routine
        (T, An_Interrupted_Run_Is_Continued_After_A_Cut_Line'Access,
         "An interrupted run is continued after a cut line");
      Register_Routine
        (T, A_Run_Without_A_Directory_Is_Only_Held_By_The_Context'Access,
         "A run without a directory is only held by the context");
      Register_Routine
        (T, A_Registry_That_Cannot_Write_Does_Not_Stop_The_Run'Access,
         "A registry that cannot write does not stop the run");
      Register_Routine
        (T, What_The_Run_Ran_Is_Kept_With_Its_Record'Access,
         "What the run ran is kept with its record");
      Register_Routine
        (T, A_Run_Without_A_Directory_Keeps_Nothing_Of_What_It_Ran'Access,
         "A run without a directory keeps nothing of what it ran");
      Register_Routine
        (T,
         A_Registry_That_Cannot_Keep_What_The_Run_Ran_Does_Not_Stop_It'Access,
         "A registry that cannot keep what the run ran does not stop it");
      Register_Routine
        (T, A_Run_That_Is_Paused_Says_So'Access,
         "A run that is paused says so");
      Register_Routine
        (T, The_Open_Call_Is_In_The_Record'Access,
         "The open call is in the record");
      Register_Routine
        (T, A_Run_That_Waits_For_A_Quota_Says_So'Access,
         "A run that waits for a quota says so");
   end Register_Tests;

end Synapse.Pipeline.Recorders.Tests;
