with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Resolved;

package body Synapse.Pipeline.Contexts.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Synapse.Core.JSON.Value;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function Initial_State return States.State is
      Pipeline : Resolved.Pipeline;
   begin
      Pipeline.Name := To_Unbounded_String ("P");
      Pipeline.Steps.Append
        (Resolved.Step'
           (Name => To_Unbounded_String ("A"), Harness => Harnesses.Claude,
            others => <>));
      return States.Initial (Pipeline, Synapse.Core.JSON.Null_Value);
   end Initial_State;

   procedure A_Context_Holds_The_Run_It_Was_Started_With
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : Execution_Context;
   begin
      Context.Start
        ("exec-7", Synapse.Core.JSON.Null_Value, Initial_State);
      declare
         Seen : constant Inspection.Snapshot := Context.Current;
      begin
         Assert
           (To_String (Seen.Execution_Id) = "exec-7"
            and then To_String (Seen.Run.Current_Step) = "A"
            and then Seen.Events.Is_Empty,
            "its identity, where it is, and nothing yet happened");
      end;
   end A_Context_Holds_The_Run_It_Was_Started_With;

   procedure A_Context_Holds_The_Parent_It_Was_Started_With
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : Execution_Context;
   begin
      Context.Start
        ("exec-7", Synapse.Core.JSON.Null_Value, Initial_State,
         (Execution => To_Unbounded_String ("exec-0"),
          Step      => To_Unbounded_String ("Build"),
          Visit     => 2));
      declare
         Seen : constant Inspection.Snapshot := Context.Current;
      begin
         Assert
           (To_String (Seen.Parent.Execution) = "exec-0"
            and then To_String (Seen.Parent.Step) = "Build"
            and then Seen.Parent.Visit = 2,
            "the parent's run, step and visit");
      end;
   end A_Context_Holds_The_Parent_It_Was_Started_With;

   procedure A_Published_State_Replaces_The_Last (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : Execution_Context;
      Later   : States.State := Initial_State;
   begin
      Context.Start
        ("exec-1", Synapse.Core.JSON.Null_Value, Initial_State);
      declare
         Before : constant Inspection.Snapshot := Context.Current;
      begin
         Later.Steps_Run := 5;
         Context.Publish (Later);
         Assert (Context.Current.Run.Steps_Run = 5, "the new state is seen");
         Assert
           (Before.Run.Steps_Run = 0,
            "a snapshot taken earlier does not change");
      end;
   end A_Published_State_Replaces_The_Last;

   procedure Events_Are_Numbered_And_The_Oldest_Forgotten
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : Execution_Context;
   begin
      Context.Start
        ("exec-1", Synapse.Core.JSON.Null_Value, Initial_State);
      Context.Record_Event
        ("run.started", "A", Synapse.Core.JSON.Null_Value);
      Context.Record_Event
        ("step.started", "A", Synapse.Core.JSON.Null_Value);
      declare
         --  Taken once: a vector inside a function result is indexed only
         --  while the result is still there.
         Seen : constant Inspection.Snapshot := Context.Current;
      begin
         Assert
           (Seen.Events (1).Sequence = 1 and then Seen.Events (2).Sequence = 2
            and then To_String (Seen.Events (2).Kind) = "step.started",
            "numbered in order from 1");
      end;
      for N in 3 .. 250 loop
         Context.Record_Event
           ("step.started", "A", Synapse.Core.JSON.Null_Value);
      end loop;
      declare
         Seen : constant Inspection.Snapshot := Context.Current;
      begin
         Assert
           (Natural (Seen.Events.Length) = Inspection.Max_Events,
            "no more than the most kept");
         Assert
           (Seen.Events.First_Element.Sequence = 51
            and then Seen.Events.Last_Element.Sequence = 250,
            "the oldest are the ones forgotten, and numbers go on");
      end;
      Context.Start
        ("exec-2", Synapse.Core.JSON.Null_Value, Initial_State);
      Assert
        (Context.Current.Events.Is_Empty,
         "starting again clears them");
   end Events_Are_Numbered_And_The_Oldest_Forgotten;

   procedure Events_Go_On_From_The_First_Number_Given
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : Execution_Context;
   begin
      Context.Start
        ("exec-1", Synapse.Core.JSON.Null_Value, Initial_State,
         First_Event => 41);
      Context.Record_Event
        ("run.continued", "A", Synapse.Core.JSON.Null_Value);
      Context.Record_Event
        ("step.started", "A", Synapse.Core.JSON.Null_Value);
      declare
         Seen : constant Inspection.Snapshot := Context.Current;
      begin
         Assert
           (Seen.Events (1).Sequence = 41
            and then Seen.Events (2).Sequence = 42,
            "the first event has the number given, and the next follow");
      end;
   end Events_Go_On_From_The_First_Number_Given;

   procedure The_Description_Given_At_Start_Stays (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context : Execution_Context;
      Given   : constant Synapse.Core.JSON.Value :=
        Synapse.Core.JSON.Make_String ("P as described");
      Later   : States.State := Initial_State;
   begin
      Context.Start ("exec-1", Given, Initial_State);
      Later.Steps_Run := 3;
      Context.Publish (Later);
      Context.Record_Event
        ("step.started", "A", Synapse.Core.JSON.Null_Value);
      Assert
        (Context.Current.Description = Given,
         "published states and events leave it as given");
   end The_Description_Given_At_Start_Stays;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Contexts");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Context_Holds_The_Run_It_Was_Started_With'Access,
         "A context holds the run it was started with");
      Register_Routine
        (T, A_Context_Holds_The_Parent_It_Was_Started_With'Access,
         "A context holds the parent it was started with");
      Register_Routine
        (T, A_Published_State_Replaces_The_Last'Access,
         "A published state replaces the last");
      Register_Routine
        (T, Events_Are_Numbered_And_The_Oldest_Forgotten'Access,
         "Events are numbered and the oldest forgotten");
      Register_Routine
        (T, Events_Go_On_From_The_First_Number_Given'Access,
         "Events go on from the first number given");
      Register_Routine
        (T, The_Description_Given_At_Start_Stays'Access,
         "The description given at start stays");
   end Register_Tests;

end Synapse.Pipeline.Contexts.Tests;
