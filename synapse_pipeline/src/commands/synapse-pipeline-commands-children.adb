with Ada.Characters.Handling;
with Ada.Strings.Fixed;

with Synapse.Core.JSON;
with Synapse.Pipeline.Choices;
with Synapse.Pipeline.Configs;
with Synapse.Pipeline.Continuations;
with Synapse.Pipeline.Engine;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Inputs;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Session_Process;
with Synapse.Pipeline.States;
with Synapse.Pipeline.Terminal_Process;
with Synapse.Pipeline.Commands.Clients;
with Synapse.Pipeline.Commands.Loading;

package body Synapse.Pipeline.Commands.Children is

   use Ada.Strings.Unbounded;
   use type Synapse.Core.JSON.Kind;
   use type Synapse.Core.JSON.Member_Array;
   use type Lists.Vector;
   use type Prompts.Answer_Mode;
   use type States.Run_Status;

   package JSON renames Synapse.Core.JSON;
   package Optional_Text renames Synapse.Core.Optional_Text;

   --  N as text, without the leading space.
   function Image (N : Integer) return String is
     (Ada.Strings.Fixed.Trim (Integer'Image (N), Ada.Strings.Left));

   function Member (Key : String; Item : JSON.Value) return JSON.Member is
     (Key => To_Unbounded_String (Key), Item => Item);

   function Number (N : Integer) return JSON.Value is
     (JSON.Make_Integer (Long_Long_Integer (N)));

   --  The member Key of V, or null when V is not an object or has none.
   function Member_Of (V : JSON.Value; Key : String) return JSON.Value is
     (if JSON.Kind_Of (V) = JSON.JSON_Object
        and then JSON.Has_Member (V, Key)
      then JSON.Member_Value (V, Key)
      else JSON.Null_Value);

   --  The text of the member Key of V, or empty when it is not text.
   function Text_Of (V : JSON.Value; Key : String) return String is
     (if JSON.Kind_Of (Member_Of (V, Key)) = JSON.JSON_String
      then JSON.As_String (Member_Of (V, Key))
      else "");

   function Failed
     (Request : Child_Runs.Child_Request;
      Id      : String;
      Message : String;
      Kind    : Failures.Failure_Kind := Failures.Execution_Error;
      Step    : String := "";
      Reset   : Optional_Text.Option := Optional_Text.None)
      return Child_Runs.Child_Result
   is
     ((Ending       => Child_Runs.Child_Failed,
       Pipeline     => Request.Pipeline,
       Execution_Id => To_Unbounded_String (Id),
       Failure      =>
         (Kind    => Kind,
          Step    => To_Unbounded_String (Step),
          Message => To_Unbounded_String (Message),
          Reset   => Reset)));

   function Joined (Items : Lists.Vector) return String is
      Text : Unbounded_String;
   begin
      for Item of Items loop
         if Length (Text) > 0 then
            Append (Text, "; ");
         end if;
         Append (Text, Item);
      end loop;
      return To_String (Text);
   end Joined;

   --  The last lines of Errors, at most Count of them and without empty
   --  ones, joined by "; "; empty when there are none.
   function Last_Lines (Errors : String; Count : Positive := 3) return String
   is
      Lines : Lists.Vector;
      First : Positive := Errors'First;
   begin
      for I in Errors'Range loop
         if Errors (I) = ASCII.LF or else I = Errors'Last then
            declare
               Last : constant Natural :=
                 (if Errors (I) = ASCII.LF then I - 1 else I);
               Line : constant String :=
                 Ada.Strings.Fixed.Trim
                   (Errors (First .. Last), Ada.Strings.Both);
            begin
               if Line /= "" then
                  Lines.Append (To_Unbounded_String (Line));
               end if;
            end;
            First := I + 1;
         end if;
      end loop;
      while Natural (Lines.Length) > Count loop
         Lines.Delete_First;
      end loop;
      return Joined (Lines);
   end Last_Lines;

   --  What Held has, or null when it has nothing or cannot be read.
   function Document_In
     (Held : Registry_Store.Maybe_Content) return JSON.Value is
   begin
      if not Held.Found then
         return JSON.Null_Value;
      end if;
      declare
         Parsed : constant JSON.Parse_Result :=
           JSON.Parse (To_String (Held.Value));
      begin
         return (if Parsed.Ok then Parsed.Item else JSON.Null_Value);
      end;
   end Document_In;

   --  What is known of a process that ended with Exit_Code and printed Errors
   --  on standard error: the code and, when there are any, the last lines.
   function Process_End (Exit_Code : Integer; Errors : String) return String
   is
      Said : constant String := Last_Lines (Errors);
   begin
      return
        " (exit code " & Image (Exit_Code) & ")"
        & (if Said = "" then "" else ": " & Said);
   end Process_End;

   --  How the child run Id ended, as Summary, its summary, says. A summary
   --  that says the run goes on is a child that was stopped; null is a child
   --  that ended without a record, such as one refused before its first
   --  step. Either way Known, what is known of the end of its process, is
   --  added.
   function Ending_Of
     (Request : Child_Runs.Child_Request;
      Id      : String;
      Summary : JSON.Value;
      Known   : String := "") return Child_Runs.Child_Result
   is
      Status : constant String := Text_Of (Summary, "status");
      State  : constant JSON.Value := Member_Of (Summary, "state");
   begin
      if JSON.Kind_Of (Summary) = JSON.JSON_Null then
         return
           Failed
             (Request, Id,
              "child run " & Id & " ended without a record" & Known);
      elsif Status = "completed" then
         return
           (Ending       => Child_Runs.Child_Completed,
            Pipeline     => Request.Pipeline,
            Execution_Id => To_Unbounded_String (Id),
            Output       => Member_Of (State, "previous_output"));
      elsif Status = "failed" then
         declare
            Cause : constant JSON.Value := Member_Of (State, "failure");
            Kind  : constant Failures.Kind_Options.Option :=
              Failures.Find (Text_Of (Cause, "kind"));
            Reset : constant Optional_Text.Option :=
              (if JSON.Kind_Of (Member_Of (Cause, "reset"))
                  = JSON.JSON_String
               then
                 Optional_Text.Of_Value
                   (To_Unbounded_String (Text_Of (Cause, "reset")))
               else Optional_Text.None);
         begin
            return
              Failed
                (Request, Id, Text_Of (Cause, "message"),
                 Kind  =>
                   (if Kind.Found then Kind.Value
                    else Failures.Execution_Error),
                 Step  => Text_Of (Cause, "step"),
                 Reset => Reset);
         end;
      end if;
      return
        Failed (Request, Id, "child run " & Id & " was stopped" & Known);
   end Ending_Of;

   --  Whether Summary is that of a run the step of Request started, in this
   --  visit and of the pipeline it asks for.
   function Is_Child_Of
     (R       : Runner;
      Request : Child_Runs.Child_Request;
      Summary : JSON.Value) return Boolean
   is
      use type JSON.Value;
      Parent : constant JSON.Value := Member_Of (Summary, "parent");
   begin
      return
        Text_Of (Summary, "pipeline") = To_String (Request.Pipeline)
        and then Text_Of (Parent, "execution") = To_String (R.Id)
        and then Text_Of (Parent, "step") = To_String (Request.Step)
        and then Member_Of (Parent, "visit") = Number (Request.Visit);
   end Is_Child_Of;

   --  Whether the run Id of Pipeline, whose summary is Summary, is one that
   --  `run --continue` goes on with.
   function Can_Go_On
     (R        : Runner;
      Id       : String;
      Summary  : JSON.Value;
      Pipeline : Resolved.Pipeline) return Boolean
   is
      Events : constant Registry_Store.Maybe_Content :=
        R.Env.Registry.Read_Events (Id);
      Read   : constant Continuations.Continuation_Results.Result :=
        Continuations.Read
          (Summary,
           (if Events.Found then To_String (Events.Value) else ""),
           R.Env.Registry.Read_Waiting (Id),
           Held =>
             Clients.Is_There
               (R.Env.all, To_String (R.Records_Root), Id, Summary));
   begin
      if not Continuations.Continuation_Results.Is_Success (Read)
        or else not Continuations.Differences
                      (Document_In (R.Env.Registry.Read_Description (Id)),
                       Pipeline).Is_Empty
      then
         return False;
      end if;
      declare
         Run : constant States.State :=
           Continuations.Continuation_Results.Value (Read).Run;
      begin
         return Run.Status /= States.Asking
           or else Engine.Question_Problem (Pipeline, Run) = "";
      end;
   end Can_Go_On;

   --  This program as a process started in another folder finds it: a path
   --  from the current folder is made a whole one.
   function Program_Of (Env : Environment) return Unbounded_String is
      Given : constant String := To_String (Env.Argv0);
      Whole : constant Boolean :=
        Given = "" or else Given (Given'First) in '/' | '\'
        or else (Given'Length > 1 and then Given (Given'First + 1) = ':')
        or else (for all C of Given => C not in '/' | '\');
   begin
      return
        (if Whole then Env.Argv0
         else Env.Files.Current_Directory & "/" & Env.Argv0);
   end Program_Of;

   --  What both events say of the child run Id.
   function Child_Members
     (Request : Child_Runs.Child_Request; Id : String)
      return JSON.Member_Array
   is
     ([Member ("pipeline", JSON.Make_String (To_String (Request.Pipeline))),
       Member ("child", JSON.Make_String (Id)),
       Member ("visit", Number (Request.Visit)),
       Member ("attempt", Number (Request.Attempt))]);

   --  What `child.started` also says of a child picked by a choice: the
   --  case that was true, or "else"; nothing for a step that names its
   --  pipeline.
   function Picked_Members
     (Request : Child_Runs.Child_Request) return JSON.Member_Array
   is
     (case Request.Picked_By is
         when Choices.No_Choice => [],
         when Choices.By_Case   =>
           [Member ("case", Number (Request.Position))],
         when Choices.By_Else   =>
           [Member ("case", JSON.Make_String ("else"))]);

   function Finished_Members
     (Result : Child_Runs.Child_Result) return JSON.Member_Array
   is
   begin
      case Result.Ending is
         when Child_Runs.Child_Completed =>
            return
              [Member ("status", JSON.Make_String ("completed")),
               Member
                 ("outcome",
                  JSON.Make_String (Text_Of (Result.Output, "outcome")))];

         when Child_Runs.Child_Failed =>
            return
              [Member ("status", JSON.Make_String ("failed")),
               Member
                 ("kind",
                  JSON.Make_String (Failures.Name_Of (Result.Failure.Kind))),
               Member
                 ("step", JSON.Make_String (To_String (Result.Failure.Step))),
               Member
                 ("message",
                  JSON.Make_String (To_String (Result.Failure.Message)))];
      end case;
   end Finished_Members;

   --  The options that say who answers a child run of R, and whether one that
   --  nobody answers waits for a quota, if it needs any.
   function Answer_Options (R : Runner) return Lists.Vector
   is
     (case R.Answering is
         when Prompts.In_Terminal =>
           [To_Unbounded_String ("--interactive")],
         when Prompts.Nobody      =>
           (if R.Wait_For_Quota
            then [To_Unbounded_String ("--unattended"),
                  To_Unbounded_String ("--wait-for-quota")]
            else [To_Unbounded_String ("--unattended")]),
         when Prompts.By_Question => []);

   --  Starts this program with Arguments as the child run Id of Request,
   --  waits for it and says how the child ended. Both are recorded;
   --  Started_Members is what `child.started` also says.
   function Start_And_Wait
     (R               : in out Runner;
      Request         : Child_Runs.Child_Request;
      Id              : String;
      Arguments       : Lists.Vector;
      Started_Members : JSON.Member_Array) return Child_Runs.Child_Result
   is
      Step      : constant String := To_String (Request.Step);
      Command   : Session_Process.Process_Request;
      Started   : Boolean := False;
      Exit_Code : Integer := 0;
      Problem   : Unbounded_String;
      --  What an autonomous child printed on standard error; an interactive
      --  child prints it on the terminal.
      Errors    : Unbounded_String;
   begin
      R.Recorder.Record_Event
        ("child.started", Step,
         JSON.Make_Object (Child_Members (Request, Id) & Started_Members));

      Command.Program := Program_Of (R.Env.all);
      Command.Directory := R.Directory;
      Command.Arguments := Arguments;
      --  The child's own steps have their own limits.
      Command.Timeout_Seconds := Positive'Last;

      if R.Answering = Prompts.In_Terminal then
         declare
            Launched : constant Terminal_Process.Launch :=
              R.Env.Terminal.Start (Command);
         begin
            if Launched.Started then
               Started := True;
               loop
                  declare
                     Seen : constant Terminal_Process.Progress :=
                       R.Env.Terminal.Look (Launched.Id);
                  begin
                     if not Seen.Running then
                        Exit_Code := Seen.Exit_Code;
                        exit;
                     end if;
                  end;
                  delay R.Poll;
               end loop;
               R.Env.Terminal.Ready_For_Answer;
            else
               Problem := Launched.Problem;
            end if;
         end;
      else
         declare
            Outcome : constant Session_Process.Process_Outcome :=
              R.Env.Sessions.Run (Command);
         begin
            Started := Outcome.Started;
            Exit_Code := Outcome.Exit_Code;
            Problem := Outcome.Problem;
            Errors := Outcome.Errors;
         end;
      end if;

      return Result : constant Child_Runs.Child_Result :=
        (if Started
         then
           Ending_Of
             (Request, Id, Document_In (R.Env.Registry.Read_Summary (Id)),
              Process_End (Exit_Code, To_String (Errors)))
         else
           Failed
             (Request, Id,
              "child run " & Id & " could not be started: "
              & To_String (Problem)))
      do
         R.Recorder.Record_Event
           ("child.finished", Step,
            JSON.Make_Object
              (Child_Members (Request, Id) & Finished_Members (Result)));
      end return;
   end Start_And_Wait;

   procedure Recall (R : in out Runner; Id : String) is
      Summary : constant JSON.Value :=
        Document_In (R.Env.Registry.Read_Summary (Id));
   begin
      R.Last := Ending_Of
        ((Pipeline =>
            To_Unbounded_String (Text_Of (Summary, "pipeline")),
          others   => <>),
         Id, Summary);
   end Recall;

   overriding
   function Run_Child
     (R : in out Runner; Request : Child_Runs.Child_Request)
      return Child_Runs.Child_Result
   is
      Name  : constant String := To_String (Request.Pipeline);
      Step  : constant String := To_String (Request.Step);
      Level : constant Positive := R.Depth + 1;

      --  The child to go on with, for this child run only, and its summary,
      --  null when it is not one this step started in this visit.
      Earlier : constant String :=
        (if R.Unfinished.Found then To_String (R.Unfinished.Value) else "");
      Summary : JSON.Value := JSON.Null_Value;

      function Finish
        (Result : Child_Runs.Child_Result) return Child_Runs.Child_Result is
      begin
         R.Last := Result;
         return Result;
      end Finish;
   begin
      R.Unfinished := Optional_Text.None;
      if Level > Deepest then
         return
           Finish
             (Failed
                (Request, "",
                 "would be nested deeper than " & Image (Deepest) & " runs"));
      end if;
      if Length (R.Records_Root) = 0 then
         return
           Finish
             (Failed
                (Request, "",
                 "a pipeline step needs a work directory; set "
                 & Configs.Work_Dir_Key));
      end if;
      if Earlier /= "" then
         Summary := Document_In (R.Env.Registry.Read_Summary (Earlier));
         if not Is_Child_Of (R, Request, Summary) then
            Summary := JSON.Null_Value;
         end if;
      end if;
      if Text_Of (Summary, "status") = "completed" then
         declare
            Result : constant Child_Runs.Child_Result :=
              Ending_Of (Request, Earlier, Summary);
         begin
            --  The program that started it may have been gone by then.
            R.Recorder.Record_Event
              ("child.finished", Step,
               JSON.Make_Object
                 (Child_Members (Request, Earlier)
                  & Finished_Members (Result)));
            return Finish (Result);
         end;
      end if;
      declare
         Loaded   : Boolean;
         Pipeline : Resolved.Pipeline;
         File     : Unbounded_String;
      begin
         Loading.Load
           (R.Env.all, Name, Loaded, Pipeline, File,
            Selection => R.Selection);
         if not Loaded then
            return
              Finish
                (Failed
                   (Request, "", "pipeline " & Name & " cannot be loaded"));
         end if;
         if JSON.Kind_Of (Summary) = JSON.JSON_Object
           and then Can_Go_On (R, Earlier, Summary, Pipeline)
         then
            return
              Finish
                (Start_And_Wait
                   (R, Request, Earlier,
                    Lists.Vector'
                      ([To_Unbounded_String ("run"),
                        To_Unbounded_String ("--continue"),
                        To_Unbounded_String (Earlier)])
                    & Answer_Options (R),
                    Picked_Members (Request)
                    & JSON.Member_Array'
                        ([Member ("continued", JSON.Make_Boolean (True))])));
         end if;
         declare
            Taken : constant Inputs.Acceptance :=
              Inputs.Accept_Input
                (Pipeline.Input,
                 Inputs.From_Data (Pipeline.Input, Request.Data));
         begin
            if not Taken.Accepted then
               return Finish (Failed (Request, "", Joined (Taken.Problems)));
            end if;
            declare
               Id         : constant String := R.New_Id.all;
               Parent_Id  : constant String := To_String (R.Id);
               Input_Name : constant String :=
                 Image (Request.Visit) & "-" & Step & "-"
                 & Image (Request.Attempt) & "-child-input.json";
               Arguments  : Lists.Vector;

               procedure Add (Argument : String) is
               begin
                  Arguments.Append (To_Unbounded_String (Argument));
               end Add;
            begin
               if not R.Env.Registry.Write_Output
                        (Parent_Id, Input_Name, JSON.To_String (Taken.Input))
               then
                  return
                    Finish
                      (Failed
                         (Request, "",
                          "the input of the child run could not be kept"));
               end if;

               Add ("run");
               Add (Name);
               Add ("--input");
               Add (R.Env.Registry.Output_Path (Parent_Id, Input_Name));
               Add ("--id");
               Add (Id);
               Add ("--parent");
               Add (Parent_Id & "/" & Step & "/" & Image (Request.Visit));
               Add ("--depth");
               Add (Image (Level));
               Arguments.Append (Answer_Options (R));
               if R.Selection.Chosen then
                  Add ("--harness");
                  Add
                    (Ada.Characters.Handling.To_Lower
                       (Harnesses.Name_Of (R.Selection.Harness)));
                  if R.Selection.Model.Found then
                     Add ("--model");
                     Add (To_String (R.Selection.Model.Value));
                  end if;
                  if R.Selection.Effort.Found then
                     Add ("--effort");
                     Add (To_String (R.Selection.Effort.Value));
                  end if;
               end if;
               return
                 Finish
                   (Start_And_Wait
                      (R, Request, Id, Arguments, Picked_Members (Request)));
            end;
         end;
      end;
   end Run_Child;

end Synapse.Pipeline.Commands.Children;
