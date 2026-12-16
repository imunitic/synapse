with Ada.Characters.Handling;
with Ada.Strings.Fixed;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Choices;
with Synapse.Pipeline.Configs;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Inputs;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Session_Process;
with Synapse.Pipeline.Terminal_Process;
with Synapse.Pipeline.Commands.Loading;

package body Synapse.Pipeline.Commands.Children is

   use Ada.Strings.Unbounded;
   use type Synapse.Core.JSON.Kind;
   use type Synapse.Core.JSON.Member_Array;
   use type Prompts.Answer_Mode;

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

   --  How the child run Id ended, as its summary says. A summary that says
   --  the run goes on is a child that was stopped, here with Exit_Code; one
   --  that is missing or cannot be read is a child that ended without a
   --  record, such as one refused before its first step. Either way the
   --  last lines of Errors, what the child printed on standard error, are
   --  added when there are any.
   function Ending_Of
     (R         : Runner;
      Request   : Child_Runs.Child_Request;
      Id        : String;
      Exit_Code : Integer;
      Errors    : String) return Child_Runs.Child_Result
   is
      Said       : constant String := Last_Lines (Errors);
      Printed    : constant String :=
        (if Said = "" then "" else ": " & Said);
      Stopped    : constant Child_Runs.Child_Result :=
        Failed
          (Request, Id,
           "child run " & Id & " was stopped (exit code " & Image (Exit_Code)
           & ")" & Printed);
      Unrecorded : constant Child_Runs.Child_Result :=
        Failed
          (Request, Id,
           "child run " & Id & " ended without a record (exit code "
           & Image (Exit_Code) & ")" & Printed);
      Held       : constant Registry_Store.Maybe_Content :=
        R.Env.Registry.Read_Summary (Id);
   begin
      if not Held.Found then
         return Unrecorded;
      end if;
      declare
         Parsed : constant JSON.Parse_Result :=
           JSON.Parse (To_String (Held.Value));
      begin
         if not Parsed.Ok then
            return Unrecorded;
         end if;
         declare
            Status : constant String := Text_Of (Parsed.Item, "status");
            State  : constant JSON.Value := Member_Of (Parsed.Item, "state");
         begin
            if Status = "completed" then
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
                       Kind =>
                         (if Kind.Found then Kind.Value
                          else Failures.Execution_Error),
                       Step => Text_Of (Cause, "step"),
                       Reset => Reset);
               end;
            end if;
            return Stopped;
         end;
      end;
   end Ending_Of;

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

   overriding
   function Run_Child
     (R : in out Runner; Request : Child_Runs.Child_Request)
      return Child_Runs.Child_Result
   is
      Name  : constant String := To_String (Request.Pipeline);
      Step  : constant String := To_String (Request.Step);
      Level : constant Positive := R.Depth + 1;

      function Finish
        (Result : Child_Runs.Child_Result) return Child_Runs.Child_Result is
      begin
         R.Last := Result;
         return Result;
      end Finish;
   begin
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
               Command    : Session_Process.Process_Request;
               Started    : Boolean := False;
               Exit_Code  : Integer := 0;
               Problem    : Unbounded_String;
               --  What an autonomous child printed on standard error; an
               --  interactive child prints it on the terminal.
               Errors     : Unbounded_String;

               procedure Add (Argument : String) is
               begin
                  Command.Arguments.Append (To_Unbounded_String (Argument));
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
               R.Recorder.Record_Event
                 ("child.started", Step,
                  JSON.Make_Object
                    (Child_Members (Request, Id) & Picked_Members (Request)));

               Command.Program := R.Env.Argv0;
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
               case R.Answering is
                  when Prompts.In_Terminal =>
                     Add ("--interactive");
                  when Prompts.Nobody =>
                     Add ("--unattended");
                  when Prompts.By_Question =>
                     null;
               end case;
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

               declare
                  Result : constant Child_Runs.Child_Result :=
                    (if Started
                     then
                       Ending_Of
                         (R, Request, Id, Exit_Code, To_String (Errors))
                     else
                       Failed
                         (Request, Id,
                          "child run " & Id & " could not be started: "
                          & To_String (Problem)));
               begin
                  R.Recorder.Record_Event
                    ("child.finished", Step,
                     JSON.Make_Object
                       (Child_Members (Request, Id)
                        & Finished_Members (Result)));
                  return Finish (Result);
               end;
            end;
         end;
      end;
   end Run_Child;

end Synapse.Pipeline.Commands.Children;
