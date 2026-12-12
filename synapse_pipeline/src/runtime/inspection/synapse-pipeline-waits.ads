with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Core.Results;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Permission_Levels;

--  What a run without a terminal waits for, and what it is told, as the two
--  files of its record that carry them.
--
--  The run writes `waiting.json` while it waits:
--
--    {"kind": "question" | "edge", "step": "Name", "visit": n,
--     "attempt": n, "question": "...", "harness": "Claude",
--     "permissions": "Workspace_Write", "model": "..." | null,
--     "effort": "..." | null, "session": "id" | null,
--     "directory": "...", "home": "...", "day": "YYYY/MM/DD",
--     "since": "..."}
--
--  `answer` and `attach` write `reply.json`, which holds exactly one member:
--
--    {"answer": "..."} | {"take": true} | {"attached": pid}
--    | {"detached": true}
--
--  and the run writes `{"done": true}` there to end an attach.

package Synapse.Pipeline.Waits is

   --  Whether the run waits for the answer to an agent's question, or for a
   --  person to say whether to take an edge with Ask.
   type Wait_Kind is (Question, Edge);

   type Wait is record
      Kind        : Wait_Kind := Question;

      --  The step that asked, or that has just finished before the edge.
      Step        : Ada.Strings.Unbounded.Unbounded_String;

      --  The step's visit, the run's count of steps run counting this one,
      --  and the attempt of that visit.
      Visit       : Positive := 1;
      Attempt     : Positive := 1;

      --  The agent's question, or for an edge the text that asks whether to
      --  take it.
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

   --  What `reply.json` holds: an answer to a question, a yes to an edge, a
   --  person's terminal holding the session (with its process id), that
   --  terminal let go, or the step's result taken while it held it.
   type Reply_Kind is (Answer, Take, Attached, Detached, Done);

   type Reply (Kind : Reply_Kind := Answer) is record
      case Kind is
         when Answer =>
            Text : Ada.Strings.Unbounded.Unbounded_String;
         when Attached =>
            Pid  : Positive;
         when Take | Detached | Done =>
            null;
      end case;
   end record;

   function To_JSON (Item : Wait) return Synapse.Core.JSON.Value;

   --  What is wrong with a document, said by where in it.
   package Wait_Results is new Synapse.Core.Results
     (Wait, Ada.Strings.Unbounded.Unbounded_String);

   function From_JSON
     (Document : Synapse.Core.JSON.Value) return Wait_Results.Result;

   function To_JSON (Item : Reply) return Synapse.Core.JSON.Value;

   package Reply_Results is new Synapse.Core.Results
     (Reply, Ada.Strings.Unbounded.Unbounded_String);

   --  A reply has exactly one member, of those above; an empty answer is
   --  refused.
   function From_JSON
     (Document : Synapse.Core.JSON.Value) return Reply_Results.Result;

end Synapse.Pipeline.Waits;
