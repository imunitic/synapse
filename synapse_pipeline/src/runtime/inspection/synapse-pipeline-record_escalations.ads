with Ada.Calendar;
with Ada.Strings.Unbounded;

with Synapse.Pipeline.Escalations;
with Synapse.Pipeline.File_System;
with Synapse.Pipeline.Recorders;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Session_Process;
with Synapse.Pipeline.Waits;
with Synapse.Ports.Clock;

--  The escalation of a run without a terminal: it reaches a person through
--  the run's record. Put writes what the run waits for to `waiting.json` and
--  says in the run's attention and in a `session.waiting` event that the run
--  waits. Reply_So_Far reads `reply.json`, where a person writes, and Ask
--  does so every Poll until there is something (see Waits for both files):
--
--  * `{"answer": text}` is the answer (`session.answered`, with the answer).
--    For a steps wait, which can only be taken, it is removed unread and the
--    run waits on.
--  * `{"take": true}` takes the edge of an edge wait, waits longer for the
--    command of a command wait and allows the steps of a steps wait
--    (`session.answered`, with `"take": true`). For a question wait it is
--    removed unread and the run waits on.
--  * Either of the two may have `"by": name`, who gave it when that was not
--    the person themselves: the event and the reply then have it too.
--  * `{"attached": pid}` is a person's terminal holding the step's session
--    (`session.attached`, with the pid). The reply stays while the session
--    is held, so that a second `answer` or `attach` finds it and is refused.
--    The run watches the session's transcript and hands the final message
--    of the next turn the agent ends to the runner, until the reply says
--    `{"detached": true}`, the reply is gone, or the process with that pid
--    is gone (`session.detached` for each), when it waits for a reply again
--    and the wait limit starts over. Only a question and an edge can be
--    attached to; for the other two it is removed unread.
--
--  Once answered, both files are gone and the attention is running again.
--  Withdraw does the same without an answer (`session.withdrawn`).
--  A new wait removes a reply left from an earlier one, except the
--  `{"done": true}` of a terminal that is still there to read it. The first
--  wait of a run that is continued asks again what its last program asked, so
--  there an answer or a take that is already there is taken (see Resuming).
--  With a Wait_Limit, a wait that no reply ends within it removes both files
--  and comes to Unanswered; a watch of an attached session is not limited, as
--  the person is there. `answer` and `attach` reach the run only through
--  these two files of its record, and write the reply only when there is
--  none (Registry_Store.Create_Reply).
--
--  When the attached session gives the step's result, Result_Taken writes
--  `{"done": true}` to `reply.json`, for `attach` to let go. When it gives a
--  turn that is not the result, Not_A_Result says why in the attention, and
--  the next Ask watches on.

package Synapse.Pipeline.Record_Escalations is

   --  Told when the run starts to wait, so that it can say so to a person
   --  watching the run's progress. Id is the run's execution id.
   type Listener is limited interface;

   --  The run Id has started to wait for Wait.
   procedure Asked (L : in out Listener; Wait : Waits.Wait; Id : String)
   is abstract;

   --  No wait limit: the run waits as long as it takes.
   Forever : constant Duration := Duration'Last;

   --  Whether the process with the id Pid is still there.
   type Liveness is access function (Pid : Positive) return Boolean;

   --  Reaches a person through the run's record.
   type Record_Escalation
     (Recorder : not null access Recorders.Recorder;
      Store    : not null access Registry_Store.Store'Class;
      Files    : not null access constant File_System.File_System'Class;
      Process  : access Session_Process.Process'Class;
      Clock    : not null access Synapse.Ports.Clock.Clock'Class)
   is limited new Escalations.Escalation with record
      --  The run's execution id, whose record holds the two files.
      Id         : Ada.Strings.Unbounded.Unbounded_String;

      --  How long a wait may last before it is Unanswered.
      Wait_Limit : Duration := Forever;

      --  Whether the first wait is one the run's last program had already
      --  begun: an answer or a take found then is for it, and every other
      --  reply is removed. False again once that wait has begun.
      Resuming   : Boolean := False;

      --  Told when the run starts to wait; null tells nobody.
      Told       : access Listener'Class;

      --  How often Ask reads the reply and an attached session's transcript.
      Poll       : Duration := 1.0;

      --  Whether an attached terminal is still there; null takes every
      --  terminal as there, so only its detach ends the watch.
      Alive      : Liveness;

      --  The wait that goes on: set by Put, kept while a person is attached
      --  so that an Ask after Not_A_Result watches on.
      Current    : Waits.Wait;
      Began      : Ada.Calendar.Time;
      Attached   : Boolean := False;

      --  The pid of the terminal that attached last, 0 when none did.
      Holder     : Natural := 0;

      --  How many finished turns the attached session's transcript held when
      --  the watch last ended, which the next watch starts after.
      Turns      : Natural := 0;
   end record;

   --  Puts Wait in the record and reads the reply every Poll until there is
   --  one or the wait limit passes.
   overriding
   function Ask
     (E : in out Record_Escalation; Wait : Waits.Wait)
      return Escalations.Reply;

   --  Puts Wait in the record without waiting.
   overriding
   procedure Put (E : in out Record_Escalation; Wait : Waits.Wait);

   --  What the reply says so far; Not_Yet when there is nothing to act on.
   overriding
   function Reply_So_Far
     (E : in out Record_Escalation) return Escalations.Reply;

   --  Removes the wait and its reply without an answer.
   overriding
   procedure Withdraw (E : in out Record_Escalation);

   --  Says Reason in the attention and watches the attached session on.
   overriding
   procedure Not_A_Result (E : in out Record_Escalation; Reason : String);

   --  Tells the attached terminal that the result is taken.
   overriding
   procedure Result_Taken (E : in out Record_Escalation);

end Synapse.Pipeline.Record_Escalations;
