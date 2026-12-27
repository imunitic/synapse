with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Strings.Unbounded;

with Synapse.Core.Results;
with Synapse.Pipeline.Escalations;
with Synapse.Pipeline.File_System;
with Synapse.Pipeline.Scripts;
with Synapse.Pipeline.Session_Runner;
with Synapse.Pipeline.Sessions;

--  A runner that starts nothing: each session is answered from a script. It
--  is what a pipeline is tested and dry-run with, and with it no harness is
--  needed or looked for.
--
--  A script is a JSON file that maps step names to lists of answers, used up
--  in order across a step's attempts and its trips round a loop:
--
--    {"Review": [{"outcome": "Changes_Requested", "summary": "...",
--                 "data": {}},
--                {"outcome": "Approved", "summary": "...", "data": {}}],
--     "Test":   [{"fail": "quota_exhausted", "reset": "09:00"}]}
--
--  An answer is a result, checked as every result is, a failure, or a
--  question. `fail` is `timeout`, `execution_error`,
--  `result_contract_failure`, `quota_exhausted` or `repository_changed`,
--  with an optional `message` and an optional `reset`. A question,
--  `{"question": "<text>"}`, is put to the runner's escalation, as a step's
--  question is in a run without a terminal: once the person answers, the
--  session goes on with the step's next answer; a turn the person ended in
--  an attached terminal is checked as the result instead; an answer nobody
--  gave fails the session as unanswered. A session that goes on after its
--  quota has reset is given the step's next answer. Without an escalation a
--  question is no result. Any answer may have a `delay_seconds`, how long its
--  session takes before it comes back, so that a run can be watched from
--  outside. A step with no answer left fails with an execution error that says
--  so.

package Synapse.Pipeline.Scripted_Runners is

   --  What is wrong with a script, said by where in it.
   package Script_Results is new Synapse.Core.Results
     (Scripts.Script, Ada.Strings.Unbounded.Unbounded_String);

   --  The script Text holds, or what is wrong with it.
   function Parse (Text : String) return Script_Results.Result
   with Pre => Text'Last < Positive'Last;

   --  The script in the file at Path.
   function Load
     (Files : File_System.File_System'Class; Path : String)
      return Script_Results.Result;

   --  The longest a scripted session may be made to take.
   Longest_Pause : constant := 3600;

   --  A runner that answers from a script.
   type Scripted_Runner is limited new Session_Runner.Runner with private;

   --  A runner answering from Item, whose questions are put to Escalation;
   --  null when nobody answers. Escalation must outlive the runner.
   function Create
     (Item       : Scripts.Script;
      Escalation : access Escalations.Escalation'Class := null)
      return Scripted_Runner;

   --  How many answers the step has left.
   function Remaining (R : Scripted_Runner; Step : String) return Natural;

   --  Gives the step's next answer of the script.
   overriding
   function Run_Session
     (R : in out Scripted_Runner; Request : Sessions.Session_Request)
      return Sessions.Session_Result;

private

   package Position_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Natural);

   type Escalation_Access is access all Escalations.Escalation'Class;

   type Scripted_Runner is limited new Session_Runner.Runner with record
      Script     : Scripts.Script;

      --  Who a scripted question is put to; null when nobody answers.
      Escalation : Escalation_Access;

      --  How many answers each step has been given.
      Given      : Position_Maps.Map;
   end record;

end Synapse.Pipeline.Scripted_Runners;
