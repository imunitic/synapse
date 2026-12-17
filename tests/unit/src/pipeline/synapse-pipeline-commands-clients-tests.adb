with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Pipeline.Commands.Info;
with Synapse.Pipeline.Commands.List;
with Synapse.Pipeline.Fake_Registry;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Inspection;
with Synapse.Pipeline.Process_Ids;
with Synapse.Pipeline.Recorders;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.States;
with Synapse.Pipeline.Test_Environment;
with Synapse.Pipeline.Timestamps;

package body Synapse.Pipeline.Commands.Clients.Tests is

   use AUnit.Assertions;
   use Synapse.Pipeline.Test_Environment;
   use Ada.Strings.Unbounded;
   use type Registry_Store.Create_Result;
   use type States.Run_Status;

   package JSON renames Synapse.Core.JSON;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   --  A run of pipeline Name at its second step, one step behind it, that
   --  began at 10:00.
   function Run_Of (Id, Name : String) return Inspection.Snapshot is
      Pipeline : Resolved.Pipeline;
      Result   : Inspection.Snapshot;
      Input    : constant JSON.Parse_Result := JSON.Parse ("{""task"":""x""}");

      procedure Add_Step (Step : String) is
      begin
         Pipeline.Steps.Append
           (Resolved.Step'
              (Name    => To_Unbounded_String (Step),
               Harness => Harnesses.Claude, others => <>));
      end Add_Step;
   begin
      Pipeline.Name := To_Unbounded_String (Name);
      Add_Step ("A");
      Add_Step ("B");
      Result.Execution_Id := To_Unbounded_String (Id);
      Result.Run := States.Initial (Pipeline, Input.Item);
      Result.Run.Current_Step := To_Unbounded_String ("B");
      Result.Run.Steps_Run := 1;
      Result.Started := To_Unbounded_String ("2026-11-04T10:00:00+00:00");
      return Result;
   end Run_Of;

   --  Two runs in progress, at 12:05.
   procedure Listen (F : in out Fixture) is
   begin
      F.Base.Clock.Now := To_Unbounded_String ("2026-11-04T12:05:00+00:00");
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      F.Inspector.Runs.Include ("exec-2", Run_Of ("exec-2", "Release"));
      F.Inspector.Runs.Include ("exec-1", Run_Of ("exec-1", "Dev"));
   end Listen;

   procedure A_Live_Run_Is_Listed (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen (F);
      Assert (List.Run (Env (F), Args) = 0, "it succeeds");
      Assert
        (F.Base.Console.Out_Text =
         "EXECUTION  NAME  PIPELINE  STATUS   STEP  STEPS  TIME   PARENT" & LF
         & "exec-1           Dev       running  B     1      2h05m" & LF
         & "exec-2           Release   running  B     1      2h05m" & LF,
         "each run, in order, with its step: " & F.Base.Console.Out_Text);
   end A_Live_Run_Is_Listed;

   procedure A_Stale_Endpoint_Is_Not_A_Run (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen (F);
      F.Inspector.Stale.Include ("exec-0");
      Assert (List.Run (Env (F), Args) = 0, "it succeeds");
      Assert
        (not Has (F.Base.Console.Out_Text, "exec-0")
         and then Has (F.Base.Console.Out_Text, "exec-1"),
         "the file nobody listens at is left out: "
         & F.Base.Console.Out_Text);
   end A_Stale_Endpoint_Is_Not_A_Run;

   procedure With_No_Runs_There_Is_Nothing_To_Print
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Assert (List.Run (Env (F), Args) = 0, "it succeeds");
      Assert
        (F.Base.Console.Out_Text = "" and then F.Base.Console.Err_Text = "",
         "and says nothing");
   end With_No_Runs_There_Is_Nothing_To_Print;

   procedure The_Home_Gives_A_Work_Directory_To_Look_In
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      F.Base.Vars.Set ("HOME", "/home/u");
      Assert
        (List.Run (Env (F), Args ("--all")) = 0,
         "list succeeds with only a home");
      Assert
        (To_String (F.Registry.Work) = "/home/u/.cache/synapse/work",
         "it looked in the default work directory: "
         & To_String (F.Registry.Work));
      Assert (F.Base.Console.Err_Text = "", "and found nothing to complain of");
   end The_Home_Gives_A_Work_Directory_To_Look_In;

   procedure Without_A_Work_Directory_There_Is_Nowhere_To_Look
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Assert (List.Run (Env (F), Args) = 1, "list fails");
      Assert
        (Has (F.Base.Console.Err_Text, "no work directory")
         and then F.Base.Console.Out_Text = "",
         "and says why: " & F.Base.Console.Err_Text);
      Assert (Info.Run (Env (F), Args ("exec-1")) = 1, "info fails");
   end Without_A_Work_Directory_There_Is_Nowhere_To_Look;

   --  Keeps the record of execution Id of pipeline Name in State's status:
   --  its directory, its summary and, when Events is not empty, its events.
   --  Without a Directory it did not say where it worked, and so cannot be
   --  continued.
   procedure Keep
     (F      : in out Fixture;
      Id     : String;
      Status : States.Run_Status;
      Events : String := "";
      Parent : Inspection.Parent_Link := (others => <>);
      Directory : String := "")
   is
      Item  : States.State := Run_Of (Id, "Dev").Run;
      Wrote : Boolean;
      Made  : constant Registry_Store.Create_Result := F.Registry.Create (Id);
      pragma Unreferenced (Made);
      Closed : constant Boolean := Status /= States.Running;
   begin
      Item.Status := Status;
      if Closed then
         Item.Current_Step := Null_Unbounded_String;
      end if;
      Wrote :=
        F.Registry.Replace_Summary
          (Id,
           JSON.To_String
             (Recorders.Summary
                (Id, "2026-11-04T10:00:00+00:00",
                 (if Closed then "2026-11-04T10:05:00+00:00" else ""), Item,
                 Directory => Directory, Parent => Parent)));
      if Events /= "" then
         Wrote := F.Registry.Append_Event (Id, Events);
      end if;
      pragma Unreferenced (Wrote);
   end Keep;

   procedure List_All_Adds_What_Is_Recorded (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen (F);
      Keep (F, "exec-1", States.Running);
      Keep (F, "exec-0", States.Completed);
      Keep (F, "exec-3", States.Failed);
      Keep (F, "exec-4", States.Running);
      Assert (F.Registry.Create ("exec-5") = Registry_Store.Created, "made");
      Assert (List.Run (Env (F), Args ("--all")) = 0, "it succeeds");
      Assert
        (F.Base.Console.Out_Text =
         "EXECUTION  NAME  PIPELINE  STATUS       "
         & "STEP  STEPS  TIME   PARENT" & LF
         & "exec-0           Dev       completed          1      5m00s" & LF
         & "exec-1           Dev       running      B     1      2h05m" & LF
         & "exec-2           Release   running      B     1      2h05m" & LF
         & "exec-3           Dev       failed             1      5m00s" & LF
         & "exec-4           Dev       interrupted  B     1      " & LF
         & "exec-5                     incomplete                " & LF,
         "live and recorded, each with the status it has: "
         & F.Base.Console.Out_Text);
   end List_All_Adds_What_Is_Recorded;

   --  Four recorded runs that say where they worked: one that completed, one
   --  that failed, one whose program is gone and one whose program holds it
   --  without answering; and a failed child run.
   procedure Keep_Runs_To_Continue (F : in out Fixture) is
   begin
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Keep (F, "exec-0", States.Completed, Directory => "/project");
      Keep (F, "exec-1", States.Failed, Directory => "/project");
      Keep (F, "exec-2", States.Running, Directory => "/project");
      Keep (F, "exec-3", States.Running, Directory => "/project");
      Keep
        (F, "exec-4", States.Failed, Directory => "/project",
         Parent =>
           (Execution => To_Unbounded_String ("exec-1"),
            Step      => To_Unbounded_String ("B"),
            Visit     => 1));
      F.Registry.Set_Holder ("exec-2", Registry_Store.No);
      F.Registry.Set_Holder ("exec-3", Registry_Store.Yes);
   end Keep_Runs_To_Continue;

   function Continue_Line (Id : String) return String is
     ("continue   synapse-pipeline run --continue " & Id & LF);

   procedure List_All_Ends_With_What_Continues_A_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Keep_Runs_To_Continue (F);
      Assert (List.Run (Env (F), Args ("--all")) = 0, "it succeeds");
      Assert
        (Has
           (F.Base.Console.Out_Text,
            "5m00s  exec-1/B" & LF & Continue_Line ("exec-1")
            & Continue_Line ("exec-2") & Continue_Line ("exec-4"))
         and then not Has (F.Base.Console.Out_Text, "--continue exec-0")
         and then not Has (F.Base.Console.Out_Text, "--continue exec-3"),
         "a line for each run that can go on, after the list: "
         & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Assert
        (List.Run (Env (F), Args ("--all", "--top-level")) = 0
         and then Has (F.Base.Console.Out_Text, Continue_Line ("exec-2"))
         and then not Has (F.Base.Console.Out_Text, "exec-4"),
         "and none for a run that is left out: " & F.Base.Console.Out_Text);
   end List_All_Ends_With_What_Continues_A_Run;

   procedure Info_Says_What_Continues_A_Run (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;

      --  What `info` prints of the run Id, in Format.
      function Told (Id, Format : String) return String is
      begin
         F.Base.Console.Clear;
         Assert
           (Info.Run (Env (F), Args (Id, "--format", Format)) = 0,
            Id & " is described");
         return F.Base.Console.Out_Text;
      end Told;
   begin
      Keep_Runs_To_Continue (F);
      for Id of Synapse.Pipeline.Commands.Lists.Vector'
        (Args ("exec-1", "exec-2"))
      loop
         declare
            Name : constant String := To_String (Id);
         begin
            Assert
              (Has (Told (Name, "text"), LF & Continue_Line (Name))
               and then Has (Told (Name, "json"), """can_continue"":true"),
               Name & " can go on: " & Told (Name, "json"));
         end;
      end loop;
      for Id of Synapse.Pipeline.Commands.Lists.Vector'
        (Args ("exec-0", "exec-3"))
      loop
         declare
            Name : constant String := To_String (Id);
         begin
            Assert
              (not Has (Told (Name, "text"), "--continue")
               and then not Has (Told (Name, "json"), "can_continue"),
               Name & " cannot go on: " & Told (Name, "json"));
         end;
      end loop;
   end Info_Says_What_Continues_A_Run;

   procedure List_Without_All_Is_Still_Only_What_Is_Live
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen (F);
      Keep (F, "exec-0", States.Completed);
      Assert (List.Run (Env (F), Args) = 0, "it succeeds");
      Assert
        (not Has (F.Base.Console.Out_Text, "exec-0"),
         "a record is not a run in progress");
      Assert
        (List.Run (Env (F), Args ("--everything")) = 2
         and then List.Run (Env (F), Args ("--all", "--all")) = 2,
         "and what list does not know is a usage error");
   end List_Without_All_Is_Still_Only_What_Is_Live;

   procedure An_Execution_That_Is_Over_Is_Described_From_Its_Record
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Keep (F, "exec-0", States.Completed);
      Assert (Info.Run (Env (F), Args ("exec-0")) = 0, "it succeeds");
      Assert
        (Has (F.Base.Console.Out_Text, "pipeline   Dev")
         and then Has (F.Base.Console.Out_Text, "status     completed")
         and then Has (F.Base.Console.Out_Text, "steps run  1"),
         "as a run in progress is: " & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Keep (F, "exec-1", States.Running);
      Assert
        (Info.Run (Env (F), Args ("exec-1", "--format", "json")) = 0
         and then Has (F.Base.Console.Out_Text, """status"":""interrupted"""),
         "a record that says running, with nothing listening, is "
         & "interrupted: " & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Assert
        (Info.Run (Env (F), Args ("exec-0", "--query", "{""var"":""status""}"))
         = 1
         and then Has
                    (F.Base.Console.Err_Text, "needs a run that is listening"),
         "a query needs a run to ask: " & F.Base.Console.Err_Text);
      F.Base.Console.Clear;
      Assert
        (Info.Run (Env (F), Args ("exec-9")) = 1
         and then Has (F.Base.Console.Err_Text, "no run named 'exec-9'"),
         "and an execution that is not recorded is not found");
   end An_Execution_That_Is_Over_Is_Described_From_Its_Record;

   procedure Events_Are_Read_From_The_Record (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Keep (F, "exec-0", States.Completed, "{""sequence"":1}");
      Assert
        (F.Registry.Append_Event ("exec-0", "{""sequence"":2}"), "appended");
      Assert (Info.Run (Env (F), Args ("exec-0", "--events")) = 0, "it works");
      Assert
        (F.Base.Console.Out_Text = "{""sequence"":1}" & LF
         & "{""sequence"":2}" & LF,
         "one event a line, as they were recorded: "
         & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Keep (F, "exec-1", States.Completed);
      Assert
        (Info.Run (Env (F), Args ("exec-1", "--events")) = 1
         and then Has (F.Base.Console.Err_Text, "no events are recorded"),
         "an execution with none says so");
      Assert
        (Info.Run (Env (F), Args ("exec-0", "--events", "--query", "{}")) = 2
         and then Info.Run
                    (Env (F), Args ("exec-0", "--events", "--format", "json"))
                  = 2,
         "and --events takes neither a query nor a format");
   end Events_Are_Read_From_The_Record;

   procedure A_Run_Is_Described (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen (F);
      Assert (Info.Run (Env (F), Args ("exec-1")) = 0, "it succeeds");
      Assert
        (F.Base.Console.Out_Text =
         "execution  exec-1" & LF & "pipeline   Dev" & LF
         & "status     running" & LF & "step       B" & LF
         & "steps run  1" & LF & "running for 2h05m" & LF,
         "for a person: " & F.Base.Console.Out_Text);
   end A_Run_Is_Described;

   procedure A_Program_Can_Ask_For_Json (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen (F);
      Assert
        (Info.Run (Env (F), Args ("exec-1", "--format", "json")) = 0,
         "it succeeds");
      Assert
        (Has (F.Base.Console.Out_Text, """pipeline"":""Dev""")
         and then Has (F.Base.Console.Out_Text, """steps_run"":1")
         and then not Has (F.Base.Console.Out_Text, """ok"""),
         "the result is the whole answer: " & F.Base.Console.Out_Text);
   end A_Program_Can_Ask_For_Json;

   procedure A_Query_Is_Answered_By_The_Run (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Text, Json_Form, Number : aliased Fixture;
   begin
      Listen (Text);
      Listen (Json_Form);
      Listen (Number);
      Assert
        (Info.Run
           (Env (Text),
            Args ("exec-1", "--query", "{""var"":""current_step""}")) = 0,
         "a text query succeeds");
      Assert
        (Text.Base.Console.Out_Text = "B" & LF,
         "a string is printed as it is: " & Text.Base.Console.Out_Text);
      Assert
        (Info.Run
           (Env (Json_Form),
            Args ("exec-1", "--query", "{""var"":""current_step""}",
                  "--format", "json")) = 0,
         "a json query succeeds");
      Assert
        (Json_Form.Base.Console.Out_Text = """B""" & LF,
         "or as JSON when asked: " & Json_Form.Base.Console.Out_Text);
      Assert
        (Info.Run
           (Env (Number),
            Args
              ("exec-2", "--query",
               "{""=="":[{""var"":""steps_run""},1]}")) = 0,
         "a comparing query succeeds");
      Assert
        (Number.Base.Console.Out_Text = "true" & LF,
         "a boolean is printed as one: " & Number.Base.Console.Out_Text);
   end A_Query_Is_Answered_By_The_Run;

   procedure A_Run_That_Is_Not_There_Is_Said_To_Be_Missing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen (F);
      Assert (Info.Run (Env (F), Args ("exec-9")) = 1, "it fails");
      Assert
        (Has (F.Base.Console.Err_Text, "no run named 'exec-9' is listening")
         and then F.Base.Console.Out_Text = "",
         "and says which: " & F.Base.Console.Err_Text);
   end A_Run_That_Is_Not_There_Is_Said_To_Be_Missing;

   procedure A_Run_Refusing_The_Question_Is_Reported
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen (F);
      Assert
        (Info.Run (Env (F), Args ("exec-1", "--query", "{""nope"":[1]}")) = 1,
         "it fails");
      Assert
        (Has (F.Base.Console.Err_Text, "error: ")
         and then F.Base.Console.Out_Text = "",
         "with what the run said: " & F.Base.Console.Err_Text);
   end A_Run_Refusing_The_Question_Is_Reported;

   procedure The_Arguments_Are_Checked (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Refused (Label : String; Call : Exit_Code) is
      begin
         Assert (Call = 2, Label & " is a usage error");
      end Refused;

      F : aliased Fixture;
   begin
      Listen (F);
      Refused ("list with an argument", List.Run (Env (F), Args ("x")));
      Refused ("info with nothing", Info.Run (Env (F), Args));
      Refused
        ("info with two ids", Info.Run (Env (F), Args ("exec-1", "exec-2")));
      Refused
        ("info with an unknown format",
         Info.Run (Env (F), Args ("exec-1", "--format", "xml")));
      Refused
        ("info with a format and no value",
         Info.Run (Env (F), Args ("exec-1", "--format")));
      Refused
        ("info with an unknown option",
         Info.Run (Env (F), Args ("exec-1", "--verbose")));
      Refused
        ("info with the same option twice",
         Info.Run
           (Env (F), Args ("exec-1", "--format", "json", "--format", "text")));
      Assert
        (Info.Run (Env (F), Args ("exec-1", "--query", "not json")) = 1,
         "a query that is not JSON is an error, not a usage error");
   end The_Arguments_Are_Checked;

   procedure List_Shows_A_Runs_Name (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen (F);
      Keep (F, "exec-1", States.Running);
      Keep (F, "exec-0", States.Completed);
      Assert (F.Registry.Replace_Name ("exec-1", "Fix login"), "named");
      Assert (F.Registry.Replace_Name ("exec-0", "Old"), "named too");
      Assert (List.Run (Env (F), Args) = 0, "list succeeds");
      Assert
        (F.Base.Console.Out_Text =
         "EXECUTION  NAME       PIPELINE  STATUS   "
         & "STEP  STEPS  TIME   PARENT" & LF
         & "exec-1     Fix login  Dev       running  B     1      2h05m" & LF
         & "exec-2                Release   running  B     1      2h05m" & LF,
         "a live run with its name, one without an empty name: "
         & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Assert (List.Run (Env (F), Args ("--all")) = 0, "list --all succeeds");
      Assert
        (Has (F.Base.Console.Out_Text,
              "exec-0     Old        Dev       completed"),
         "a recorded run with its name: " & F.Base.Console.Out_Text);
   end List_Shows_A_Runs_Name;

   procedure Info_Prints_The_Name_Of_A_Named_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen (F);
      Keep (F, "exec-1", States.Running);
      Keep (F, "exec-0", States.Completed);
      Assert (F.Registry.Replace_Name ("exec-1", "Fix login"), "named");
      Assert (F.Registry.Replace_Name ("exec-0", "Old"), "named too");
      Assert (Info.Run (Env (F), Args ("exec-1")) = 0, "it succeeds");
      Assert
        (Has (F.Base.Console.Out_Text,
              "execution  exec-1" & LF & "name       Fix login" & LF
              & "pipeline   Dev"),
         "a running run, right after its id: " & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Assert (Info.Run (Env (F), Args ("exec-0")) = 0, "it succeeds");
      Assert
        (Has (F.Base.Console.Out_Text,
              "execution  exec-0" & LF & "name       Old" & LF),
         "a recorded run: " & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Assert
        (Info.Run (Env (F), Args ("exec-1", "--format", "json")) = 0
         and then not Has (F.Base.Console.Out_Text, "Fix login"),
         "the JSON is unchanged: " & F.Base.Console.Out_Text);
   end Info_Prints_The_Name_Of_A_Named_Run;

   procedure Info_Prints_No_Name_Line_For_A_Run_Without_One
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen (F);
      Keep (F, "exec-0", States.Completed);
      Assert (Info.Run (Env (F), Args ("exec-1")) = 0, "it succeeds");
      Assert
        (not Has (F.Base.Console.Out_Text, "name ")
         and then Has (F.Base.Console.Out_Text, "execution  exec-1"),
         "a running run: " & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Assert (Info.Run (Env (F), Args ("exec-0")) = 0, "it succeeds");
      Assert
        (not Has (F.Base.Console.Out_Text, "name "),
         "a recorded run: " & F.Base.Console.Out_Text);
   end Info_Prints_No_Name_Line_For_A_Run_Without_One;

   --  The parent of a child run: visit 2 of step Build of exec-a.
   Child_Of_A : constant Inspection.Parent_Link :=
     (Execution => To_Unbounded_String ("exec-a"),
      Step      => To_Unbounded_String ("Build"),
      Visit     => 2);

   --  Listen, with a live child run exec-3 and a finished one exec-4 kept,
   --  next to a finished top-level run exec-0.
   procedure Listen_With_Children (F : in out Fixture) is
      Child : Inspection.Snapshot := Run_Of ("exec-3", "Build_Task");
   begin
      Listen (F);
      Child.Parent := Child_Of_A;
      F.Inspector.Runs.Include ("exec-3", Child);
      Keep (F, "exec-0", States.Completed);
      Keep (F, "exec-4", States.Completed, Parent => Child_Of_A);
   end Listen_With_Children;

   procedure List_Marks_Child_Runs (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen_With_Children (F);
      Assert (List.Run (Env (F), Args) = 0, "list succeeds");
      Assert
        (F.Base.Console.Out_Text =
         "EXECUTION  NAME  PIPELINE    STATUS   "
         & "STEP  STEPS  TIME   PARENT" & LF
         & "exec-1           Dev         running  B     1      2h05m" & LF
         & "exec-2           Release     running  B     1      2h05m" & LF
         & "exec-3           Build_Task  running  "
         & "B     1      2h05m  exec-a/Build" & LF,
         "a child run names its parent and step, a top-level run nothing: "
         & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Assert (List.Run (Env (F), Args ("--all")) = 0, "list --all succeeds");
      Assert
        (Has
           (F.Base.Console.Out_Text,
            "completed        1      5m00s  exec-a/Build")
         and then Has (F.Base.Console.Out_Text, "exec-4"),
         "a recorded child run names its parent too: "
         & F.Base.Console.Out_Text);
   end List_Marks_Child_Runs;

   procedure List_Top_Level_Leaves_Child_Runs_Out
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen_With_Children (F);
      Assert
        (List.Run (Env (F), Args ("--top-level")) = 0,
         "list --top-level succeeds");
      Assert
        (not Has (F.Base.Console.Out_Text, "exec-3")
         and then Has (F.Base.Console.Out_Text, "exec-1")
         and then Has (F.Base.Console.Out_Text, "exec-2"),
         "the live child is left out: " & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Assert
        (List.Run (Env (F), Args ("--all", "--top-level")) = 0
         and then List.Run (Env (F), Args ("--top-level", "--all")) = 0,
         "with --all, in either order, it succeeds");
      Assert
        (not Has (F.Base.Console.Out_Text, "exec-3")
         and then not Has (F.Base.Console.Out_Text, "exec-4")
         and then Has (F.Base.Console.Out_Text, "exec-0"),
         "the recorded child is left out too, a recorded top-level run kept: "
         & F.Base.Console.Out_Text);
      Assert
        (List.Run (Env (F), Args ("--top-level", "--top-level")) = 2,
         "--top-level twice is a usage error");
   end List_Top_Level_Leaves_Child_Runs_Out;

   procedure Info_Shows_The_Parent_Of_A_Child_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen_With_Children (F);
      Assert (Info.Run (Env (F), Args ("exec-3")) = 0, "it succeeds");
      Assert
        (Has (F.Base.Console.Out_Text,
              "step       B" & LF & "parent     exec-a step Build visit 2"
              & LF),
         "a live child run: " & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Assert (Info.Run (Env (F), Args ("exec-4")) = 0, "it succeeds");
      Assert
        (Has (F.Base.Console.Out_Text,
              "parent     exec-a step Build visit 2" & LF),
         "a recorded child run: " & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Assert (Info.Run (Env (F), Args ("exec-0")) = 0, "it succeeds");
      Assert
        (not Has (F.Base.Console.Out_Text, "parent"),
         "a top-level run has no parent line: " & F.Base.Console.Out_Text);
   end Info_Shows_The_Parent_Of_A_Child_Run;

   procedure A_Recorded_Brief_Keeps_The_Parent (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F     : aliased Fixture;
      Found : Boolean;
      Brief : JSON.Value;
   begin
      Listen_With_Children (F);
      Recorded_Brief (Env (F), "/work", "exec-4", Found, Brief);
      Assert (Found, "the finished child is recorded");
      Assert
        (JSON.Has_Member (Brief, "parent")
         and then JSON.To_String (JSON.Member_Value (Brief, "parent")) =
                  "{""execution"":""exec-a"",""step"":""Build"",""visit"":2}",
         "its brief keeps the parent: " & JSON.To_String (Brief));
      Assert
        (Info.Run (Env (F), Args ("exec-4", "--format", "json")) = 0
         and then Has
                    (F.Base.Console.Out_Text,
                     """parent"":{""execution"":""exec-a"",""step"":""Build"","
                     & """visit"":2}"),
         "and info's JSON has it: " & F.Base.Console.Out_Text);
   end A_Recorded_Brief_Keeps_The_Parent;

   Asked_To_Pause : constant String :=
     "{""paused"":true,""since"":""2026-11-04T10:01:00+00:00""}";

   Let_Go : constant String :=
     "{""paused"":false,""since"":""2026-11-04T10:02:00+00:00""}";

   --  Listen, with exec-1 paused before its step B and exec-2 asked to pause
   --  while it runs B.
   procedure Listen_With_Pauses (F : in out Fixture) is
      Held : Inspection.Snapshot := Run_Of ("exec-1", "Dev");
   begin
      Listen (F);
      Held.Attention :=
        (State => Inspection.Paused,
         Since => To_Unbounded_String ("2026-11-04T10:01:00+00:00"),
         others => <>);
      F.Inspector.Runs.Include ("exec-1", Held);
      Keep (F, "exec-1", States.Running);
      Keep (F, "exec-2", States.Running);
      Assert (F.Registry.Replace_Pause ("exec-1", Asked_To_Pause), "asked");
      Assert (F.Registry.Replace_Pause ("exec-2", Asked_To_Pause), "asked");
   end Listen_With_Pauses;

   --  Keeps the record of the running execution Id at its step B, run by the
   --  process Pid, or with none recorded when that is 0. It holds before B
   --  when Holds is True, and Request is its `pause.json`, if any.
   procedure Keep_Going
     (F       : in out Fixture;
      Id      : String;
      Pid     : Natural;
      Holds   : Boolean := False;
      Request : String := "") is
   begin
      Assert (F.Registry.Create (Id) = Registry_Store.Created, "made");
      Assert
        (F.Registry.Replace_Summary
           (Id,
            "{""pipeline"":""Dev"",""status"":""running"","
            & """current_step"":""B"""
            & (if Pid = 0 then "" else ",""pid"":" & Natural'Image (Pid))
            & (if Holds
               then ",""attention"":{""state"":""paused"",""reason"":null,"
                    & """since"":""2026-11-04T10:01:00+00:00""}"
               else "")
            & "}"),
         "its summary");
      if Request /= "" then
         Assert (F.Registry.Replace_Pause (Id, Request), "its request");
      end if;
   end Keep_Going;

   procedure List_Shows_A_Pause (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen_With_Pauses (F);
      Assert (List.Run (Env (F), Args) = 0, "list succeeds");
      Assert
        (F.Base.Console.Out_Text =
         "EXECUTION  NAME  PIPELINE  STATUS           "
         & "STEP  STEPS  TIME   PARENT" & LF
         & "exec-1           Dev       paused           "
         & "B     1      2h05m" & LF
         & "exec-2           Release   pausing after B  "
         & "B     1      2h05m" & LF,
         "a run that holds and one that is about to: "
         & F.Base.Console.Out_Text);
      Assert (F.Registry.Replace_Pause ("exec-2", Let_Go), "resumed");
      F.Base.Console.Clear;
      Assert (List.Run (Env (F), Args) = 0, "list succeeds again");
      Assert
        (Has (F.Base.Console.Out_Text, "exec-2           Release   running"),
         "a request that was taken back is not shown: "
         & F.Base.Console.Out_Text);
   end List_Shows_A_Pause;

   procedure Info_Shows_A_Pause (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen_With_Pauses (F);
      Assert (Info.Run (Env (F), Args ("exec-1")) = 0, "it succeeds");
      Assert
        (Has (F.Base.Console.Out_Text, "status     paused" & LF),
         "a run that holds: " & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Assert (Info.Run (Env (F), Args ("exec-2")) = 0, "it succeeds");
      Assert
        (Has (F.Base.Console.Out_Text, "status     pausing after B" & LF),
         "a run that is about to: " & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Assert
        (Info.Run (Env (F), Args ("exec-1", "--format", "json")) = 0
         and then Has (F.Base.Console.Out_Text, """status"":""running""")
         and then Has (F.Base.Console.Out_Text, """state"":""paused"""),
         "the JSON says it in the attention: " & F.Base.Console.Out_Text);
   end Info_Shows_A_Pause;

   procedure A_Run_That_Waits_Is_Shown_As_Waiting
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F     : aliased Fixture;
      Asked : Inspection.Snapshot := Run_Of ("exec-1", "Dev");
   begin
      Listen (F);
      Asked.Attention :=
        (State  => Inspection.Waiting,
         Reason => To_Unbounded_String ("Which file?"),
         Since  => To_Unbounded_String ("2026-11-04T10:01:00+00:00"),
         others => <>);
      F.Inspector.Runs.Include ("exec-1", Asked);
      Keep (F, "exec-1", States.Running);
      Keep (F, "exec-2", States.Running);
      Assert (List.Run (Env (F), Args) = 0, "list succeeds");
      Assert
        (Has (F.Base.Console.Out_Text, "exec-1           Dev       waiting")
         and then Has
                    (F.Base.Console.Out_Text,
                     "exec-2           Release   running"),
         "only the run that asks waits: " & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Assert (Info.Run (Env (F), Args ("exec-1")) = 0, "info succeeds");
      Assert
        (Has (F.Base.Console.Out_Text, "status     waiting" & LF),
         "info says it too: " & F.Base.Console.Out_Text);
      --  The pause comes after the answer, so the answer is what is missing.
      Assert (F.Registry.Replace_Pause ("exec-1", Asked_To_Pause), "asked");
      F.Base.Console.Clear;
      Assert (Info.Run (Env (F), Args ("exec-1")) = 0, "info succeeds");
      Assert
        (Has (F.Base.Console.Out_Text, "status     waiting" & LF),
         "also when it is asked to pause: " & F.Base.Console.Out_Text);
   end A_Run_That_Waits_Is_Shown_As_Waiting;

   procedure A_Pause_Is_Read_From_The_Record (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Keep_Going
        (F, "exec-1", Process_Ids.Current, Holds => True,
         Request => Asked_To_Pause);
      Keep_Going
        (F, "exec-2", Process_Ids.Current, Request => Asked_To_Pause);
      Keep_Going (F, "exec-3", Process_Ids.Current);
      --  No process has the largest number there is.
      Keep_Going
        (F, "exec-4", Positive'Last, Holds => True,
         Request => Asked_To_Pause);
      Keep_Going (F, "exec-5", 0, Holds => True, Request => Asked_To_Pause);
      Assert (List.Run (Env (F), Args ("--all")) = 0, "list succeeds");
      Assert
        (F.Base.Console.Out_Text =
         "EXECUTION  NAME  PIPELINE  STATUS           "
         & "STEP  STEPS  TIME  PARENT" & LF
         & "exec-1           Dev       paused           B            " & LF
         & "exec-2           Dev       pausing after B  B            " & LF
         & "exec-3           Dev       interrupted      B            " & LF
         & "exec-4           Dev       interrupted      B            " & LF
         & "exec-5           Dev       interrupted      B            " & LF,
         "only a run whose program is there can be paused: "
         & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Assert (Info.Run (Env (F), Args ("exec-1")) = 0, "info succeeds");
      Assert
        (Has (F.Base.Console.Out_Text, "status     paused" & LF),
         "info of a run that holds: " & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Assert (Info.Run (Env (F), Args ("exec-2")) = 0, "info succeeds");
      Assert
        (Has (F.Base.Console.Out_Text, "status     pausing after B" & LF),
         "info of a run that is about to: " & F.Base.Console.Out_Text);
      F.Base.Console.Clear;
      Assert
        (Info.Run (Env (F), Args ("exec-1", "--format", "json")) = 0
         and then Has (F.Base.Console.Out_Text, """status"":""running""")
         and then Has
                    (F.Base.Console.Out_Text,
                     """attention"":{""state"":""paused"""),
         "its JSON is that of a run that answers: "
         & F.Base.Console.Out_Text);
   end A_Pause_Is_Read_From_The_Record;

   procedure A_Wait_For_A_Quota_Is_Shown_With_Its_End
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F     : aliased Fixture;
      --  On the day it is for Listen.
      Ends  : constant String := "2026-11-04T15:01:00+00:00";
      Shown : constant String := "waiting for the quota until 15:01";
      Waits : Inspection.Snapshot := Run_Of ("exec-1", "Dev");

      --  The record of Id, which waits for a quota and is run by Pid.
      procedure Keep_Waiting (Id : String; Pid : Positive) is
      begin
         Assert (F.Registry.Create (Id) = Registry_Store.Created, "made");
         Assert
           (F.Registry.Replace_Summary
              (Id,
               "{""pipeline"":""Dev"",""status"":""running"","
               & """current_step"":""B"",""pid"":" & Pid'Image
               & ",""attention"":{""state"":""quota"",""reason"":""limit"","
               & """since"":""2026-11-04T10:01:00+00:00"",""until"":"""
               & Ends & """}}"),
            "its summary");
      end Keep_Waiting;
   begin
      Listen (F);
      Waits.Attention :=
        (State      => Inspection.Quota,
         Until_Time => To_Unbounded_String (Ends),
         others     => <>);
      F.Inspector.Runs.Include ("exec-1", Waits);
      Keep (F, "exec-1", States.Running);
      Keep_Waiting ("exec-3", Process_Ids.Current);
      --  No process has the largest number there is.
      Keep_Waiting ("exec-4", Positive'Last);
      Assert (List.Run (Env (F), Args ("--all")) = 0, "list succeeds");
      Assert
        (Has
           (F.Base.Console.Out_Text, "exec-1           Dev       " & Shown)
         and then Has
                    (F.Base.Console.Out_Text,
                     "exec-3           Dev       " & Shown)
         and then Has
                    (F.Base.Console.Out_Text,
                     "exec-4           Dev       interrupted"),
         "from the socket, and from the record while its program is there: "
         & F.Base.Console.Out_Text);
      for Id of Args ("exec-1", "exec-3") loop
         F.Base.Console.Clear;
         Assert (Info.Run (Env (F), [Id]) = 0, "info succeeds");
         Assert
           (Has (F.Base.Console.Out_Text, "status     " & Shown & LF),
            "info says it too: " & F.Base.Console.Out_Text);
      end loop;
      Assert
        (Quota_Status (Env (F), "2030-01-02T03:04:00+01:00")
           = "waiting for the quota until 2030-01-02 03:04"
         and then Quota_Status (Env (F), "soon") = "waiting for the quota",
         "another day has its date, and no time is left out");
   end A_Wait_For_A_Quota_Is_Shown_With_Its_End;

   procedure Who_Holds_The_Record_Decides_Whether_A_Run_Is_There
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;

      --  Whether the run Id is there when its record names the process Pid,
      --  or none when that is 0, and Held says who holds it.
      function There
        (Id : String; Pid : Natural; Held : Registry_Store.Holder)
         return Boolean
      is
      begin
         F.Registry.Set_Holder (Id, Held);
         return
           Is_There
             (Env (F), "/work", Id,
              JSON.Parse
                ("{""status"":""running"""
                 & (if Pid = 0 then "" else ",""pid"":" & Natural'Image (Pid))
                 & "}").Item);
      end There;

      --  No process has the largest number there is.
      Gone : constant Positive := Positive'Last;
   begin
      --  The socket of exec-1 answers and the one of exec-9 does not.
      Listen (F);
      Assert (F.Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Assert (F.Registry.Create ("exec-9") = Registry_Store.Created, "made");
      Assert
        (There ("exec-9", Gone, Registry_Store.Yes)
         and then There ("exec-9", 0, Registry_Store.Yes),
         "a run whose record is held is there, whatever its process id");
      Assert
        (not There ("exec-9", Process_Ids.Current, Registry_Store.No),
         "one whose record nobody holds is gone, although another program "
         & "has its process id");
      Assert
        (not There ("exec-1", 0, Registry_Store.No),
         "and its socket is not asked");
      Assert
        (There ("exec-9", Process_Ids.Current, Registry_Store.Unknown)
         and then not There ("exec-9", Gone, Registry_Store.Unknown),
         "without a lock the process id decides");
      Assert
        (There ("exec-1", 0, Registry_Store.Unknown)
         and then not There ("exec-9", 0, Registry_Store.Unknown),
         "and without that the socket");
   end Who_Holds_The_Record_Decides_Whether_A_Run_Is_There;

   procedure A_Paused_Run_Nobody_Holds_Is_Interrupted
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Keep_Going (F, "exec-1", Process_Ids.Current, Holds => True);
      F.Registry.Set_Holder ("exec-1", Registry_Store.No);
      Assert (Info.Run (Env (F), Args ("exec-1")) = 0, "info succeeds");
      Assert
        (Has (F.Base.Console.Out_Text, "status     interrupted" & LF),
         "another program has its process id: " & F.Base.Console.Out_Text);
   end A_Paused_Run_Nobody_Holds_Is_Interrupted;

   procedure Info_Describes_The_Open_Call (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;

      --  What `info` prints of the run while Command is open.
      function Told
        (Command : Inspection.Running_Command; Format : String := "text")
         return String
      is
         Run : Inspection.Snapshot := Run_Of ("exec-1", "Dev");
      begin
         Run.Command := Command;
         F.Inspector.Runs.Include ("exec-1", Run);
         F.Base.Console.Clear;
         Assert
           (Info.Run (Env (F), Args ("exec-1", "--format", Format)) = 0,
            "it succeeds");
         return F.Base.Console.Out_Text;
      end Told;

      Call : Inspection.Running_Command :=
        (Text           => To_Unbounded_String ("running just test"),
         Since          =>
           To_Unbounded_String ("2026-12-17T13:00:00+01:00"),
         Cpu_Idle_Since =>
           To_Unbounded_String ("2026-12-17T13:50:00+01:00"));
   begin
      Listen (F);
      F.Base.Clock.Now := To_Unbounded_String ("2026-12-17T15:05:00+01:00");
      Assert
        (not Has (Told ((others => <>)), "command"), "no call is open");
      Keep (F, "exec-1", States.Running, Directory => "/project");
      Assert
        (Has
           (Told (Call),
            LF & "command    running just test, for 2h05m" & LF
            & "processor  not used by its programs for 1h15m" & LF)
         and then not Has (Told (Call), "files "),
         "the call and its programs: " & Told (Call));
      F.Files.Changed.Include
        ("/project",
         Timestamps.Time_Of ("2026-12-17T14:52:30+01:00").Value);
      Call.Cpu_Idle_Since := Null_Unbounded_String;
      Assert
        (Has
           (Told (Call),
            LF & "command    running just test, for 2h05m" & LF
            & "files      none changed in the working folder for 12m30s"
            & LF),
         "the files, without programs that are idle: " & Told (Call));
      Assert
        (Has
           (Told (Call, "json"),
            """command"":{""text"":""running just test"",""since"":"
            & """2026-12-17T13:00:00+01:00"",""cpu_idle_since"":null}"),
         "as JSON: " & Told (Call, "json"));
   end Info_Describes_The_Open_Call;

   procedure Info_Says_How_Long_A_Run_Took (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;

      --  What `info` prints of the run Id, in Format.
      function Told (Id : String; Format : String := "text") return String is
      begin
         F.Base.Console.Clear;
         Assert
           (Info.Run (Env (F), Args (Id, "--format", Format)) = 0,
            Id & " is described");
         return F.Base.Console.Out_Text;
      end Told;

      Started : constant String :=
        """started"":""2026-11-04T10:00:00+00:00""";
      Ended   : constant String :=
        """ended"":""2026-11-04T10:05:00+00:00""";
   begin
      Listen (F);
      Keep (F, "exec-0", States.Completed);
      Keep (F, "exec-3", States.Failed);
      Keep (F, "exec-4", States.Running);
      Assert
        (Has (Told ("exec-1"), LF & "running for 2h05m" & LF)
         and then Has (Told ("exec-1", "json"), Started)
         and then not Has (Told ("exec-1", "json"), """ended"""),
         "a run in progress counts from its start: " & Told ("exec-1"));
      for Id of Synapse.Pipeline.Commands.Lists.Vector'
        (Args ("exec-0", "exec-3"))
      loop
         declare
            Name : constant String := To_String (Id);
         begin
            Assert
              (Has (Told (Name), LF & "took       5m00s" & LF)
               and then Has (Told (Name, "json"), Started & "," & Ended),
               "one that is over says what it took: " & Told (Name));
         end;
      end loop;
      Assert
        (Has (Told ("exec-4"), "status     interrupted")
         and then not Has (Told ("exec-4"), "running for")
         and then not Has (Told ("exec-4"), "took")
         and then Has (Told ("exec-4", "json"), Started)
         and then not Has (Told ("exec-4", "json"), """ended"""),
         "nobody knows when an interrupted one stopped: " & Told ("exec-4"));
   end Info_Says_How_Long_A_Run_Took;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Commands.Clients");
   end Name;

   procedure List_Reads_The_Records_Root (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen (F);
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_WORK_DIR", "/records");
      Assert (List.Run (Env (F), Args) = 0, "list succeeds");
      Assert
        (To_String (F.Registry.Work) = "/records",
         "it looked in the records root: " & To_String (F.Registry.Work));
   end List_Reads_The_Records_Root;

   procedure Info_Reads_The_Records_Root (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Listen (F);
      F.Base.Vars.Set ("SYNAPSE_PIPELINE_WORK_DIR", "/records");
      Assert (Info.Run (Env (F), Args ("exec-1")) /= 99, "info ran");
      Assert
        (To_String (F.Registry.Work) = "/records",
         "it looked in the records root: " & To_String (F.Registry.Work));
   end Info_Reads_The_Records_Root;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Live_Run_Is_Listed'Access, "A live run is listed");
      Register_Routine
        (T, A_Stale_Endpoint_Is_Not_A_Run'Access,
         "A stale endpoint is not a run");
      Register_Routine
        (T, With_No_Runs_There_Is_Nothing_To_Print'Access,
         "With no runs there is nothing to print");
      Register_Routine
        (T, The_Home_Gives_A_Work_Directory_To_Look_In'Access,
         "The home gives a work directory to look in");
      Register_Routine
        (T, Without_A_Work_Directory_There_Is_Nowhere_To_Look'Access,
         "Without a work directory there is nowhere to look");
      Register_Routine (T, A_Run_Is_Described'Access, "A run is described");
      Register_Routine
        (T, A_Program_Can_Ask_For_Json'Access, "A program can ask for JSON");
      Register_Routine
        (T, A_Query_Is_Answered_By_The_Run'Access,
         "A query is answered by the run");
      Register_Routine
        (T, A_Run_That_Is_Not_There_Is_Said_To_Be_Missing'Access,
         "A run that is not there is said to be missing");
      Register_Routine
        (T, A_Run_Refusing_The_Question_Is_Reported'Access,
         "A run refusing the question is reported");
      Register_Routine
        (T, The_Arguments_Are_Checked'Access, "The arguments are checked");
      Register_Routine
        (T, List_All_Adds_What_Is_Recorded'Access,
         "list --all adds what is recorded");
      Register_Routine
        (T, List_All_Ends_With_What_Continues_A_Run'Access,
         "List --all ends with what continues a run");
      Register_Routine
        (T, Info_Says_What_Continues_A_Run'Access,
         "Info says what continues a run");
      Register_Routine
        (T, List_Without_All_Is_Still_Only_What_Is_Live'Access,
         "list without --all is still only what is live");
      Register_Routine
        (T, An_Execution_That_Is_Over_Is_Described_From_Its_Record'Access,
         "An execution that is over is described from its record");
      Register_Routine
        (T, Events_Are_Read_From_The_Record'Access,
         "Events are read from the record");
      Register_Routine
        (T, List_Shows_A_Runs_Name'Access, "list shows a run's name");
      Register_Routine
        (T, Info_Prints_The_Name_Of_A_Named_Run'Access,
         "info prints the name of a named run");
      Register_Routine
        (T, Info_Prints_No_Name_Line_For_A_Run_Without_One'Access,
         "info prints no name line for a run without one");
      Register_Routine
        (T, List_Reads_The_Records_Root'Access,
         "list reads the records root");
      Register_Routine
        (T, Info_Reads_The_Records_Root'Access,
         "info reads the records root");
      Register_Routine
        (T, List_Marks_Child_Runs'Access, "list marks child runs");
      Register_Routine
        (T, List_Top_Level_Leaves_Child_Runs_Out'Access,
         "list --top-level leaves child runs out");
      Register_Routine
        (T, Info_Shows_The_Parent_Of_A_Child_Run'Access,
         "info shows the parent of a child run");
      Register_Routine
        (T, A_Recorded_Brief_Keeps_The_Parent'Access,
         "A recorded brief keeps the parent");
      Register_Routine (T, List_Shows_A_Pause'Access, "list shows a pause");
      Register_Routine (T, Info_Shows_A_Pause'Access, "info shows a pause");
      Register_Routine
        (T, Who_Holds_The_Record_Decides_Whether_A_Run_Is_There'Access,
         "Who holds the record decides whether a run is there");
      Register_Routine
        (T, A_Paused_Run_Nobody_Holds_Is_Interrupted'Access,
         "A paused run nobody holds is interrupted");
      Register_Routine
        (T, A_Run_That_Waits_Is_Shown_As_Waiting'Access,
         "A run that waits for a person is shown as waiting");
      Register_Routine
        (T, A_Wait_For_A_Quota_Is_Shown_With_Its_End'Access,
         "A wait for a quota is shown with its end");
      Register_Routine
        (T, A_Pause_Is_Read_From_The_Record'Access,
         "A pause is read from the record");
      Register_Routine
        (T, Info_Describes_The_Open_Call'Access,
         "Info describes the open call with its clues");
      Register_Routine
        (T, Info_Says_How_Long_A_Run_Took'Access,
         "Info says how long a run has been going or took");
   end Register_Tests;

end Synapse.Pipeline.Commands.Clients.Tests;
