with Ada.Strings.Unbounded;
with Synapse.Core.Harnesses;
with Synapse.Core.JSON;
with Synapse.Pipeline.Envelopes;
with Synapse.Pipeline.Json_Lines;
with Synapse.Pipeline.Permission_Levels;

package body Synapse.Harness.Claude.Headless_Runners is

   use Ada.Strings.Unbounded;
   use Synapse.Pipeline.Harness_Commands;
   use type Synapse.Pipeline.Permission_Levels.Level;
   use type Synapse.Core.JSON.Kind;

   package Envelopes renames Synapse.Pipeline.Envelopes;
   package JSON renames Synapse.Core.JSON;
   package Permission_Levels renames Synapse.Pipeline.Permission_Levels;
   package Resolved renames Synapse.Pipeline.Resolved;
   package Session_Process renames Synapse.Pipeline.Session_Process;

   Program : constant String :=
     Synapse.Core.Harnesses.Program_Of (Synapse.Core.Harnesses.Claude);

   function Text_Member (Item : JSON.Value; Key : String) return String
   renames Synapse.Pipeline.Json_Lines.Text_Member;

   function Object_Member (Item : JSON.Value; Key : String) return JSON.Value
   renames Synapse.Pipeline.Json_Lines.Object_Member;

   procedure For_Each_Line
     (Text : String; Each : not null access procedure (Item : JSON.Value))
   renames Synapse.Pipeline.Json_Lines.For_Each_Line;

   procedure Add_Permissions
     (Into : in out Synapse.Core.Text_Lists.Vector; Step : Resolved.Step) is
   begin
      Add (Into, "--permission-mode");
      case Level_Of (Step) is
         when Permission_Levels.Read_Only
            | Permission_Levels.Workspace_Write =>
            Add (Into, "auto");
         when Permission_Levels.Full_Access =>
            Add (Into, "bypassPermissions");
      end case;
   end Add_Permissions;

   procedure Add_Model_And_Effort
     (Into : in out Synapse.Core.Text_Lists.Vector; Step : Resolved.Step) is
   begin
      if Step.Model.Found then
         Add (Into, "--model");
         Add (Into, To_String (Step.Model.Value));
      end if;
      if Step.Effort.Found then
         Add (Into, "--effort");
         Add (Into, To_String (Step.Effort.Value));
      end if;
   end Add_Model_And_Effort;

   --  The envelope schema Claude is held to: with the question form when the
   --  agent may ask.
   function Claude_Schema (May_Ask : Boolean) return String is
     (JSON.To_String
        (if May_Ask then Envelopes.Schema_With_Question
         else Envelopes.Schema));

   function Claude_Command
     (Item : Resolved.Step; Prompt : String; Mode : Session_Mode)
      return Command_Results.Result
   is
      Made : Command;
   begin
      Made.Program := To_Unbounded_String (Program);
      Add (Made.Arguments, "-p");
      Add (Made.Arguments, "--output-format");
      Add (Made.Arguments, "stream-json");
      Add (Made.Arguments, "--verbose");
      Add (Made.Arguments, "--json-schema");
      Add (Made.Arguments, Claude_Schema (Mode.May_Ask));
      if not Mode.Kept then
         Add (Made.Arguments, "--no-session-persistence");
      elsif Length (Mode.Session) > 0 then
         Add (Made.Arguments, "--session-id");
         Add (Made.Arguments, To_String (Mode.Session));
      end if;
      Add_Permissions (Made.Arguments, Item);
      Add_Model_And_Effort (Made.Arguments, Item);
      Made.Standard_Input := To_Unbounded_String (Prompt);
      return Command_Results.Success (Made);
   end Claude_Command;

   function Claude_Resume
     (Item : Resolved.Step; Session, Answer : String; May_Ask : Boolean)
      return Command_Results.Result
   is
      Made : Command;
   begin
      Made.Program := To_Unbounded_String (Program);
      Add (Made.Arguments, "-p");
      Add (Made.Arguments, "--resume");
      Add (Made.Arguments, Session);
      Add (Made.Arguments, "--output-format");
      Add (Made.Arguments, "stream-json");
      Add (Made.Arguments, "--verbose");
      Add (Made.Arguments, "--json-schema");
      Add (Made.Arguments, Claude_Schema (May_Ask));
      Add_Permissions (Made.Arguments, Item);
      Add_Model_And_Effort (Made.Arguments, Item);
      Made.Standard_Input := To_Unbounded_String (Answer);
      return Command_Results.Success (Made);
   end Claude_Resume;

   --  Claude writes its session as one event per line and ends with a
   --  `result` event, which holds what the session came to.
   function Claude_Reply (Ended : Session_Process.Process_Outcome) return Reply
   is
      Final : Unbounded_String;

      procedure Read (Event : JSON.Value) is
      begin
         if Text_Member (Event, "type") = "result" then
            Final := To_Unbounded_String (JSON.To_String (Event));
         end if;
      end Read;
   begin
      For_Each_Line (To_String (Ended.Output), Read'Access);
      if Length (Final) = 0 then
         return Ended_Badly (Program, Ended);
      end if;
      declare
         Document : constant JSON.Value := JSON.Parse (To_String (Final)).Item;
         Used     : constant JSON.Value := Object_Member (Document, "usage");
         Result   : Reply (True);
      begin
         Result.Usage.Reported := JSON.Kind_Of (Used) = JSON.JSON_Object;
         Result.Usage.Input_Tokens :=
           Sum
             (Count_Member (Used, "input_tokens"),
              Sum
                (Count_Member (Used, "cache_creation_input_tokens"),
                 Count_Member (Used, "cache_read_input_tokens")));
         Result.Usage.Output_Tokens := Count_Member (Used, "output_tokens");

         if JSON.Has_Member (Document, "is_error")
           and then JSON.Kind_Of (JSON.Member_Value (Document, "is_error")) =
                    JSON.JSON_Boolean
           and then JSON.As_Boolean (JSON.Member_Value (Document, "is_error"))
         then
            declare
               Said    : constant String := Text_Member (Document, "result");
               Because : constant String :=
                 (if Said /= "" then Said
                  else "claude reported " & Text_Member (Document, "subtype"));
               Failed  : Reply :=
                 Failed_With
                   (Because,
                    Quota_Status =>
                      Count_Member (Document, "api_error_status") = 429);
            begin
               Failed.Usage := Result.Usage;
               return Failed;
            end;
         elsif Ended.Exit_Code /= 0 then
            return Ended_Badly (Program, Ended);
         end if;

         declare
            Structured : constant JSON.Value :=
              Object_Member (Document, "structured_output");
            Said       : constant String := Text_Member (Document, "result");
         begin
            if JSON.Kind_Of (Structured) = JSON.JSON_Object then
               return (Succeeded => True, Usage => Result.Usage,
                       Session => Null_Unbounded_String,
                       Answer => To_Unbounded_String
                                   (JSON.To_String (Structured)));
            elsif Said /= "" then
               return (Succeeded => True, Usage => Result.Usage,
                       Session => Null_Unbounded_String,
                       Answer => To_Unbounded_String (Said));
            end if;
         end;
         return Ended_Badly (Program, Ended);
      end;
   end Claude_Reply;

   overriding function Build
     (Item   : Runner;
      Step   : Resolved.Step;
      Prompt : String;
      Mode   : Session_Mode := Throwaway) return Command_Results.Result is
     (Claude_Command (Step, Prompt, Mode));

   overriding function Resume
     (Item    : Runner;
      Step    : Resolved.Step;
      Session : String;
      Answer  : String;
      May_Ask : Boolean) return Command_Results.Result is
     (Claude_Resume (Step, Session, Answer, May_Ask));

   --  Claude's session id is the `session_id` of its `result` event.
   overriding function Interpret
     (Item  : Runner;
      Ended : Session_Process.Process_Outcome) return Reply is
     (With_Session
        (Claude_Reply (Ended),
         First_Member (To_String (Ended.Output), "result", "session_id")));

end Synapse.Harness.Claude.Headless_Runners;
