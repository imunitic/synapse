with Ada.Strings.Unbounded;
with Synapse.Core.Harnesses;
with Synapse.Core.JSON;
with Synapse.Pipeline.Json_Lines;
with Synapse.Pipeline.Permission_Levels;
with Synapse.Pipeline.Sessions;

package body Synapse.Harness.Codex.Headless_Runners is

   use Ada.Strings.Unbounded;
   use Synapse.Pipeline.Harness_Commands;
   use type Synapse.Pipeline.Permission_Levels.Level;

   package JSON renames Synapse.Core.JSON;
   package Permission_Levels renames Synapse.Pipeline.Permission_Levels;
   package Resolved renames Synapse.Pipeline.Resolved;
   package Session_Process renames Synapse.Pipeline.Session_Process;
   package Sessions renames Synapse.Pipeline.Sessions;

   Program : constant String :=
     Synapse.Core.Harnesses.Program_Of (Synapse.Core.Harnesses.Codex);

   function Text_Member (Item : JSON.Value; Key : String) return String
   renames Synapse.Pipeline.Json_Lines.Text_Member;

   function Object_Member (Item : JSON.Value; Key : String) return JSON.Value
   renames Synapse.Pipeline.Json_Lines.Object_Member;

   procedure For_Each_Line
     (Text : String; Each : not null access procedure (Item : JSON.Value))
   renames Synapse.Pipeline.Json_Lines.For_Each_Line;

   procedure Add_Model_And_Effort
     (Into : in out Synapse.Core.Text_Lists.Vector; Step : Resolved.Step) is
   begin
      if Step.Model.Found then
         Add (Into, "-m");
         Add (Into, To_String (Step.Model.Value));
      end if;
      if Step.Effort.Found then
         Add (Into, "-c");
         Add
           (Into,
            "model_reasoning_effort=""" & To_String (Step.Effort.Value)
            & """");
      end if;
   end Add_Model_And_Effort;

   function Sandbox (Step : Resolved.Step) return String is
     (case Level_Of (Step) is
        when Permission_Levels.Read_Only
           | Permission_Levels.Workspace_Write => "workspace-write",
        when Permission_Levels.Full_Access     => "danger-full-access");

   --  Codex is given no schema, whether or not the agent may ask: its
   --  `--output-schema` takes neither form of the envelope's.
   function Codex_Command
     (Item : Resolved.Step; Prompt : String; Mode : Session_Mode)
      return Command_Results.Result
   is
      Made : Command;
   begin
      Made.Program := To_Unbounded_String (Program);
      Add (Made.Arguments, "exec");
      Add (Made.Arguments, "--json");
      if not Mode.Kept then
         Add (Made.Arguments, "--ephemeral");
      end if;
      Add (Made.Arguments, "--skip-git-repo-check");
      Add (Made.Arguments, "-s");
      Add (Made.Arguments, Sandbox (Item));
      Add_Model_And_Effort (Made.Arguments, Item);
      Made.Standard_Input := To_Unbounded_String (Prompt);
      return Command_Results.Success (Made);
   end Codex_Command;

   --  `codex exec resume` has no `-s`, so the sandbox is given as a setting.
   --  The answer goes on standard input (the prompt `-`), so an answer that
   --  begins with a dash is not read as an option.
   function Codex_Resume
     (Item : Resolved.Step; Session, Answer : String)
      return Command_Results.Result
   is
      Made : Command;
   begin
      Made.Program := To_Unbounded_String (Program);
      Add (Made.Arguments, "exec");
      Add (Made.Arguments, "resume");
      Add (Made.Arguments, "--json");
      Add (Made.Arguments, "--skip-git-repo-check");
      Add (Made.Arguments, "-c");
      Add (Made.Arguments, "sandbox_mode=""" & Sandbox (Item) & """");
      Add_Model_And_Effort (Made.Arguments, Item);
      Add (Made.Arguments, Session);
      Add (Made.Arguments, "-");
      Made.Standard_Input := To_Unbounded_String (Answer);
      return Command_Results.Success (Made);
   end Codex_Resume;

   --  The message in an error a harness reported. It is often itself a JSON
   --  document with the message inside it.
   function Message_In (Text : String) return String is
      Parsed : constant JSON.Parse_Result :=
        (if Text'Length > 0 and then Text (Text'First) = '{'
         then JSON.Parse (Text)
         else (Ok => False, Error => JSON.Unexpected_End, Offset => 0));
   begin
      if Parsed.Ok then
         declare
            Inner : constant String :=
              Text_Member (Object_Member (Parsed.Item, "error"), "message");
         begin
            if Inner /= "" then
               return Inner;
            end if;
         end;
      end if;
      return Text;
   end Message_In;

   function Codex_Reply (Ended : Session_Process.Process_Outcome) return Reply
   is
      Answer    : Unbounded_String;
      Problem   : Unbounded_String;
      Completed : Boolean := False;
      Used      : Sessions.Usage_Report;

      procedure Read (Event : JSON.Value) is
         Kind : constant String := Text_Member (Event, "type");
      begin
         if Kind = "item.completed" then
            declare
               Done : constant JSON.Value := Object_Member (Event, "item");
            begin
               if Text_Member (Done, "type") = "agent_message" then
                  Answer := To_Unbounded_String (Text_Member (Done, "text"));
               end if;
            end;
         elsif Kind = "turn.completed" then
            Completed := True;
            declare
               Counts : constant JSON.Value := Object_Member (Event, "usage");
            begin
               Used.Reported := True;
               Used.Input_Tokens := Count_Member (Counts, "input_tokens");
               Used.Output_Tokens := Count_Member (Counts, "output_tokens");
            end;
         elsif Kind = "turn.failed" then
            Problem := To_Unbounded_String
              (Message_In
                 (Text_Member (Object_Member (Event, "error"), "message")));
         elsif Kind = "error" and then Length (Problem) = 0 then
            Problem := To_Unbounded_String
              (Message_In (Text_Member (Event, "message")));
         end if;
      end Read;
   begin
      For_Each_Line (To_String (Ended.Output), Read'Access);
      if Length (Problem) > 0 then
         declare
            Failed : Reply := Failed_With (To_String (Problem));
         begin
            Failed.Usage := Used;
            return Failed;
         end;
      elsif Ended.Exit_Code /= 0 or else not Completed
        or else Length (Answer) = 0
      then
         return Ended_Badly (Program, Ended);
      end if;
      return (Succeeded => True, Usage => Used,
              Session => Null_Unbounded_String, Answer => Answer);
   end Codex_Reply;

   overriding function Build
     (Item   : Runner;
      Step   : Resolved.Step;
      Prompt : String;
      Mode   : Session_Mode := Throwaway) return Command_Results.Result is
     (Codex_Command (Step, Prompt, Mode));

   overriding function Resume
     (Item    : Runner;
      Step    : Resolved.Step;
      Session : String;
      Answer  : String;
      May_Ask : Boolean) return Command_Results.Result is
     (Codex_Resume (Step, Session, Answer));

   --  Codex's session id is the `thread_id` of its `thread.started` event.
   overriding function Interpret
     (Item  : Runner;
      Ended : Session_Process.Process_Outcome) return Reply is
     (With_Session
        (Codex_Reply (Ended),
         First_Member
           (To_String (Ended.Output), "thread.started", "thread_id")));

end Synapse.Harness.Codex.Headless_Runners;
