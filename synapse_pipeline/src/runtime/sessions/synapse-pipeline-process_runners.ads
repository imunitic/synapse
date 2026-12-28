with Ada.Calendar;
with Ada.Strings.Unbounded;

with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Escalations;
with Synapse.Pipeline.File_System;
with Synapse.Pipeline.Process_Times;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Session_Process;
with Synapse.Pipeline.Session_Runner;
with Synapse.Pipeline.Session_Watches;
with Synapse.Pipeline.Sessions;
with Synapse.Pipeline.Waits;

--  Runs a session as a process of the step's harness. The step's role and
--  assignment become the prompt; the harness is run in the configuration's
--  working directory with the configuration's environment added; and what it
--  answers is checked as every result is.
--
--  Every process is watched (see Session_Watches): it is stopped, and the
--  session fails, when it has been silent for longer than the session allows
--  or has run past the session's time limit, if it has one.
--
--  With an escalation, the step may ask a person. The harness keeps the
--  session and the agent is offered the question form of the envelope. An
--  answer that is a question is put to the escalation, which waits for the
--  person: their answer continues the session headless as its next message,
--  a turn they ended in an attached terminal is checked as the step's
--  result, and a wait that nobody answered fails the session as
--  `unanswered`. A question is never a result, so it is never refused and
--  never counts against the step's retries. The step's time limit starts over
--  with an answer, so the process after it has the whole limit again; the
--  time spent waiting does not count. A request with instructions for the
--  step, visit and attempt of the last session continues that session the
--  same way. A run that is continued while such a question was open puts it to
--  the escalation again, without a process, and goes on from there (see
--  Go_On_With). A session in which a command runs very long goes on while the
--  escalation asks whether to wait longer (see Session_Watches): a text stops
--  the process and continues the session as an answer does, and a question
--  nobody answered fails it as `unanswered`. Without an escalation, nobody
--  answers: the session is thrown away when it ends, unless Keeps_Sessions,
--  and a question is an answer that is not a result.
--
--  A request with After_Quota continues the last session of the same step,
--  visit and attempt with Quota_Message. When there is none to continue, a
--  new session starts.
--
--  What the harness printed is kept, as it was printed, as the session's
--  transcript, in the registry under the execution the request names. A
--  session that is continued keeps one transcript: each process adds what it
--  printed, after a `synapse.answer` line holding the message it continued
--  with, and `by` when someone gave that message for the person. The line is
--  a `synapse.message` one when the message is Quota_Message, which nobody
--  gave.
--
--  Nothing here raises: a harness that is not installed, one that is stopped,
--  one that reports a quota and one that answers badly each come back as the
--  failure that says so.

package Synapse.Pipeline.Process_Runners is

   --  What a session is told when it goes on after its quota has reset.
   Quota_Message : constant String :=
     "The usage limit has reset. Go on where you stopped.";

   --  Runs sessions as processes of the step's harness.
   type Process_Runner
     (Process  : not null access Session_Process.Process'Class;
      Files    : not null access File_System.File_System'Class;
      Registry : not null access Registry_Store.Store'Class)
   is limited new Session_Runner.Runner with record
      --  Who a step's question is put to; null when nobody answers.
      Escalation   : access Escalations.Escalation'Class;

      --  Whether sessions are kept when nobody answers too, so that one can
      --  go on after its quota has reset.
      Keeps_Sessions : Boolean := False;

      --  The home directory of the user, where a harness keeps its sessions;
      --  told to a person who attaches to one.
      Home         : Ada.Strings.Unbounded.Unbounded_String;

      --  Who gave the instructions of the next request that has them, when it
      --  was not the person themselves; set by whoever makes the request, and
      --  told to the transcript only.
      Instructed_By : Synapse.Core.Optional_Text.Option;

      --  What the limits of a session are measured with.
      Clock        : not null Session_Watches.Time_Source :=
        Ada.Calendar.Clock'Access;

      --  Says what processor time the programs of a session use; null when
      --  nothing does.
      Times        : access Process_Times.Reader'Class;

      --  Told of the call that is open in a session; null tells nobody.
      Listener     : access Session_Watches.Call_Listener'Class;

      --  The last session the runner kept, which instructions and
      --  a request with After_Quota continue: its
      --  step, visit and attempt, the harness's id for it, the day it
      --  started and the transcript kept for it so far. Nothing while
      --  Has_Last is false.
      Has_Last     : Boolean := False;
      Last_Step    : Ada.Strings.Unbounded.Unbounded_String;
      Last_Visit   : Natural := 0;
      Last_Attempt : Natural := 0;
      Last_Session : Ada.Strings.Unbounded.Unbounded_String;
      Last_Day     : Ada.Strings.Unbounded.Unbounded_String;
      Last_Kept    : Ada.Strings.Unbounded.Unbounded_String;

      --  The question a continued run waited for, which its first session
      --  asks again; set by Go_On_With, and gone after the first session.
      Pending      : Waits.Wait_Options.Option;
   end record;

   --  The run Id is continued, and its last program waited for Wait, which has
   --  a session. That session is the last one the runner kept, with the
   --  transcript the record has of it. When Wait is for a question, the first
   --  session of its step, visit and attempt starts no process, but asks
   --  again and is continued with the answer.
   procedure Go_On_With
     (R : in out Process_Runner; Id : String; Wait : Waits.Wait)
   with Pre => Wait.Session.Found;

   --  Runs or continues one session, as the package comment says.
   overriding
   function Run_Session
     (R       : in out Process_Runner;
      Request : Sessions.Session_Request) return Sessions.Session_Result;

end Synapse.Pipeline.Process_Runners;
