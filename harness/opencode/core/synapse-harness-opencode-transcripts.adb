with Ada.Calendar.Conversions;
with Ada.Calendar.Formatting;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Interfaces.C;

with Synapse.Brain.Agents.Transcripts;
with Synapse.Brain.Json_Lines;
with Synapse.Core.Harnesses;
with Synapse.Core.Text_Lists;

package body Synapse.Harness.Opencode.Transcripts is

   use Ada.Strings.Unbounded;
   use Synapse.Brain.Agents.Conversations;
   use Synapse.Brain.Agents.Transcripts;
   use Synapse.Brain.Json_Lines;

   package Fixed renames Ada.Strings.Fixed;
   package Process_Runner renames Synapse.Ports.Process_Runner;

   use type JSON.Kind;

   LF : constant Character := Character'Val (10);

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

   overriding function Turns
     (Item : Reader; Text : String) return Turn_Vectors.Vector is
     (Of_Opencode (Text));

   --  Its own server, so that none is left running, and the id after `--`,
   --  so that it is never read as an option.
   overriding function Text_Of
     (Item    : Reader;
      Session : String;
      Trace   : String;
      Runner  : in out Synapse.Ports.Process_Runner.Runner'Class)
      return Synapse.Core.Optional_Text.Option is
   begin
      if Session = "" then
         return Synapse.Core.Optional_Text.None;
      end if;
      declare
         Args : constant Synapse.Core.Text_Lists.Vector :=
           [To_Unbounded_String ("session"),
            To_Unbounded_String ("export"),
            To_Unbounded_String ("--standalone"),
            To_Unbounded_String ("--"),
            To_Unbounded_String (Session)];
         Got  : constant Process_Runner.Result :=
           Runner.Run
             (Synapse.Core.Harnesses.Program_Of
                (Synapse.Core.Harnesses.Opencode),
              Args, (others => <>));
      begin
         return
           (if Process_Runner.Succeeded (Got)
            then Synapse.Core.Optional_Text.Of_Value (Got.Output)
            else Synapse.Core.Optional_Text.None);
      end;
   end Text_Of;

end Synapse.Harness.Opencode.Transcripts;
