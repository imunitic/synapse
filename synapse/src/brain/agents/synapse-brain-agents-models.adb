with Ada.Characters.Handling;
with Ada.Directories;
with Ada.Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;

with Synapse.Brain.Json_Lines;
with Synapse.Brain.Texts;

package body Synapse.Brain.Agents.Models is

   use Ada.Strings.Unbounded;
   use Json_Lines;
   use type Json_Lines.JSON.Kind;

   package Fixed renames Ada.Strings.Fixed;

   LF : constant Character := Character'Val (10);

   Blanks : constant Ada.Strings.Maps.Character_Set :=
     Ada.Strings.Maps.To_Set
       (" " & LF & Character'Val (13) & Character'Val (9));

   Fence : constant String := "```";

   --  The most bytes of a message.
   Largest_Message : constant := 400;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   function Trimmed (Text : String) return String is
     (Fixed.Trim (Text, Blanks, Blanks));

   ---------------------------------------------------------------------------
   --  The commands
   ---------------------------------------------------------------------------

   --  The setting that switches Servers off. Codex reads a dot in a name as
   --  the next level when it stands in the key before the `=`, so the names
   --  are in a table. A JSON string is a TOML string too.
   function Without (Servers : Core.Text_Lists.Vector) return String is
      Table : Unbounded_String;
   begin
      for Name of Servers loop
         if Table /= "" then
            Append (Table, ",");
         end if;
         Append
           (Table,
            JSON.To_String (JSON.Make_String (To_String (Name)))
            & "={enabled=false}");
      end loop;
      return "mcp_servers={" & To_String (Table) & "}";
   end Without;

   function Command_For
     (Harness : Asked_Harness;
      Prompt  : String;
      Servers : Core.Text_Lists.Vector :=
        Core.Text_Lists.Vectors.Empty_Vector) return Call is
     (case Harness is
         when Claude   =>
           (Program   => +"claude",
            Arguments =>
              [+"-p", +"--output-format", +"json",
               +"--no-session-persistence", +"--tools", +"",
               +"--strict-mcp-config", +"--setting-sources", +"",
               +"--disable-slash-commands"],
            Input     => +Prompt),
         --  A read-only sandbox still lets it read every file, and holds
         --  back neither the web search nor an MCP server, so all of these
         --  are switched off too. What cannot be switched off reads and sends
         --  nothing: the clock, and `apply_patch`, which the sandbox refuses
         --  as long as nobody, no second model either, may approve it.
         when Codex    =>
           (Program   => +"codex",
            Arguments =>
              [+"exec", +"--json", +"--ephemeral", +"--skip-git-repo-check",
               +"--ignore-rules", +"-s", +"read-only",
               +"--disable", +"shell_tool", +"--disable", +"apps",
               +"--disable", +"plugins", +"--disable", +"goals",
               +"--disable", +"view_image",
               +"--disable", +"image_generation",
               +"--disable", +"browser_use", +"--disable", +"computer_use",
               +"--disable", +"tool_suggest",
               +"-c", +"approval_policy=""never""",
               +"-c", +"web_search=""disabled""",
               +"-c", +"agents.enabled=false", +"-c", +Without (Servers)],
            Input     => +Prompt),
         --  The prompt after `--`, so that it is never read as an option.
         when Opencode =>
           (Program   => +"opencode",
            Arguments =>
              [+"run", +"--standalone", +"--format", +"json", +"--archived",
               +"--", +Prompt],
            Input     => Null_Unbounded_String));

   --  Without the plugins, as in the question: a server of a plugin is not
   --  there then, and switching off one that is not there is an error.
   function Server_List return Call is
     (Program   => +"codex",
      Arguments =>
        [+"mcp", +"list", +"--json", +"--disable", +"apps", +"--disable",
         +"plugins"],
      Input     => Null_Unbounded_String);

   function Servers_In (Output : String) return Maybe_Servers is
      Parsed : constant JSON.Parse_Result := JSON.Parse (Trimmed (Output));
      Names  : Core.Text_Lists.Vector;
   begin
      if not Parsed.Ok or else JSON.Kind_Of (Parsed.Item) /= JSON.JSON_Array
      then
         return (Found => False);
      end if;
      for I in 1 .. JSON.Length (Parsed.Item) loop
         declare
            Name : constant String :=
              Text_Member (JSON.Element (Parsed.Item, I), "name");
         begin
            if Name = "" then
               return (Found => False);
            end if;
            Names.Append (+Name);
         end;
      end loop;
      return (Found => True, Names => Names);
   end Servers_In;

   ---------------------------------------------------------------------------
   --  The answers
   ---------------------------------------------------------------------------

   --  What the output of a harness says.
   type Said is record
      Answer   : Unbounded_String;

      --  The harness reported a failure, and in what words.
      Failed   : Boolean := False;
      Problem  : Unbounded_String;

      --  It gave the status of too many requests.
      Refused  : Boolean := False;

      --  Whether it reported a usage, and which.
      Reported : Boolean := False;
      Tokens   : Natural := 0;
   end record;

   Too_Many_Requests : constant := 429;

   --  The member as a count; 0 when it is none.
   function Number (Item : JSON.Value; Key : String) return Natural is
      Given : constant JSON.Value := Member (Item, Key);
   begin
      return
        (if JSON.Kind_Of (Given) /= JSON.JSON_Integer then 0
         else
           Natural
             (Long_Long_Integer'Max
                (0,
                 Long_Long_Integer'Min
                   (JSON.As_Integer (Given),
                    Long_Long_Integer (Natural'Last)))));
   end Number;

   procedure Count_In (Result : in out Said; Tokens : Natural) is
   begin
      Result.Reported := True;
      Result.Tokens :=
        (if Tokens > Natural'Last - Result.Tokens then Natural'Last
         else Result.Tokens + Tokens);
   end Count_In;

   --  One `result` object.
   function Claude_Said (Output : String) return Said is
      Result : Said;

      procedure Each (Line : JSON.Value) is
         Usage : constant JSON.Value := Member (Line, "usage");
      begin
         if Text_Member (Line, "type") /= "result" then
            return;
         end if;
         Result.Answer := +Text_Member (Line, "result");
         if JSON.Kind_Of (Usage) = JSON.JSON_Object then
            Count_In (Result, Number (Usage, "input_tokens"));
            Count_In (Result, Number (Usage, "cache_creation_input_tokens"));
            Count_In (Result, Number (Usage, "cache_read_input_tokens"));
            Count_In (Result, Number (Usage, "output_tokens"));
         end if;
         if Is_Set (Line, "is_error") then
            Result.Failed := True;
            Result.Problem :=
              (if Result.Answer /= "" then Result.Answer
               else +Text_Member (Line, "subtype"));
            Result.Refused :=
              Number (Line, "api_error_status") = Too_Many_Requests;
         end if;
      end Each;
   begin
      For_Each_Line (Output, Each'Access);
      return Result;
   end Claude_Said;

   --  The last message of the agent. An item of the type `error` is only a
   --  warning. The message of a failure is often a JSON text with the message
   --  in it.
   function Codex_Said (Output : String) return Said is
      Result : Said;

      procedure Fail (Text : String) is
         Parsed : constant JSON.Parse_Result := JSON.Parse (Text);
         Inner  : constant String :=
           (if Parsed.Ok
            then Text_Member (Member (Parsed.Item, "error"), "message")
            else "");
      begin
         Result.Failed := True;
         Result.Problem := +(if Inner = "" then Text else Inner);
      end Fail;

      procedure Each (Line : JSON.Value) is
         Kind  : constant String := Text_Member (Line, "type");
         Item  : constant JSON.Value := Member (Line, "item");
         Usage : constant JSON.Value := Member (Line, "usage");
      begin
         if Kind = "item.completed"
           and then Text_Member (Item, "type") = "agent_message"
         then
            Result.Answer := +Text_Member (Item, "text");
         elsif Kind = "turn.completed"
           and then JSON.Kind_Of (Usage) = JSON.JSON_Object
         then
            --  Its input tokens include the cached ones.
            Count_In (Result, Number (Usage, "input_tokens"));
            Count_In (Result, Number (Usage, "output_tokens"));
         elsif Kind = "turn.failed" then
            Fail (Text_Member (Member (Line, "error"), "message"));
         elsif Kind = "error" then
            Fail (Text_Member (Line, "message"));
         end if;
      end Each;
   begin
      For_Each_Line (Output, Each'Access);
      return Result;
   end Codex_Said;

   --  The texts of the last message, put together.
   function Opencode_Said (Output : String) return Said is
      Result  : Said;
      Message : Unbounded_String;

      procedure Each (Line : JSON.Value) is
         Kind    : constant String := Text_Member (Line, "type");
         Part    : constant JSON.Value := Member (Line, "part");
         Tokens  : constant JSON.Value := Member (Part, "tokens");
         Cache   : constant JSON.Value := Member (Tokens, "cache");
         Problem : constant JSON.Value := Member (Line, "error");
      begin
         if Kind = "text" then
            if Message /= Text_Member (Part, "messageID") then
               Message := +Text_Member (Part, "messageID");
               Result.Answer := Null_Unbounded_String;
            end if;
            Append (Result.Answer, Text_Member (Part, "text"));
         elsif Kind = "step_finish"
           and then JSON.Kind_Of (Tokens) = JSON.JSON_Object
         then
            Count_In (Result, Number (Tokens, "input"));
            Count_In (Result, Number (Cache, "read"));
            Count_In (Result, Number (Cache, "write"));
            Count_In (Result, Number (Tokens, "output"));
         elsif Kind = "error" then
            Result.Failed := True;
            Result.Problem :=
              +Text_Member (Member (Problem, "data"), "message");
            if Result.Problem = "" then
               Result.Problem := +Text_Member (Problem, "message");
            end if;
            if Result.Problem = "" then
               Result.Problem := +Text_Member (Problem, "name");
            end if;
            Result.Refused := Number (Problem, "status") = Too_Many_Requests;
         end if;
      end Each;
   begin
      For_Each_Line (Output, Each'Access);
      return Result;
   end Opencode_Said;

   --  Whether a message says that a quota or a rate limit was reached. The
   --  same words as in Synapse.Pipeline.Harness_Commands.
   function Is_Quota_Message (Text : String) return Boolean is
      Seen : constant String := Ada.Characters.Handling.To_Lower (Text);

      function Has (Part : String) return Boolean is
        (Fixed.Index (Seen, Part) > 0);
   begin
      return
        Has ("usage limit") or else Has ("hit your limit")
        or else Has ("rate limit") or else Has ("rate_limit")
        or else Has ("limit reached") or else Has ("quota")
        or else Has ("too many requests");
   end Is_Quota_Message;

   --  Text without the code fence round all of it.
   function Without_Fence (Text : String) return String is
      Whole      : constant String := Trimmed (Text);
      First_Line : constant Natural := Fixed.Index (Whole, [1 => LF]);
   begin
      if First_Line = 0
        or else Fixed.Head (Whole, Fence'Length) /= Fence
        or else Fixed.Tail (Whole, Fence'Length) /= Fence
        or else First_Line > Whole'Last - Fence'Length
      then
         return Whole;
      end if;
      return
        Trimmed (Whole (First_Line + 1 .. Whole'Last - Fence'Length));
   end Without_Fence;

   --  Text in a length for a message.
   function Brief (Text : String) return String is
      Whole : constant String := Trimmed (Text);
   begin
      return
        (if Whole'Length <= Largest_Message then Whole
         else Texts.Shortened (Whole, Largest_Message) & "...");
   end Brief;

   function Reply_Of
     (Harness      : Asked_Harness;
      Prompt_Bytes : Natural;
      Ended        : Process_Runner.Result) return Reply
   is
      Output : constant String := To_String (Ended.Output);
      Got    : constant Said :=
        (case Harness is
            when Claude   => Claude_Said (Output),
            when Codex    => Codex_Said (Output),
            when Opencode => Opencode_Said (Output));
      Answer : constant String := Without_Fence (To_String (Got.Answer));
      Tokens : constant Natural :=
        (if Got.Reported then Got.Tokens
         else Prompt_Bytes / 4 + Length (Got.Answer) / 4);
      Name   : constant String := Image (Harness);
      Errors : constant String := To_String (Ended.Errors);
   begin
      if not Got.Failed
        and then Process_Runner.Succeeded (Ended)
        and then Answer /= ""
      then
         return
           (Succeeded => True, Tokens => Tokens, Answer => +Answer);
      end if;

      declare
         Why : constant String :=
           (if Got.Problem /= "" then To_String (Got.Problem)
            elsif Trimmed (Errors) /= "" then Errors
            elsif Process_Runner.Succeeded (Ended) then "no answer"
            else "exit code" & Ended.Exit_Code'Image);
      begin
         return
           (Succeeded    => False,
            Tokens       => Tokens,
            Out_Of_Quota => Got.Refused or else Is_Quota_Message (Why),
            Message      => +(Name & ": " & Brief (Why)));
      end;
   end Reply_Of;

   ---------------------------------------------------------------------------
   --  Asking
   ---------------------------------------------------------------------------

   function Failure (Message : String) return Reply is
     (Succeeded => False, Message => +Message, others => <>);

   function Ask
     (Runner  : in out Process_Runner.Runner'Class;
      Root    : String;
      Harness : Asked_Harness;
      Prompt  : String) return Reply
   is
      Folder : constant String := Work_Folder (Root);

      function Ended (Made : Call) return Process_Runner.Result is
        (Runner.Run
           (To_String (Made.Program), Made.Arguments,
            (Cwd       => +Folder,
             Has_Stdin => Made.Input /= "",
             Stdin     => Made.Input)));

      function Answer
        (Servers : Core.Text_Lists.Vector :=
           Core.Text_Lists.Vectors.Empty_Vector) return Reply is
        (Reply_Of
           (Harness, Prompt'Length,
            Ended (Command_For (Harness, Prompt, Servers))));
   begin
      if Prompt'Length > Largest_Prompt then
         return Failure ("the prompt is too long");
      elsif Root = "" then
         return Failure ("there is no folder for the brain");
      end if;

      Ada.Directories.Create_Path (Folder);
      if Harness /= Codex then
         return Answer;
      end if;
      declare
         Listed  : constant Process_Runner.Result := Ended (Server_List);
         Servers : constant Maybe_Servers :=
           (if Process_Runner.Succeeded (Listed)
            then Servers_In (To_String (Listed.Output))
            else (Found => False));
      begin
         return
           (if Servers.Found then Answer (Servers.Names)
            else
              Failure
                (Image (Harness) & ": its MCP servers cannot be listed"
                 & (if Listed.Errors = "" then ""
                    else ": " & Brief (To_String (Listed.Errors)))));
      end;
   exception
      when Error : others =>
         return
           Failure
             (Image (Harness) & ": "
              & Brief (Ada.Exceptions.Exception_Message (Error)));
   end Ask;

end Synapse.Brain.Agents.Models;
