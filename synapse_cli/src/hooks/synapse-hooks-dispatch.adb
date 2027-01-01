with Ada.Strings.Unbounded;

with Synapse.Hooks.After_Command;
with Synapse.Hooks.Before_Command;
with Synapse.Hooks.Prompt_Context;
with Synapse.Hooks.Session_End;
with Synapse.Hooks.Session_Start;
with Synapse.Hooks.Staleness;
with Synapse.Hooks.Stop_Nudge;

package body Synapse.Hooks.Dispatch is

   use Ada.Strings.Unbounded;

   LF : constant Character := Character'Val (10);

   Usage_Text : constant String :=
     "usage: synapse-hook <hook> [--harness <claude|codex|opencode>]" & LF &
     LF &
     "  staleness        PostToolUse: report docstrings the edit made stale" &
     LF &
     "  prompt-context   UserPromptSubmit: refresh a code index that fell" &
     " behind," & LF &
     "                   and give what the brain knows about the prompt" & LF &
     "  before-command   PreToolUse: stop a command once when a pinned" &
     " fragment" & LF &
     "                   is about it, or any fragment when it can't be" &
     " taken" & LF &
     "                   back" & LF &
     "  after-command    PostToolUse, PostToolUseFailure: give what the" &
     " brain" & LF &
     "                   knows about a command and its result" & LF &
     "  session-start    SessionStart: refresh the code index, inject the" &
     " vault" & LF &
     "                   index and the code index map; with a brain, its" &
     " pinned" & LF &
     "                   fragments in place of the vault index" & LF &
     "  session-end      SessionEnd: start a nap of the brain and, with the" &
     " deep" & LF &
     "                   sleep on, bring where the topic stands up to date" &
     LF &
     "  stop-nudge       Stop: the periodic capture check-in" & LF;

   function Harness_In
     (Args : Synapse.Commands.Lists.Vector)
      return Synapse.Brain.Agents.Harness_Kind
   is
     (if Natural (Args.Length) >= 3 and then Args (2) = "--harness"
      then Synapse.Brain.Agents.Harness_Of (To_String (Args (3)))
      else Synapse.Brain.Agents.Unknown);

   function Run
     (Env : Environment; Args : Synapse.Commands.Lists.Vector)
      return Synapse.Commands.Exit_Code
   is
   begin
      if Args.Is_Empty then
         Complain (Env, Usage_Text);
         return 2;
      end if;
      declare
         Which : constant String := To_String (Args (1));
      begin
         if Which in "-h" | "--help" then
            Complain (Env, Usage_Text);
            return 0;
         end if;
         begin
            if Which = "staleness" then
               Staleness.Run (Env, Harness_In (Args));
            elsif Which = "prompt-context" then
               Prompt_Context.Run (Env, Harness_In (Args));
            elsif Which = "before-command" then
               Before_Command.Run (Env, Harness_In (Args));
            elsif Which = "after-command" then
               After_Command.Run (Env, Harness_In (Args));
            elsif Which = "session-start" then
               Session_Start.Run (Env, Harness_In (Args));
            elsif Which = "session-end" then
               Session_End.Run (Env, Harness_In (Args));
            elsif Which = "stop-nudge" then
               Stop_Nudge.Run (Env, Harness_In (Args));
            elsif Which = "vault-pull" then
               --  Not registered as a hook: `session-start` runs this
               --  detached, so a turn never waits on the network.
               Stop_Nudge.Pull (Env);
            else
               Complain
                 (Env,
                  "synapse-hook: unknown hook '" & Which & "'" & LF &
                  Usage_Text);
               return 2;
            end if;
         exception
            when others =>
               null;
         end;
         return 0;
      end;
   end Run;

end Synapse.Hooks.Dispatch;
