with Ada.Strings.Unbounded;

with Synapse.Core.Optional_Text;
with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Choices;
with Synapse.Pipeline.Envelopes;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Routing;
with Synapse.Pipeline.Step_Data;
with Synapse.Pipeline.Syntax;

package body Synapse.Pipeline.Engine is

   use Ada.Strings.Unbounded;
   use type Child_Runs.Child_Ending;
   use type Failures.Failure_Kind;
   use type Synapse.Core.JSON.Kind;

   --  The position of the step called Name, or 0.
   function Index_Of (Pipeline : Resolved.Pipeline; Name : String)
      return Natural is
   begin
      for I in Pipeline.Steps.First_Index .. Pipeline.Steps.Last_Index loop
         if To_String (Pipeline.Steps (I).Name) = Name then
            return I;
         end if;
      end loop;
      return 0;
   end Index_Of;

   --  The run, as it was, but failed for the reason given.
   function Failed_Run
     (Run : States.State; Cause : Failures.Failure) return States.State
   is
      Result : States.State := Run;
   begin
      Result.Status := States.Failed;
      Result.Failure := Cause;
      return Result;
   end Failed_Run;

   function Failed_Run
     (Run     : States.State; Kind : Failures.Failure_Kind; Step : String;
      Message : String) return States.State is
     (Failed_Run
        (Run,
         (Kind => Kind, Step => To_Unbounded_String (Step),
          Message => To_Unbounded_String (Message), Reset => <>)));

   function Unknown_Step (Run : States.State) return States.State is
      Name : constant String := To_String (Run.Current_Step);
   begin
      return Failed_Run
        (Run, Failures.Execution_Error, Name,
         "the run is at step '" & Name & "', which the pipeline does not "
         & "have");
   end Unknown_Step;

   --  The steps the ceiling counts, each set of instructions a person gave
   --  a step that had ended among them; none when more are uncounted than
   --  run, which a step about to run for the first time can make so.
   function Counted (Run : States.State) return Natural is
     (if Run.Steps_Run + Run.Instructed > Run.Uncounted_Steps
      then Run.Steps_Run + Run.Instructed - Run.Uncounted_Steps else 0);

   --  Whether the run has taken as many steps as it may; never when it has no
   --  limit.
   function Over_Ceiling
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Settings : Configs.Config) return Boolean
   is
      Ceiling : constant Natural := Configs.Ceiling_Of (Settings, Pipeline);
   begin
      return Ceiling > 0 and then Counted (Run) - Run.Extra_Steps >= Ceiling;
   end Over_Ceiling;

   function Ceiling_Reached (Run : States.State) return States.State is
     (Failed_Run
        (Run, Failures.Ceiling_Reached, To_String (Run.Current_Step),
         "the run has taken" & Natural'Image (Counted (Run))
         & " steps" & (if Run.Uncounted_Steps > 0 then " that count" else "")
         & ", the most it may"));

   function Hold_To_Ceiling
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Settings : Configs.Config) return States.State is
     (if Run.Status = States.Running
        and then Over_Ceiling (Pipeline, Run, Settings)
      then Ceiling_Reached (Run) else Run);

   --  The steps taken so far are the extra ones, so that the ceiling counts
   --  from here. A ceiling that has been lowered since is none the less a
   --  whole one more.
   function Allow_More_Steps (Run : States.State) return States.State is
      Result : States.State := Run;
   begin
      Result.Extra_Steps := Counted (Run);
      return Result;
   end Allow_More_Steps;

   procedure Count_One
     (Counts : in out Routing.Count_Vectors.Vector; Edge : Positive) is
   begin
      while Counts.Last_Index < Edge loop
         Counts.Append (0);
      end loop;
      Counts.Replace_Element (Edge, Counts (Edge) + 1);
   end Count_One;

   --  Sends Run to the step called Name, or completes it when Name is End. A
   --  step reached from another compares afresh, and a handler left behind
   --  no longer holds the failure it caught.
   procedure Move_To
     (Run : in out States.State; Name : Unbounded_String) is
   begin
      if Name /= Run.Current_Step then
         Run.Last_Values.Clear;
         Run.Caught := (Present => False);
      end if;
      Run.Asked := (others => <>);
      if To_String (Name) = Syntax.End_Name then
         Run.Status := States.Completed;
         Run.Current_Step := Null_Unbounded_String;
      else
         Run.Status := States.Running;
         Run.Current_Step := Name;
      end if;
   end Move_To;

   --  Sends Run along the edge Taken, which has then fired once more. An edge
   --  with While_Decreasing keeps the value the previous output gives, to
   --  compare the next with.
   procedure Follow
     (Pipeline : Resolved.Pipeline;
      Run      : in out States.State;
      Taken    : Positive)
   is
      Edge : constant Resolved.Edge := Pipeline.Edges (Taken);
   begin
      Count_One (Run.Fired, Taken);
      if Length (Edge.While_Decreasing) > 0 then
         while Run.Last_Values.Last_Index < Taken loop
            Run.Last_Values.Append (Routing.Compared'(Found => False));
         end loop;
         Run.Last_Values.Replace_Element
           (Taken,
            Routing.Value_Of
              (Run.Previous_Output, To_String (Edge.While_Decreasing)));
      end if;
      Move_To (Run, Edge.To);
   end Follow;

   --  Follows the edge Taken, which the routing chose or a person said to
   --  take. The step an edge with While_Decreasing starts is not counted
   --  against the ceiling.
   procedure Take
     (Pipeline : Resolved.Pipeline;
      Run      : in out States.State;
      Taken    : Positive) is
   begin
      Follow (Pipeline, Run, Taken);
      if Length (Pipeline.Edges (Taken).While_Decreasing) > 0 then
         Run.Uncounted_Steps := Run.Uncounted_Steps + 1;
      end if;
   end Take;

   --  The name of the first step after the one at Index that is not a
   --  handler, or End when there is none.
   function Next_Declared
     (Pipeline : Resolved.Pipeline; Index : Positive) return Unbounded_String
   is
   begin
      for I in Index + 1 .. Pipeline.Steps.Last_Index loop
         if not Pipeline.Steps (I).Is_Handler then
            return Pipeline.Steps (I).Name;
         end if;
      end loop;
      return To_Unbounded_String (Syntax.End_Name);
   end Next_Declared;

   --  Run, which holds the result of its step, the one at Index, routed by
   --  the edges leaving that step and written after the edge After. A guard
   --  that fails returns Unrouted, marked failed, and so does a handler that
   --  takes none of its edges, with the failure it caught.
   function Routed
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Index    : Positive;
      After    : Natural;
      Unrouted : States.State) return States.State
   is
      Name  : constant String := To_String (Run.Current_Step);
      Route : constant Routing.Route_Results.Result :=
        Routing.Route_After
          (Pipeline.Edges, Run.Fired, Run.Last_Values, Run.Extensions, Name,
           Run.Previous_Output, After);
      Next  : States.State := Run;
   begin
      if not Routing.Route_Results.Is_Success (Route) then
         return Failed_Run
           (Unrouted, Failures.Execution_Error, Name,
            To_String (Routing.Route_Results.Error (Route)));
      end if;
      declare
         Chosen : constant Routing.Route :=
           Routing.Route_Results.Value (Route);
      begin
         case Chosen.Kind is
            when Routing.Fires =>
               Take (Pipeline, Next, Chosen.Edge);
            when Routing.Asks =>
               declare
                  Edge : constant Resolved.Edge :=
                    Pipeline.Edges (Chosen.Asked_Edge);
               begin
                  Next.Status := States.Asking;
                  Next.Asked :=
                    (Edge           => Chosen.Asked_Edge,
                     From           => Edge.From,
                     To             => Edge.To,
                     Extension      => Chosen.Extension,
                     Max_Extensions =>
                       (if Chosen.Ask_Edge then 1 else Edge.Max_Extensions),
                     Ask            => Chosen.Ask_Edge);
               end;
            when Routing.No_Edge =>
               if not Pipeline.Steps (Index).Is_Handler then
                  Move_To (Next, Next_Declared (Pipeline, Index));
               elsif Run.Caught.Present then
                  return Failed_Run (Unrouted, Run.Caught.Failure);
               else
                  return Failed_Run
                    (Unrouted, Failures.Execution_Error, Name,
                     "the handler '" & Name & "' took none of its edges");
               end if;
         end case;
      end;
      return Next;
   end Routed;

   function Advance
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Output   : Synapse.Core.JSON.Value) return States.State
   is
      Name  : constant String := To_String (Run.Current_Step);
      Index : constant Natural := Index_Of (Pipeline, Name);
   begin
      if Index = 0 then
         return Unknown_Step (Run);
      end if;
      declare
         Problems : constant Synapse.Core.Text_Lists.Vector :=
           Step_Data.Result_Problems (Pipeline.Steps (Index), Output);
         Finished : States.State := Run;
      begin
         if not Problems.Is_Empty then
            return Failed_Run
              (Run, Failures.Result_Contract_Failure, Name,
               Step_Data.In_One_Line (Problems));
         end if;
         Finished.Previous_Output := Output;
         Finished.Steps_Run := Run.Steps_Run + 1;
         return Routed
           (Pipeline, Finished, Index, After => 0, Unrouted => Run);
      end;
   end Advance;

   --  Whether Pipeline has an edge Edge, and it leaves the step called Name.
   function Leaves
     (Pipeline : Resolved.Pipeline; Edge : Positive; Name : String)
      return Boolean is
     (Edge <= Pipeline.Edges.Last_Index
      and then To_String (Pipeline.Edges (Edge).From) = Name);

   function Question_Problem
     (Pipeline : Resolved.Pipeline; Run : States.State) return String
   is
      function Image (N : Natural) return String is
         Text : constant String := Natural'Image (N);
      begin
         return Text (Text'First + 1 .. Text'Last);
      end Image;

      Name  : constant String := To_String (Run.Current_Step);
      Asked : constant States.Question := Run.Asked;

      --  The edge as a state numbers it, from 0.
      Number : constant String := Image (Asked.Edge - 1);
   begin
      if not Leaves (Pipeline, Asked.Edge, Name) then
         return "edge " & Number & " does not leave step '" & Name & "'";
      end if;
      if Asked.Ask then
         declare
            Edge : constant Resolved.Edge := Pipeline.Edges (Asked.Edge);
         begin
            if not Edge.Ask then
               return "edge " & Number & " does not have Ask";
            elsif Asked.From /= Edge.From then
               return "edge " & Number & " starts at '"
                 & To_String (Edge.From) & "', not at '"
                 & To_String (Asked.From) & "'";
            elsif Asked.To /= Edge.To then
               return "edge " & Number & " leads to '" & To_String (Edge.To)
                 & "', not to '" & To_String (Asked.To) & "'";
            end if;
            return "";
         end;
      end if;
      declare
         Edge : constant Resolved.Edge := Pipeline.Edges (Asked.Edge);
         Next : constant Positive :=
           Routing.Extensions_Used
             (Edge, Asked.Edge, Run.Fired, Run.Extensions) + 1;
      begin
         if Edge.Ask then
            return "edge " & Number & " has Ask, so it has no extensions";
         elsif Asked.From /= Edge.From then
            return "edge " & Number & " starts at '" & To_String (Edge.From)
              & "', not at '" & To_String (Asked.From) & "'";
         elsif Asked.To /= Edge.To then
            return "edge " & Number & " leads to '" & To_String (Edge.To)
              & "', not to '" & To_String (Asked.To) & "'";
         elsif Asked.Extension > Edge.Max_Extensions then
            return "extension " & Image (Asked.Extension) & " of edge "
              & Number & " is over its limit of "
              & Image (Edge.Max_Extensions);
         elsif Asked.Extension /= Next then
            return "the next extension of edge " & Number & " is "
              & Image (Next) & ", not " & Image (Asked.Extension);
         elsif Asked.Max_Extensions /= Edge.Max_Extensions then
            return "edge " & Number & " has " & Image (Edge.Max_Extensions)
              & " extensions, not " & Image (Asked.Max_Extensions);
         end if;
         return "";
      end;
   end Question_Problem;

   function Answer_Question
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Yes      : Boolean) return States.State is
     (Answer_Question (Pipeline, Run, Yes, Before => Run));

   function Answer_Question
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Yes      : Boolean;
      Before   : States.State) return States.State
   is
      Name  : constant String := To_String (Run.Current_Step);
      Index : constant Natural := Index_Of (Pipeline, Name);
      Asked : constant Positive := Run.Asked.Edge;
   begin
      if Index = 0 then
         return Unknown_Step (Run);
      elsif not Leaves (Pipeline, Asked, Name) then
         return Failed_Run
           (Run, Failures.Execution_Error, Name,
            "the run asks about an edge that does not leave step '" & Name
            & "'");
      elsif Run.Asked.Ask and then not Yes then
         return Failed_Run
           (Run, Failures.Execution_Error, Name,
            "an Ask question is answered by taking the edge or with "
            & "instructions");
      elsif not Yes then
         return Routed
           (Pipeline, Run, Index, After => Asked, Unrouted => Before);
      end if;
      declare
         Next : States.State := Run;
      begin
         if Run.Asked.Ask then
            Take (Pipeline, Next, Asked);
            return Next;
         end if;
         Follow (Pipeline, Next, Asked);
         if Length (Pipeline.Edges (Asked).While_Decreasing) > 0 then
            Count_One (Next.Extensions, Asked);
         end if;
         return Next;
      end;
   end Answer_Question;

   function Instruct
     (Pipeline : Resolved.Pipeline; Run : States.State) return States.State
   is
      pragma Unreferenced (Pipeline);
      Instructed : States.State := Run;
   begin
      Instructed.Status := States.Running;
      Instructed.Asked := (others => <>);
      Instructed.Steps_Run :=
        (if Run.Steps_Run > 0 then Run.Steps_Run - 1 else 0);
      Instructed.Instructed := Run.Instructed + 1;
      return Instructed;
   end Instruct;

   function Catch
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Child    : String := "") return States.State
   is
      Index : constant Natural :=
        Index_Of (Pipeline, To_String (Run.Current_Step));
   begin
      if Run.Failure.Kind not in Failures.Execution_Error
                                 | Failures.Result_Contract_Failure
                                 | Failures.Repository_Changed
        or else Index = 0
        or else Pipeline.Steps (Index).Is_Handler
      then
         return Run;
      end if;
      declare
         Step    : constant Resolved.Step := Pipeline.Steps (Index);
         Handler : constant Unbounded_String :=
           (if Length (Step.On_Fail) > 0 then Step.On_Fail
            else Pipeline.On_Fail);
         Caught  : States.State := Run;
         None    : Failures.Failure;
      begin
         if Length (Handler) = 0
           or else Index_Of (Pipeline, To_String (Handler)) = 0
         then
            return Run;
         end if;
         Caught.Status := States.Running;
         Caught.Current_Step := Handler;
         Caught.Caught :=
           (Present => True,
            Failure => Run.Failure,
            Visit   => Run.Steps_Run + 1,
            Child   => To_Unbounded_String (Child));
         Caught.Steps_Run := Run.Steps_Run + 1;
         Caught.Failure := None;
         Caught.Asked := (others => <>);
         Caught.Last_Values.Clear;
         return Caught;
      end;
   end Catch;

   --  Run, caught by Catch when it failed; otherwise unchanged.
   function Caught_If_Failed
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Child    : String := "") return States.State is
     (if Run.Status = States.Failed then Catch (Pipeline, Run, Child)
      else Run);

   --  Before, marked failed for what Answer, a session of Step that gave no
   --  result, says went wrong.
   function Session_Failed
     (Before : States.State;
      Answer : Sessions.Session_Result;
      Step   : Resolved.Step) return States.State
   with Pre => not Answer.Succeeded
   is
      Cause : Failures.Failure := Answer.Failure;
   begin
      if Length (Cause.Step) = 0 then
         Cause.Step := Step.Name;
      end if;
      return Failed_Run (Before, Cause);
   end Session_Failed;

   function Continue_Step
     (Pipeline     : Resolved.Pipeline;
      Run          : States.State;
      Before       : States.State;
      Instructions : String;
      Attempt      : Positive;
      Settings     : Configs.Config;
      Runner       : in out Session_Runner.Runner'Class;
      Child        : Sessions.Child_Report := (Present => False);
      Children     : access Child_Runs.Child_Runner'Class := null)
      return States.State
   is
      pragma Unreferenced (Children);
      Instructed : constant States.State := Instruct (Pipeline, Run);
      Name       : constant String := To_String (Run.Current_Step);
      Index      : constant Natural := Index_Of (Pipeline, Name);
   begin
      if Index = 0 then
         return Unknown_Step (Run);
      elsif Over_Ceiling (Pipeline, Instructed, Settings) then
         declare
            Held : States.State := Before;
         begin
            Held.Instructed := Instructed.Instructed;
            return Ceiling_Reached (Held);
         end;
      end if;

      declare
         Step    : constant Resolved.Step := Pipeline.Steps (Index);
         Request : Sessions.Session_Request :=
           Sessions.Request_For
             (Step, Instructed, Settings, Attempt, Pipeline.Input);
      begin
         Request.Previous_Output := Before.Previous_Output;
         Request.Instructions :=
           Synapse.Core.Optional_Text.Of_Value
             (To_Unbounded_String (Instructions));
         Request.Last_Result := Run.Previous_Output;
         Request.Child := Child;
         declare
            Answer : constant Sessions.Session_Result :=
              Runner.Run_Session (Request);
         begin
            if not Answer.Succeeded then
               return Catch (Pipeline, Session_Failed (Before, Answer, Step));
            end if;
            declare
               Output   : constant Synapse.Core.JSON.Value :=
                 Envelopes.To_JSON (Answer.Result);
               Problems : constant Synapse.Core.Text_Lists.Vector :=
                 Step_Data.Result_Problems (Step, Output);
            begin
               if not Problems.Is_Empty then
                  return Catch
                    (Pipeline,
                     Failed_Run
                       (Before, Failures.Result_Contract_Failure, Name,
                        Step_Data.In_One_Line (Problems)));
               end if;
               declare
                  Finished : States.State := Instructed;
               begin
                  Finished.Previous_Output := Output;
                  Finished.Steps_Run := Instructed.Steps_Run + 1;
                  return Caught_If_Failed
                    (Pipeline,
                     Routed
                       (Pipeline, Finished, Index, After => 0,
                        Unrouted => Before));
               end;
            end;
         end;
      end;
   end Continue_Step;

   --  The data a pipeline step's child input is filled from: the data of
   --  the result the step is given, or the run's input for a first step.
   function Child_Data (Run : States.State) return Synapse.Core.JSON.Value is
     (if Synapse.Core.JSON.Kind_Of (Run.Previous_Output)
           = Synapse.Core.JSON.JSON_Null
      then Run.Initial_Input
      elsif Synapse.Core.JSON.Kind_Of (Run.Previous_Output)
              = Synapse.Core.JSON.JSON_Object
        and then Synapse.Core.JSON.Has_Member (Run.Previous_Output, "data")
      then Synapse.Core.JSON.Member_Value (Run.Previous_Output, "data")
      else Synapse.Core.JSON.Null_Value);

   --  The pipeline Step runs as its child run: the one it names, or the one
   --  its choice picks on the result the step is given. A first step has no
   --  such result, only its data, the run's input.
   function Child_Pipeline
     (Step : Resolved.Step; Run : States.State)
      return Choices.Pick_Results.Result
   is
     (if not Choices.Is_Given (Step.Choice)
      then Choices.Pick_Results.Success
             ((Pipeline => Step.Pipeline,
               Source   => Choices.No_Choice,
               Position => 0))
      elsif Synapse.Core.JSON.Kind_Of (Run.Previous_Output)
              = Synapse.Core.JSON.JSON_Null
      then Choices.Pick
             (Step.Choice,
              Synapse.Core.JSON.Make_Object
                ([(Key  => To_Unbounded_String ("data"),
                   Item => Run.Initial_Input)]))
      else Choices.Pick (Step.Choice, Run.Previous_Output));

   --  What a failed child run says about itself, for the step it failed.
   function Child_Failure_Message
     (Pipeline : String; Ended : Child_Runs.Child_Result) return String
   with Pre => Ended.Ending = Child_Runs.Child_Failed
   is
      Id      : constant String := To_String (Ended.Execution_Id);
      Step    : constant String := To_String (Ended.Failure.Step);
      Message : constant String := To_String (Ended.Failure.Message);
   begin
      if Id = "" then
         return "child run of " & Pipeline & " did not start: " & Message;
      end if;
      return "child run " & Id & " of " & Pipeline
        & (if Step = "" then " failed before its first step: "
           else " failed at step " & Step & ": ")
        & Failures.Name_Of (Ended.Failure.Kind) & ": " & Message;
   end Child_Failure_Message;

   function Execute_Step
     (Pipeline      : Resolved.Pipeline;
      Run           : States.State;
      Settings      : Configs.Config;
      Runner        : in out Session_Runner.Runner'Class;
      Children      : access Child_Runs.Child_Runner'Class := null;
      First_Attempt : Positive := 1;
      Reported      : Sessions.Child_Report := (Present => False))
      return States.State
   is
      Name  : constant String := To_String (Run.Current_Step);
      Index : constant Natural := Index_Of (Pipeline, Name);
   begin
      if Index = 0 then
         return Unknown_Step (Run);
      elsif Over_Ceiling (Pipeline, Run, Settings) then
         return Ceiling_Reached (Run);
      end if;

      declare
         Step    : constant Resolved.Step := Pipeline.Steps (Index);
         Answer  : Sessions.Session_Result;

         --  The last attempt the step may have.
         Last_Attempt : constant Positive := First_Attempt + Step.Retries;

         --  Whether the step first runs a pipeline as a child run.
         Runs_Child : constant Boolean := Resolved.Runs_Child (Step);

         --  The pipeline of that child run, the same for every attempt.
         Picked  : Choices.Picked;

         --  The child run that completed, kept for the session's retries.
         Kept    : Sessions.Child_Report := (Present => False);

         --  What was wrong with the previous attempt's answer, for the next.
         Refused : Synapse.Core.Text_Lists.Vector;

         --  Answer, now refused for Problems.
         procedure Refuse (Problems : Synapse.Core.Text_Lists.Vector) is
         begin
            Answer :=
              Sessions.Failed
                ((Kind    => Failures.Result_Contract_Failure,
                  Step    => Step.Name,
                  Message =>
                    To_Unbounded_String (Step_Data.In_One_Line (Problems)),
                  Reset   => Synapse.Core.Optional_Text.None),
                 Answer.Usage, Answer.Transcript);
            Refused := Problems;
         end Refuse;
      begin
         if Runs_Child then
            declare
               Choosing : constant Choices.Pick_Results.Result :=
                 Child_Pipeline (Step, Run);
            begin
               if not Choices.Pick_Results.Is_Success (Choosing) then
                  return Catch
                    (Pipeline,
                     Failed_Run
                       (Run, Failures.Execution_Error, Name,
                        To_String (Choices.Pick_Results.Error (Choosing))));
               end if;
               Picked := Choices.Pick_Results.Value (Choosing);
            end;
         end if;

         for Attempt in First_Attempt .. Last_Attempt loop
            declare
               --  The child run this attempt's session reports on.
               Report : Sessions.Child_Report := Kept;
            begin
               if Attempt = First_Attempt and then Reported.Present then
                  Report := Reported;
                  if Reported.Ended.Ending = Child_Runs.Child_Completed then
                     Kept := Reported;
                  end if;
               end if;
               if Runs_Child and then not Report.Present then
                  if Children = null then
                     return Catch
                       (Pipeline,
                        Failed_Run
                          (Run, Failures.Execution_Error, Name,
                           "this run cannot start a child run"));
                  end if;
                  declare
                     Ended : constant Child_Runs.Child_Result :=
                       Children.Run_Child
                         ((Pipeline  => Picked.Pipeline,
                           Step      => Step.Name,
                           Visit     => Run.Steps_Run + 1,
                           Attempt   => Attempt,
                           Data      => Child_Data (Run),
                           Picked_By => Picked.Source,
                           Position  => Picked.Position));
                  begin
                     case Ended.Ending is
                        when Child_Runs.Child_Completed =>
                           Kept := (Present => True, Ended => Ended);
                           Report := Kept;
                        when Child_Runs.Child_Failed =>
                           if Ended.Failure.Kind = Failures.Quota_Exhausted
                           then
                              return Failed_Run
                                (Run,
                                 (Kind    => Failures.Quota_Exhausted,
                                  Step    => Step.Name,
                                  Message =>
                                    To_Unbounded_String
                                      (Child_Failure_Message
                                         (To_String (Picked.Pipeline), Ended)),
                                  Reset   => Ended.Failure.Reset));
                           elsif Attempt < Last_Attempt then
                              --  The next attempt starts a new child run.
                              null;
                           elsif not Step.On_Fail_Continue then
                              return Catch
                                (Pipeline,
                                 Failed_Run
                                   (Run, Failures.Execution_Error, Name,
                                    Child_Failure_Message
                                      (To_String (Picked.Pipeline), Ended)),
                                 Child => To_String (Ended.Execution_Id));
                           else
                              Report := (Present => True, Ended => Ended);
                           end if;
                     end case;
                  end;
               end if;

               if not Runs_Child or else Report.Present then
                  declare
                     Request : Sessions.Session_Request :=
                       Sessions.Request_For
                         (Step, Run, Settings, Attempt, Pipeline.Input,
                          Refused);
                  begin
                     Request.Child := Report;
                     Answer := Runner.Run_Session (Request);
                  end;
                  Refused.Clear;
                  if Answer.Succeeded then
                     declare
                        Problems : constant Synapse.Core.Text_Lists.Vector :=
                          Step_Data.Result_Problems
                            (Step, Envelopes.To_JSON (Answer.Result));
                     begin
                        if not Problems.Is_Empty then
                           Refuse (Problems);
                        end if;
                     end;
                  end if;
                  exit when Answer.Succeeded
                    or else Answer.Failure.Kind in
                              Failures.Quota_Exhausted
                              | Failures.Repository_Changed
                              | Failures.Unanswered;
               end if;
            end;
         end loop;

         if not Answer.Succeeded then
            return Catch (Pipeline, Session_Failed (Run, Answer, Step));
         end if;

         return Caught_If_Failed
           (Pipeline,
            Advance (Pipeline, Run, Envelopes.To_JSON (Answer.Result)));
      end;
   end Execute_Step;

end Synapse.Pipeline.Engine;
