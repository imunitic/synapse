with Ada.Strings.Unbounded;

with Synapse.Core.Text_Lists;
with Synapse.Pipeline.File_System;
with Synapse.Pipeline.Harness_Commands;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Resolved;

--  What each harness is asked and what it leaves behind when a step runs
--  interactively: the command line that starts the harness on the terminal the
--  pipeline was given, the one that reopens in a terminal a session a step
--  kept when it ran headless, where the transcript of that session is, and
--  what a transcript says about the latest turn. The harness writes the
--  transcript itself, so none of this needs the harness's output to pass
--  through the pipeline. Pure, so each harness is covered with a transcript
--  it really wrote.
--
--  A harness that implements `Interactive` can run a step with
--  `--interactive`.

package Synapse.Pipeline.Interactive_Harnesses is

   --  What the runner knows about a session it starts.
   type Session_Handle is record
      --  A text that is unique to the session, which the runner chooses. A
      --  harness that takes a session id is given it as one, so it is a UUID;
      --  a harness that does not has it put in the prompt, to find the
      --  session by.
      Id        : Ada.Strings.Unbounded.Unbounded_String;

      --  The directory the harness is run in.
      Directory : Ada.Strings.Unbounded.Unbounded_String;

      --  The home directory of the user the harness runs as.
      Home      : Ada.Strings.Unbounded.Unbounded_String;

      --  The local date the session was started, as `YYYY/MM/DD`, which
      --  names the folder a harness that sorts its sessions by day keeps
      --  them in.
      Day       : Ada.Strings.Unbounded.Unbounded_String;

      --  Whether Id is the harness's own id for the session, which a step
      --  that ran headless reports, rather than one the runner chose. A
      --  harness that takes no session id then finds the session by it,
      --  not by a text in the prompt.
      Harness_Id : Boolean := False;
   end record;

   --  Where the transcript of a session is read from: a file the harness
   --  writes, or the output of a command that prints it.
   type Source_Kind is (Not_Yet, From_File, From_Command);

   --  Where a transcript is read from, if that is known.
   type Transcript_Source (Kind : Source_Kind) is record
      case Kind is
         when Not_Yet       => null;
         when From_File     =>
            Path : Ada.Strings.Unbounded.Unbounded_String;
         when From_Command  =>
            Run  : Harness_Commands.Command;
      end case;
   end record;

   --  What a transcript says about the latest turn: whether the agent has
   --  finished it and, if so, the text of its final message. A turn is
   --  finished when the agent has stopped to hand control back, not while it
   --  is still working or waiting on a tool.
   type Turn_State is record
      Finished       : Boolean := False;
      Final          : Ada.Strings.Unbounded.Unbounded_String;

      --  How many turns the agent has finished in the transcript, so that a
      --  session that is reopened can tell a turn it finishes from the ones
      --  that were there before.
      Finished_Turns : Natural := 0;
   end record;

   --  A harness that can run a step interactively.
   type Interactive is interface;

   --  The command that starts Step as an interactive session, with Prompt as
   --  its first message. The harness inherits the terminal, so the command
   --  has no standard input.
   function Build
     (Item    : Interactive;
      Step    : Resolved.Step;
      Prompt  : String;
      Session : Session_Handle)
      return Harness_Commands.Command_Results.Result is abstract;

   --  Where the transcript of Session is read from, or `Not_Yet` when that
   --  cannot be told, which includes a harness that has not yet started
   --  writing it. A command prints the transcript when it succeeds, and a
   --  session that does not exist yet makes it fail.
   function Locate
     (Item    : Interactive;
      Session : Session_Handle;
      Files   : File_System.File_System'Class)
      return Transcript_Source is abstract;

   --  The command that reopens Session, which ended with a result, with
   --  Instructions as the person's next message; a failure when the harness
   --  cannot reopen a session, and the runner then starts a new one.
   function Resume
     (Item         : Interactive;
      Step         : Resolved.Step;
      Instructions : String;
      Session      : Session_Handle;
      Files        : File_System.File_System'Class)
      return Harness_Commands.Command_Results.Result is abstract;

   --  The command that opens Session, kept by a headless run, in the
   --  terminal, for a person to carry on; no message is sent. It is run with
   --  the permissions, model and effort of Step, and Session.Id is the
   --  harness's own id for the session.
   function Reopen
     (Item : Interactive; Step : Resolved.Step; Session : Session_Handle)
      return Harness_Commands.Command_Results.Result is abstract;

   --  What Transcript, the text of that source as read so far, says about
   --  the latest turn. A last line still being written is ignored.
   function Read_Turns
     (Item       : Interactive;
      Transcript : String) return Turn_State is abstract;

   --  The implementation of Kind, or null when that harness cannot run a step
   --  interactively. It lives as long as the program.
   function For_Harness
     (Kind : Harnesses.Harness_Kind) return access constant Interactive'Class;

   --  Which harnesses can run a step interactively.
   type Support is array (Harnesses.Harness_Kind) of Boolean;

   --  The support there is: a harness that has an implementation.
   function Implemented return Support;

   --  What stops Item from being run interactively, one line for each step
   --  whose harness cannot run a step that way, naming the step and the
   --  harness. Empty when every step can.
   function Problems
     (Item : Resolved.Pipeline; Can : Support := Implemented)
      return Synapse.Core.Text_Lists.Vector;

end Synapse.Pipeline.Interactive_Harnesses;
