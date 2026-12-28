with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Pipeline.States;

--  What a running pipeline says about itself to whoever asks, and how it
--  answers. A request is one JSON object naming a command, and the answer is
--  one JSON object:
--
--    {"command": "info"}                     the run in brief
--    {"command": "state"}                    the run's whole state
--    {"command": "pipeline"}                 the pipeline the run executes
--                                            (see Descriptions)
--    {"command": "events", "after": 12}      what happened, newest last
--    {"command": "query", "expression": R}   a JsonLogic rule evaluated over
--                                            the run
--    answers: {"ok": true, "result": ...} or {"ok": false, "error": "..."}
--
--  The brief says a run that is asking is `running`, at the step that has
--  just finished; the state's own status is `asking`.
--
--  The brief of every run a person can answer, in its terminal or by a
--  question, has one more member, `attention`:
--  `{"state": "running" | "waiting" | "paused" | "quota",
--  "reason": null | text,
--  "since": time}`.
--  A run is waiting when the agent has handed control to a person, with what
--  it said as the reason, or when it asks whether an edge may be taken once
--  more, with the question as the reason, and running when it works. While a
--  run without a terminal waits, its attention also has
--  `"kind": "question" | "edge" | "command" | "steps"`: an agent's question,
--  an edge with Ask, whether to wait longer for a command that runs very
--  long, or whether the run may take more steps than its limit.
--  Any run held between two steps has the state `paused`, with no reason,
--  also one nobody can answer, which otherwise has no attention. A run that
--  is over has none.
--  Any run that waits for a used-up quota to reset has the state `quota`, with
--  what the harness said as the reason and one more member, `until`, the time
--  the wait ends.
--
--  The brief also has `parent`: `{"execution": id, "step": name, "visit": n}`
--  for a child run, the run, step and visit that started it, and null for a
--  run started from the command line or the app.
--
--  `started` is when the run first began, also for one that was continued,
--  and `ended`, which only a run that is over has, when it ended.
--
--  While the agent of a session that runs headless has a call open, such as a
--  command that runs, the brief has `command`:
--  `{"text": "running just test", "since": time, "cpu_idle_since": null |
--  time}`, the oldest such call. `cpu_idle_since` is when the programs the
--  call started last used processor time, and null while they use some and
--  when that is not known.
--
--  Every command reads and none changes anything: there is no command that
--  runs, advances, retries or cancels, and a name that is not one of the five
--  is an error. A query is evaluated over the info members, the state under
--  `state`, the events under `events` and the pipeline's description under
--  `pipeline`, so that `{"var": "current_step"}`,
--  `{"var": "state.previous_output.outcome"}` and
--  `{"var": "pipeline.steps"}` all work.
--
--  A request longer than Max_Request_Bytes is refused unread, and an answer
--  longer than Max_Response_Bytes is replaced by an error saying so.

package Synapse.Pipeline.Inspection is

   --  The JSON values answers are made of.
   package JSON renames Synapse.Core.JSON;

   Max_Request_Bytes  : constant := 4096;
   Max_Response_Bytes : constant := 1024 * 1024;

   --  How many events are kept; the oldest are dropped first.
   Max_Events : constant := 200;

   --  Something that happened in the run, numbered from 1 in the order it
   --  happened.
   type Event is record
      Sequence : Positive := 1;

      --  `run.started`, `step.started`, `session.started`,
      --  `session.waiting`, `session.answered`, `session.withdrawn`,
      --  `session.attached`, `session.detached`, `session.resumed`,
      --  `session.finished`, `quota.waiting`, `quota.over`,
      --  `edge.asked`, `edge.answered`, `child.started`, `child.finished`,
      --  `failure.caught`, `step.finished`, `run.paused`, `run.resumed`,
      --  `run.completed`, `run.failed` or `run.continued`, when a run that
      --  was interrupted or had failed goes on.
      Kind     : Ada.Strings.Unbounded.Unbounded_String;
      Step     : Ada.Strings.Unbounded.Unbounded_String;
      Detail   : JSON.Value;
   end record;

   --  Events in the order they happened.
   package Event_Vectors is new Ada.Containers.Vectors (Positive, Event);

   --  Whether the run is waiting for a person, held by one, or waiting for a
   --  used-up quota. Absent for a run nobody can answer, unless it is Paused
   --  or waits for a Quota.
   type Attention_State is (Absent, Running, Waiting, Paused, Quota);

   --  What a run without a terminal waits for: an agent's question, an edge
   --  with Ask, whether to wait longer for a command, or whether the run may
   --  take more steps. None for an interactive run's wait.
   type Wait_Kind is (None, Question, Edge, Command, Steps);

   --  The kind as the attention and a `session.waiting` event give it; empty
   --  for None.
   function Name_Of (Item : Wait_Kind) return String
   is (case Item is
         when None     => "",
         when Question => "question",
         when Edge     => "edge",
         when Command  => "command",
         when Steps    => "steps");

   --  What the run waits for, or that it works.
   type Attention is record
      State  : Attention_State := Absent;

      --  What the agent said when it handed control over, or the question the
      --  run asks, or what it said of the quota; empty when running or
      --  paused.
      Reason : Ada.Strings.Unbounded.Unbounded_String;

      --  When the state began.
      Since  : Ada.Strings.Unbounded.Unbounded_String;

      --  What a run without a terminal waits for; None in every other state
      --  and for an interactive run.
      Kind   : Wait_Kind := None;

      --  When the wait for a quota ends; empty in every other state.
      Until_Time : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  The attention as the brief gives it; null when absent.
   function Attention_JSON (Item : Attention) return JSON.Value;

   --  The run a child run was started by: its execution, the step that
   --  started the child and that step's visit. Empty for a run started from
   --  the command line or the app.
   type Parent_Link is record
      Execution : Ada.Strings.Unbounded.Unbounded_String;
      Step      : Ada.Strings.Unbounded.Unbounded_String;
      Visit     : Natural := 0;
   end record;

   --  Whether the run has a parent.
   function Has_Parent (Item : Parent_Link) return Boolean;

   --  The parent as the brief and the summary give it; null when there is
   --  none.
   function Parent_JSON (Item : Parent_Link) return JSON.Value;

   --  The call of the agent that is open; Text is empty when none is.
   type Running_Command is record
      Text           : Ada.Strings.Unbounded.Unbounded_String;

      --  When it began.
      Since          : Ada.Strings.Unbounded.Unbounded_String;

      --  When its programs last used processor time; empty while they use
      --  some and when that is not known.
      Cpu_Idle_Since : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  Whether a call is open.
   function Is_Running (Item : Running_Command) return Boolean;

   --  The call as the brief and the summary give it; null when none is open.
   function Command_JSON (Item : Running_Command) return JSON.Value;

   --  The run as it was at one moment.
   type Snapshot is record
      Execution_Id : Ada.Strings.Unbounded.Unbounded_String;

      --  The pipeline the run executes, as Descriptions describes it. Set
      --  when the run starts and the same for all of it.
      Description  : JSON.Value;
      Run          : States.State;
      Events       : Event_Vectors.Vector;
      Attention    : Inspection.Attention;

      --  The run that started this one; empty when none did.
      Parent       : Parent_Link;

      --  The call that is open in the run's session, if one is.
      Command      : Running_Command;

      --  When the run first began; empty when that is not known.
      Started      : Ada.Strings.Unbounded.Unbounded_String;

      --  When the run ended; empty while it goes on.
      Ended        : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  An event as `events` and `events.jsonl` give it.
   function Event_JSON (Item : Event) return JSON.Value;

   --  The run in brief.
   function Info (Seen : Snapshot) return JSON.Value;

   --  The answer to one request, as the text to send back. Never raises.
   function Respond (Seen : Snapshot; Request : String) return String;

end Synapse.Pipeline.Inspection;
