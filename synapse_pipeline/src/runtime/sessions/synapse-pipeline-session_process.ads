with Ada.Strings.Unbounded;

with Synapse.Core.Text_Lists;

--  Running one program for a session, supervised: given a directory, extra
--  environment and standard input, held to a time limit, and stopped with
--  everything it started when the limit passes or when a watcher says so.
--  Implementations are System_Process and, for tests, Fake_Process.

package Synapse.Pipeline.Session_Process is

   --  Whether a watched program goes on or is stopped.
   type Verdict is (Go_On, Stop);

   --  Looks at a program while it runs and can have it stopped.
   type Watcher is limited interface;

   --  Called about once a second while the program runs, with its process id
   --  and what it has written to its standard output since the last call, and
   --  once more after its end when there is output left; that last verdict
   --  counts for nothing. After Stop it is not called again. Pid is 0 until
   --  it is known. The call may come from another task than the one that runs
   --  the program, but never while another call is going on.
   function Look
     (W : in out Watcher; Pid : Natural; Written : String) return Verdict
   is abstract;

   --  Any watcher.
   type Watcher_Access is access all Watcher'Class;

   --  What to run, and how.
   type Process_Request is record
      --  A name looked up on PATH, or a path.
      Program         : Ada.Strings.Unbounded.Unbounded_String;
      Arguments       : Synapse.Core.Text_Lists.Vector;

      --  Where the program runs; empty runs it where the caller is.
      Directory       : Ada.Strings.Unbounded.Unbounded_String;

      --  `NAME=value` entries added to the variables the caller has.
      Environment     : Synapse.Core.Text_Lists.Vector;

      --  Written to the program's standard input, which is then closed.
      Standard_Input  : Ada.Strings.Unbounded.Unbounded_String;

      Timeout_Seconds : Positive := 30 * 60;

      --  When set, the program's standard output goes straight to this
      --  file, which is created or truncated, and is not removed when the
      --  program ends. Outcome.Output still holds what was read from it.
      Output_Path     : Ada.Strings.Unbounded.Unbounded_String;

      --  With Output_Path set: the file is appended to instead of being
      --  truncated, and Outcome.Output holds only what this program wrote.
      Append_Output   : Boolean := False;

      --  Watches the program while it runs; null when nobody does. An
      --  exception it raises is taken as Go_On.
      Watch           : Watcher_Access := null;
   end record;

   --  How a run of a program ended.
   type Process_Outcome is record
      --  False when the program could not be started; Problem says why and
      --  nothing else is meaningful.
      Started   : Boolean := False;

      --  The program was still running at the limit and was stopped.
      Timed_Out : Boolean := False;

      --  The watcher had the program stopped.
      Stopped   : Boolean := False;

      Exit_Code : Integer := 0;
      Output    : Ada.Strings.Unbounded.Unbounded_String;
      Errors    : Ada.Strings.Unbounded.Unbounded_String;
      Problem   : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  The port that runs programs.
   type Process is limited interface;

   --  Runs the program to its end or to the limit. Never raises.
   function Run
     (P       : in out Process;
      Request : Process_Request) return Process_Outcome
   is abstract;

end Synapse.Pipeline.Session_Process;
