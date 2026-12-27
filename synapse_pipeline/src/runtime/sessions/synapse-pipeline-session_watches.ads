with Ada.Calendar;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Pipeline.Activities;
with Synapse.Pipeline.Escalations;
with Synapse.Pipeline.File_System;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Process_Times;
with Synapse.Pipeline.Session_Process;
with Synapse.Pipeline.Timestamps;
with Synapse.Pipeline.Waits;

--  Watches the process of a headless session and has it stopped when nobody
--  is at work in it any more, or when it has run for longer than its step
--  allows.
--
--  Silence is the time since the last line that counts as output (see
--  Activities). It may last for the idle limit while the agent has no call
--  open, and for the longer command limit while it has one, since a command
--  that runs can be quiet for long. A harness that does not show when a call
--  begins has the command limit for every silence.
--
--  With an escalation, the command limit stops nothing: the person is asked
--  whether to wait longer, while the process goes on. A new line that counts
--  withdraws the question, as does the end of the process or its time limit.
--  A yes waits for another command limit and starts the time limit over; a
--  text has the process stopped, and so has a question that nobody answered
--  within the wait limit.
--
--  The question ends with what can help to judge it, each left out when it is
--  not known: since when the programs the call started have used no processor
--  time, and since when no file in the working folder has changed. For the
--  first the watch looks at the programs when a call begins and every
--  Sample_Interval while it is open. The programs that were there before the
--  call are left out, since helpers of the harness run all the time. A
--  listener is told of the open call and of that time. These clues never stop
--  anything.
--
--  The watch has a clock of its own: it adds up the time between two looks,
--  and takes no more than Longest_Gap for any of them. Time in which the
--  machine slept therefore counts for none of the limits.

package Synapse.Pipeline.Session_Watches is

   --  What says which time it is: Ada.Calendar.Clock, or a test.
   type Time_Source is access function return Ada.Calendar.Time;

   --  The most that counts between two looks, which are about a second apart.
   Longest_Gap : constant Duration := 5.0;

   --  How long it is between two looks at the programs of an open call.
   Sample_Interval : constant Duration := 30.0;

   --  The oldest call of the agent that has no result yet.
   type Running_Call is record
      --  As Last_Actions writes it: `running just test`.
      Text       : Ada.Strings.Unbounded.Unbounded_String;

      --  When it began.
      Since      : Ada.Calendar.Time;

      --  When the programs it started last used processor time. None while
      --  they use some, when there are none and when it is not known.
      Idle_Since : Timestamps.Time_Options.Option;
   end record;

   --  Told of the call that is open.
   type Call_Listener is limited interface;

   --  Call is open, or what is known about its programs has changed.
   procedure Call_Open (L : in out Call_Listener; Call : Running_Call)
   is abstract;

   --  No call is open any more.
   procedure Call_Ended (L : in out Call_Listener) is abstract;

   --  The watch of one process of a session.
   type Session_Watch (Harness : Harnesses.Harness_Kind) is
     limited new Session_Process.Watcher with private;

   --  A watch of a process that starts now. Idle_Seconds and Command_Seconds
   --  are the limits for silence, Timeout_Seconds is the one for the whole
   --  process, 0 for none. Escalation asks the person at the command limit,
   --  with About, whose kind and question the watch fills in; null asks
   --  nobody. Times and Files give the clues, each none when null, and
   --  Listener is told of the open call; null tells nobody.
   function Watching
     (Harness         : Harnesses.Harness_Kind;
      Idle_Seconds    : Positive;
      Command_Seconds : Positive;
      Timeout_Seconds : Natural;
      Clock           : not null Time_Source;
      Escalation      : access Escalations.Escalation'Class := null;
      About           : Waits.Wait := (others => <>);
      Times           : access Process_Times.Reader'Class := null;
      Files           : access File_System.File_System'Class := null;
      Listener        : access Call_Listener'Class := null)
      return Session_Watch;

   --  Stop when one of the limits is reached, or when the person who was
   --  asked says so.
   overriding
   function Look
     (W : in out Session_Watch; Pid : Natural; Written : String)
      return Session_Process.Verdict;

   --  Why Look said Stop: the limit and, for silence, the command that still
   --  ran or what the agent did last, read from Transcript. Empty while it
   --  has not said so.
   function Why_Stopped
     (W : Session_Watch; Transcript : String) return String;

   --  What the person did about the question that made Look say Stop:
   --  Answered with their text, or Unanswered when the wait limit passed.
   --  Not_Yet when it said Stop for another reason, or not at all.
   function Reply_Of (W : Session_Watch) return Escalations.Reply;

   --  The process has ended: a question that is still open is withdrawn, and
   --  no call is open any more.
   procedure Finish (W : in out Session_Watch);

private

   type Reached_Limit is (None, Idle, Command, Timeout);

   package Time_Vectors is new
     Ada.Containers.Vectors (Positive, Ada.Calendar.Time, Ada.Calendar."=");

   type Session_Watch (Harness : Harnesses.Harness_Kind) is
     limited new Session_Process.Watcher with record
      Idle_Seconds    : Positive;
      Command_Seconds : Positive;
      Timeout_Seconds : Natural;
      Clock           : Time_Source;
      Escalation      : access Escalations.Escalation'Class;
      About           : Waits.Wait;
      Times           : access Process_Times.Reader'Class;
      Files           : access File_System.File_System'Class;
      Listener        : access Call_Listener'Class;

      Activity        : Activities.Tracker (Harness);

      --  When the last look was, or the start.
      Last_Look       : Ada.Calendar.Time;

      --  How long the process has run, and for how long it has been silent.
      Running         : Duration := 0.0;
      Silent          : Duration := 0.0;

      --  The silence before Silent that the person has already allowed.
      Allowed         : Duration := 0.0;

      --  Whether the person is asked now, and what they said to stop it.
      Asking          : Boolean := False;
      Said            : Escalations.Reply := (Kind   => Escalations.Not_Yet,
                                              others => <>);

      Reached         : Reached_Limit := None;

      --  When each call began, by its number, and the number of the one that
      --  is open, 0 for none.
      Call_Times      : Time_Vectors.Vector;
      Open_Call       : Natural := 0;

      --  The time since the last look at the programs of the open call.
      Since_Sample    : Duration := 0.0;

      --  The processor time they had used then, below 0 when there was no
      --  look yet or there were no programs; when that last changed, and how
      --  long ago that is.
      Used            : Duration := -1.0;
      Last_Use        : Ada.Calendar.Time;
      Unused          : Duration := 0.0;

      --  Whether it was the same at the last two looks.
      Is_Unused       : Boolean := False;
   end record;

end Synapse.Pipeline.Session_Watches;
