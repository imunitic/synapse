with Ada.Strings.Unbounded;
with AUnit.Assertions;

with Synapse.Brain.Agents.Models;
with Synapse.Core.Text_Lists;
with Synapse.Ports.Process_Runner;
with Synapse.Test_Replies;
with Synapse.Test_Scratch;

package body Synapse.Harness.Codex.Model_Calls.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Brain.Agents.Models;
   use Synapse.Test_Replies;
   use Synapse.Test_Scratch;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   Harness : constant Asked_Harness := Synapse.Brain.Agents.Codex;

   --  Lists Listed for `codex mcp list` and answers any other command.
   type Fake_Codex is limited new Synapse.Ports.Process_Runner.Runner
   with record
      Listed : Synapse.Ports.Process_Runner.Result;
      --  The arguments of the last run.
      Given  : Synapse.Core.Text_Lists.Vector;
   end record;

   overriding
   function Run
     (R       : in out Fake_Codex;
      Program : String;
      Args    : Synapse.Core.Text_Lists.Vector;
      Opts    : Synapse.Ports.Process_Runner.Options)
      return Synapse.Ports.Process_Runner.Result
   is
      pragma Unreferenced (Program, Opts);
   begin
      R.Given := Args;
      return
        (if Args.First_Element = "mcp" then R.Listed
         else
           Ended
             (J ("{'type':'item.completed','item':{'type':'agent_message',"
                 & "'text':'yes'}}")));
   end Run;

   procedure The_Command_Line (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Item   : constant Caller := (null record);
      Prompt : constant String := "--help me";
      First  : constant Port.Maybe_Call := Item.First_Command;
      Made   : constant Port.Maybe_Call := Item.Command_For (Prompt, "[]");
   begin
      Assert (Item.Environment.Is_Empty, "no settings");
      Assert
        (First.Found
         and then Shown (First.Made)
           = "codex[mcp][list][--json][--disable][apps][--disable][plugins]"
         and then First.Made.Input = "",
         "its servers are listed first");
      Assert
        (Made.Found
         and then Shown (Made.Made)
           = "codex[exec][--json][--ephemeral][--skip-git-repo-check]"
             & "[--ignore-rules][-s][read-only][--disable][shell_tool]"
             & "[--disable][apps][--disable][plugins][--disable][goals]"
             & "[--disable][view_image][--disable][image_generation]"
             & "[--disable][browser_use][--disable][computer_use]"
             & "[--disable][tool_suggest][-c][approval_policy=""never""]"
             & "[-c][web_search=""disabled""]"
             & "[-c][agents.enabled=false][-c][mcp_servers={}]"
         and then Made.Made.Input = Prompt,
         Shown (Made.Made));
   end The_Command_Line;

   procedure Each_Server_Is_Switched_Off (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Item : constant Caller := (null record);
      Made : constant Port.Maybe_Call :=
        Item.Command_For
          ("Well?",
           J ("[{'name':'jira','enabled':true},{'name':'a.\'b'}]") & LF);
   begin
      Assert
        (Made.Found
         and then Made.Made.Arguments.Last_Element
           = J ("mcp_servers={'jira'={enabled=false},"
                & "'a.\'b'={enabled=false}}"),
         "each server by its name: " & Shown (Made.Made));
   end Each_Server_Is_Switched_Off;

   procedure No_Command_Without_A_List (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Item : constant Caller := (null record);
   begin
      for Output of
        Synapse.Core.Text_Lists.Vector'
          ([To_Unbounded_String (""), To_Unbounded_String ("No servers"),
            To_Unbounded_String ("{}"), To_Unbounded_String ("[{}]"),
            To_Unbounded_String ("[""jira""]")])
      loop
         Assert
           (not Item.Command_For ("Well?", To_String (Output)).Found,
            "no list: " & To_String (Output));
      end loop;
   end No_Command_Without_A_List;

   procedure An_Answer_With_Usage (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Answer
        (Reply_Of
           (Harness, 400,
            Ended
              (J ("{'type':'thread.started','thread_id':'t'}" & LF
                  & "{'type':'item.completed','item':{'type':'error',"
                  & "'message':'only a warning'}}" & LF
                  & "{'type':'item.completed','item':{'type':"
                  & "'agent_message','text':'I will answer.'}}" & LF
                  & "{'type':'item.completed','item':{'type':"
                  & "'agent_message','text':'yes'}}" & LF
                  & "{'type':'turn.completed','usage':{'input_tokens':15240,"
                  & "'cached_input_tokens':9600,'output_tokens':5}}" & LF))),
         "yes", 15_245, "Codex");
   end An_Answer_With_Usage;

   procedure A_Failure_Is_Told (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Failure
        (Reply_Of
           (Harness, 0,
            Ended
              (J ("{'type':'turn.failed','error':{'message':"
                  & "'{\'error\':{\'message\':\'Invalid schema\'}}'}}"),
               1)),
         "codex: Invalid schema", False, "Codex, a message in a message");
   end A_Failure_Is_Told;

   procedure A_Quota_Is_Told (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Failure
        (Reply_Of
           (Harness, 0,
            Ended (J ("{'type':'error','message':"
                      & "'You have hit your usage limit.'}"), 1)),
         "codex: You have hit your usage limit.", True, "Codex");
   end A_Quota_Is_Told;

   procedure Asked_Without_Its_Servers (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      Runner : Fake_Codex;
   begin
      Runner.Listed := Ended (J ("[{'name':'jira'}]"));
      Check_Answer
        (Ask (Runner, Path (Dir), Harness, "Well?"), "yes", 1, "an answer");
      Assert
        (Runner.Given.Last_Element
         = J ("mcp_servers={'jira'={enabled=false}}"),
         "its server is off: " & To_String (Runner.Given.Last_Element));

      Runner.Listed := Ended ("", 1, "broken config" & LF);
      Check_Failure
        (Ask (Runner, Path (Dir), Harness, "Well?"),
         "codex: its MCP servers cannot be listed: broken config", False,
         "a list that fails");
      Runner.Listed := Ended ("Servers: jira");
      Check_Failure
        (Ask (Runner, Path (Dir), Harness, "Well?"),
         "codex: its MCP servers cannot be listed", False,
         "a list of another form");
      Assert
        (Runner.Given.First_Element = "mcp", "then the model is not asked");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Asked_Without_Its_Servers;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Codex.Model_Calls");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, The_Command_Line'Access,
         "the command of one question");
      Register_Routine
        (T, Each_Server_Is_Switched_Off'Access,
         "each server is switched off by its name");
      Register_Routine
        (T, No_Command_Without_A_List'Access,
         "no command without a list of servers");
      Register_Routine
        (T, An_Answer_With_Usage'Access,
         "the answer, with its usage");
      Register_Routine
        (T, A_Failure_Is_Told'Access,
         "a reported failure is no answer");
      Register_Routine
        (T, A_Quota_Is_Told'Access,
         "a quota is told from other failures");
      Register_Routine
        (T, Asked_Without_Its_Servers'Access,
         "asked without its MCP servers, or not at all");
   end Register_Tests;

end Synapse.Harness.Codex.Model_Calls.Tests;
