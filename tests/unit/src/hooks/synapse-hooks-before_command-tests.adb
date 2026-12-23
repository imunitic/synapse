with Ada.Containers;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Agents;
with Synapse.Brain.Entries;
with Synapse.Test_Brain;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;

package body Synapse.Hooks.Before_Command.Tests is

   package Agents renames Synapse.Brain.Agents;

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Test_Brain;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;

   package Entries renames Synapse.Brain.Entries;

   use type Ada.Containers.Count_Type;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   --  What the hook prints for Command in the session s1.
   function Asked
     (F       : aliased in out Fixture;
      Command : String;
      Harness : Agents.Harness_Kind := Agents.Claude;
      Extra   : String := "") return String is
   begin
      F.Console.Clear;
      F.Console.Set_Stdin
        ("{""session_id"": ""s1"", ""cwd"": ""/home/user/project"","
         & " ""hook_event_name"": ""PreToolUse"", " & Extra
         & """tool_name"": ""Bash"","
         & " ""tool_input"": {""command"": """ & Command & """}}");
      Run (Env (F), Harness);
      Assert (F.Console.Err_Text = "", "no error: " & F.Console.Err_Text);
      return F.Console.Out_Text;
   end Asked;

   function Is_Denial (Text : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, """permissionDecision"":""deny""") > 0);

   procedure A_Pinned_Fragment_Stops_A_Command_Once
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      Learn (Dir, "1", "deploy");
      Pin (Dir, "1");
      Assert (Asked (F, "make test") = "", "a command it is not about");
      Assert
        (Asked (F, "make deploy")
         = "{""hookSpecificOutput"":{""hookEventName"":""PreToolUse"""
           & ",""permissionDecision"":""deny"",""permissionDecisionReason"":"
           & """The Synapse brain stopped this command once, because of a "
           & "pinned fragment:\n- Text of 1 [f-1; session claude:s0]\n"
           & "Send the same command again to run it.""}}" & ASCII.LF,
         "the first time: " & F.Console.Out_Text);
      declare
         Stops : constant Entries.Entry_Vectors.Vector :=
           Recorded (Dir, Entries.Stopped);
      begin
         Assert (Stops.Length = 1, "one entry");
         Assert
           (Stops (1).Target = "f-1" and then Stops (1).Session = "s1",
            "what stopped whom");
      end;
      Assert (Asked (F, "make deploy") = "", "the second time it runs");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Pinned_Fragment_Stops_A_Command_Once;

   procedure The_Same_For_Every_Harness
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      Learn (Dir, "1", "hello-ok");
      Pin (Dir, "1");
      for H in Agents.Claude .. Agents.Codex loop
         --  Both samples have the same session id.
         F.Console.Clear;
         F.Console.Set_Stdin
           (Synapse.Adapters.File_Bytes.Read
              ("fixtures/brain/hooks/" & Agents.Image (H)
               & "-PreToolUse.json",
               100_000));
         Run (Env (F), H);
         Assert
           (Is_Denial (F.Console.Out_Text)
            = Agents."=" (H, Agents.Claude),
            "stopped in one, known in the other: " & H'Image);
      end loop;
      Assert
        (Is_Denial (Asked (F, "echo hello-ok", Agents.Opencode)),
         "another session, in OpenCode");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Same_For_Every_Harness;

   procedure Only_Before_What_Is_Hard_To_Undo
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      Learn
        (Dir, "1", "widget",
         Any => False, State => Synapse.Brain.Before_Undoable);
      Pin (Dir, "1");
      Assert (Asked (F, "ls widget") = "", "a harmless command");
      Assert (Is_Denial (Asked (F, "rm widget")), "one that is not");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Only_Before_What_Is_Hard_To_Undo;

   procedure Only_Pinned_Ones_Of_One_S_Own_Stop
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      Learn (Dir, "1", "deploy");
      Learn (Dir, "2", "deploy", Foreign => True);
      Pin (Dir, "2");
      Assert
        (Asked (F, "make deploy") = "",
         "one is not pinned, the other is from others");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Only_Pinned_Ones_Of_One_S_Own_Stop;

   procedure Nothing_Is_Stopped_When_It_Should_Not_Be
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      Learn (Dir, "1", "deploy");
      Pin (Dir, "1");
      Assert
        (Asked (F, "make deploy", Agents.Unknown) = "",
         "without a harness");
      Assert
        (Asked (F, "make deploy", Extra => """agent_id"": ""a1"", ") = "",
         "a subagent");
      F.Vars.Set ("SYNAPSE_BRAIN_STOP", "off");
      Assert (Asked (F, "make deploy") = "", "stopping is switched off");
      F.Vars.Set ("SYNAPSE_BRAIN_STOP", "on");
      F.Vars.Set ("SYNAPSE_BRAIN", "off");
      Assert (Asked (F, "make deploy") = "", "the brain is switched off");
      Assert (Recorded (Dir, Entries.Stopped).Is_Empty, "nothing recorded");

      F.Vars.Set ("SYNAPSE_BRAIN", "on");
      F.Vars.Set ("SYNAPSE_BRAIN_LOOKUP", "off");
      Assert
        (Is_Denial (Asked (F, "make deploy")),
         "the switch of the lookup is another one");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Nothing_Is_Stopped_When_It_Should_Not_Be;

   procedure What_Cannot_Be_Recorded_Does_Not_Stop
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      Learn (Dir, "1", "deploy");
      Pin (Dir, "1");
      Lock_Record (Dir);
      declare
         Said : constant String := Asked (F, "make deploy");
      begin
         Unlock_Record (Dir);
         Assert (Said = "", "the command runs: " & Said);
      end;
      Assert (Is_Denial (Asked (F, "make deploy")), "later it stops");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end What_Cannot_Be_Recorded_Does_Not_Stop;

   procedure Errors_Are_Silent
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      Assert (Asked (F, "make deploy") = "", "no brain yet");
      Learn (Dir, "1", "deploy");
      Pin (Dir, "1");
      Break_Base (Dir);
      Assert (Asked (F, "make deploy") = "", "a broken base");
      F.Console.Set_Stdin ("no json");
      Run (Env (F), Agents.Claude);
      Assert (F.Console.Out_Text = "", "a broken payload");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Errors_Are_Silent;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Hooks.Before_Command");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Pinned_Fragment_Stops_A_Command_Once'Access,
         "A pinned fragment stops a command once");
      Register_Routine
        (T, The_Same_For_Every_Harness'Access,
         "The same for every harness");
      Register_Routine
        (T, Only_Before_What_Is_Hard_To_Undo'Access,
         "Only before what is hard to undo");
      Register_Routine
        (T, Only_Pinned_Ones_Of_One_S_Own_Stop'Access,
         "Only pinned ones of one's own stop");
      Register_Routine
        (T, Nothing_Is_Stopped_When_It_Should_Not_Be'Access,
         "Nothing is stopped when it should not be");
      Register_Routine
        (T, What_Cannot_Be_Recorded_Does_Not_Stop'Access,
         "What cannot be recorded does not stop");
      Register_Routine
        (T, Errors_Are_Silent'Access,
         "Errors are silent");
   end Register_Tests;

end Synapse.Hooks.Before_Command.Tests;
