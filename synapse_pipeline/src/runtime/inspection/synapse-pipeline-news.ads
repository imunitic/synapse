with Ada.Strings.Unbounded;

with Synapse.Core.JSON;

--  What there is to report about a run to whoever watches it, worked out from
--  its record. It reads no file and asks no process: the caller brings what
--  the record holds, and whether the run's program is there.

package Synapse.Pipeline.News is

   --  Question and Edge are a run that waits for a person: for the answer to
   --  an agent's question, or to say whether an edge may be taken. Command is
   --  one whose step goes on, and that asks whether to wait longer for a
   --  command. Steps is one that has taken as many steps as it may, and asks
   --  whether it may take more. Paused is one that holds between two steps.
   --  Quota is one that waits for a used-up quota to reset, which needs
   --  nobody. Step_Finished is a step that ended with a result or whose
   --  failure a handler caught. Resumed is a pause that is over. Interrupted
   --  is a run whose program is gone although its record says it is running.
   type News_Kind is
     (Nothing, Question, Edge, Command, Steps, Paused, Quota, Step_Finished,
      Resumed, Completed, Failed, Interrupted);

   --  One thing to report about a run.
   type News is record
      Kind     : News_Kind := Nothing;
      Id       : Ada.Strings.Unbounded.Unbounded_String;
      Name     : Ada.Strings.Unbounded.Unbounded_String;

      --  The step that asks, waits for a quota, finished or failed, the one
      --  that comes next when the run asks for more steps, is paused or was
      --  resumed, or the one that was running when the run was interrupted.
      Step     : Ada.Strings.Unbounded.Unbounded_String;

      --  The question, also of a command or of more steps; the edge with the
      --  step's result; the outcome, and for a completed run the summary too;
      --  the time a wait for a quota ends, as Timestamps writes it; or the
      --  kind and message of the failure. Empty when paused, resumed or
      --  interrupted. It is as the run recorded it, control characters
      --  included.
      Text     : Ada.Strings.Unbounded.Unbounded_String;

      --  The last event of the run this report takes into account.
      Sequence : Natural := 0;

      --  Whether a person answers the run in its own terminal, so that no
      --  other command can.
      In_Terminal : Boolean := False;
   end record;

   --  The next thing to report about the run whose summary and event history
   --  are Summary and Events, after the event numbered After. Name is the
   --  run's own name, empty when it has none. Answered says whether there is
   --  a reply the run has not read yet, and Alive whether its program is
   --  there.
   --
   --  Finished steps and pauses that are over come first, one at a time and
   --  oldest first, then what the run is doing now. A question that was
   --  answered is not reported. A run that is over or interrupted is reported
   --  whatever After is, so that nobody waits for it in vain. When there is
   --  Nothing, Sequence is After.
   --
   --  A line of Events that is not a whole event, such as one still being
   --  written, is left out. A Summary that is not one of a run says nothing.
   --
   --  The caller finds out Alive before it reads Summary, and reads Summary
   --  before Events. Otherwise a run that ends in between looks interrupted.
   function Next
     (Summary  : Synapse.Core.JSON.Value;
      Events   : String;
      Answered : Boolean;
      Alive    : Boolean;
      After    : Natural := 0;
      Name     : String := "") return News;

end Synapse.Pipeline.News;
