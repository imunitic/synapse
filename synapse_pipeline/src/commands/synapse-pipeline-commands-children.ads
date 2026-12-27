with Ada.Strings.Unbounded;

with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Child_Runs;
with Synapse.Pipeline.Inspectors;
with Synapse.Pipeline.Prompts;
with Synapse.Pipeline.Recorders;
with Synapse.Pipeline.Selections;

--  The child runs of a real run. A pipeline step's child is a run of its
--  own: this program started again as
--
--    run <Name> --input <file> --id <id> --parent <id>/<step>/<visit>
--        --depth <level> [--interactive | --unattended [--wait-for-quota]]
--        [--harness h] [--model m] [--effort e]
--
--  in the parent's working directory, and waited for. The child's input is
--  checked here first, so an input it would refuse starts nothing, and is
--  kept in the parent's record as `<visit>-<step>-<attempt>-child-input.json`,
--  the file the child is given. The child is answered as its parent is: an
--  interactive parent starts the child on its own terminal, with
--  `--interactive`; any other parent runs it as a supervised process without
--  a time limit, since the child's steps have their own, with `--unattended`
--  when nobody answers the parent (and `--wait-for-quota` when the parent
--  waits for one all the same) and without either flag when the parent asks by
--  question, so the child can ask too. How the child ended is read from its
--  record's summary, not from what it printed, since an interactive child
--  prints to the terminal. The parent's record gets `child.started` and
--  `child.finished`. When the step chose the child's pipeline, the detail of
--  `child.started` ends in `case`: the position of the case that was true,
--  from 1, or "else".
--
--  A run that is continued in a pipeline step goes on with the child that
--  step had started, when it can. A child that has completed is taken with
--  its result, and only `child.finished` is recorded. One that can be
--  continued and whose pipeline has the same steps and edges is started as
--
--    run --continue <id>
--        [--interactive | --unattended [--wait-for-quota]]
--
--  and waited for like a new one; its `child.started` ends in
--  `"continued": true`. Any other is left as it is, and a new child starts.
--  When the step's session waited for an answer, its child has ended and the
--  session knows how, so none is started for it.

package Synapse.Pipeline.Commands.Children is

   --  The deepest a run can be nested: a run started from the command line
   --  or the app is level 1.
   Deepest : constant := 5;

   --  Gives a new execution id.
   type Id_Source is access function return String;

   --  The child runner of a run that records itself.
   type Runner
     (Env      : not null access constant Environment;
      Recorder : not null access Recorders.Recorder)
   is limited new Child_Runs.Child_Runner with record
      --  The parent's execution id.
      Id           : Ada.Strings.Unbounded.Unbounded_String;
      --  The parent's level.
      Depth        : Positive := 1;
      --  Who answers the parent, and so the child.
      Answering    : Prompts.Answer_Mode := Prompts.By_Question;
      --  Whether a child nobody answers waits for a used-up quota; any other
      --  child does so by itself.
      Wait_For_Quota : Boolean := False;
      Selection    : Selections.Selection := Selections.No_Selection;
      --  The folder the children work in; empty for the one this program is
      --  in.
      Directory    : Ada.Strings.Unbounded.Unbounded_String;
      --  The work directory the records are kept in; empty when there is
      --  none, and then no child can be run.
      Records_Root : Ada.Strings.Unbounded.Unbounded_String;
      --  The last child run that the visit a continued run goes on with had
      --  started. The first Run_Child goes on with it when it can; those
      --  after it start new ones.
      Unfinished   : Synapse.Core.Optional_Text.Option;
      --  How the last child ended, as the step's conversion session is given
      --  it.
      Last         : Child_Runs.Child_Result;
      --  How often an interactive child is looked at while it runs.
      Poll         : Duration := 1.0;
      --  Where a child's execution id comes from.
      New_Id       : Id_Source := Inspectors.New_Id'Access;
   end record;

   --  Makes the recorded child run Id the last child, for a continued run
   --  whose step has finished, or whose session was told of the child and
   --  waits for an answer.
   procedure Recall (R : in out Runner; Id : String);

   --  Runs the step's child as this program, waits for it and returns how it
   --  ended, as the package comment describes.
   overriding
   function Run_Child
     (R : in out Runner; Request : Child_Runs.Child_Request)
      return Child_Runs.Child_Result;

end Synapse.Pipeline.Commands.Children;
