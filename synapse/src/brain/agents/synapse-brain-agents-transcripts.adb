with Ada.Calendar.Conversions;
with Ada.Calendar.Formatting;
with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with Ada.Strings.Unbounded;

with Interfaces.C;

with Synapse.Brain.Json_Lines;
with Synapse.Brain.Lookups;
with Synapse.Brain.Secrets;
with Synapse.Brain.Texts;
with Synapse.Core.JSON;

package body Synapse.Brain.Agents.Transcripts is

   use Ada.Strings.Unbounded;
   use Conversations;
   use Json_Lines;

   package Fixed renames Ada.Strings.Fixed;
   package JSON renames Synapse.Core.JSON;

   use type JSON.Kind;

   LF : constant Character := Character'Val (10);

   Blanks : constant Ada.Strings.Maps.Character_Set :=
     Ada.Strings.Maps.To_Set
       (" " & LF & Character'Val (13) & Character'Val (9));

   ---------------------------------------------------------------------------
   --  Texts
   ---------------------------------------------------------------------------

   function Trimmed (Text : String) return String is
     (Fixed.Trim (Text, Blanks, Blanks));

   --  Whether Text is Before, a number, and nothing else.
   function Is_Exit_Status (Text, Before : String) return Boolean is
     (Text'Length > Before'Length
      and then Fixed.Head (Text, Before'Length) = Before
      and then
        (for all C of Text (Text'First + Before'Length .. Text'Last) =>
           C in '0' .. '9' | '-'));

   --  Text up to the first line that begins with Mark.
   function Up_To_Line (Text, Mark : String) return String is
      At_Mark : Natural := Fixed.Index (Text, Mark);
   begin
      while At_Mark > Text'First and then Text (At_Mark - 1) /= LF loop
         At_Mark := Fixed.Index (Text, Mark, At_Mark + 1);
      end loop;
      return
        (if At_Mark = 0 then Text else Text (Text'First .. At_Mark - 1));
   end Up_To_Line;

   --  Text without each `<Tag>...</Tag>`; one that does not end goes to the
   --  end of Text.
   function Without_Block (Text, Tag : String) return String is
      Opening : constant String := "<" & Tag & ">";
      Closing : constant String := "</" & Tag & ">";
      Result  : Unbounded_String;
      From    : Positive := Text'First;
      Start   : Natural;
      Stop    : Natural;
   begin
      loop
         Start :=
           (if From > Text'Last then 0
            else Fixed.Index (Text, Opening, From));
         if Start = 0 then
            Append (Result, Text (From .. Text'Last));
            exit;
         end if;
         Append (Result, Text (From .. Start - 1));
         Stop := Fixed.Index (Text, Closing, Start);
         exit when Stop = 0;
         From := Stop + Closing'Length;
      end loop;
      return To_String (Result);
   end Without_Block;

   --  Text without what the hooks of Synapse and Claude Code put into it.
   --  Synapse adds its blocks at the end.
   function Without_Added (Text : String) return String is
     (Without_Block
        (Up_To_Line (Up_To_Line (Text, "[SYNAPSE-"), Lookups.Heading),
         "system-reminder"));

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

   --  Adds a turn. Only a Result may be empty: it still says that the
   --  command worked.
   procedure Add
     (Turns   : in out Turn_Vectors.Vector;
      Kind    : Turn_Kind;
      Text    : String;
      At_Time : String)
   is
      Kept : constant String :=
        Texts.Shortened
          (Secrets.Redacted (Trimmed (Text)), Longest_Turn);
   begin
      if Kept /= "" or else Kind in Result | Error then
         Turns.Append
           (Turn'
              (Kind    => Kind,
               Text    => To_Unbounded_String (Kept),
               At_Time => To_Unbounded_String (At_Time)));
      end if;
   end Add;

   --  Adds a command and what it gave, unless a pinned fragment stopped it.
   procedure Add_Command
     (Turns   : in out Turn_Vectors.Vector;
      Command : String;
      Output  : String;
      Failed  : Boolean;
      At_Time : String) is
   begin
      if Trimmed (Command) = ""
        or else
          (Failed and then Fixed.Index (Output, Stop_Heading) > 0)
      then
         return;
      end if;
      Add (Turns, Conversations.Command, Command, At_Time);
      Add
        (Turns, (if Failed then Error else Result), Without_Added (Output),
         At_Time);
   end Add_Command;

   --  The text of Content: a string, or the texts of an array, each on a line
   --  of its own.
   function Joined (Content : JSON.Value) return String is
      Result : Unbounded_String;
   begin
      if JSON.Kind_Of (Content) = JSON.JSON_String then
         return JSON.As_String (Content);
      end if;
      for I in 1 .. Count (Content) loop
         declare
            Part : constant String :=
              Text_Member (JSON.Element (Content, I), "text");
         begin
            if Length (Result) > 0
              and then Element (Result, Length (Result)) /= LF
            then
               Append (Result, LF);
            end if;
            Append (Result, Part);
         end;
      end loop;
      return To_String (Result);
   end Joined;

   ---------------------------------------------------------------------------
   --  Claude Code
   ---------------------------------------------------------------------------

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

   ---------------------------------------------------------------------------
   --  Codex
   ---------------------------------------------------------------------------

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

   ---------------------------------------------------------------------------
   --  OpenCode
   ---------------------------------------------------------------------------

   --  A number of milliseconds since 1970 as a time, or "".
   function Time_Of (Milliseconds : JSON.Value) return String is
   begin
      if JSON.Kind_Of (Milliseconds) /= JSON.JSON_Integer then
         return "";
      end if;
      declare
         Total  : constant Long_Long_Integer :=
           JSON.As_Integer (Milliseconds);
         Rest   : constant String :=
           Long_Long_Integer'Image (1_000 + Total mod 1_000);
         Second : constant String :=
           Ada.Calendar.Formatting.Image
             (Ada.Calendar.Conversions.To_Ada_Time_64
                (Interfaces.C.long_long (Total / 1_000)),
              Time_Zone => 0);
      begin
         return
           Fixed.Head (Second, 10) & "T" & Fixed.Tail (Second, 8) & "."
           & Fixed.Tail (Rest, 3) & "Z";
      end;
   exception
      when others =>
         return "";
   end Time_Of;

   function Of_Opencode (Text : String) return Turn_Vectors.Vector is
      Turns : Turn_Vectors.Vector;

      --  The output of a finished command, without the part that tells its
      --  exit status.
      function Output_Of (Content : JSON.Value) return String is
         Result : Unbounded_String;
      begin
         for I in 1 .. Count (Content) loop
            declare
               Part : constant String :=
                 Text_Member (JSON.Element (Content, I), "text");
            begin
               if not Is_Exit_Status (Trimmed (Part), "Exit code: ") then
                  Append (Result, Part & LF);
               end if;
            end;
         end loop;
         return To_String (Result);
      end Output_Of;

      procedure Add_Tool (Part : JSON.Value) is
         State   : constant JSON.Value := Member (Part, "state");
         Status  : constant String := Text_Member (State, "status");
         Code    : constant JSON.Value :=
           Member (Member (State, "metadata"), "exit");
         Command : constant String :=
           Text_Member (Member (State, "input"), "command");
         At_Time : constant String :=
           Time_Of (Member (Member (Part, "time"), "completed"));
      begin
         if Text_Member (Part, "name") not in "shell" | "bash" then
            return;
         elsif Status = "completed" then
            Add_Command
              (Turns, Command, Output_Of (Member (State, "content")),
               Failed  =>
                 JSON.Kind_Of (Code) = JSON.JSON_Integer
                 and then JSON.As_Integer (Code) not in 0,
               At_Time => At_Time);
         elsif Status = "error" then
            Add_Command
              (Turns, Command,
               Text_Member (Member (State, "error"), "message"),
               Failed => True, At_Time => At_Time);
         end if;
      end Add_Tool;

      procedure Add_Message (Message : JSON.Value) is
         Kind    : constant String := Text_Member (Message, "type");
         Content : constant JSON.Value := Member (Message, "content");
         At_Time : constant String :=
           Time_Of (Member (Member (Message, "time"), "created"));
      begin
         if Kind = "user" then
            Add
              (Turns, Person, Without_Added (Text_Member (Message, "text")),
               At_Time);
         elsif Kind = "assistant" then
            for I in 1 .. Count (Content) loop
               declare
                  Part : constant JSON.Value := JSON.Element (Content, I);
               begin
                  if Text_Member (Part, "type") = "text" then
                     Add (Turns, Agent, Text_Member (Part, "text"), At_Time);
                  elsif Text_Member (Part, "type") = "tool" then
                     Add_Tool (Part);
                  end if;
               end;
            end loop;
         end if;
      end Add_Message;

      Parsed : constant JSON.Parse_Result := JSON.Parse (Text);
   begin
      if Parsed.Ok then
         declare
            Messages : constant JSON.Value := Member (Parsed.Item, "messages");
         begin
            for I in 1 .. Count (Messages) loop
               Add_Message (JSON.Element (Messages, I));
            end loop;
         end;
      end if;
      return Turns;
   end Of_Opencode;

   function Read
     (Harness : Harness_Kind; Text : String) return Turn_Vectors.Vector is
     (case Harness is
         when Unknown  => Turn_Vectors.Empty_Vector,
         when Claude   => Of_Claude (Text),
         when Codex    => Of_Codex (Text),
         when Opencode => Of_Opencode (Text));

end Synapse.Brain.Agents.Transcripts;
