with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Contexts;
with Synapse.Pipeline.Inspection;
with Synapse.Pipeline.Prompts;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Selections;
with Synapse.Pipeline.States;
with Synapse.Ports.Clock;

--  What happens in a run, kept for whoever looks later. Every change the run
--  makes to the execution context goes through here, which passes it on to
--  the context and to the execution's record in the registry, so the pipeline
--  itself does not know there is a registry.
--
--  The record also keeps the description of the pipeline the run began with
--  and the definition files it was made from, beside the summary, as
--  `description.json` and `definitions/`.
--
--  The record is best effort: a write the registry cannot make is left out,
--  and the context, which answers the socket, is changed all the same.
--
--  The summary, `execution.json`:
--
--    {"format": "synapse-pipeline-execution/v1", "id": "exec-...",
--     "pipeline": "Name", "directory": "/where/the/steps/worked",
--     "started": timestamp, "ended": null | timestamp,
--     "status": "running" | "completed" | "failed",
--     "current_step": null | "Name", "state": the run's state,
--     "interactive": whether a person can answer in the run's terminal}
--
--  with one more member, "attention", while a run a person can answer goes
--  on, in its terminal or by a question, and while any run is held or waits
--  for a used-up quota (see Inspection), and with "command", as the brief has
--  it, while a call of the agent is open in a session without a terminal. A
--  run that is asking is "running" here, at the step that has just finished,
--  while its "state" says "asking". "directory" is there when the run was told
--  where its steps work, which is what the patches of its record are the
--  changes of. "selection" is there when the run's harness, model and effort
--  were chosen for it:
--
--    "selection": {"harness": "Codex", "model": "m", "effort": "high"}
--
--  with "model" and "effort" left out where none was chosen. After
--  "interactive" come "pid", the process id of the program that runs the
--  run, when it is known, and "parent" when another run started this one:
--
--    "pid": 4321,
--    "parent": {"execution": "exec-...", "step": "Name", "visit": 2}
--
--  While a run asks, its "state" does not say what the step was run from,
--  which is needed to ask again. "asked" has both, and stays when the run
--  fails because nobody answered:
--
--    "asked": {"state": the asking state, "before": the state before the step}
--
--  and each line of `events.jsonl` is one event as the socket gives it.

package Synapse.Pipeline.Recorders is

   Format : constant String := "synapse-pipeline-execution/v1";

   --  What a run asks, or asked when it failed unanswered, if anything.
   type Open_Question (Present : Boolean := False) is record
      case Present is
         when True =>
            --  The run while it asks.
            State  : States.State;

            --  The state its step was run from.
            Before : States.State;
         when False =>
            null;
      end case;
   end record;

   --  Passes what happens in one run to its context and its record.
   type Recorder
     (Context : not null access Contexts.Execution_Context;
      Store   : not null access Registry_Store.Store'Class;
      Clock   : not null access Synapse.Ports.Clock.Clock'Class)
   is tagged limited private;

   --  Begins the record of the run Id, whose directory the registry holds
   --  when Registered, and the context. Answering is who can answer the run:
   --  the summary says "interactive" only for In_Terminal, and a run a person
   --  can answer (In_Terminal or By_Question) starts with its attention
   --  running. Parent is the run that started this one, if one did, and Pid
   --  the process id of the program running it, 0 when not known.
   procedure Start
     (R           : in out Recorder;
      Id          : String;
      Registered  : Boolean;
      Description : Synapse.Core.JSON.Value;
      Initial     : States.State;
      Directory   : String := "";
      Answering   : Prompts.Answer_Mode := Prompts.Nobody;
      Selection   : Selections.Selection := Selections.No_Selection;
      Parent      : Inspection.Parent_Link := (others => <>);
      Pid         : Natural := 0);

   --  Goes on with the record of the run Id, which the registry holds, and
   --  begins the context, in place of Start. Run is the state it goes on
   --  from, Asked what it asks when that is Asking, Started when the run
   --  first began and Last_Event the number of its last recorded event. The
   --  summary says it is running again, with no end and the process id Pid,
   --  and Description replaces the one it had. The events go on after
   --  Last_Event with `run.continued`, whose detail says what came before:
   --  Failure, why the run failed, or that it was interrupted when there is
   --  none.
   --
   --    {"after": "interrupted" | "failed", "failure": null | text}
   --
   --  The rest is as for Start.
   procedure Continue
     (R           : in out Recorder;
      Id          : String;
      Description : Synapse.Core.JSON.Value;
      Run         : States.State;
      Started     : String;
      Last_Event  : Natural;
      Failure     : Synapse.Core.Optional_Text.Option;
      Asked       : Open_Question := (Present => False);
      Directory   : String := "";
      Answering   : Prompts.Answer_Mode := Prompts.Nobody;
      Selection   : Selections.Selection := Selections.No_Selection;
      Parent      : Inspection.Parent_Link := (others => <>);
      Pid         : Natural := 0)
   with Pre => not States.Is_Terminal (Run);

   --  Keeps the definition file Path of the run, as the store lays them out.
   --  Written when the run is recorded and left out when it is not.
   procedure Record_Definition (R : in out Recorder; Path, Content : String);

   --  Keeps Content, the changes a session made as `git diff` prints them, as
   --  the patch called Name. Written when the run is recorded and left out
   --  when it is not.
   procedure Record_Patch (R : in out Recorder; Name, Content : String);

   --  Keeps Content, the result a step visit reported, as the output called
   --  Name. Written when the run is recorded and left out when it is not.
   procedure Record_Output (R : in out Recorder; Name, Content : String);

   --  The run has a new state. Asked is what it asks in that state, or what
   --  nobody answered when it failed for that; the summary has it until the
   --  next state is published.
   procedure Publish
     (R     : in out Recorder;
      Item  : States.State;
      Asked : Open_Question := (Present => False));

   --  Something happened in the run.
   procedure Record_Event
     (R      : in out Recorder;
      Kind   : String;
      Step   : String;
      Detail : Synapse.Core.JSON.Value);

   --  The run is waiting for a person (Waiting, with what the person is told
   --  as Reason) or works (Running). Says so in the context and in the
   --  summary and, when it is a session that begins or ends waiting, in a
   --  `session.waiting` or `session.resumed` event. Kind is what a run
   --  without a terminal waits for, None otherwise; the `session.waiting`
   --  event's detail has it as "kind" when it is not None. In_Session is
   --  False for a wait with no session open.
   procedure Attend
     (R          : in out Recorder;
      Step       : String;
      State      : Inspection.Attention_State;
      Reason     : String := "";
      In_Session : Boolean := True;
      Kind       : Inspection.Wait_Kind := Inspection.None);

   --  Item is the call of the agent that is open in the run's session, or none
   --  is when it is empty. The context and the summary say so.
   procedure Follow_Command
     (R : in out Recorder; Item : Inspection.Running_Command);

   --  The run holds before Step, the step that comes next, or in Step when
   --  that waits for a quota: its attention is Paused, and a `run.paused`
   --  event says so, with By, who asked for it when that was not the person
   --  themselves, as "by".
   procedure Pause
     (R    : in out Recorder;
      Step : String;
      By   : Synapse.Core.Optional_Text.Option);

   --  The run that held at Step goes on: its attention is again what it
   --  is for a run that works, none when nobody can answer it, and a
   --  `run.resumed` event says so, with By as in Pause.
   procedure Resume
     (R    : in out Recorder;
      Step : String;
      By   : Synapse.Core.Optional_Text.Option);

   --  The session of Step waits for a used-up quota until Until_Time, with
   --  Reason, what the harness said. The run's attention is Quota, and a
   --  `quota.waiting` event says so:
   --
   --    {"reset": null | text, "until": time}
   --
   --  where Reset is when the quota resets, as the harness said it.
   procedure Wait_For_Quota
     (R          : in out Recorder;
      Step       : String;
      Reason     : String;
      Reset      : Synapse.Core.Optional_Text.Option;
      Until_Time : String);

   --  The wait of Step for its quota is over: the run's attention is again
   --  what it is for a run that works, and a `quota.over` event says so, with
   --  By, who ended the wait before its time for the person, as "by".
   procedure Quota_Over
     (R    : in out Recorder;
      Step : String;
      By   : Synapse.Core.Optional_Text.Option);

   --  The summary of a run in the state Item. Ended is empty while it goes.
   function Summary
     (Id, Started, Ended : String;
      Item               : States.State;
      Attention          : Inspection.Attention := (others => <>);
      Directory          : String := "";
      Interactive        : Boolean := False;
      Selection          : Selections.Selection := Selections.No_Selection;
      Parent             : Inspection.Parent_Link := (others => <>);
      Pid                : Natural := 0;
      Asked              : Open_Question := (Present => False);
      Command            : Inspection.Running_Command := (others => <>))
      return Synapse.Core.JSON.Value;

private

   type Recorder
     (Context : not null access Contexts.Execution_Context;
      Store   : not null access Registry_Store.Store'Class;
      Clock   : not null access Synapse.Ports.Clock.Clock'Class)
   is tagged limited record
      Id          : Ada.Strings.Unbounded.Unbounded_String;
      Registered  : Boolean := False;
      Started     : Ada.Strings.Unbounded.Unbounded_String;
      Directory   : Ada.Strings.Unbounded.Unbounded_String;
      Answering   : Prompts.Answer_Mode := Prompts.Nobody;
      Selection   : Selections.Selection;
      Parent      : Inspection.Parent_Link;
      Pid         : Natural := 0;
      Asked       : Open_Question;
   end record;

end Synapse.Pipeline.Recorders;
