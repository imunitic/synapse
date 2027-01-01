with Ada.Strings.Unbounded;

with Synapse.Brain.Agents.Transcript_Files;
with Synapse.Brain.Agents.Transcripts;
with Synapse.Brain.Json_Lines;

package body Synapse.Harness.Codex.Transcripts is

   use Ada.Strings.Unbounded;
   use Synapse.Brain.Agents.Conversations;
   use Synapse.Brain.Agents.Transcripts;
   use Synapse.Brain.Json_Lines;

   use type JSON.Kind;

   --  The rollout has everything twice: as what the model got and gave, and
   --  as finished items. The items are read, because only they keep the
   --  person's words apart from what Codex adds, and have the exit status.
   function Of_Codex (Text : String) return Turn_Vectors.Vector is
      Turns : Turn_Vectors.Vector;

      --  The command line without the shell that Codex starts for it.
      function Command_Line (Words : JSON.Value) return String is
         Result : Unbounded_String;
      begin
         if Count (Words) = 3
           and then Text_Of (JSON.Element (Words, 2)) in
             "-lc" | "-c" | "-Command" | "/c"
         then
            return Text_Of (JSON.Element (Words, 3));
         end if;
         for I in 1 .. Count (Words) loop
            Append
              (Result,
               (if I > 1 then " " else "")
               & Text_Of (JSON.Element (Words, I)));
         end loop;
         return To_String (Result);
      end Command_Line;

      procedure Each (Line : JSON.Value) is
         Payload : constant JSON.Value := Member (Line, "payload");
         Item    : constant JSON.Value := Member (Payload, "item");
         Kind    : constant String := Text_Member (Item, "type");
         Status  : constant JSON.Value := Member (Item, "exit_code");
         At_Time : constant String := Text_Member (Line, "timestamp");
      begin
         if Text_Member (Payload, "type") /= "item_completed" then
            return;
         elsif Kind = "UserMessage" then
            Add
              (Turns, Person,
               Without_Added (Joined (Member (Item, "content"))), At_Time);
         elsif Kind = "AgentMessage" then
            Add (Turns, Agent, Joined (Member (Item, "content")), At_Time);
         elsif Kind = "CommandExecution" then
            Add_Command
              (Turns,
               Command_Line (Member (Item, "command")),
               Text_Member (Item, "aggregated_output"),
               Failed  =>
                 (if JSON.Kind_Of (Status) = JSON.JSON_Integer
                  then JSON.As_Integer (Status) not in 0
                  else Text_Member (Item, "status") /= "completed"),
               At_Time => At_Time);
         end if;
      end Each;
   begin
      For_Each_Line (Text, Each'Access);
      return Turns;
   end Of_Codex;

   overriding function Turns
     (Item : Reader; Text : String) return Turn_Vectors.Vector is
     (Of_Codex (Text));

   overriding function Text_Of
     (Item    : Reader;
      Session : String;
      Trace   : String;
      Runner  : in out Synapse.Ports.Process_Runner.Runner'Class)
      return Synapse.Core.Optional_Text.Option
   is (Synapse.Brain.Agents.Transcript_Files.File_Text (Trace));

end Synapse.Harness.Codex.Transcripts;
