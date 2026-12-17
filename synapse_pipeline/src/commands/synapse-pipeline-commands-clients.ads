with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Waits;

--  What the commands that look at a run have in common as its clients: where
--  the runs are, what an answer means, who acts for the person, how long to
--  wait, whether a run is still there, and, for `pause` and `resume`, the run
--  they are about.

package Synapse.Pipeline.Commands.Clients is

   --  The directory runs keep their endpoints in, from the configuration. When
   --  there is none, or the configuration is wrong, Found is False and the
   --  reason has been put on standard error.
   procedure Work_Directory
     (Env       : Environment;
      Directory : out Ada.Strings.Unbounded.Unbounded_String;
      Found     : out Boolean);

   --  Whether the registry, which is open, holds the execution Id.
   function Is_Recorded (Env : Environment; Id : String) return Boolean;

   --  What the registry holds of the execution Id in the shape of a run's
   --  brief, for one that no longer answers: Found is False when the registry
   --  has no such execution. A record that says `running` is shown as
   --  `interrupted`, since nothing answered for it, and an execution whose
   --  summary is missing or cannot be read as `incomplete`. A run that is
   --  paused, asked to pause or waits for a quota, and whose process is still
   --  there, stays `running`, with the `attention` its record has. A run that
   --  can be continued has `can_continue`, which is true; no other run has it.
   --  The times are those of the record, and `ended` only a run that is over
   --  has.
   procedure Recorded_Brief
     (Env   : Environment;
      Work  : String;
      Id    : String;
      Found : out Boolean;
      Brief : out Synapse.Core.JSON.Value);

   --  The status of the execution Id as `list` and `info` show it to a
   --  person: the one in its Brief, or for a run in progress `paused` when it
   --  holds between two steps, `waiting` when it needs a person, what
   --  Quota_Status says when it waits for a quota, and `pausing after <Step>`
   --  when it was asked to hold and Step is still running. The registry has to
   --  be open.
   function Shown_Status
     (Env   : Environment;
      Id    : String;
      Brief : Synapse.Core.JSON.Value) return String;

   --  `waiting for the quota until 15:01`, for a wait that ends at Until_Time,
   --  a time as Timestamps writes it. The date comes before the time when it
   --  is not today's, as in `until 2026-12-20 15:01`. Without the end when
   --  Until_Time is not a time.
   function Quota_Status
     (Env : Environment; Until_Time : String) return String;

   --  The line that says how to end the wait of the run Id for a quota.
   function Try_At_Once (Id : String) return String is
     ("try at once: synapse-pipeline resume " & Id);

   --  For how long the run in Brief has been going, or how long it took when
   --  it is over, as Timestamps writes a length. Empty when that is not
   --  known, as for an interrupted run: nobody knows when it stopped.
   function Run_Time
     (Env : Environment; Brief : Synapse.Core.JSON.Value) return String;

   --  The result in an answer that said it was ok. Otherwise Ok is False and
   --  Message says why: the answer was not one, or it said it was not ok.
   procedure Read_Answer
     (Text    : String;
      Ok      : out Boolean;
      Result  : out Synapse.Core.JSON.Value;
      Message : out Ada.Strings.Unbounded.Unbounded_String);

   --  The name given after `--by`. When it could not be the name of a run, Ok
   --  is False and the reason has been put on standard error.
   procedure Read_By
     (Env  : Environment;
      Name : String;
      By   : out Synapse.Core.Optional_Text.Option;
      Ok   : out Boolean);

   --  The time given after Option, which may be nothing, such as `0s`. When
   --  it is not one, Ok is False and the reason has been put on standard
   --  error.
   procedure Read_Limit
     (Env    : Environment;
      Option : String;
      Text   : String;
      Limit  : out Duration;
      Ok     : out Boolean);

   --  Whether the program of the run Id, recorded as Summary in the work
   --  directory Work, is still there: whether a program holds its record. A
   --  record that cannot tell, such as one an older version wrote, is judged
   --  by its process id, and one without that is asked for on its socket. The
   --  registry has to be open.
   function Is_There
     (Env      : Environment;
      Work, Id : String;
      Summary  : Synapse.Core.JSON.Value) return Boolean;

   --  Whether the run Id, recorded as Summary in the work directory Work, can
   --  go on (see Continuations), as far as its record says: whether its
   --  pipeline still has the same steps and edges is seen only by `run
   --  --continue`. The registry has to be open.
   function Can_Continue
     (Env      : Environment;
      Work, Id : String;
      Summary  : Synapse.Core.JSON.Value) return Boolean;

   --  The command that goes on with the run Id.
   function Continue_Command (Id : String) return String is
     ("synapse-pipeline run --continue " & Id);

   --  A run that is going on, as `pause` and `resume` see it.
   type Going_Run is record
      Id      : Ada.Strings.Unbounded.Unbounded_String;

      --  Who asks, when it is not the person themselves.
      By      : Synapse.Core.Optional_Text.Option;

      --  The step that is running, or, when the run holds, the one that
      --  comes next.
      Step    : Ada.Strings.Unbounded.Unbounded_String;

      --  Whether the run is paused, before Step or while that waited for a
      --  quota.
      Holds   : Boolean := False;

      --  Whether Step waits for a used-up quota to reset.
      Waits_For_Quota : Boolean := False;

      --  What its record asks for at the moment.
      Request : Waits.Pause_Options.Option;
   end record;

   --  Reads the arguments of `pause` and `resume`, `<execution-id> [--by
   --  <name>]`, and finds the run. Code is 0 when Item is that run. It is 2
   --  for a usage error, with Usage on standard error, and 1 when the run is
   --  not recorded or is over, with the reason there. A run whose program is
   --  gone counts as over.
   procedure Find_Going_Run
     (Env   : Environment;
      Args  : Lists.Vector;
      Usage : String;
      Item  : out Going_Run;
      Code  : out Exit_Code);

   --  Writes into the record of Item that it is to hold before its next
   --  step, or at once when it waits for a quota, or may go on. True when it
   --  was written.
   function Ask_To_Pause
     (Env : Environment; Item : Going_Run; Paused : Boolean) return Boolean;

end Synapse.Pipeline.Commands.Clients;
