with Ada.Strings.Unbounded;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;

with Synapse.Brain.Json_Lines;
with Synapse.Core.Harnesses;
with Synapse.Core.Text_Lists;

package body Synapse.Harness.Codex.Model_Calls is

   use Ada.Strings.Unbounded;
   use Synapse.Brain.Json_Lines;
   use type Synapse.Brain.Json_Lines.JSON.Kind;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   LF : constant Character := Character'Val (10);

   Blanks : constant Ada.Strings.Maps.Character_Set :=
     Ada.Strings.Maps.To_Set
       (" " & LF & Character'Val (13) & Character'Val (9));

   function Program return Unbounded_String is
     (+Synapse.Core.Harnesses.Program_Of (Synapse.Core.Harnesses.Codex));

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

   --  The names of the MCP servers in Output, what `mcp list --json` printed;
   --  Found is False when it is not such a list.
   procedure Take_Servers
     (Output : String;
      Names  : out Synapse.Core.Text_Lists.Vector;
      Found  : out Boolean)
   is
      Parsed : constant JSON.Parse_Result :=
        JSON.Parse (Ada.Strings.Fixed.Trim (Output, Blanks, Blanks));
   begin
      Names.Clear;
      Found := False;
      if not Parsed.Ok or else JSON.Kind_Of (Parsed.Item) /= JSON.JSON_Array
      then
         return;
      end if;
      for I in 1 .. JSON.Length (Parsed.Item) loop
         declare
            Name : constant String :=
              Text_Member (JSON.Element (Parsed.Item, I), "name");
         begin
            if Name = "" then
               return;
            end if;
            Names.Append (+Name);
         end;
      end loop;
      Found := True;
   end Take_Servers;

   overriding function Environment
     (Item : Caller) return Port.Variable_Vectors.Vector
   is (Port.Variable_Vectors.Empty_Vector);

   --  Without the plugins, as in the question: a server of a plugin is not
   --  there then, and switching off one that is not there is an error.
   overriding function First_Command
     (Item : Caller) return Port.Maybe_Call
   is
     (Found => True,
      Made  =>
        (Program   => Program,
         Arguments =>
           [+"mcp", +"list", +"--json", +"--disable", +"apps", +"--disable",
            +"plugins"],
         Input     => Null_Unbounded_String));

   --  Codex has no option that leaves out all MCP servers and still takes the
   --  person's model, so each one is switched off by its name. A read-only
   --  sandbox still lets it read every file, and holds back neither the web
   --  search nor an MCP server, so all of these are switched off too. What
   --  cannot be switched off reads and sends nothing: the clock, and
   --  `apply_patch`, which the sandbox refuses as long as nobody, no second
   --  model either, may approve it.
   overriding function Command_For
     (Item : Caller; Prompt, First_Output : String) return Port.Maybe_Call
   is
      Servers : Synapse.Core.Text_Lists.Vector;
      Listed  : Boolean;
   begin
      Take_Servers (First_Output, Servers, Listed);
      if not Listed then
         return (Found => False);
      end if;
      return
        (Found => True,
         Made  =>
           (Program   => Program,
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
            Input     => +Prompt));
   end Command_For;

   overriding function First_Command_Problem
     (Item : Caller) return String
   is ("its MCP servers cannot be listed");

   --  The last message of the agent. An item of the type `error` is only a
   --  warning. The message of a failure is often a JSON text with the message
   --  in it.
   function Codex_Said (Output : String) return Port.Said is
      Result : Port.Said;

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
            Port.Count_In (Result, Port.Number (Usage, "input_tokens"));
            Port.Count_In (Result, Port.Number (Usage, "output_tokens"));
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

   overriding function Read
     (Item : Caller; Output : String) return Port.Said
   is (Codex_Said (Output));

end Synapse.Harness.Codex.Model_Calls;
