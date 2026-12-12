with Ada.Strings.Unbounded;

with Synapse.Pipeline.File_System;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Interactive_Harnesses;
with Synapse.Pipeline.Session_Process;

--  Watching a session that a person attached to: a session a step kept when
--  it ran headless, which the person reopened in their own terminal. The run
--  does not start or stop that harness; it only reads the transcript the
--  harness writes, the way the interactive runner reads it, and waits for the
--  agent to finish a turn. A transcript that a command prints, as OpenCode's
--  does, is printed with Process; with no Process it reads as nothing yet.

package Synapse.Pipeline.Attached_Sessions is

   --  What a watch came to: the final message of the turn the agent
   --  finished, or nothing when the watch was stopped first. Turns is how
   --  many finished turns the transcript held when the watch ended, so a
   --  watch that goes on can start from there.
   type Watched is record
      Found : Boolean := False;
      Final : Ada.Strings.Unbounded.Unbounded_String;
      Turns : Natural := 0;
   end record;

   --  How many turns the agent has finished in the transcript of Handle, 0
   --  when there is none yet or the harness cannot run a step interactively.
   function Finished_Turns
     (Files   : File_System.File_System'Class;
      Process : access Session_Process.Process'Class;
      Harness : Harnesses.Harness_Kind;
      Handle  : Interactive_Harnesses.Session_Handle) return Natural;

   --  Reads the transcript of Handle every Poll until the agent finishes a
   --  turn after the first Turns_Before, and returns that turn's final
   --  message. A transcript that is not there yet is waited for. Stop is
   --  asked before each look; when it says so, the watch ends with nothing
   --  found.
   function Watch
     (Files        : File_System.File_System'Class;
      Process      : access Session_Process.Process'Class;
      Harness      : Harnesses.Harness_Kind;
      Handle       : Interactive_Harnesses.Session_Handle;
      Turns_Before : Natural;
      Stop         : not null access function return Boolean;
      Poll         : Duration := 1.0) return Watched;

end Synapse.Pipeline.Attached_Sessions;
