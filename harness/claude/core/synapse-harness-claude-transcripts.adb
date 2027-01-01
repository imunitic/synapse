with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Brain.Agents.Transcript_Files;
with Synapse.Brain.Agents.Transcripts;
with Synapse.Brain.Json_Lines;

package body Synapse.Harness.Claude.Transcripts is

   use Ada.Strings.Unbounded;
   use Synapse.Brain.Agents.Conversations;
   use Synapse.Brain.Agents.Transcripts;
   use Synapse.Brain.Json_Lines;

   package Fixed renames Ada.Strings.Fixed;

   LF : constant Character := Character'Val (10);

   --  The person's own words in a prompt of Claude Code: of a slash command
   --  its arguments, and nothing of what the harness reports in a prompt.
   function Own_Words (Text : String) return String is
      Result : Unbounded_String := To_Unbounded_String (Without_Added (Text));

      procedure Drop (Tag : String) is
      begin
         Result :=
           To_Unbounded_String (Without_Block (To_String (Result), Tag));
      end Drop;

      procedure Unwrap (Mark : String) is
         Place : constant Natural := Index (Result, Mark);
      begin
         if Place > 0 then
            Delete (Result, Place, Place + Mark'Length - 1);
         end if;
      end Unwrap;
   begin
      if Fixed.Index (Text, "[Request interrupted by user") = Text'First then
         return "";
      end if;
      Drop ("command-name");
      Drop ("command-message");
      Drop ("local-command-caveat");
      Drop ("local-command-stdout");
      Drop ("local-command-stderr");
      Drop ("bash-input");
      Drop ("bash-stdout");
      Drop ("bash-stderr");
      Drop ("task-notification");
      Drop ("ide_opened_file");
      Drop ("ide_selection");
      Unwrap ("<command-args>");
      Unwrap ("</command-args>");
      return To_String (Result);
   end Own_Words;

   package Command_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, String);

   function Of_Claude (Text : String) return Turn_Vectors.Vector is
      Turns : Turn_Vectors.Vector;

      --  The commands without a result yet, by the id of the call.
      Open  : Command_Maps.Map;

      procedure Add_Result (Part : JSON.Value; At_Time : String) is
         Id     : constant String := Text_Member (Part, "tool_use_id");
         Output : constant String := Joined (Member (Part, "content"));
         Failed : constant Boolean := Is_Set (Part, "is_error");
         Stop   : Natural;
      begin
         if not Open.Contains (Id) then
            return;
         end if;
         --  A failure starts with a line for the exit status.
         Stop := Fixed.Index (Output, [1 => LF]);
         if Stop = 0 then
            Stop := Output'Last + 1;
         end if;
         Add_Command
           (Turns, Open.Element (Id),
            (if Failed
               and then
                 Is_Exit_Status
                   (Output (Output'First .. Stop - 1), "Exit code ")
             then Output (Stop .. Output'Last)
             elsif Output = "(Bash completed with no output)" then ""
             else Output),
            Failed, At_Time);
         Open.Delete (Id);
      end Add_Result;

      --  The words of a prompt, unless Origin says that they are not the
      --  person's: a message of another agent or of the harness.
      procedure Add_Prompt (Content, Origin : JSON.Value; At_Time : String) is
      begin
         if Text_Member (Origin, "kind") in "" | "human" then
            Add (Turns, Person, Own_Words (Joined (Content)), At_Time);
         end if;
      end Add_Prompt;

      procedure Each (Line : JSON.Value) is
         Kind    : constant String := Text_Member (Line, "type");
         At_Time : constant String := Text_Member (Line, "timestamp");
         Content : constant JSON.Value :=
           Member (Member (Line, "message"), "content");
         Added   : constant JSON.Value := Member (Line, "attachment");
      begin
         if Is_Set (Line, "isSidechain")
           or else Is_Set (Line, "isMeta")
           or else Is_Set (Line, "isCompactSummary")
           or else Is_Set (Line, "isApiErrorMessage")
         then
            return;
         elsif Kind = "attachment" then
            --  A prompt sent while the agent was at work.
            if Text_Member (Added, "type") = "queued_command" then
               Add_Prompt
                 (Member (Added, "prompt"), Member (Added, "origin"),
                  At_Time);
            end if;
         elsif Kind = "user" then
            for I in 1 .. Count (Content) loop
               if Text_Member (JSON.Element (Content, I), "type") =
                 "tool_result"
               then
                  Add_Result (JSON.Element (Content, I), At_Time);
               end if;
            end loop;
            Add_Prompt (Content, Member (Line, "origin"), At_Time);
         elsif Kind = "assistant" then
            for I in 1 .. Count (Content) loop
               declare
                  Part : constant JSON.Value := JSON.Element (Content, I);
               begin
                  if Text_Member (Part, "type") = "text" then
                     Add (Turns, Agent, Text_Member (Part, "text"), At_Time);
                  elsif Text_Member (Part, "type") = "tool_use"
                    and then Text_Member (Part, "name") = "Bash"
                  then
                     Open.Include
                       (Text_Member (Part, "id"),
                        Text_Member (Member (Part, "input"), "command"));
                  end if;
               end;
            end loop;
         end if;
      end Each;
   begin
      For_Each_Line (Text, Each'Access);
      return Turns;
   end Of_Claude;

   overriding function Turns
     (Item : Reader; Text : String) return Turn_Vectors.Vector is
     (Of_Claude (Text));

   overriding function Text_Of
     (Item    : Reader;
      Session : String;
      Trace   : String;
      Runner  : in out Synapse.Ports.Process_Runner.Runner'Class)
      return Synapse.Core.Optional_Text.Option
   is (Synapse.Brain.Agents.Transcript_Files.File_Text (Trace));

end Synapse.Harness.Claude.Transcripts;
