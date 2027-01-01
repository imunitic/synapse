with Ada.Strings.Unbounded;
with Synapse.Core.Harnesses;
with Synapse.Core.JSON;
with Synapse.Pipeline.Json_Lines;
with Synapse.Pipeline.Permission_Levels;
with Synapse.Pipeline.Sessions;

package body Synapse.Harness.Opencode.Headless_Runners is

   use Ada.Strings.Unbounded;
   use Synapse.Pipeline.Harness_Commands;
   use type Synapse.Pipeline.Permission_Levels.Level;
   use type Synapse.Core.JSON.Kind;

   package JSON renames Synapse.Core.JSON;
   package Permission_Levels renames Synapse.Pipeline.Permission_Levels;
   package Resolved renames Synapse.Pipeline.Resolved;
   package Session_Process renames Synapse.Pipeline.Session_Process;
   package Sessions renames Synapse.Pipeline.Sessions;

   Program : constant String :=
     Synapse.Core.Harnesses.Program_Of (Synapse.Core.Harnesses.Opencode);

   function Text_Member (Item : JSON.Value; Key : String) return String
   renames Synapse.Pipeline.Json_Lines.Text_Member;

   function Object_Member (Item : JSON.Value; Key : String) return JSON.Value
   renames Synapse.Pipeline.Json_Lines.Object_Member;

   procedure For_Each_Line
     (Text : String; Each : not null access procedure (Item : JSON.Value))
   renames Synapse.Pipeline.Json_Lines.For_Each_Line;

   function Model_Reference (Step : Resolved.Step) return String is
     (To_String (Step.Model.Value)
      & (if Step.Effort.Found then "#" & To_String (Step.Effort.Value)
         else ""));

   procedure Add_Model_And_Effort
     (Into : in out Synapse.Core.Text_Lists.Vector; Step : Resolved.Step) is
   begin
      if Step.Model.Found then
         Add (Into, "-m");
         Add (Into, Model_Reference (Step));
      end if;
   end Add_Model_And_Effort;

   --  What OpenCode is told of a level: file tools stay inside the working
   --  directory. A read-only session has the permissions of a workspace-write
   --  one, and Recording_Runners checks that it left the repository as it was.
   --  Null when the level has no restriction.
   function Opencode_Permission
     (Level : Permission_Levels.Level) return JSON.Value
   is
      function Deny (Key : String) return JSON.Member is
        (Key => To_Unbounded_String (Key), Item => JSON.Make_String ("deny"));
   begin
      case Level is
         when Permission_Levels.Read_Only
            | Permission_Levels.Workspace_Write =>
            return JSON.Make_Object ([1 => Deny ("external_directory")]);
         when Permission_Levels.Full_Access =>
            return JSON.Null_Value;
      end case;
   end Opencode_Permission;

   function Config
     (Step : Resolved.Step; With_Model : Boolean) return String
   is
      Permission : constant JSON.Value :=
        Opencode_Permission (Level_Of (Step));
      Members    : JSON.Member_Array (1 .. 2);
      Count      : Natural := 0;
   begin
      if JSON.Kind_Of (Permission) = JSON.JSON_Object then
         Count := Count + 1;
         Members (Count) :=
           (Key => To_Unbounded_String ("permission"), Item => Permission);
      end if;
      if With_Model and then Step.Model.Found then
         Count := Count + 1;
         Members (Count) :=
           (Key  => To_Unbounded_String ("model"),
            Item => JSON.Make_String (To_String (Step.Model.Value)));
      end if;
      return (if Count = 0 then ""
              else JSON.To_String (JSON.Make_Object (Members (1 .. Count))));
   end Config;

   function Opencode_Command
     (Item : Resolved.Step; Prompt : String) return Command_Results.Result
   is
      Made     : Command;
      Settings : constant String :=
        Config (Item, With_Model => False);
   begin
      Made.Program := To_Unbounded_String (Program);
      Add (Made.Arguments, "run");
      Add (Made.Arguments, "--standalone");
      Add (Made.Arguments, "--format");
      Add (Made.Arguments, "json");
      Add (Made.Arguments, "--auto");
      Add (Made.Arguments, "--archived");
      Add_Model_And_Effort (Made.Arguments, Item);
      Add (Made.Arguments, Prompt);
      if Settings /= "" then
         Add (Made.Environment, "OPENCODE_CONFIG_CONTENT=" & Settings);
      end if;
      return Command_Results.Success (Made);
   end Opencode_Command;

   function Opencode_Resume
     (Item : Resolved.Step; Session, Answer : String)
      return Command_Results.Result
   is
      Made     : Command;
      Settings : constant String :=
        Config (Item, With_Model => False);
   begin
      Made.Program := To_Unbounded_String (Program);
      Add (Made.Arguments, "run");
      Add (Made.Arguments, "--standalone");
      Add (Made.Arguments, "--session");
      Add (Made.Arguments, Session);
      Add (Made.Arguments, "--format");
      Add (Made.Arguments, "json");
      Add (Made.Arguments, "--auto");
      Add_Model_And_Effort (Made.Arguments, Item);
      --  An answer that begins with a dash is read as an option unless it
      --  follows `--`.
      Add (Made.Arguments, "--");
      Add (Made.Arguments, Answer);
      if Settings /= "" then
         Add (Made.Environment, "OPENCODE_CONFIG_CONTENT=" & Settings);
      end if;
      return Command_Results.Success (Made);
   end Opencode_Resume;

   function Opencode_Reply
     (Ended : Session_Process.Process_Outcome) return Reply
   is
      Answer  : Unbounded_String;
      Message : Unbounded_String;
      Problem : Unbounded_String;
      Used    : Sessions.Usage_Report;

      procedure Read (Event : JSON.Value) is
         Kind : constant String := Text_Member (Event, "type");
         Part : constant JSON.Value := Object_Member (Event, "part");
      begin
         if Kind = "text" then
            declare
               From : constant String := Text_Member (Part, "messageID");
            begin
               if From /= To_String (Message) then
                  Message := To_Unbounded_String (From);
                  Answer := Null_Unbounded_String;
               end if;
               Append (Answer, Text_Member (Part, "text"));
            end;
         elsif Kind = "step_finish" then
            declare
               Counts : constant JSON.Value := Object_Member (Part, "tokens");
               Cached : constant JSON.Value :=
                 Object_Member (Counts, "cache");
            begin
               Used.Reported := True;
               Used.Input_Tokens :=
                 Sum
                   (Used.Input_Tokens,
                    Sum
                      (Count_Member (Counts, "input"),
                       Sum
                         (Count_Member (Cached, "read"),
                          Count_Member (Cached, "write"))));
               Used.Output_Tokens :=
                 Sum (Used.Output_Tokens, Count_Member (Counts, "output"));
            end;
         elsif Kind = "error" and then Length (Problem) = 0 then
            declare
               Err  : constant JSON.Value := Object_Member (Event, "error");
               Data : constant JSON.Value := Object_Member (Err, "data");
               Said : constant String :=
                 (if Text_Member (Data, "message") /= ""
                  then Text_Member (Data, "message")
                  elsif Text_Member (Err, "message") /= ""
                  then Text_Member (Err, "message")
                  else Text_Member (Err, "name"));
            begin
               Problem := To_Unbounded_String
                 (if Said /= "" then Said else "opencode reported an error");
            end;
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
      elsif Ended.Exit_Code /= 0 or else Length (Answer) = 0 then
         return Ended_Badly (Program, Ended);
      end if;
      return (Succeeded => True, Usage => Used,
              Session => Null_Unbounded_String, Answer => Answer);
   end Opencode_Reply;

   --  OpenCode keeps every session, so Mode changes nothing.
   overriding function Build
     (Item   : Runner;
      Step   : Resolved.Step;
      Prompt : String;
      Mode   : Session_Mode := Throwaway) return Command_Results.Result is
     (Opencode_Command (Step, Prompt));

   overriding function Resume
     (Item    : Runner;
      Step    : Resolved.Step;
      Session : String;
      Answer  : String;
      May_Ask : Boolean) return Command_Results.Result is
     (Opencode_Resume (Step, Session, Answer));

   --  OpenCode's session id is the `sessionID` of the first event that has
   --  one.
   overriding function Interpret
     (Item  : Runner;
      Ended : Session_Process.Process_Outcome) return Reply is
     (With_Session
        (Opencode_Reply (Ended),
         First_Member (To_String (Ended.Output), "", "sessionID")));

end Synapse.Harness.Opencode.Headless_Runners;
