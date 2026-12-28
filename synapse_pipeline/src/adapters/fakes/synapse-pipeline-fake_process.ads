with Ada.Containers.Vectors;

with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Session_Process;

--  A process that runs nothing: it records the requests it is given and
--  answers each with the next outcome it was told to give, after it has shown
--  the request's watcher what the program is told to have written.

package Synapse.Pipeline.Fake_Process is

   --  The requests received, in order.
   package Request_Vectors is new Ada.Containers.Vectors
     (Positive, Session_Process.Process_Request, Session_Process."=");

   --  The outcomes to answer with, in order.
   package Outcome_Vectors is new Ada.Containers.Vectors
     (Positive, Session_Process.Process_Outcome, Session_Process."=");

   --  The pieces of output of each run.
   package Written_Vectors is new Ada.Containers.Vectors
     (Positive, Synapse.Core.Text_Lists.Vector,
      Synapse.Core.Text_Lists.Vectors."=");

   --  The process id a watcher is given.
   Pid : constant := 4_711;

   --  A process with scripted outcomes.
   type Fake_Process is limited new Session_Process.Process with record
      Requests : Request_Vectors.Vector;

      --  Answered in order; a run past the last one finds a program that
      --  could not be started.
      Outcomes : Outcome_Vectors.Vector;

      --  For each run in order, the pieces of output its watcher is called
      --  with, one call for each; a run past the last one calls it never.
      --  When it says Stop, the outcome is a stopped program that wrote the
      --  pieces so far. What the watcher raises is passed on.
      Written  : Written_Vectors.Vector;
   end record;

   --  Records Request, shows its watcher the output and answers with the next
   --  outcome.
   overriding
   function Run
     (P       : in out Fake_Process;
      Request : Session_Process.Process_Request)
      return Session_Process.Process_Outcome;

   --  An outcome of a program that ran and exited with Code.
   function Exited
     (Output : String; Code : Integer := 0; Errors : String := "")
      return Session_Process.Process_Outcome;

end Synapse.Pipeline.Fake_Process;
