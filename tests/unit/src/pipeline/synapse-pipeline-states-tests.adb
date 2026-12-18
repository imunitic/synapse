with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Harnesses;

package body Synapse.Pipeline.States.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Synapse.Core.JSON.Kind;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   package JSON renames Synapse.Core.JSON;

   function Value (Text : String) return JSON.Value is
      Parsed : constant JSON.Parse_Result := JSON.Parse (Text);
   begin
      Assert (Parsed.Ok, "the sample is JSON: " & Text);
      return Parsed.Item;
   end Value;

   --  A pipeline of two steps, A and B, and three edges.
   function Pipeline return Resolved.Pipeline is
      Result : Resolved.Pipeline;
   begin
      Result.Name := To_Unbounded_String ("P");
      Result.Steps.Append
        (Resolved.Step'
           (Name => To_Unbounded_String ("A"), Harness => Harnesses.Claude,
            others => <>));
      Result.Steps.Append
        (Resolved.Step'
           (Name => To_Unbounded_String ("B"), Harness => Harnesses.Claude,
            others => <>));
      for I in 1 .. 3 loop
         Result.Edges.Append (Resolved.Edge'(others => <>));
      end loop;
      return Result;
   end Pipeline;

   procedure A_Run_Starts_At_The_First_Step (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : constant State := Initial (Pipeline, Value ("{""k"": 1}"));
   begin
      Assert
        (To_String (S.Pipeline) = "P"
         and then To_String (S.Current_Step) = "A"
         and then S.Status = Running and then S.Steps_Run = 0,
         "running, at A, nothing run");
      Assert
        (Natural (S.Fired.Length) = 3
         and then (for all N of S.Fired => N = 0),
         "no edge has fired");
      Assert
        (JSON.Kind_Of (S.Previous_Output) = JSON.JSON_Null
         and then JSON.Has_Member (S.Initial_Input, "k"),
         "no output yet, and the input as given");
      Assert (not Is_Terminal (S), "not over");
   end A_Run_Starts_At_The_First_Step;

   procedure A_New_State_Is_Written_The_Same_Way_Every_Time
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Single : Resolved.Pipeline;
   begin
      Single.Name := To_Unbounded_String ("P");
      Single.Steps.Append
        (Resolved.Step'
           (Name => To_Unbounded_String ("A"), Harness => Harnesses.Claude,
            others => <>));
      Single.Edges.Append (Resolved.Edge'(others => <>));
      Assert
        (To_Text (Initial (Single, Value ("{""k"": 1}"))) =
         "{""format"":""synapse-pipeline-state/v1"",""pipeline"":""P"","
         & """status"":""running"",""current_step"":""A"","
         & """initial_input"":{""k"":1},""previous_output"":null,"
         & """fired"":[0],""steps_run"":0,""failure"":null}",
         "the text: " & To_Text (Initial (Single, Value ("{""k"": 1}"))));
   end A_New_State_Is_Written_The_Same_Way_Every_Time;

   --  Item must read back as itself, as JSON and as text.
   procedure Assert_Round_Trip (Item : State; Label : String) is
      Via_JSON : constant State_Results.Result := From_JSON (To_JSON (Item));
      Via_Text : constant State_Results.Result := Parse (To_Text (Item));
   begin
      Assert
        (State_Results.Is_Success (Via_JSON)
         and then State_Results.Value (Via_JSON) = Item,
         Label & ": as JSON");
      Assert
        (State_Results.Is_Success (Via_Text)
         and then State_Results.Value (Via_Text) = Item,
         Label & ": as text");
   end Assert_Round_Trip;

   procedure Every_State_Survives_The_Round_Trip (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Running_State : State := Initial (Pipeline, Value ("{""k"": [1, 2]}"));
   begin
      Assert_Round_Trip (Running_State, "a new run");
      Running_State.Previous_Output :=
        Value
          ("{""outcome"":""Changes_Requested"",""summary"":""s"","
           & """data"":{""findings"":2}}");
      Running_State.Fired.Replace_Element (1, 1);
      Running_State.Fired.Replace_Element (3, 4);
      Running_State.Steps_Run := 7;
      Running_State.Current_Step := To_Unbounded_String ("B");
      Assert_Round_Trip (Running_State, "a run part way");

      declare
         Done : State := Running_State;
      begin
         Done.Status := Completed;
         Done.Current_Step := Null_Unbounded_String;
         Assert_Round_Trip (Done, "a completed run");
      end;
      declare
         Open : State := Running_State;
      begin
         Open.Status := Asking;
         Open.Asked :=
           (Edge           => 3,
            From           => To_Unbounded_String ("B"),
            To             => To_Unbounded_String ("A"),
            Extension      => 2,
            Max_Extensions => 3,
            Ask            => False);
         Open.Extensions.Append (0);
         Open.Extensions.Append (0);
         Open.Extensions.Append (1);
         Assert_Round_Trip (Open, "a run that is asking");
         Open.Status := Running;
         Open.Asked := (others => <>);
         Assert_Round_Trip (Open, "a running run that has used extensions");
      end;
      declare
         Broken : State := Running_State;
      begin
         Broken.Status := Failed;
         Broken.Failure :=
           (Kind    => Failures.Quota_Exhausted,
            Step    => To_Unbounded_String ("B"),
            Message => To_Unbounded_String ("usage limit reached"),
            Reset   =>
              Synapse.Core.Optional_Text.Of_Value
                (To_Unbounded_String ("2026-11-01T09:00:00Z")));
         Assert_Round_Trip (Broken, "a run that hit a quota");
         Broken.Failure.Kind := Failures.Execution_Error;
         Broken.Failure.Reset := Synapse.Core.Optional_Text.None;
         Assert_Round_Trip (Broken, "a run that failed with no reset time");
         Broken.Failure.Kind := Failures.Repository_Changed;
         Assert_Round_Trip (Broken, "a run that changed its repository");
      end;
   end Every_State_Survives_The_Round_Trip;

   procedure Only_An_Ended_State_Is_Over (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : State := Initial (Pipeline, JSON.Null_Value);
   begin
      Assert (not Is_Terminal (S), "running");
      S.Status := Asking;
      Assert (not Is_Terminal (S), "asking");
      S.Status := Completed;
      Assert (Is_Terminal (S), "completed");
      S.Status := Failed;
      Assert (Is_Terminal (S), "failed");
   end Only_An_Ended_State_Is_Over;

   --  Text must be refused, saying Message.
   procedure Assert_Refused (Text, Message, Label : String) is
      R : constant State_Results.Result := Parse (Text);
   begin
      Assert (not State_Results.Is_Success (R), Label & ": refused");
      if not State_Results.Is_Success (R) then
         Assert
           (Ada.Strings.Fixed.Index
              (To_String (State_Results.Error (R)), Message) > 0,
            Label & ": says '" & Message & "', says "
            & To_String (State_Results.Error (R)));
      end if;
   end Assert_Refused;

   Sample : constant String :=
     "{""format"":""synapse-pipeline-state/v1"",""pipeline"":""P"","
     & """status"":""running"",""current_step"":""A"","
     & """initial_input"":null,""previous_output"":null,""fired"":[0],"
     & """steps_run"":0,""failure"":null}";

   function Altered (Was, Now : String) return String is
      At_Index : constant Natural := Ada.Strings.Fixed.Index (Sample, Was);
   begin
      Assert (At_Index > 0, "'" & Was & "' is in the sample");
      return Sample (Sample'First .. At_Index - 1) & Now
        & Sample (At_Index + Was'Length .. Sample'Last);
   end Altered;

   procedure A_Document_That_Is_Wrong_Is_Refused_Where
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert (State_Results.Is_Success (Parse (Sample)), "the sample is fine");
      Assert_Refused ("{""a"":", "not JSON", "not JSON");
      Assert_Refused ("[]", "document: expected an object", "not an object");
      Assert_Refused
        (Altered ("state/v1", "state/v9"), "format: expected", "a format");
      Assert_Refused
        (Altered ("""running""", """paused"""),
         "document.status: expected 'running', 'asking', 'completed' or "
         & "'failed'",
         "a status");
      Assert_Refused
        (Altered ("""fired"":[0],", ""), "'fired' is missing", "no fired");
      Assert_Refused
        (Altered ("[0]", "[""x""]"),
         "document.fired[1]: expected a whole number", "a bad count");
      Assert_Refused
        (Altered ("[0]", "[-1]"),
         "document.fired[1]: expected a whole number", "a negative count");
      Assert_Refused
        (Altered ("""steps_run"":0", """steps_run"":-3"),
         "document.steps_run: expected a whole number", "negative steps");
      Assert_Refused
        (Altered ("""running""", """failed"""),
         "document.failure: expected an object",
         "a failed run with no failure");
      Assert_Refused
        (Altered ("""failure"":null",
                  """failure"":{""kind"":""execution_error"","
                  & """step"":""A"",""message"":""m"",""reset"":null}"),
         "a run that has not failed has none", "a failure on a live run");
   end A_Document_That_Is_Wrong_Is_Refused_Where;

   procedure What_A_Decreasing_Loop_Keeps_Is_Read_Back
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Kept : constant String :=
        Altered
          ("""steps_run"":0,",
           """steps_run"":4,""last_values"":[7,null],"
           & """uncounted_steps"":3,");
      R    : constant State_Results.Result := Parse (Kept);
   begin
      Assert (State_Results.Is_Success (R), "accepted");
      Assert
        (To_Text (State_Results.Value_Or (R, Initial (Pipeline, Value ("1"))))
         = Kept,
         "written as read");
      Assert_Refused
        (Altered ("""steps_run"":0,", """steps_run"":0,""last_values"":1,"),
         "document.last_values: expected a list", "not a list");
      Assert_Refused
        (Altered
           ("""steps_run"":0,", """steps_run"":0,""last_values"":[""x""],"),
         "document.last_values[1]: expected a whole number or null",
         "a bad value");
      Assert_Refused
        (Altered
           ("""steps_run"":0,", """steps_run"":0,""uncounted_steps"":1,"),
         "document.uncounted_steps: more than steps_run", "too many");
   end What_A_Decreasing_Loop_Keeps_Is_Read_Back;

   Question_Text : constant String :=
     "{""edge"":0,""from"":""A"",""to"":""B"",""extension"":1,"
     & """max_extensions"":3}";

   --  The sample as a run asking Asked.
   function Asking_With (Asked : String) return String is
      Open     : constant String := Altered ("""running""", """asking""");
      Failure  : constant String := """failure"":null";
      At_Index : constant Natural := Ada.Strings.Fixed.Index (Open, Failure);
   begin
      return Open (Open'First .. At_Index - 1) & """asking"":" & Asked & ","
        & Open (At_Index .. Open'Last);
   end Asking_With;

   procedure A_Question_Is_Read_Back (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Kept : constant String := Asking_With (Question_Text);
      R    : constant State_Results.Result := Parse (Kept);
   begin
      Assert (State_Results.Is_Success (R), "accepted");
      declare
         S : constant State :=
           State_Results.Value_Or (R, Initial (Pipeline, Value ("1")));
      begin
         Assert
           (S.Status = Asking and then S.Asked.Edge = 1
            and then To_String (S.Asked.From) = "A"
            and then To_String (S.Asked.To) = "B"
            and then S.Asked.Extension = 1
            and then S.Asked.Max_Extensions = 3,
            "the first edge is 0 in the document");
         Assert (To_Text (S) = Kept, "written as read: " & To_Text (S));
      end;
   end A_Question_Is_Read_Back;

   procedure A_Question_That_Is_Wrong_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      --  The question with Was in it replaced by Now.
      function Asked (Was, Now : String) return String is
         At_Index : constant Natural :=
           Ada.Strings.Fixed.Index (Question_Text, Was);
      begin
         Assert (At_Index > 0, "'" & Was & "' is in the question");
         return Asking_With
           (Question_Text (Question_Text'First .. At_Index - 1) & Now
            & Question_Text
                (At_Index + Was'Length .. Question_Text'Last));
      end Asked;
   begin
      Assert_Refused
        (Altered ("""running""", """asking"""),
         "document: 'asking' is missing", "asking with no question");
      Assert_Refused
        (Asking_With ("null"), "document.asking: expected an object",
         "a null question");
      Assert_Refused
        (Asked ("""edge"":0,", ""), "document.asking: 'edge' is missing",
         "no edge");
      Assert_Refused
        (Asked ("""edge"":0", """edge"":-1"),
         "document.asking.edge: expected a whole number, 0 or more",
         "a negative edge");
      Assert_Refused
        (Asked ("""from"":""A"",", ""), "document.asking: 'from' is missing",
         "no from");
      Assert_Refused
        (Asked ("""to"":""B""", """to"":2"),
         "document.asking.to: expected a string", "a bad to");
      Assert_Refused
        (Asked ("""extension"":1,", ""),
         "document.asking: 'extension' is missing", "no extension");
      Assert_Refused
        (Asked ("""extension"":1", """extension"":0"),
         "document.asking.extension: expected a whole number, 1 or more",
         "extension zero");
      Assert_Refused
        (Asked ("""extension"":1", """extension"":4"),
         "document.asking.extension: more than max_extensions",
         "an extension past the last");
      Assert_Refused
        (Asked (",""max_extensions"":3", ""),
         "document.asking: 'max_extensions' is missing", "no limit");
      Assert_Refused
        (Asked ("""max_extensions"":3", """max_extensions"":""3"""),
         "document.asking.max_extensions: expected a whole number",
         "a limit as text");
      Assert_Refused
        (Altered ("""failure"":null",
                  """asking"":" & Question_Text & ",""failure"":null"),
         "document.asking: a run that is not asking has none",
         "a question on a running run");
      Assert_Refused
        (Altered ("""failure"":null", """asking"":null,""failure"":null"),
         "document.asking: a run that is not asking has none",
         "even a null one");
   end A_Question_That_Is_Wrong_Is_Refused;

   procedure Used_Extensions_Are_Read_Back (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Kept  : constant String :=
        Altered
          ("""steps_run"":0,", """steps_run"":0,""extensions"":[0,2],");
      R     : constant State_Results.Result := Parse (Kept);
      Plain : constant State_Results.Result := Parse (Sample);
      None  : constant State := Initial (Pipeline, Value ("1"));
   begin
      Assert (State_Results.Is_Success (R), "accepted");
      Assert
        (To_Text (State_Results.Value_Or (R, None)) = Kept,
         "written as read");
      Assert
        (State_Results.Is_Success (Plain)
         and then State_Results.Value_Or (Plain, None).Extensions.Is_Empty
         and then To_Text (State_Results.Value_Or (Plain, None)) = Sample,
         "a state with neither member reads as one that has used none");
      Assert_Refused
        (Altered ("""steps_run"":0,", """steps_run"":0,""extensions"":1,"),
         "document.extensions: expected a list", "not a list");
      Assert_Refused
        (Altered
           ("""steps_run"":0,", """steps_run"":0,""extensions"":[0,-1],"),
         "document.extensions[2]: expected a whole number", "a bad count");
   end Used_Extensions_Are_Read_Back;

   procedure A_Question_About_An_Ask_Edge_Is_Read_Back
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Open : State := Initial (Pipeline, Value ("1"));
   begin
      Open.Status := Asking;
      Open.Steps_Run := 2;
      Open.Asked :=
        (Edge   => 2,
         From   => To_Unbounded_String ("B"),
         To     => To_Unbounded_String ("A"),
         Ask    => True,
         others => <>);
      Assert_Round_Trip (Open, "a run asking about an Ask edge");
      declare
         Asked : constant JSON.Value :=
           JSON.Member_Value (To_JSON (Open), "asking");
      begin
         Assert
           (JSON.To_String (Asked)
            = "{""edge"":1,""from"":""B"",""to"":""A"",""ask"":true}",
            "exactly the four members: " & JSON.To_String (Asked));
      end;
      Assert_Refused
        (Asking_With
           ("{""edge"":0,""from"":""A"",""to"":""B"",""ask"":true,"
            & """extension"":1}"),
         "document.asking: a question about an edge with Ask has no "
         & "extension",
         "ask with an extension");
      Assert_Refused
        (Asking_With
           ("{""edge"":0,""from"":""A"",""to"":""B"",""ask"":false}"),
         "document.asking.ask: expected true", "ask false");
   end A_Question_About_An_Ask_Edge_Is_Read_Back;

   procedure Instructions_Given_Are_Counted (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Told : State := Initial (Pipeline, Value ("1"));
   begin
      Assert
        (not JSON.Has_Member (To_JSON (Told), "instructed"),
         "a run with none has no instructed member");
      Told.Steps_Run := 3;
      Told.Instructed := 2;
      Assert_Round_Trip (Told, "a run given instructions twice");
      Assert
        (JSON.Has_Member (To_JSON (Told), "instructed")
         and then JSON.As_Integer
           (JSON.Member_Value (To_JSON (Told), "instructed")) = 2,
         "instructed is written");
      Assert_Refused
        (Altered ("""steps_run"":0,", """steps_run"":0,""instructed"":-1,"),
         "document.instructed: expected a whole number, 0 or more",
         "a negative instructed");
   end Instructions_Given_Are_Counted;

   procedure Extra_Steps_Are_Kept (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      More : State := Initial (Pipeline, Value ("1"));
   begin
      Assert
        (not JSON.Has_Member (To_JSON (More), "extra_steps"),
         "a run with none has no extra_steps member");
      More.Extra_Steps := 100;
      Assert_Round_Trip (More, "a run that was allowed more steps");
      Assert
        (JSON.Has_Member (To_JSON (More), "extra_steps")
         and then JSON.As_Integer
           (JSON.Member_Value (To_JSON (More), "extra_steps")) = 100,
         "extra_steps is written");
      Assert_Refused
        (Altered ("""steps_run"":0,", """steps_run"":0,""extra_steps"":-1,"),
         "document.extra_steps: expected a whole number, 0 or more",
         "a negative extra_steps");
   end Extra_Steps_Are_Kept;

   procedure A_Caught_Failure_Is_Kept (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Held : State := Initial (Pipeline, Value ("1"));
      Kept : constant String :=
        """caught"":{""kind"":""execution_error"",""step"":""A"","
        & """visit"":1,""message"":""m"",""child"":null}";

      --  The sample with Caught after its failure.
      function With_Caught (Caught : String) return String is
        (Altered ("""failure"":null", """failure"":null," & Caught));
   begin
      Assert
        (not JSON.Has_Member (To_JSON (Held), "caught"),
         "a run that caught nothing has no caught member");
      Held.Current_Step := To_Unbounded_String ("B");
      Held.Steps_Run := 3;
      Held.Previous_Output := Value ("{""outcome"":""Done""}");
      Held.Caught :=
        (Present => True,
         Failure =>
           (Kind    => Failures.Result_Contract_Failure,
            Step    => To_Unbounded_String ("A"),
            Message => To_Unbounded_String ("no outcome"),
            Reset   => Synapse.Core.Optional_Text.None),
         Visit   => 3,
         Child   => Null_Unbounded_String);
      Assert_Round_Trip (Held, "a run at the handler");
      Assert
        (JSON.To_String (JSON.Member_Value (To_JSON (Held), "caught"))
         = "{""kind"":""result_contract_failure"",""step"":""A"","
           & """visit"":3,""message"":""no outcome"",""child"":null}",
         "the caught member: "
         & JSON.To_String (JSON.Member_Value (To_JSON (Held), "caught")));
      Held.Caught.Child := To_Unbounded_String ("exec-child");
      Assert_Round_Trip (Held, "a run at the handler of a failed child");
      Held.Status := Asking;
      Held.Asked := (Edge => 1, Ask => True, others => <>);
      Assert_Round_Trip (Held, "a run asking at the handler");

      Assert
        (To_Text
           (State_Results.Value_Or
              (Parse (With_Caught (Kept)), Initial (Pipeline, Value ("1"))))
         = With_Caught (Kept),
         "written as read");
      Assert_Refused
        (With_Caught
           ("""caught"":{""kind"":""nope"",""step"":""A"",""visit"":1,"
            & """message"":""m"",""child"":null}"),
         "document.caught.kind: 'nope' is not a kind of failure",
         "an unknown kind");
      Assert_Refused
        (With_Caught
           ("""caught"":{""kind"":""execution_error"",""step"":""A"","
            & """message"":""m"",""child"":null}"),
         "document.caught: 'visit' is missing", "no visit");
      Assert_Refused
        (With_Caught
           ("""caught"":{""kind"":""execution_error"",""step"":""A"","
            & """visit"":0,""message"":""m"",""child"":null}"),
         "document.caught.visit: expected a whole number, 1 or more",
         "visit zero");
      Assert_Refused
        (With_Caught
           ("""caught"":{""kind"":""execution_error"",""step"":""A"","
            & """visit"":1,""message"":""m"",""child"":3}"),
         "document.caught.child: expected a string or null", "a bad child");
      Assert_Refused
        (With_Caught ("""caught"":null"),
         "document.caught: expected an object", "a null caught");
   end A_Caught_Failure_Is_Kept;

   procedure A_Run_Starts_Past_A_Handler (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Guarded : Resolved.Pipeline := Pipeline;
   begin
      Guarded.Steps (1).Is_Handler := True;
      Assert
        (To_String (Initial (Guarded, Value ("1")).Current_Step) = "B",
         "a first step that is a handler is passed over");
   end A_Run_Starts_Past_A_Handler;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.States");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Run_Starts_At_The_First_Step'Access,
         "A run starts at the first step");
      Register_Routine
        (T, A_New_State_Is_Written_The_Same_Way_Every_Time'Access,
         "A new state is written the same way every time");
      Register_Routine
        (T, Every_State_Survives_The_Round_Trip'Access,
         "Every state survives the round trip");
      Register_Routine
        (T, Only_An_Ended_State_Is_Over'Access,
         "Only an ended state is over");
      Register_Routine
        (T, A_Document_That_Is_Wrong_Is_Refused_Where'Access,
         "A document that is wrong is refused, saying where");
      Register_Routine
        (T, What_A_Decreasing_Loop_Keeps_Is_Read_Back'Access,
         "What a decreasing loop keeps is read back");
      Register_Routine
        (T, A_Question_Is_Read_Back'Access, "A question is read back");
      Register_Routine
        (T, A_Question_That_Is_Wrong_Is_Refused'Access,
         "A question that is wrong is refused");
      Register_Routine
        (T, Used_Extensions_Are_Read_Back'Access,
         "Used extensions are read back");
      Register_Routine
        (T, A_Question_About_An_Ask_Edge_Is_Read_Back'Access,
         "A question about an Ask edge is read back");
      Register_Routine
        (T, Instructions_Given_Are_Counted'Access,
         "Instructions given are counted");
      Register_Routine
        (T, Extra_Steps_Are_Kept'Access,
         "The steps a person allowed are kept");
      Register_Routine
        (T, A_Caught_Failure_Is_Kept'Access, "A caught failure is kept");
      Register_Routine
        (T, A_Run_Starts_Past_A_Handler'Access,
         "A run starts past a handler");
   end Register_Tests;

end Synapse.Pipeline.States.Tests;
