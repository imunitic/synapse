with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Core.Options;
with Synapse.Core.Results;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Permission_Levels;
with Synapse.Pipeline.Registry_Store;

--  What a run without a terminal waits for, what it is told, and whether it
--  is to pause, as the three files of its record that carry them.
--
--  The run writes `waiting.json` while it waits:
--
--    {"kind": "question" | "edge" | "command" | "steps", "step": "Name",
--     "visit": n, "attempt": n, "question": "...", "harness": "Claude",
--     "permissions": "Workspace_Write", "model": "..." | null,
--     "effort": "..." | null, "session": "id" | null,
--     "directory": "...", "home": "...", "day": "YYYY/MM/DD",
--     "since": "..."}
--
--  It writes a `command` wait while the step's session goes on.
--
--  `answer` and `attach` write `reply.json`, which holds exactly one of these
--  members:
--
--    {"answer": "..."} | {"take": true} | {"attached": pid}
--    | {"detached": true}
--
--  and the run writes `{"done": true}` there to end an attach. An answer and
--  a take also have `"by": "..."`, the name of who gave them, when that was
--  not the person themselves.
--
--  `pause` and `resume` write `pause.json`, for a run with a terminal too:
--
--    {"paused": true | false, "by": "...", "since": "..."}
--
--  `paused` is false once `resume` was called and until the run has read it.
--  `by` is left out when the person asked.

package Synapse.Pipeline.Waits is

   --  What the run asks: an agent's question, whether to take an edge with
   --  Ask, whether to wait longer for a command that runs very long, or
   --  whether the run may take more steps than its limit.
   type Wait_Kind is (Question, Edge, Command, Steps);

   --  What `waiting.json` holds.
   type Wait is record
      Kind        : Wait_Kind := Question;

      --  The step that asked, or that has just finished before the edge.
      Step        : Ada.Strings.Unbounded.Unbounded_String;

      --  The step's visit, the run's count of steps run counting this one,
      --  and the attempt of that visit.
      Visit       : Positive := 1;
      Attempt     : Positive := 1;

      --  The agent's question, or the text that asks what the run wants to
      --  know.
      Question    : Ada.Strings.Unbounded.Unbounded_String;

      --  The step's harness, permissions, model and effort, so that `attach`
      --  can reopen the session as the step ran it.
      Harness     : Harnesses.Harness_Kind := Harnesses.Claude;
      Permissions : Permission_Levels.Level := Permission_Levels.Default;
      Model       : Synapse.Core.Optional_Text.Option;
      Effort      : Synapse.Core.Optional_Text.Option;

      --  The harness's own id for the step's session; nothing for an edge
      --  wait, or when the harness reported none.
      Session     : Synapse.Core.Optional_Text.Option;

      --  Where the session ran and the home of the user it ran as, and the
      --  local date it started, as `YYYY/MM/DD`: what finds its transcript.
      Directory   : Ada.Strings.Unbounded.Unbounded_String;
      Home        : Ada.Strings.Unbounded.Unbounded_String;
      Day         : Ada.Strings.Unbounded.Unbounded_String;

      --  When the run started waiting, as the record writes a time.
      Since       : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  What `reply.json` holds: an answer, a yes to what can be taken, a
   --  person's terminal holding the session (with its process id), that
   --  terminal let go, or the step's result taken while it held it.
   type Reply_Kind is (Answer, Take, Attached, Detached, Done);

   --  One reply, as `reply.json` holds it.
   type Reply (Kind : Reply_Kind := Answer) is record
      --  Who answered, when it was not the person themselves; only an Answer
      --  and a Take have it.
      By : Synapse.Core.Optional_Text.Option;
      case Kind is
         when Answer =>
            Text : Ada.Strings.Unbounded.Unbounded_String;
         when Attached =>
            Pid  : Positive;
         when Take | Detached | Done =>
            null;
      end case;
   end record;

   --  A wait, or none.
   package Wait_Options is new Synapse.Core.Options (Wait);

   --  The wait as `waiting.json` holds it.
   function To_JSON (Item : Wait) return Synapse.Core.JSON.Value;

   --  What is wrong with a document, said by where in it.
   package Wait_Results is new Synapse.Core.Results
     (Wait, Ada.Strings.Unbounded.Unbounded_String);

   --  The wait in Document, or what is wrong with it.
   function From_JSON
     (Document : Synapse.Core.JSON.Value) return Wait_Results.Result;

   --  The reply as `reply.json` holds it.
   function To_JSON (Item : Reply) return Synapse.Core.JSON.Value;

   --  A reply, or what is wrong with the document.
   package Reply_Results is new Synapse.Core.Results
     (Reply, Ada.Strings.Unbounded.Unbounded_String);

   --  A reply has exactly one member, of those above, and `by` only beside
   --  `answer` or `take`. An empty answer is refused, and so is a `by` that
   --  could not be the name of a run.
   function From_JSON
     (Document : Synapse.Core.JSON.Value) return Reply_Results.Result;

   --  What `pause.json` holds.
   type Pause_Request is record
      --  Whether the run is to hold before its next step, or may go on.
      Paused : Boolean := True;

      --  Who asked, when it was not the person themselves.
      By     : Synapse.Core.Optional_Text.Option;

      --  When it was asked, as the record writes a time.
      Since  : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  The request as `pause.json` holds it.
   function To_JSON (Item : Pause_Request) return Synapse.Core.JSON.Value;

   --  A pause request, or what is wrong with the document.
   package Pause_Results is new Synapse.Core.Results
     (Pause_Request, Ada.Strings.Unbounded.Unbounded_String);

   --  `paused` and `since` have to be there. A `by` that could not be the
   --  name of a run is refused.
   function From_JSON
     (Document : Synapse.Core.JSON.Value) return Pause_Results.Result;

   --  A pause request, or none.
   package Pause_Options is new Synapse.Core.Options (Pause_Request);

   --  What `pause.json` in the record of the execution Id asks for; nothing
   --  when there is none, or when it is not a request.
   function Pause_Asked
     (Registry : Registry_Store.Store'Class; Id : String)
      return Pause_Options.Option;

end Synapse.Pipeline.Waits;
