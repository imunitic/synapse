with Ada.Directories;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Brain_Settings;
with Synapse.Brain.Events;

--  `synapse brain log`: what happened in the brain, one line for each event.
--
--  A line of the text form is
--  `15:09 synapse: used f-1a2b3c4d, woken by 'new release' [claude:<id>]`,
--  with the date before the time when it is not that of today, `everywhere`
--  for no topic, and the brackets only when there is a session.
--
--  A line of the JSON form is an object with the members `at`, `topic`,
--  `harness`, `session`, `event`, `id`, `other`, `cue` and `query`. All of
--  them are always there, "" when there is nothing to say.

package Synapse.Commands.Brain_Log is

   --  Which events `log` prints, and how.
   type Options is record
      --  In seconds, as Experiences.Instant gives it.
      Since      : Long_Long_Integer := 0;

      All_Topics : Boolean := True;
      Topic      : Ada.Strings.Unbounded.Unbounded_String;

      --  Whether to go on with what happens from now on.
      Follow     : Boolean := False;

      As_Json    : Boolean := False;
   end record;

   --  Args are those of `synapse brain`, so the first one is `log`. Ok is
   --  False for a usage error. Without `--since` it is the beginning of today
   --  at the clock of Env.
   procedure Read_Options
     (Env   : Environment;
      Args  : Lists.Vector;
      Given : out Options;
      Ok    : out Boolean);

   --  Where a reader of the record stands.
   type Follower is limited private;

   --  Prints what is new since the last call; nothing when the size of the
   --  record is the same as then. A record that got shorter or was gone is
   --  another one and is read from its beginning. A missing one is empty.
   procedure Look
     (F     : in out Follower;
      Env   : Environment;
      Given : Options;
      Set   : Synapse.Adapters.Brain_Settings.Settings);

   --  With Follow it does not return: it looks again and again until the
   --  process is stopped.
   function Run
     (Env   : Environment;
      Given : Options;
      Set   : Synapse.Adapters.Brain_Settings.Settings) return Exit_Code;

private

   type Follower is limited record
      Reader : Synapse.Brain.Events.Reader;

      --  The size of the record at the last call.
      Size   : Ada.Directories.File_Size := 0;

      --  The offset after the last line that was read.
      Next   : Natural := 0;
   end record;

end Synapse.Commands.Brain_Log;
