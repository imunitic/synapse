with Ada.Strings.Unbounded;

with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Patches;
with Synapse.Pipeline.Recorders;
with Synapse.Pipeline.Session_Runner;
with Synapse.Pipeline.Sessions;
with Synapse.Pipeline.Working_Trees;

--  A runner that runs its inner runner and keeps a record of each session.
--  Every request it passes on names the execution it belongs to, so the inner
--  runner can keep the session's transcript there. Every session begins with
--  a `session.started` event: the step, the attempt, the visit, where the
--  runner will write its transcript and the snapshot taken before it (null
--  when there is none). A runner that writes no transcript there leaves the
--  file missing. Every session ends in a `session.finished` event: the step,
--  the attempt, whether it succeeded and where its transcript is. A step with
--  retries has one such pair of events for each try.
--
--  Every request it passes on also says what the record holds of the earlier
--  sessions of the same visit: the questions they were answered, and whether
--  one was interrupted (see Earlier_Tries).
--
--  A session with instructions continues the visit's step: its
--  `session.started` also has `"continued": true`. When the session before it
--  was of the same visit and attempt, it takes no new snapshot or HEAD before
--  it and is compared with those of the visit's first session, so the
--  visit's patch holds what all of its sessions changed and the `Read_Only`
--  check covers them all. The session of a continued run that waits again
--  for the answer to its question continues in the same way (see Go_On).
--
--  When it is given working trees it takes a snapshot of the folder the
--  session works in before the session and another after it, and keeps what
--  changed between them as the session's patch, `Visit-Step-Attempt.patch`,
--  with the content of a new file kept only up to Largest bytes. A session
--  that changed nothing, a folder that is not in a git repository and a
--  snapshot that could not be taken leave no patch.
--
--  Finish keeps the patch of the whole run, `run.patch`: what changed from
--  the snapshot before its first session to the working tree as it is then.
--  An empty one says the run changed nothing. Nothing refers to the first
--  snapshot's objects, so a `git gc` that prunes them during the run leaves
--  no patch.
--
--  A session of a step whose level is `Read_Only` must leave the repository as
--  it was. HEAD is taken with the snapshot before it and after it, and when
--  the working tree or HEAD differs, the answer is a `repository_changed`
--  failure, whatever the inner runner answered, with that answer's usage and
--  transcript. Its message names the changed files and, when HEAD differs,
--  says what it was and what it is. The files and HEAD are left as the session
--  left them. This holds whether or not the run is recorded.
--
--  When the snapshot or HEAD cannot be had before such a session or after it,
--  and nothing that could be compared differs, the inner runner's answer
--  stands and Warnings is told that nothing checks the session.

package Synapse.Pipeline.Recording_Runners is

   --  The name of the patch of the whole run in its record.
   Run_Patch : constant String := "run.patch";

   --  Told what a runner has to warn the person about.
   type Warning_Sink is limited interface;

   --  Tells the person Message.
   procedure Warn (S : in out Warning_Sink; Message : String) is abstract;

   --  A runner that records each session of its inner runner.
   type Recording_Runner
     (Inner    : not null access Session_Runner.Runner'Class;
      Recorder : not null access Recorders.Recorder;
      Trees    : access Working_Trees.Working_Tree'Class)
   is limited new Session_Runner.Runner with record
      --  The execution the sessions belong to.
      Id      : Ada.Strings.Unbounded.Unbounded_String;

      --  Told of a session nothing checks; nothing when null.
      Warnings : access Warning_Sink'Class;

      --  The most bytes of a new file a patch keeps.
      Largest : Natural := Patches.Default_Largest;

      --  The attempt of the last session it ran, 0 before the first. After
      --  a step runs to success it is the attempt the run routed on, since
      --  the engine stops retrying at the first attempt it accepts.
      Last_Attempt : Natural := 0;

      --  The snapshot before the first session that has one; empty before.
      --  A run that is continued sets it to the first one its record has, so
      --  that `run.patch` covers the whole run.
      Start : Ada.Strings.Unbounded.Unbounded_String;

      --  The label of the last session's snapshots, and the snapshot and
      --  HEAD it was compared with, which a continued session of the same
      --  visit and attempt is compared with too.
      Visit_Label  : Ada.Strings.Unbounded.Unbounded_String;
      Visit_Before : Working_Trees.Maybe_Text := (Found => False);
      Visit_Head   : Working_Trees.Maybe_Text := (Found => False);
   end record;

   --  What names the snapshots of a session of Request in the run Id: the run,
   --  the visit and the attempt, with only the characters a file name may
   --  have.
   function Label (Id : String; Request : Sessions.Session_Request)
      return String;

   --  The run is continued in the attempt Attempt of its visit Visit, which
   --  took the snapshot Before of Directory, if it took one: another session
   --  of it continues that attempt as one with instructions does. HEAD is not
   --  in the record, so a `Read_Only` session is held to what it is now.
   procedure Go_On
     (R              : in out Recording_Runner;
      Visit, Attempt : Positive;
      Before         : Synapse.Core.Optional_Text.Option;
      Directory      : String);

   --  Runs the session with the inner runner and records it, as the package
   --  comment says.
   overriding
   function Run_Session
     (R       : in out Recording_Runner;
      Request : Sessions.Session_Request) return Sessions.Session_Result;

   --  The run has ended: keeps the patch of what it changed in Directory, the
   --  folder it works in. Does nothing when no session had a snapshot or
   --  there is none to take now.
   procedure Finish (R : in out Recording_Runner; Directory : String);

end Synapse.Pipeline.Recording_Runners;
