with Ada.Calendar;
with Ada.Finalization;
with Ada.Strings.Unbounded;

with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Quota_Runners;
with Synapse.Pipeline.Record_Escalations;
with Synapse.Pipeline.Waits;

--  The progress of a run without a terminal, on standard error, for a person
--  who started it from a shell:
--
--    run <id>
--    step <Step> (<harness>, <model or "default model">)
--    <the question a step asks, or that an edge or a long command asks>
--    answer with: synapse-pipeline answer <id> "<text>"
--    or open it: synapse-pipeline attach <id>
--    take the edge: synapse-pipeline answer <id> --take   (an edge only)
--
--  A command that runs very long has these lines after its question instead:
--
--    wait longer: synapse-pipeline answer <id> --take
--    or stop it: synapse-pipeline answer <id> "<what to do instead>"
--
--  A step that waits for a used-up quota has one line:
--
--    step <Step> is waiting for the quota until 15:01; try at once:
--      synapse-pipeline resume <id>
--
--  When standard error is a terminal, a status line under the step's line is
--  drawn again every second while the step runs: how long it has run and
--  what the agent did last, read from the step's transcript (the one its
--  latest `session.started` event names). Every other line, Line's
--  included, first clears it. When standard error is not a terminal there is
--  no status line, and the other lines are plain. The question and the last
--  action are printed without their control characters, so an agent's words
--  cannot move the cursor or clear the screen.

package Synapse.Pipeline.Commands.Progress is

   --  Prints the progress of a run, and listens for its waits.
   type Printer (Env : not null access constant Environment) is
     new Ada.Finalization.Limited_Controlled
     and Record_Escalations.Listener
     and Quota_Runners.Listener with private;

   --  The run Id has started.
   procedure Run_Started (P : in out Printer; Id : String);

   --  Step has started, run by Harness with Model, or with the harness's
   --  default model when there is none. Its status line is drawn from now
   --  on, until Step_Ended or the next Step_Started.
   procedure Step_Started
     (P       : in out Printer;
      Step    : String;
      Harness : Harnesses.Harness_Kind;
      Model   : Synapse.Core.Optional_Text.Option);

   --  The step has ended: its status line is cleared and not drawn again.
   procedure Step_Ended (P : in out Printer);

   --  The run Id waits for a person: the question, and the commands that
   --  answer it.
   overriding
   procedure Asked (P : in out Printer; Wait : Waits.Wait; Id : String);

   --  Step waits for a used-up quota until Until_Time, which `resume` of the
   --  run Id ends at once, when that is not empty.
   overriding
   procedure Quota_Waiting
     (P : in out Printer; Step, Until_Time, Id : String);

   --  Any other line of the run's progress, Text with its line end, such as
   --  a finished step's.
   procedure Line (P : in out Printer; Text : String);

   --  Text without the control characters an agent's words may hold, such
   --  as an escape code that would move the cursor or clear the screen: each
   --  is left out. A line break and a tab stay when Keep_Lines, and are a
   --  space otherwise.
   function Printable (Text : String; Keep_Lines : Boolean) return String;

   --  The lines that say how to answer the run Id, which waits for a person:
   --  the ones above that follow the question. Kind is what it waits for.
   function How_To_Answer
     (Id : String; Kind : Waits.Wait_Kind) return String;

private

   --  Lets one writer at a time at standard error and at what the status
   --  line is drawn from.
   protected type Guard is
      entry Seize;
      procedure Release;
   private
      Held : Boolean := False;
   end Guard;

   --  What draws the status line of Owner every second while it is
   --  started, until it is halted; Finish ends it.
   task type Ticker (Owner : not null access Printer) is
      entry Start;
      entry Halt;
      entry Finish;
   end Ticker;

   type Ticker_Access is access Ticker;

   type Printer (Env : not null access constant Environment) is
     new Ada.Finalization.Limited_Controlled
     and Record_Escalations.Listener
     and Quota_Runners.Listener with
   record
      Lock    : Guard;

      --  Whether standard error is a terminal, asked once: Known.
      Known   : Boolean := False;
      Live    : Boolean := False;

      --  The run and the step whose status line is drawn, and when it began.
      Id      : Ada.Strings.Unbounded.Unbounded_String;
      Step    : Ada.Strings.Unbounded.Unbounded_String;
      Harness : Harnesses.Harness_Kind := Harnesses.Claude;
      Began   : Ada.Calendar.Time;

      --  A status line is on standard error now.
      Shown   : Boolean := False;

      --  The ticker, made with the first step when Live, and whether it is
      --  drawing a step's status line.
      Tick    : Ticker_Access;
      Ticking : Boolean := False;
   end record;

   --  The ticker stops drawing and is ended.
   overriding
   procedure Finalize (P : in out Printer);

end Synapse.Pipeline.Commands.Progress;
