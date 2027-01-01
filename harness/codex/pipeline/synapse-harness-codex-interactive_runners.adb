with Ada.Calendar;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Synapse.Core.Harnesses;
with Synapse.Core.JSON;
with Synapse.Core.Text_Lists;
with Synapse.Harness.Codex.Headless_Runners;
with Synapse.Pipeline.Json_Lines;

package body Synapse.Harness.Codex.Interactive_Runners is

   use Ada.Strings.Unbounded;
   use Synapse.Pipeline.Interactive_Harnesses;
   use type Synapse.Core.JSON.Kind;

   package JSON renames Synapse.Core.JSON;
   package File_System renames Synapse.Pipeline.File_System;
   package Commands renames Synapse.Pipeline.Harness_Commands;
   package Json_Lines renames Synapse.Pipeline.Json_Lines;
   package Resolved renames Synapse.Pipeline.Resolved;
   package Runs renames Synapse.Harness.Codex.Headless_Runners;

   Codex_Program : constant String :=
     Synapse.Core.Harnesses.Program_Of (Synapse.Core.Harnesses.Codex);

   LF : constant Character := Character'Val (10);

   --  Codex takes no session id, so the session is found by this text, which
   --  the prompt ends with and so the first message of the person holds.
   function Marker_Of (Session : Session_Handle) return String is
     ("pipeline-session: " & To_String (Session.Id));

   overriding function Build
     (Item    : Runner;
      Step    : Resolved.Step;
      Prompt  : String;
      Session : Session_Handle)
      return Commands.Command_Results.Result
   is
      Made : Commands.Command;

      procedure Add (Item : String) is
      begin
         Made.Arguments.Append (To_Unbounded_String (Item));
      end Add;
   begin
      Made.Program := To_Unbounded_String (Codex_Program);
      Add ("-s");
      Add (Runs.Sandbox (Step));
      Runs.Add_Model_And_Effort (Made.Arguments, Step);
      --  A prompt that begins with a dash is read as an option unless it
      --  follows `--`.
      Add ("--");
      Add (Prompt & LF & LF & Marker_Of (Session));
      return Commands.Command_Results.Success (Made);
   end Build;

   --  Reopening a Codex session has not been checked on an installed
   --  version, so the runner starts a new session instead.
   overriding function Resume
     (Item         : Runner;
      Step         : Resolved.Step;
      Instructions : String;
      Session      : Session_Handle;
      Files        : File_System.File_System'Class)
      return Commands.Command_Results.Result is
     (Commands.Command_Results.Failure
        (To_Unbounded_String ("cannot reopen a session")));

   overriding function Reopen
     (Item    : Runner;
      Step    : Resolved.Step;
      Session : Session_Handle) return Commands.Command_Results.Result
   is
      Made : Commands.Command;

      procedure Add (Item : String) is
      begin
         Made.Arguments.Append (To_Unbounded_String (Item));
      end Add;
   begin
      Made.Program := To_Unbounded_String (Codex_Program);
      Add ("resume");
      Add (To_String (Session.Id));
      Add ("-s");
      Add (Runs.Sandbox (Step));
      Runs.Add_Model_And_Effort (Made.Arguments, Step);
      return Commands.Command_Results.Success (Made);
   end Reopen;

   --  Whether a line of a rollout is a message of the person that holds
   --  Marker.
   function Is_Prompt_With
     (Event : JSON.Value; Marker : String) return Boolean
   is
      Payload : constant JSON.Value :=
        Json_Lines.Object_Member (Event, "payload");
      Content : constant JSON.Value :=
        Json_Lines.Object_Member (Payload, "content");
   begin
      if Json_Lines.Text_Member (Event, "type") /= "response_item"
        or else Json_Lines.Text_Member (Payload, "type") /= "message"
        or else Json_Lines.Text_Member (Payload, "role") /= "user"
        or else JSON.Kind_Of (Content) /= JSON.JSON_Array
      then
         return False;
      end if;
      for I in 1 .. JSON.Length (Content) loop
         if Ada.Strings.Fixed.Index
              (Json_Lines.Text_Member (JSON.Element (Content, I), "text"),
               Marker) > 0
         then
            return True;
         end if;
      end loop;
      return False;
   end Is_Prompt_With;

   function Holds_Prompt_With (Rollout, Marker : String) return Boolean is
      Found : Boolean := False;

      procedure Read (Event : JSON.Value) is
      begin
         if Is_Prompt_With (Event, Marker) then
            Found := True;
         end if;
      end Read;
   begin
      Json_Lines.For_Each_Line (Rollout, Read'Access);
      return Found;
   end Holds_Prompt_With;

   --  The day after Day, both as `YYYY/MM/DD`, or "" when Day is not a date.
   function Day_After (Day : String) return String is
      use Ada.Calendar;

      function Two (N : Natural) return String is
        [Character'Val (Character'Pos ('0') + N / 10),
         Character'Val (Character'Pos ('0') + N mod 10)];

      Next : Time;
   begin
      if Day'Length /= 10
        or else Day (Day'First + 4) /= '/'
        or else Day (Day'First + 7) /= '/'
      then
         return "";
      end if;
      --  Noon, so that a change of the clock cannot move the date.
      Next :=
        Time_Of
          (Year_Number'Value (Day (Day'First .. Day'First + 3)),
           Month_Number'Value (Day (Day'First + 5 .. Day'First + 6)),
           Day_Number'Value (Day (Day'First + 8 .. Day'First + 9)),
           43_200.0)
        + 86_400.0;
      return
        Ada.Strings.Fixed.Trim (Year (Next)'Image, Ada.Strings.Left) & "/"
        & Two (Month (Next)) & "/" & Two (Ada.Calendar.Day (Next));
   exception
      when Constraint_Error | Time_Error =>
         return "";
   end Day_After;

   --  A session whose id is Codex's own is in the file whose name ends with
   --  it, in the folder of the day it began, which is the day the runner
   --  started it or, past midnight, the next.
   function Locate_By_Id
     (Session : Session_Handle;
      Files   : File_System.File_System'Class) return Transcript_Source
   is
      Ending : constant String := "-" & To_String (Session.Id) & ".jsonl";

      function In_Day (Day : String) return Transcript_Source is
         Directory : constant String :=
           To_String (Session.Home) & "/.codex/sessions/" & Day;
      begin
         if Day = "" then
            return (Kind => Not_Yet);
         end if;
         for Name of Files.List (Directory, ".jsonl") loop
            if Length (Name) >= Ending'Length
              and then Tail (Name, Ending'Length) = Ending
            then
               return
                 (Kind => From_File,
                  Path => To_Unbounded_String
                            (Directory & "/" & To_String (Name)));
            end if;
         end loop;
         return (Kind => Not_Yet);
      end In_Day;

      Found : constant Transcript_Source := In_Day (To_String (Session.Day));
   begin
      if Found.Kind /= Not_Yet then
         return Found;
      end if;
      return In_Day (Day_After (To_String (Session.Day)));
   end Locate_By_Id;

   --  Codex writes a session to a file named after when it began, in the
   --  folder of that day, so the newest files of the day are tried first.
   overriding function Locate
     (Item    : Runner;
      Session : Session_Handle;
      Files   : File_System.File_System'Class)
      return Transcript_Source
   is
      Directory : constant String :=
        To_String (Session.Home) & "/.codex/sessions/"
        & To_String (Session.Day);
      Names     : constant Synapse.Core.Text_Lists.Vector :=
        Files.List (Directory, ".jsonl");
   begin
      if Session.Harness_Id then
         return Locate_By_Id (Session, Files);
      end if;
      for I in reverse Names.First_Index .. Names.Last_Index loop
         declare
            Path : constant String :=
              Directory & "/" & To_String (Names (I));
            Read : constant File_System.Maybe_Content := Files.Read (Path);
         begin
            if Read.Found
              and then Holds_Prompt_With
                         (To_String (Read.Value), Marker_Of (Session))
            then
               return (Kind => From_File, Path => To_Unbounded_String (Path));
            end if;
         end;
      end loop;
      return (Kind => Not_Yet);
   end Locate;

   --  A turn begins with a `task_started` event and ends with a
   --  `task_complete` one that holds the agent's last message, and each of
   --  those is one finished turn.
   overriding function Read_Turns
     (Item       : Runner;
      Transcript : String) return Turn_State
   is
      Result : Turn_State;

      procedure Read (Event : JSON.Value) is
         Payload : constant JSON.Value :=
           Json_Lines.Object_Member (Event, "payload");
         What    : constant String := Json_Lines.Text_Member (Payload, "type");
      begin
         if Json_Lines.Text_Member (Event, "type") /= "event_msg" then
            return;
         elsif What = "task_started" then
            Result.Finished := False;
            Result.Final := Null_Unbounded_String;
         elsif What = "task_complete" then
            Result.Finished := True;
            Result.Final :=
              To_Unbounded_String
                (Json_Lines.Text_Member (Payload, "last_agent_message"));
            Result.Finished_Turns := Result.Finished_Turns + 1;
         end if;
      end Read;
   begin
      Json_Lines.For_Each_Line (Transcript, Read'Access);
      return Result;
   end Read_Turns;

end Synapse.Harness.Codex.Interactive_Runners;
