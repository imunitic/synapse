with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Results;
with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Permission_Levels;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Session_Process;
with Synapse.Pipeline.Sessions;

--  What each harness is asked and what it answers: the command line that runs
--  one non-interactive session of a step on a harness, and what a finished
--  process of that harness amounts to. Pure, so each harness is covered with
--  the output it really writes.
--
--  Each harness is one type implementing `Headless`, and turns a permission
--  level into what it can enforce. This package holds what they share.
--
--  A session can be kept, so that a step that asks a person can be continued:
--  `Resume` is the command that continues a kept session headless with the
--  person's answer as the next message, and a `Reply` says the `Session` id
--  the harness gave it.

package Synapse.Pipeline.Harness_Commands is

   --  A process to run for a session.
   type Command is record
      Program        : Ada.Strings.Unbounded.Unbounded_String;
      Arguments      : Synapse.Core.Text_Lists.Vector;

      --  `NAME=value` entries the session needs added.
      Environment    : Synapse.Core.Text_Lists.Vector;
      Standard_Input : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  A command, or why the harness cannot run the step.
   package Command_Results is new Synapse.Core.Results
     (Command, Ada.Strings.Unbounded.Unbounded_String);

   --  What a process that ran said.
   type Reply (Succeeded : Boolean := False) is record
      Usage   : Sessions.Usage_Report;

      --  The id of the session, as the harness reported it; empty when it
      --  reported none.
      Session : Ada.Strings.Unbounded.Unbounded_String;

      case Succeeded is
         when True =>
            --  The agent's final answer, to be checked as an envelope.
            Answer  : Ada.Strings.Unbounded.Unbounded_String;

         when False =>
            Failure : Failures.Failure;
      end case;
   end record;

   --  How a session is started: whether the harness keeps it, under which id,
   --  and whether the agent is offered the question form of the envelope.
   type Session_Mode is record
      Kept    : Boolean := False;  --  the harness keeps the session
      Session : Ada.Strings.Unbounded.Unbounded_String;
      --  the id to give it, if it takes one
      May_Ask : Boolean := False;  --  the question form is offered
   end record;

   --  A session nothing keeps, started as it always was.
   Throwaway : constant Session_Mode := (others => <>);

   --  A harness that can run one bounded, non-interactive session of a step.
   type Headless is interface;

   --  The command that runs Prompt as the session of Step, as Mode says.
   --  Fails, saying why, when the step asks for something the harness cannot
   --  do: a tool allowlist for a harness that has none.
   function Build
     (Item   : Headless;
      Step   : Resolved.Step;
      Prompt : String;
      Mode   : Session_Mode := Throwaway) return Command_Results.Result
   is abstract;

   --  The command that continues the kept session Session of Step headless,
   --  with Answer as the person's next message.
   function Resume
     (Item    : Headless;
      Step    : Resolved.Step;
      Session : String;
      Answer  : String;
      May_Ask : Boolean) return Command_Results.Result is abstract;

   --  What the process of this harness that ended as Ended came to. A harness
   --  that reports a quota or a rate limit is told from one that failed.
   function Interpret
     (Item  : Headless;
      Ended : Session_Process.Process_Outcome) return Reply is abstract;

   --  The implementation of Kind. It lives as long as the program.
   function For_Harness
     (Kind : Harnesses.Harness_Kind) return not null access constant
     Headless'Class;

   --  Whether a harness's message says a quota or a rate limit was reached.
   function Is_Quota_Message (Text : String) return Boolean;

   ---------------------------------------------------------------------------
   --  What the harnesses build their commands and read their output with
   ---------------------------------------------------------------------------

   procedure Add (Into : in out Synapse.Core.Text_Lists.Vector; Item : String);

   --  The permission level of Item; the default one when it names none.
   function Level_Of
     (Item : Resolved.Step) return Permission_Levels.Level;

   --  The failure Message tells of: a quota when Quota_Status is set or the
   --  message says so, an execution error otherwise.
   function Failed_With
     (Message : String; Quota_Status : Boolean := False) return Reply;

   --  A process of Name that ended without a usable answer, said by how it
   --  ended.
   function Ended_Badly
     (Name : String; Ended : Session_Process.Process_Outcome) return Reply;

   --  Said, with the session id Session.
   function With_Session (Said : Reply; Session : String) return Reply;

   --  The text of member Key of the first event in Output of type Kind that
   --  has it, or of any event when Kind is empty. Empty when none has it.
   function First_Member (Output, Kind, Key : String) return String;

   --  The count in member Key of Item; 0 when there is none.
   function Count_Member
     (Item : Synapse.Core.JSON.Value; Key : String) return Natural;

   --  A + B, no higher than Natural'Last.
   function Sum (A, B : Natural) return Natural;

end Synapse.Pipeline.Harness_Commands;
