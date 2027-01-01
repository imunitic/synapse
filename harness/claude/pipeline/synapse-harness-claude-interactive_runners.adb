with Ada.Strings.Unbounded;
with Synapse.Core.Harnesses;
with Synapse.Core.JSON;
with Synapse.Harness.Claude.Headless_Runners;
with Synapse.Pipeline.Json_Lines;

package body Synapse.Harness.Claude.Interactive_Runners is

   use Ada.Strings.Unbounded;
   use Synapse.Pipeline.Interactive_Harnesses;
   use type Synapse.Core.JSON.Kind;

   package JSON renames Synapse.Core.JSON;
   package File_System renames Synapse.Pipeline.File_System;
   package Commands renames Synapse.Pipeline.Harness_Commands;
   package Json_Lines renames Synapse.Pipeline.Json_Lines;
   package Resolved renames Synapse.Pipeline.Resolved;
   package Runs renames Synapse.Harness.Claude.Headless_Runners;

   Claude_Program : constant String :=
     Synapse.Core.Harnesses.Program_Of (Synapse.Core.Harnesses.Claude);

   --  Claude names the folder that holds a project's sessions after the
   --  project's directory, with every character that is not a letter or a
   --  digit replaced by `-`.
   function Folder_Name (Directory : String) return String is
      Result : String := Directory;
   begin
      for C of Result loop
         if C not in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' then
            C := '-';
         end if;
      end loop;
      return Result;
   end Folder_Name;

   --  The command that runs Step in the session Session, opened with Opening
   --  (`--session-id` for a new one, `--resume` for one to reopen), with no
   --  message yet.
   function Claude_Opening
     (Step    : Resolved.Step;
      Opening : String;
      Session : Session_Handle) return Commands.Command
   is
      Made : Commands.Command;
   begin
      Made.Program := To_Unbounded_String (Claude_Program);
      Made.Arguments.Append (To_Unbounded_String (Opening));
      Made.Arguments.Append (Session.Id);
      Runs.Add_Permissions (Made.Arguments, Step);
      Runs.Add_Model_And_Effort (Made.Arguments, Step);
      --  Claude does not keep a session that a Claude session started, and
      --  the transcript is where the result is read from.
      Made.Environment.Append
        (To_Unbounded_String ("CLAUDE_CODE_FORCE_SESSION_PERSISTENCE=1"));
      return Made;
   end Claude_Opening;

   --  The same, with Message as the person's next message.
   function Claude_Command
     (Step    : Resolved.Step;
      Opening : String;
      Session : Session_Handle;
      Message : String) return Commands.Command
   is
      Made : Commands.Command := Claude_Opening (Step, Opening, Session);
   begin
      --  A message that begins with a dash is read as an option unless it
      --  follows `--`.
      Made.Arguments.Append (To_Unbounded_String ("--"));
      Made.Arguments.Append (To_Unbounded_String (Message));
      return Made;
   end Claude_Command;

   overriding function Build
     (Item    : Runner;
      Step    : Resolved.Step;
      Prompt  : String;
      Session : Session_Handle)
      return Commands.Command_Results.Result is
     (Commands.Command_Results.Success
        (Claude_Command (Step, "--session-id", Session, Prompt)));

   --  `--resume` goes on in the same session, under the same id, so the
   --  transcript stays the same file.
   overriding function Resume
     (Item         : Runner;
      Step         : Resolved.Step;
      Instructions : String;
      Session      : Session_Handle;
      Files        : File_System.File_System'Class)
      return Commands.Command_Results.Result is
     (Commands.Command_Results.Success
        (Claude_Command (Step, "--resume", Session, Instructions)));

   --  A session started headless with `--session-id` is kept under that id,
   --  so it is reopened as one started interactive is.
   overriding function Reopen
     (Item    : Runner;
      Step    : Resolved.Step;
      Session : Session_Handle) return Commands.Command_Results.Result is
     (Commands.Command_Results.Success
        (Claude_Opening (Step, "--resume", Session)));

   overriding function Locate
     (Item    : Runner;
      Session : Session_Handle;
      Files   : File_System.File_System'Class)
      return Transcript_Source is
     (Kind => From_File,
      Path => To_Unbounded_String
                (To_String (Session.Home) & "/.claude/projects/"
                 & Folder_Name (To_String (Session.Directory)) & "/"
                 & To_String (Session.Id) & ".jsonl"));

   --  The transcript is one record per line. A message of the agent is
   --  written as one record for each of its blocks, all with the message's id
   --  and its `stop_reason`, and a prompt of the person or the result of a
   --  tool is a `user` record. The agent has finished a turn when its latest
   --  message stopped with `end_turn` and has said something, which is not
   --  true yet while only its thinking has been written. Each such message
   --  is one finished turn.
   overriding function Read_Turns
     (Item       : Runner;
      Transcript : String) return Turn_State
   is
      Result  : Turn_State;
      Message : Unbounded_String;
      Spoke   : Boolean := False;
      Counted : Boolean := False;

      procedure Add_Text (Blocks : JSON.Value) is
      begin
         if JSON.Kind_Of (Blocks) /= JSON.JSON_Array then
            return;
         end if;
         for I in 1 .. JSON.Length (Blocks) loop
            declare
               Block : constant JSON.Value := JSON.Element (Blocks, I);
            begin
               if Json_Lines.Text_Member (Block, "type") = "text" then
                  Append
                    (Result.Final, Json_Lines.Text_Member (Block, "text"));
                  Spoke := True;
               end if;
            end;
         end loop;
      end Add_Text;

      procedure Read (Event : JSON.Value) is
         Kind    : constant String := Json_Lines.Text_Member (Event, "type");
         Inner   : constant JSON.Value :=
           Json_Lines.Object_Member (Event, "message");
         Aside   : constant JSON.Value :=
           Json_Lines.Object_Member (Event, "isSidechain");
      begin
         if Kind not in "user" | "assistant"
           or else (JSON.Kind_Of (Aside) = JSON.JSON_Boolean
                    and then JSON.As_Boolean (Aside))
         then
            return;
         end if;
         if Kind = "user" then
            Result.Finished := False;
            Result.Final := Null_Unbounded_String;
            Message := Null_Unbounded_String;
            Spoke := False;
            Counted := False;
            return;
         end if;

         if Json_Lines.Text_Member (Inner, "id") /= To_String (Message) then
            Message :=
              To_Unbounded_String (Json_Lines.Text_Member (Inner, "id"));
            Result.Final := Null_Unbounded_String;
            Spoke := False;
            Counted := False;
         end if;
         Add_Text (Json_Lines.Object_Member (Inner, "content"));
         Result.Finished :=
           Spoke and then Json_Lines.Text_Member (Inner, "stop_reason") =
                          "end_turn";
         --  A message is written as one record for each of its blocks, so it
         --  is counted once.
         if Result.Finished and then not Counted then
            Result.Finished_Turns := Result.Finished_Turns + 1;
            Counted := True;
         end if;
      end Read;
   begin
      Json_Lines.For_Each_Line (Transcript, Read'Access);
      if not Result.Finished then
         Result.Final := Null_Unbounded_String;
      end if;
      return Result;
   end Read_Turns;

end Synapse.Harness.Claude.Interactive_Runners;
