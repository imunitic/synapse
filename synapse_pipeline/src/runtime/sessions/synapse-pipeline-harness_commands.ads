with Ada.Strings.Unbounded;

with Synapse.Core.Results;
with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Session_Process;
with Synapse.Pipeline.Sessions;

--  What each harness is asked and what it answers: the command line that runs
--  one non-interactive session of a step on a harness, and what a finished
--  process of that harness amounts to. Pure, so each harness is covered with
--  the output it really writes.
--
--  Permission levels become what the harness can enforce: Claude's permission
--  modes and tool set, Codex's sandbox modes, and OpenCode's permission
--  settings. Which program a harness is run as, and where its output is found,
--  is the only place a harness is told from another: each harness is one type
--  implementing `Headless`.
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
      --  the id to give it, for Claude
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

   --  Adds the arguments that give Claude Code the permission mode for the
   --  level of Step. A read-only step has the mode of a workspace-write one.
   procedure Add_Claude_Permissions
     (Into : in out Synapse.Core.Text_Lists.Vector; Step : Resolved.Step);

   --  Adds the arguments that ask Step's harness for Step's model and effort:
   --  Claude `--model M --effort E`, Codex
   --  `-m M -c model_reasoning_effort="E"`, OpenCode `-m M#E`.
   --  Adds nothing for what the step does not name.
   procedure Add_Model_And_Effort
     (Into : in out Synapse.Core.Text_Lists.Vector; Step : Resolved.Step);

   --  The model reference OpenCode is given: Step's model, then "#" and its
   --  effort when it names one. Only called when Step names a model.
   function Opencode_Model (Step : Resolved.Step) return String;

   --  The name of the sandbox Codex gives Step for the level of its
   --  permissions. A read-only step has the sandbox of a workspace-write one.
   function Codex_Sandbox (Step : Resolved.Step) return String;

   --  The configuration an OpenCode session of Step is given in
   --  OPENCODE_CONFIG_CONTENT: the permissions of its level and, when
   --  With_Model is set and the step names one, its model. Empty when there is
   --  nothing to set.
   function Opencode_Config
     (Step : Resolved.Step; With_Model : Boolean) return String;

   --  Whether a harness's message says a quota or a rate limit was reached.
   function Is_Quota_Message (Text : String) return Boolean;

end Synapse.Pipeline.Harness_Commands;
