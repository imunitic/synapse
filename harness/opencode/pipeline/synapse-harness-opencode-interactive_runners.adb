with Ada.Strings.Unbounded;
with Synapse.Core.Harnesses;
with Synapse.Core.JSON;
with Synapse.Harness.Opencode.Headless_Runners;
with Synapse.Pipeline.Json_Lines;

package body Synapse.Harness.Opencode.Interactive_Runners is

   use Ada.Strings.Unbounded;
   use Synapse.Pipeline.Interactive_Harnesses;
   use type Synapse.Core.JSON.Kind;

   package JSON renames Synapse.Core.JSON;
   package File_System renames Synapse.Pipeline.File_System;
   package Commands renames Synapse.Pipeline.Harness_Commands;
   package Json_Lines renames Synapse.Pipeline.Json_Lines;
   package Resolved renames Synapse.Pipeline.Resolved;
   package Runs renames Synapse.Harness.Opencode.Headless_Runners;

   Opencode_Program : constant String :=
     Synapse.Core.Harnesses.Program_Of (Synapse.Core.Harnesses.Opencode);

   --  OpenCode takes only an id that begins with `ses`, followed by letters
   --  and digits, so the id is the session's own without its dashes.
   function Opencode_Id (Session : Session_Handle) return String is
      Result : String := To_String (Session.Id);
      Last   : Natural := 0;
   begin
      for C of Result loop
         if C /= '-' then
            Last := Last + 1;
            Result (Last) := C;
         end if;
      end loop;
      return "ses_" & Result (Result'First .. Result'First + Last - 1);
   end Opencode_Id;

   --  The id OpenCode knows the session by: its own, or the one made from the
   --  runner's.
   function Opencode_Session (Session : Session_Handle) return String is
     (if Session.Harness_Id then To_String (Session.Id)
      else Opencode_Id (Session));

   --  OpenCode is run on a private server, which reads this process's
   --  environment, with the session id the runner gives it. Its permissions
   --  and model are set through the environment, and its prompt as one
   --  argument so that a prompt that begins with a dash is not read as an
   --  option. It is not told to approve what is not denied, so the person is
   --  asked.
   function Opencode_Opening
     (Step : Resolved.Step; Id : String) return Commands.Command
   is
      Made   : Commands.Command;
      Config : constant String :=
        Runs.Config (Step, With_Model => True);

      procedure Add (Item : String) is
      begin
         Made.Arguments.Append (To_Unbounded_String (Item));
      end Add;
   begin
      Made.Program := To_Unbounded_String (Opencode_Program);
      Add ("--standalone");
      Add ("--session");
      Add (Id);
      --  The root `model` of the configuration keeps no variant, so a step
      --  that names one is given its model as an argument as well.
      if Step.Effort.Found and then Step.Model.Found then
         Add ("--model");
         Add (Runs.Model_Reference (Step));
      end if;
      if Config /= "" then
         Made.Environment.Append
           (To_Unbounded_String ("OPENCODE_CONFIG_CONTENT=" & Config));
      end if;
      return Made;
   end Opencode_Opening;

   overriding function Build
     (Item    : Runner;
      Step    : Resolved.Step;
      Prompt  : String;
      Session : Session_Handle)
      return Commands.Command_Results.Result
   is
      Made : Commands.Command :=
        Opencode_Opening (Step, Opencode_Session (Session));
   begin
      Made.Arguments.Append (To_Unbounded_String ("--prompt=" & Prompt));
      return Commands.Command_Results.Success (Made);
   end Build;

   overriding function Reopen
     (Item    : Runner;
      Step    : Resolved.Step;
      Session : Session_Handle) return Commands.Command_Results.Result is
     (Commands.Command_Results.Success
        (Opencode_Opening (Step, Opencode_Session (Session))));

   --  Reopening an OpenCode session has not been checked on an installed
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

   --  The session is kept in a database, which `session export` prints as one
   --  JSON document. A session that does not exist yet makes it fail.
   overriding function Locate
     (Item    : Runner;
      Session : Session_Handle;
      Files   : File_System.File_System'Class)
      return Transcript_Source
   is
      Made : Commands.Command;
   begin
      Made.Program := To_Unbounded_String (Opencode_Program);
      Made.Arguments.Append (To_Unbounded_String ("session"));
      Made.Arguments.Append (To_Unbounded_String ("export"));
      Made.Arguments.Append
        (To_Unbounded_String (Opencode_Session (Session)));
      return (Kind => From_Command, Run => Made);
   end Locate;

   --  The messages of the export are the person's prompts (`user`), the
   --  agent's messages (`assistant`) and a record `idle` that follows the last
   --  message of a turn. Each `idle` that ends a turn is one finished turn.
   overriding function Read_Turns
     (Item       : Runner;
      Transcript : String) return Turn_State
   is
      Result : Turn_State;
      Parsed : constant JSON.Parse_Result := JSON.Parse (Transcript);
      Last   : Unbounded_String;
   begin
      if not Parsed.Ok
        or else JSON.Kind_Of (Parsed.Item) /= JSON.JSON_Object
      then
         return Result;
      end if;
      declare
         Messages : constant JSON.Value :=
           Json_Lines.Object_Member (Parsed.Item, "messages");
      begin
         if JSON.Kind_Of (Messages) /= JSON.JSON_Array then
            return Result;
         end if;
         for I in 1 .. JSON.Length (Messages) loop
            declare
               Message : constant JSON.Value := JSON.Element (Messages, I);
               Kind    : constant String :=
                 Json_Lines.Text_Member (Message, "type");
               Blocks  : constant JSON.Value :=
                 Json_Lines.Object_Member (Message, "content");
            begin
               if Kind = "idle" then
                  if not Result.Finished then
                     Result.Finished_Turns := Result.Finished_Turns + 1;
                  end if;
                  Result.Finished := True;
                  Result.Final := Last;
               elsif Kind in "user" | "assistant" then
                  Result.Finished := False;
                  Result.Final := Null_Unbounded_String;
                  Last := Null_Unbounded_String;
                  if Kind = "assistant"
                    and then JSON.Kind_Of (Blocks) = JSON.JSON_Array
                  then
                     for J in 1 .. JSON.Length (Blocks) loop
                        if Json_Lines.Text_Member
                             (JSON.Element (Blocks, J), "type") = "text"
                        then
                           Append
                             (Last,
                              Json_Lines.Text_Member
                                (JSON.Element (Blocks, J), "text"));
                        end if;
                     end loop;
                  end if;
               end if;
            end;
         end loop;
      end;
      return Result;
   end Read_Turns;

end Synapse.Harness.Opencode.Interactive_Runners;
