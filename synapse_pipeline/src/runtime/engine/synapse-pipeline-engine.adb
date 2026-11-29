with Ada.Strings.Unbounded;

with Synapse.Core.Optional_Text;
with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Envelopes;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Outcomes;
with Synapse.Pipeline.Routing;
with Synapse.Pipeline.Sessions;
with Synapse.Pipeline.Step_Data;
with Synapse.Pipeline.Syntax;

package body Synapse.Pipeline.Engine is

   use Ada.Strings.Unbounded;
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

   --  The steps the ceiling counts; none when more are uncounted than run,
   --  which a step about to run for the first time can make so.
   function Counted (Run : States.State) return Natural is
     (if Run.Steps_Run > Run.Uncounted_Steps
      then Run.Steps_Run - Run.Uncounted_Steps else 0);

   function Over_Ceiling
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Settings : Configs.Config) return Boolean is
     (Counted (Run) >= Configs.Ceiling_Of (Settings, Pipeline));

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

   --  The outcome a step's result holds, empty when it has none.
   function Outcome_Of (Output : Synapse.Core.JSON.Value) return String is
     (if Synapse.Core.JSON.Has_Member (Output, "outcome")
        and then Synapse.Core.JSON.Kind_Of
                   (Synapse.Core.JSON.Member_Value (Output, "outcome")) =
                 Synapse.Core.JSON.JSON_String
      then Synapse.Core.JSON.As_String
             (Synapse.Core.JSON.Member_Value (Output, "outcome"))
      else "");

   --  Problems, one after the other, separated by "; ".
   function Joined (Problems : Synapse.Core.Text_Lists.Vector) return String
   is
      Text : Unbounded_String;
   begin
      for Problem of Problems loop
         if Length (Text) > 0 then
            Append (Text, "; ");
         end if;
         Append (Text, Problem);
      end loop;
      return To_String (Text);
   end Joined;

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
         Broken : constant Synapse.Core.Optional_Text.Option :=
           Outcomes.Violation
             (Pipeline.Steps (Index).Outcomes, Outcome_Of (Output));
      begin
         if Broken.Found then
            return Failed_Run
              (Run, Failures.Result_Contract_Failure, Name,
               To_String (Broken.Value));
         end if;
      end;
      declare
         Problems : constant Synapse.Core.Text_Lists.Vector :=
           Step_Data.Problems (Pipeline.Steps (Index), Output);
         Route    : constant Routing.Route_Results.Result :=
           Routing.Route_After
             (Pipeline.Edges, Run.Fired, Run.Last_Values, Name, Output);
         Next     : States.State := Run;
      begin
         if not Problems.Is_Empty then
            return Failed_Run
              (Run, Failures.Result_Contract_Failure, Name, Joined (Problems));
         elsif not Routing.Route_Results.Is_Success (Route) then
            return Failed_Run
              (Run, Failures.Execution_Error, Name,
               To_String (Routing.Route_Results.Error (Route)));
         end if;

         Next.Previous_Output := Output;
         Next.Steps_Run := Run.Steps_Run + 1;
         if Routing.Route_Results.Value (Route).Fires then
            declare
               Taken : constant Positive :=
                 Routing.Route_Results.Value (Route).Edge;
            begin
               while Next.Fired.Last_Index < Taken loop
                  Next.Fired.Append (0);
               end loop;
               Next.Fired.Replace_Element (Taken, Next.Fired (Taken) + 1);
               if Length (Pipeline.Edges (Taken).While_Decreasing) > 0 then
                  while Next.Last_Values.Last_Index < Taken loop
                     Next.Last_Values.Append
                       (Routing.Compared'(Found => False));
                  end loop;
                  Next.Last_Values.Replace_Element
                    (Taken,
                     Routing.Value_Of
                       (Output,
                        To_String (Pipeline.Edges (Taken).While_Decreasing)));
                  Next.Uncounted_Steps := Run.Uncounted_Steps + 1;
               end if;
               if To_String (Pipeline.Edges (Taken).To) = Syntax.End_Name then
                  Next.Status := States.Completed;
                  Next.Current_Step := Null_Unbounded_String;
               else
                  Next.Current_Step := Pipeline.Edges (Taken).To;
               end if;
            end;
         elsif Index < Pipeline.Steps.Last_Index then
            Next.Current_Step := Pipeline.Steps (Index + 1).Name;
         else
            Next.Status := States.Completed;
            Next.Current_Step := Null_Unbounded_String;
         end if;
         --  A step reached from another compares afresh.
         if Next.Current_Step /= Run.Current_Step then
            Next.Last_Values.Clear;
         end if;
         return Next;
      end;
   end Advance;

   function Execute_Step
     (Pipeline : Resolved.Pipeline;
      Run      : States.State;
      Settings : Configs.Config;
      Runner   : in out Session_Runner.Runner'Class) return States.State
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

         --  What was wrong with the previous attempt's answer, for the next.
         Refused : Synapse.Core.Text_Lists.Vector;

         --  Answer, now refused for Problems.
         procedure Refuse (Problems : Synapse.Core.Text_Lists.Vector) is
         begin
            Answer :=
              Sessions.Failed
                ((Kind    => Failures.Result_Contract_Failure,
                  Step    => Step.Name,
                  Message => To_Unbounded_String (Joined (Problems)),
                  Reset   => Synapse.Core.Optional_Text.None),
                 Answer.Usage, Answer.Transcript);
            Refused := Problems;
         end Refuse;
      begin
         for Attempt in 1 .. Step.Retries + 1 loop
            Answer :=
              Runner.Run_Session
                (Sessions.Request_For
                   (Step, Run, Settings, Attempt, Pipeline.Input,
                    Refused));
            Refused.Clear;
            if Answer.Succeeded then
               declare
                  Broken : constant Synapse.Core.Optional_Text.Option :=
                    Outcomes.Violation
                      (Step.Outcomes, To_String (Answer.Result.Outcome));
               begin
                  if Broken.Found then
                     Refuse (Synapse.Core.Text_Lists.Vectors.To_Vector
                               (Broken.Value, 1));
                  else
                     Refuse_Data :
                     declare
                        Problems : constant Synapse.Core.Text_Lists.Vector :=
                          Step_Data.Problems
                            (Step, Envelopes.To_JSON (Answer.Result));
                     begin
                        if not Problems.Is_Empty then
                           Refuse (Problems);
                        end if;
                     end Refuse_Data;
                  end if;
               end;
            end if;
            exit when Answer.Succeeded
              or else Answer.Failure.Kind = Failures.Quota_Exhausted;
         end loop;

         if not Answer.Succeeded then
            declare
               Cause : Failures.Failure := Answer.Failure;
            begin
               if Length (Cause.Step) = 0 then
                  Cause.Step := Step.Name;
               end if;
               return Failed_Run (Run, Cause);
            end;
         end if;

         return Advance (Pipeline, Run, Envelopes.To_JSON (Answer.Result));
      end;
   end Execute_Step;

end Synapse.Pipeline.Engine;
