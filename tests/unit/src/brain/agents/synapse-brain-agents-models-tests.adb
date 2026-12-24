with Ada.Directories;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Test_Scratch;

package body Synapse.Brain.Agents.Models.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Test_Scratch;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  Text with every ' as ", so that JSON can be read here.
   function J (Text : String) return String is
     ([for C of Text => (if C = ''' then '"' else C)]);

   function Ended
     (Output : String; Exit_Code : Integer := 0; Errors : String := "")
      return Process_Runner.Result
   is
     (Exit_Code => Exit_Code,
      Output    => To_Unbounded_String (Output),
      Errors    => To_Unbounded_String (Errors));

   --  Each argument in brackets.
   function Shown (Made : Call) return String is
      Result : Unbounded_String := Made.Program;
   begin
      for Arg of Made.Arguments loop
         Append (Result, "[" & Arg & "]");
      end loop;
      return To_String (Result);
   end Shown;

   procedure Check_Answer
     (Got : Reply; Answer : String; Tokens : Natural; What : String) is
   begin
      Assert
        (Got.Succeeded,
         What
         & (if Got.Succeeded then "" else ": " & To_String (Got.Message)));
      Assert (Got.Answer = Answer, What & ": " & To_String (Got.Answer));
      Assert (Got.Tokens = Tokens, What & ":" & Got.Tokens'Image);
   end Check_Answer;

   procedure Check_Failure
     (Got : Reply; Message : String; Quota : Boolean; What : String) is
   begin
      Assert (not Got.Succeeded, What & " is no answer");
      Assert (Got.Message = Message, What & ": " & To_String (Got.Message));
      Assert (Got.Out_Of_Quota = Quota, What & ": the quota");
   end Check_Failure;

   procedure The_Command_Lines (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Prompt : constant String := "--help me";
      Made   : Call;
   begin
      Made := Command_For (Claude, Prompt);
      Assert
        (Shown (Made)
         = "claude[-p][--output-format][json][--no-session-persistence]"
           & "[--tools][][--strict-mcp-config][--setting-sources][]"
           & "[--disable-slash-commands]"
         and then Made.Input = Prompt,
         Shown (Made));
      Made := Command_For (Codex, Prompt);
      Assert
        (Shown (Made)
         = "codex[exec][--json][--ephemeral][--skip-git-repo-check]"
           & "[--ignore-rules][-s][read-only][--disable][shell_tool]"
           & "[--disable][apps][--disable][plugins][--disable][goals]"
           & "[--disable][view_image][--disable][image_generation]"
           & "[--disable][browser_use][--disable][computer_use]"
           & "[--disable][tool_suggest][-c][approval_policy=""never""]"
           & "[-c][web_search=""disabled""]"
           & "[-c][agents.enabled=false][-c][mcp_servers={}]"
         and then Made.Input = Prompt,
         Shown (Made));
      Made :=
        Command_For
          (Codex, Prompt,
           [To_Unbounded_String ("jira"), To_Unbounded_String ("a.""b")]);
      Assert
        (Made.Arguments.Last_Element
         = "mcp_servers={""jira""={enabled=false},"
           & """a.\""b""={enabled=false}}",
         "each server by its name: " & Shown (Made));
      Assert
        (Shown (Server_List)
         = "codex[mcp][list][--json][--disable][apps][--disable][plugins]"
         and then Server_List.Input = "",
         Shown (Server_List));
      Made := Command_For (Opencode, Prompt);
      Assert
        (Shown (Made)
         = "opencode[run][--standalone][--format][json][--archived][--]"
           & "[--help me]"
         and then Made.Input = "",
         Shown (Made));
   end The_Command_Lines;

   procedure The_Servers_Of_Codex (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Two : constant Maybe_Servers :=
        Servers_In
          (J ("[{'name':'jira','enabled':true},{'name':'a.b'}]") & LF);
   begin
      Assert
        (Two.Found and then Natural (Two.Names.Length) = 2
         and then Two.Names (1) = "jira" and then Two.Names (2) = "a.b",
         "two servers");
      Assert
        (Servers_In ("[]").Found and then Servers_In ("[]").Names.Is_Empty,
         "none configured");
      for Output of
        Core.Text_Lists.Vector'
          ([To_Unbounded_String (""), To_Unbounded_String ("No servers"),
            To_Unbounded_String ("{}"), To_Unbounded_String ("[{}]"),
            To_Unbounded_String ("[""jira""]")])
      loop
         Assert
           (not Servers_In (To_String (Output)).Found,
            "no list: " & To_String (Output));
      end loop;
   end The_Servers_Of_Codex;

   procedure Answers_With_Usage (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Answer
        (Reply_Of
           (Claude, 400,
            Ended
              (J ("{'type':'result','subtype':'success','is_error':false,"
                  & "'api_error_status':null,'result':'yes','usage':{"
                  & "'input_tokens':2,'cache_creation_input_tokens':2782,"
                  & "'cache_read_input_tokens':649,'output_tokens':4}}"))),
         "yes", 3_437, "Claude Code");
      Check_Answer
        (Reply_Of
           (Codex, 400,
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
      Check_Answer
        (Reply_Of
           (Opencode, 400,
            Ended
              (J ("{'type':'step_start','part':{'type':'step-start'}}" & LF
                  & "{'type':'text','part':{'messageID':'m1',"
                  & "'text':'working'}}" & LF
                  & "{'type':'step_finish','part':{'tokens':{'input':3,"
                  & "'output':4,'cache':{'read':1,'write':2}}}}" & LF
                  & "{'type':'text','part':{'messageID':'m2','text':'y'}}"
                  & LF
                  & "{'type':'text','part':{'messageID':'m2','text':'es'}}"
                  & LF
                  & "{'type':'step_finish','part':{'tokens':{'input':5,"
                  & "'output':6,'cache':{'read':0,'write':0}}}}" & LF))),
         "yes", 21, "OpenCode");
   end Answers_With_Usage;

   procedure Usage_Is_Estimated (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Answer
        (Reply_Of
           (Claude, 400, Ended (J ("{'type':'result','result':'yes yes!'}"))),
         "yes yes!", 102, "a quarter of 400 and 8 bytes");
   end Usage_Is_Estimated;

   procedure Failed_Processes (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      for H in Asked_Harness loop
         Check_Failure
           (Reply_Of (H, 0, Ended ("", 2, "no such option" & LF)),
            Image (H) & ": no such option", False, "standard error");
         Check_Failure
           (Reply_Of (H, 0, Ended ("not JSON", 2)),
            Image (H) & ": exit code 2", False, "nothing said");
         Check_Failure
           (Reply_Of (H, 0, Ended ("")),
            Image (H) & ": no answer", False, "no output");
      end loop;
      Check_Failure
        (Reply_Of
           (Claude, 0,
            Ended (J ("{'type':'result','is_error':true,'result':'',"
                      & "'subtype':'error_during_execution'}"))),
         "claude: error_during_execution", False, "Claude Code");
      Check_Failure
        (Reply_Of
           (Codex, 0,
            Ended
              (J ("{'type':'turn.failed','error':{'message':"
                  & "'{\'error\':{\'message\':\'Invalid schema\'}}'}}"),
               1)),
         "codex: Invalid schema", False, "Codex, a message in a message");
      Check_Failure
        (Reply_Of
           (Opencode, 0,
            Ended (J ("{'type':'error','error':{'name':'APIError','data':"
                      & "{'message':'bad request'}}}"), 1)),
         "opencode: bad request", False, "OpenCode");
      Check_Failure
        (Reply_Of
           (Claude, 0,
            Ended (J ("{'type':'result','result':'half'}"), 1)),
         "claude: exit code 1", False, "an answer before a crash");
   end Failed_Processes;

   procedure A_Quota_Is_Told (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Failure
        (Reply_Of
           (Claude, 0,
            Ended (J ("{'type':'result','is_error':true,"
                      & "'api_error_status':429,'result':'Try later'}"), 1)),
         "claude: Try later", True, "the status of Claude Code");
      Check_Failure
        (Reply_Of
           (Codex, 0,
            Ended (J ("{'type':'error','message':"
                      & "'You have hit your usage limit.'}"), 1)),
         "codex: You have hit your usage limit.", True, "Codex");
      Check_Failure
        (Reply_Of
           (Opencode, 0,
            Ended
              (J ("{'type':'error','error':{'type':'provider.free-limit',"
                  & "'message':'Switch models.','status':429}}"), 1)),
         "opencode: Switch models.", True, "the status of OpenCode");
      Check_Failure
        (Reply_Of (Codex, 0, Ended ("", 1, "Too Many Requests")),
         "codex: Too Many Requests", True, "on standard error");
   end A_Quota_Is_Told;

   procedure A_Code_Fence_Is_Taken_Off (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      function Answered (Text : String) return Reply is
        (Reply_Of
           (Claude, 0,
            Ended
              (J ("{'type':'result','result':'" & Text
                  & "','usage':{'output_tokens':1}}"))));
   begin
      Check_Answer
        (Answered ("```json\n{}\n```\n"), "{}", 1, "with a language");
      Check_Answer (Answered ("```\n{}\n```"), "{}", 1, "without one");
      Check_Answer
        (Answered ("Use ```x``` here"), "Use ```x``` here", 1,
         "a fence inside");
      Check_Answer (Answered ("```"), "```", 1, "only a fence");
   end A_Code_Fence_Is_Taken_Off;

   --  Notes what it is asked, or cannot start anything.
   type Fake_Runner is limited new Process_Runner.Runner with record
      Ran     : Unbounded_String;
      Opts    : Process_Runner.Options;
      Empty   : Boolean := False;
      Missing : Boolean := False;

      --  What it says to `codex mcp list`, and the arguments of the last run.
      Listed  : Process_Runner.Result;
      Given   : Core.Text_Lists.Vector;
   end record;

   overriding
   function Run
     (R       : in out Fake_Runner;
      Program : String;
      Args    : Core.Text_Lists.Vector;
      Opts    : Process_Runner.Options) return Process_Runner.Result
   is
      Search : Ada.Directories.Search_Type;
      Found  : Ada.Directories.Directory_Entry_Type;
   begin
      if R.Missing then
         raise Process_Runner.Process_Failure with "cannot run " & Program;
      end if;
      R.Ran := To_Unbounded_String (Program);
      R.Given := Args;
      R.Opts := Opts;
      R.Empty := True;
      Ada.Directories.Start_Search (Search, To_String (Opts.Cwd), "");
      while Ada.Directories.More_Entries (Search) loop
         Ada.Directories.Get_Next_Entry (Search, Found);
         if Ada.Directories.Simple_Name (Found) not in "." | ".." then
            R.Empty := False;
         end if;
      end loop;
      Ada.Directories.End_Search (Search);
      return
        (if Args.First_Element = "mcp" then R.Listed
         elsif Program = "codex"
         then
           Ended
             (J ("{'type':'item.completed','item':{'type':'agent_message',"
                 & "'text':'yes'}}"))
         else Ended (J ("{'type':'result','result':'yes'}")));
   end Run;

   procedure Asking (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      Runner : Fake_Runner;
   begin
      Check_Answer
        (Ask (Runner, Path (Dir), Claude, "Well?"), "yes", 1, "an answer");
      Assert
        (Runner.Ran = "claude"
         and then Runner.Opts.Cwd = Path (Dir) & "/brain/sleep-work"
         and then Runner.Empty,
         "in an empty folder of the brain");
      Assert
        (Runner.Opts.Has_Stdin and then Runner.Opts.Stdin = "Well?",
         "the prompt on standard input");

      Runner.Ran := Null_Unbounded_String;
      Check_Failure
        (Ask (Runner, Path (Dir), Claude, [1 .. Largest_Prompt + 1 => 'x']),
         "the prompt is too long", False, "a long prompt");
      Check_Failure
        (Ask (Runner, "", Claude, "Well?"),
         "there is no folder for the brain", False, "no root");
      Assert (Runner.Ran = "", "neither starts anything");

      Runner.Missing := True;
      Check_Failure
        (Ask (Runner, Path (Dir), Codex, "Well?"),
         "codex: cannot run codex", False, "a harness that is not there");
      Assert
        (Ask (Runner, Path (Dir), Codex, "Well?").Tokens = 0,
         "which uses nothing");
      Remove (Dir);
   end Asking;

   procedure Codex_Is_Asked_Without_Its_Servers
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      Runner : Fake_Runner;
   begin
      Runner.Listed := Ended (J ("[{'name':'jira'}]"));
      Check_Answer
        (Ask (Runner, Path (Dir), Codex, "Well?"), "yes", 1, "an answer");
      Assert
        (Runner.Given.Last_Element
         = J ("mcp_servers={'jira'={enabled=false}}"),
         "its server is off: " & To_String (Runner.Given.Last_Element));

      Runner.Listed := Ended ("", 1, "broken config" & LF);
      Check_Failure
        (Ask (Runner, Path (Dir), Codex, "Well?"),
         "codex: its MCP servers cannot be listed: broken config", False,
         "a list that fails");
      Runner.Listed := Ended ("Servers: jira");
      Check_Failure
        (Ask (Runner, Path (Dir), Codex, "Well?"),
         "codex: its MCP servers cannot be listed", False,
         "a list of another form");
      Assert
        (Runner.Given.First_Element = "mcp", "then the model is not asked");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Codex_Is_Asked_Without_Its_Servers;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Agents.Models");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, The_Command_Lines'Access, "The command line of each harness");
      Register_Routine
        (T, The_Servers_Of_Codex'Access, "The MCP servers Codex lists");
      Register_Routine
        (T, Answers_With_Usage'Access,
         "The answer of each harness, with its usage");
      Register_Routine
        (T, Usage_Is_Estimated'Access,
         "Without a usage the tokens are estimated from the bytes");
      Register_Routine
        (T, Failed_Processes'Access, "A failed process is no answer");
      Register_Routine
        (T, A_Quota_Is_Told'Access, "A quota is told from other failures");
      Register_Routine
        (T, A_Code_Fence_Is_Taken_Off'Access,
         "A code fence round the answer is taken off");
      Register_Routine
        (T, Asking'Access, "Asking runs it in an empty folder, never raises");
      Register_Routine
        (T, Codex_Is_Asked_Without_Its_Servers'Access,
         "Codex is asked without its MCP servers, or not at all");
   end Register_Tests;

end Synapse.Brain.Agents.Models.Tests;
