with Ada.Strings.Fixed;

with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Json_Lines;

package body Synapse.Pipeline.Continuations is

   use Ada.Strings.Unbounded;
   use Synapse.Pipeline.Json_Lines;
   use type Synapse.Core.JSON.Kind;
   use type States.Run_Status;
   use type Waits.Wait_Kind;

   package Optional_Text renames Synapse.Core.Optional_Text;
   package Text_Lists renames Synapse.Core.Text_Lists;

   function Image (Item : Natural) return String is
     (Ada.Strings.Fixed.Trim (Natural'Image (Item), Ada.Strings.Left));

   --  The member Key of Item as a number from 1, or 0 when it is none.
   function Number_Member (Item : JSON.Value; Key : String) return Natural is
      Given : constant JSON.Value := Object_Member (Item, Key);
   begin
      return
        (if JSON.Kind_Of (Given) = JSON.JSON_Integer
           and then JSON.As_Integer (Given)
                      in 1 .. Long_Long_Integer (Positive'Last)
         then Natural (JSON.As_Integer (Given)) else 0);
   end Number_Member;

   --  The member Key of Item when it is text that says something.
   function Said (Item : JSON.Value; Key : String) return Optional_Text.Option
   is
     (if Text_Member (Item, Key) = "" then Optional_Text.None
      else Optional_Text.Of_Value
             (To_Unbounded_String (Text_Member (Item, Key))));

   --  The selection as a summary gives it, no choice when it has none.
   function Selection_Of
     (Given : JSON.Value) return Selections.Selection_Results.Result
   is
      Harness : constant Harnesses.Kind_Options.Option :=
        Harnesses.Find (Text_Member (Given, "harness"));
   begin
      if JSON.Kind_Of (Given) = JSON.JSON_Null then
         return Selections.Selection_Results.Success
           (Selections.No_Selection);
      elsif not Harness.Found then
         return Selections.Selection_Results.Failure
           (To_Unbounded_String
              ("'" & Text_Member (Given, "harness") & "' is not a harness"));
      end if;
      return Selections.Make
        (Harness, Said (Given, "model"), Said (Given, "effort"));
   end Selection_Of;

   --  The parent as a summary gives it.
   function Parent_Of (Given : JSON.Value) return Inspection.Parent_Link is
     (Execution => To_Unbounded_String (Text_Member (Given, "execution")),
      Step      => To_Unbounded_String (Text_Member (Given, "step")),
      Visit     => Number_Member (Given, "visit"));

   --  Puts into Into what Events say of the run, and of its visit Visit.
   procedure Read_Events
     (Events : String; Visit : Positive; Into : in out Continuation)
   is
      --  The attempt Into.Visit_Snapshot is of, 0 before the first.
      Snapshot_Of : Natural := 0;

      procedure Read_Event (Event : JSON.Value) is
         Kind     : constant String := Text_Member (Event, "kind");
         Detail   : constant JSON.Value := Object_Member (Event, "detail");
         Sequence : constant Natural := Number_Member (Event, "sequence");
      begin
         if Sequence = 0 then
            return;
         end if;
         Into.Last_Event := Natural'Max (Into.Last_Event, Sequence);
         if Kind = "session.started" and then not Into.First_Snapshot.Found
         then
            Into.First_Snapshot := Said (Detail, "before");
         end if;
         if Kind in "session.started" | "child.started"
           and then Number_Member (Detail, "visit") = Visit
         then
            Into.Attempts :=
              Natural'Max (Into.Attempts, Number_Member (Detail, "attempt"));
            if Kind = "child.started" then
               Into.Child := Said (Detail, "child");
            elsif Number_Member (Detail, "attempt") > Snapshot_Of then
               Snapshot_Of := Number_Member (Detail, "attempt");
               Into.Visit_Snapshot := Said (Detail, "before");
            end if;
         end if;
      end Read_Event;
   begin
      For_Each_Line (Events, Read_Event'Access);
   end Read_Events;

   --  The wait Waiting holds, when it is for what Run waits for, an edge when
   --  it is Asking and else an agent's question, in the visit Visit of its
   --  step and the attempt Attempt, and has a session.
   function Pending_Of
     (Waiting : Optional_Text.Option;
      Run     : States.State;
      Visit   : Positive;
      Attempt : Natural) return Waits.Wait_Options.Option is
   begin
      if not Waiting.Found then
         return Waits.Wait_Options.None;
      end if;
      declare
         Parsed : constant JSON.Parse_Result :=
           JSON.Parse (To_String (Waiting.Value));
         Given  : constant Waits.Wait_Results.Result :=
           Waits.From_JSON
             (if Parsed.Ok then Parsed.Item else JSON.Null_Value);
      begin
         if not Waits.Wait_Results.Is_Success (Given) then
            return Waits.Wait_Options.None;
         end if;
         declare
            Wait : constant Waits.Wait := Waits.Wait_Results.Value (Given);
         begin
            return
              (if Wait.Kind = (if Run.Status = States.Asking then Waits.Edge
                               else Waits.Question)
                 and then Wait.Step = Run.Current_Step
                 and then Wait.Visit = Visit
                 and then Wait.Attempt = Attempt
                 and then Wait.Session.Found
               then Waits.Wait_Options.Of_Value (Wait)
               else Waits.Wait_Options.None);
         end;
      end;
   end Pending_Of;

   function Read
     (Summary : JSON.Value;
      Events  : String;
      Waiting : Optional_Text.Option;
      Held    : Boolean) return Continuation_Results.Result
   is
      Id        : constant String := Text_Member (Summary, "id");
      Status    : constant String := Text_Member (Summary, "status");
      State     : constant JSON.Value := Object_Member (Summary, "state");
      Asked     : constant JSON.Value := Object_Member (Summary, "asked");
      Directory : constant String := Text_Member (Summary, "directory");

      function Refused (Why : String) return Continuation_Results.Result is
        (Continuation_Results.Failure (To_Unbounded_String (Id & " " & Why)));

      function Without (What : String) return Continuation_Results.Result is
        (Refused ("cannot be continued: its record has " & What));

      Chosen : constant Selections.Selection_Results.Result :=
        Selection_Of (Object_Member (Summary, "selection"));
   begin
      if Status = "completed" then
         return Refused ("has completed");
      elsif Held then
         return Refused ("is still running");
      elsif JSON.Kind_Of (State) /= JSON.JSON_Object then
         return Without ("no state");
      elsif not JSON.Has_Member (State, "initial_input") then
         return Without ("no input");
      elsif Directory = "" then
         return Without ("no folder");
      elsif not Selections.Selection_Results.Is_Success (Chosen) then
         return Without
           ("a selection that cannot be used: "
            & To_String (Selections.Selection_Results.Error (Chosen)));
      end if;

      declare
         Parsed : constant States.State_Results.Result :=
           States.From_JSON (State);
         Result : Continuation;
      begin
         if not States.State_Results.Is_Success (Parsed) then
            return Without
              ("a state that cannot be read: "
               & To_String (States.State_Results.Error (Parsed)));
         end if;
         Result.Run := States.State_Results.Value (Parsed);
         if Result.Run.Status = States.Completed then
            return Refused ("has completed");
         end if;

         if Result.Run.Status = States.Asking
           or else JSON.Kind_Of (Asked) /= JSON.JSON_Null
         then
            declare
               Question : constant States.State_Results.Result :=
                 States.From_JSON (Object_Member (Asked, "state"));
               Before   : constant States.State_Results.Result :=
                 States.From_JSON (Object_Member (Asked, "before"));
            begin
               if not States.State_Results.Is_Success (Question)
                 or else not States.State_Results.Is_Success (Before)
                 or else States.State_Results.Value (Question).Status
                           /= States.Asking
               then
                  return Without
                    ("no state before the step "
                     & To_String (Result.Run.Current_Step));
               end if;
               Result.Run := States.State_Results.Value (Question);
               Result.Before := States.State_Results.Value (Before);
            end;
         else
            Result.Run.Status := States.Running;
            Result.Run.Failure := (others => <>);
         end if;

         Result.Id := To_Unbounded_String (Id);
         Result.Pipeline := Result.Run.Pipeline;
         Result.Directory := To_Unbounded_String (Directory);
         Result.Started :=
           To_Unbounded_String (Text_Member (Summary, "started"));
         Result.Selection := Selections.Selection_Results.Value (Chosen);
         Result.Parent := Parent_Of (Object_Member (Summary, "parent"));

         declare
            Asking : constant Boolean := Result.Run.Status = States.Asking;
            Visit  : constant Positive :=
              (if Asking then Result.Before.Steps_Run
               else Result.Run.Steps_Run) + 1;
         begin
            Read_Events (Events, Visit, Result);
            Result.Pending :=
              Pending_Of (Waiting, Result.Run, Visit, Result.Attempts);
         end;
         return Continuation_Results.Success (Result);
      end;
   end Read;

   --  An edge as a difference names it, with what a state depends on.
   function Edge_Text (From, To, While_Decreasing : String) return String is
     (From & " -> " & To
      & (if While_Decreasing = "" then ""
         else " with While_Decreasing " & While_Decreasing));

   --  Adds to Into a line for each position at which Old and Current differ,
   --  each a What.
   procedure Compare
     (What         : String;
      Old, Current : Text_Lists.Vector;
      Into         : in out Text_Lists.Vector)
   is
      Both : constant Natural :=
        Natural'Min (Natural (Old.Length), Natural (Current.Length));

      procedure Add (Position : Positive; Text : String) is
      begin
         Into.Append
           (To_Unbounded_String (What & " " & Image (Position) & " " & Text));
      end Add;
   begin
      for I in 1 .. Both loop
         if Old (I) /= Current (I) then
            Add
              (I,
               "was " & To_String (Old (I)) & " and is now "
               & To_String (Current (I)));
         end if;
      end loop;
      for I in Both + 1 .. Natural (Old.Length) loop
         Add (I, "was " & To_String (Old (I)) & " and is now gone");
      end loop;
      for I in Both + 1 .. Natural (Current.Length) loop
         Add (I, "is new: " & To_String (Current (I)));
      end loop;
   end Compare;

   function Differences
     (Recorded : JSON.Value;
      Now      : Resolved.Pipeline) return Text_Lists.Vector
   is
      Steps  : constant JSON.Value := Object_Member (Recorded, "steps");
      Edges  : constant JSON.Value := Object_Member (Recorded, "edges");
      Result : Text_Lists.Vector;

      Old_Steps, Old_Edges, New_Steps, New_Edges : Text_Lists.Vector;
   begin
      if JSON.Kind_Of (Steps) /= JSON.JSON_Array
        or else JSON.Kind_Of (Edges) /= JSON.JSON_Array
      then
         Result.Append
           (To_Unbounded_String
              ("the record does not say which steps and edges the pipeline "
               & "had"));
         return Result;
      end if;

      for I in 1 .. JSON.Length (Steps) loop
         Old_Steps.Append
           (To_Unbounded_String
              (Text_Member (JSON.Element (Steps, I), "name")));
      end loop;
      for Step of Now.Steps loop
         New_Steps.Append (Step.Name);
      end loop;
      for I in 1 .. JSON.Length (Edges) loop
         declare
            Edge : constant JSON.Value := JSON.Element (Edges, I);
         begin
            Old_Edges.Append
              (To_Unbounded_String
                 (Edge_Text
                    (Text_Member (Edge, "from"), Text_Member (Edge, "to"),
                     Text_Member (Edge, "while_decreasing"))));
         end;
      end loop;
      for Edge of Now.Edges loop
         New_Edges.Append
           (To_Unbounded_String
              (Edge_Text
                 (To_String (Edge.From), To_String (Edge.To),
                  To_String (Edge.While_Decreasing))));
      end loop;

      Compare ("step", Old_Steps, New_Steps, Result);
      Compare ("edge", Old_Edges, New_Edges, Result);
      return Result;
   end Differences;

end Synapse.Pipeline.Continuations;
