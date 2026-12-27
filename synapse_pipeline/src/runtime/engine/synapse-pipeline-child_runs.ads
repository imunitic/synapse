with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Pipeline.Choices;
with Synapse.Pipeline.Failures;

--  The port a pipeline step runs its child run through: a step with
--  `Pipeline` first runs the pipeline it names, or the one its choice picks,
--  as a run of its own and waits for it to end. The engine knows nothing of
--  processes; the runner that starts `synapse-pipeline run` lives with the
--  commands.

package Synapse.Pipeline.Child_Runs is

   --  What a pipeline step's child run is started with.
   type Child_Request is record
      Pipeline : Ada.Strings.Unbounded.Unbounded_String;  --  the child's
      Step     : Ada.Strings.Unbounded.Unbounded_String;  --  the parent's step
      Visit    : Positive := 1;
      Attempt  : Positive := 1;
      --  The data the child's input is filled from: the data of the result
      --  the step is given, or the run's input for a first step.
      Data     : Synapse.Core.JSON.Value := Synapse.Core.JSON.Null_Value;
      --  How Pipeline was decided, and the case's position from 1 when a
      --  case was true.
      Picked_By : Choices.Pick_Source := Choices.No_Choice;
      Position  : Natural := 0;
   end record;

   --  Whether the child run completed.
   type Child_Ending is (Child_Completed, Child_Failed);

   --  How a child run ended. Execution_Id is empty when no child run was
   --  started, as for one that would be nested too deep or whose input was
   --  refused. A failure's Step is the child's step it failed at, empty when
   --  it failed before any step.
   type Child_Result (Ending : Child_Ending := Child_Failed) is record
      Pipeline     : Ada.Strings.Unbounded.Unbounded_String;
      Execution_Id : Ada.Strings.Unbounded.Unbounded_String;
      case Ending is
         when Child_Completed => Output  : Synapse.Core.JSON.Value;
         when Child_Failed    => Failure : Failures.Failure;
      end case;
   end record;

   --  Runs child runs for pipeline steps.
   type Child_Runner is limited interface;

   --  Runs one child run to its end and says how it ended. Never raises.
   function Run_Child
     (R : in out Child_Runner; Request : Child_Request) return Child_Result
   is abstract;

end Synapse.Pipeline.Child_Runs;
