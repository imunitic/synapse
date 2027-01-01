with Ada.Containers;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Agents;
with Synapse.Brain.Entries;
with Synapse.Brain.Intentions;
with Synapse.Brain.Store;
with Synapse.Core.Text_Lists;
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
   use type Agents.Harness_Kind;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   type Both is array (1 .. 2) of Agents.Harness_Kind;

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
           & """The Synapse brain stopped this command once:"
           & "\n- Take care: Text of 1 [f-1; episode "
           & "claude:s0]\nCheck your command against it, then send it, "
           & "changed or as it is. Nobody has to be asked.""}}" & ASCII.LF,
         "the first time: " & F.Console.Out_Text);
      declare
         Stops : constant Entries.Entry_Vectors.Vector :=
           Recorded (Dir, Entries.Stopped);
      begin
         Assert (Stops.Length = 1, "one entry");
         Assert
           (Stops (1).Target = "f-1" and then Stops (1).Episode = "s1",
            "what stopped whom");
      end;
      Assert (Asked (F, "make deploy") = "", "the second time it runs");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Pinned_Fragment_Stops_A_Command_Once;

   procedure A_Stop_Keeps_What_Was_There
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      Learn
        (Dir, "1", "deploy", Text => "To deploy widget give --dry-run first");
      Pin (Dir, "1");
      Assert (Is_Denial (Asked (F, "make deploy now")), "it stops");
      declare
         There : Synapse.Core.Text_Lists.Set renames
           Recorded (Dir, Entries.Stopped) (1).There;
      begin
         Assert
           (There.Length = 1 and then There.Contains ("deploy"),
            "the words of the fragment that the command holds already");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Stop_Keeps_What_Was_There;

   procedure The_Severity_Says_What_To_Do
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      function Says (Part : String) return Boolean is
        (Ada.Strings.Fixed.Index (F.Console.Out_Text, Part) > 0);
   begin
      Use_Brain (F, Dir);
      Learn (Dir, "1", "git push");
      Learn (Dir, "2", "git reset");
      Pin (Dir, "1", Synapse.Brain.Warn);
      Pin (Dir, "2", Synapse.Brain.Ask);
      Assert (Is_Denial (Asked (F, "git push origin")), "a warning stops");
      Assert
        (Says ("\n- Take care: Text of 1 [")
         and then Says ("\nCheck your command against it, then send it, "
                        & "changed or as it is. Nobody has to be asked."""),
         "a warning, whatever the command: " & F.Console.Out_Text);
      Assert (Is_Denial (Asked (F, "git reset --hard")), "a rule stops");
      Assert
        (Says ("\n- A rule, ask before you break it: Text of 2 [")
         and then Says ("\nThis is a rule and no refusal. Ask the person "
                        & "whether to go on, and send the same command again "
                        & "when the answer is yes. When the person has asked "
                        & "for exactly this already, that is the yes."""),
         "one that asks: " & F.Console.Out_Text);
      Assert (Asked (F, "git reset --hard") = "", "it too stops once");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Severity_Says_What_To_Do;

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
      for H of Both'[Agents.Claude, Agents.Codex] loop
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
            = (H = Agents.Claude),
            "stopped in one, known in the other: " & Agents.Image (H));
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

   procedure Only_Before_What_Is_Irreversible
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      Learn
        (Dir, "1", "widget",
         Any => False, State => Synapse.Brain.Before_Irreversible);
      Pin (Dir, "1");
      Assert (Asked (F, "ls widget") = "", "a harmless command");
      Assert (Is_Denial (Asked (F, "rm widget")), "one that is not");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Only_Before_What_Is_Irreversible;

   procedure Any_Fragment_Before_What_Is_Irreversible
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      Learn (Dir, "1", "widget");
      Assert (Asked (F, "ls widget") = "", "a harmless command runs");
      declare
         Text : constant String := Asked (F, "rm widget");
      begin
         Assert (Is_Denial (Text), "one that is not is stopped: " & Text);
         Assert
           (Ada.Strings.Fixed.Index (Text, "can't be taken back): ") > 0,
            "with its level: " & Text);
         Assert
           (Ada.Strings.Fixed.Index (Text, "when you cannot check it") > 0,
            "and what to do: " & Text);
      end;
      Assert (Asked (F, "rm widget") = "", "it runs when it is sent again");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Any_Fragment_Before_What_Is_Irreversible;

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

   --  Keeps the intention "Text of <Matter>" of Topic, made on 2026-09-01, to
   --  be done before Command.
   procedure Intend
     (Dir       : Scratch;
      Matter    : String;
      Command   : String;
      Topic     : String := "";
      First_Day : String := "")
   is
      N       : Synapse.Brain.Intentions.Intention;
      Id, Why : Unbounded_String;
   begin
      N.What.Title := To_Unbounded_String (Matter);
      N.What.Text := To_Unbounded_String ("Text of " & Matter);
      N.What.Topic := To_Unbounded_String (Topic);
      N.Made := To_Unbounded_String ("2026-09-01T10:00:00+02:00");
      N.When_Due.First_Day := To_Unbounded_String (First_Day);
      N.When_Due.Command := To_Unbounded_String (Command);
      Synapse.Brain.Store.Remember_Intention
        (Path (Dir, "wroot"), N, (others => <>), Id, Why);
      Assert (Length (Why) = 0, "the intention: " & To_String (Why));
   end Intend;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   --  Today is 2026-09-07 by the clock of the hook.
   procedure A_Due_Intention_Stops_Its_Command_Once
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make_Outside_Git;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      F.Clock.Now := To_Unbounded_String ("2026-09-07T14:32:05+02:00");
      F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE", "off");
      Intend (Dir, "wrappers", "git merge");
      Intend (Dir, "notes", "git merge");
      Intend (Dir, "later", "git merge", First_Day => "2026-09-08");
      Intend (Dir, "elsewhere", "git merge", Topic => "other");
      Assert (Asked (F, "git log merge") = "", "another command");
      declare
         Text : constant String := Asked (F, "cd x && git merge main");
      begin
         Assert (Is_Denial (Text), "it stops: " & Text);
         Assert
           (Has (Text, "(an intention of 2026-09-01): wrappers: Text of "
                       & "wrappers (before git merge) [i-")
            and then Has (Text, "Text of notes"),
            "both, with the day they were made: " & Text);
         Assert
           (not Has (Text, "Text of later")
            and then not Has (Text, "Text of elsewhere"),
            "only the due ones of its topic: " & Text);
         Assert (Has (Text, "changed or as it is."), "what to do: " & Text);
      end;
      Assert (Recorded (Dir, Entries.Stopped).Length = 2, "one entry each");
      Assert (Asked (F, "git merge main") = "", "the second time it runs");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Due_Intention_Stops_Its_Command_Once;

   procedure A_Fragment_And_An_Intention_Stop_Together
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make_Outside_Git;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      F.Clock.Now := To_Unbounded_String ("2026-09-07T14:32:05+02:00");
      Learn (Dir, "1", "deploy");
      Pin (Dir, "1", Synapse.Brain.Ask);
      Intend (Dir, "wrappers", "make deploy");
      declare
         Text : constant String := Asked (F, "make deploy");
      begin
         Assert
           (Has (Text, "Text of 1 [f-1")
            and then Has (Text, "Text of wrappers")
            and then Has (Text, "This is a rule and no refusal."),
            "one reason for both: " & Text);
      end;
      Assert (Asked (F, "make deploy") = "", "sent again it runs");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Fragment_And_An_Intention_Stop_Together;

   procedure An_Intention_That_Should_Not_Stop
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make_Outside_Git;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      F.Clock.Now := To_Unbounded_String ("2026-09-07T14:32:05+02:00");
      Intend (Dir, "wrappers", "make deploy");
      F.Vars.Set ("SYNAPSE_BRAIN_STOP", "off");
      Assert (Asked (F, "make deploy") = "", "stopping is switched off");
      F.Vars.Set ("SYNAPSE_BRAIN_STOP", "on");
      Lock_Record (Dir);
      declare
         Said : constant String := Asked (F, "make deploy");
      begin
         Unlock_Record (Dir);
         Assert (Said = "", "what cannot be recorded: " & Said);
      end;
      Assert (Is_Denial (Asked (F, "make deploy")), "later it stops");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end An_Intention_That_Should_Not_Stop;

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
        (T, A_Stop_Keeps_What_Was_There'Access,
         "A stop keeps which words were there");
      Register_Routine
        (T, The_Severity_Says_What_To_Do'Access,
         "The severity says what to do");
      Register_Routine
        (T, The_Same_For_Every_Harness'Access,
         "The same for every harness");
      Register_Routine
        (T, Any_Fragment_Before_What_Is_Irreversible'Access,
         "Any fragment stops what is irreversible once");
      Register_Routine
        (T, Only_Before_What_Is_Irreversible'Access,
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
        (T, A_Due_Intention_Stops_Its_Command_Once'Access,
         "A due intention stops its command once");
      Register_Routine
        (T, A_Fragment_And_An_Intention_Stop_Together'Access,
         "A fragment and an intention stop together");
      Register_Routine
        (T, An_Intention_That_Should_Not_Stop'Access,
         "An intention that should not stop");
      Register_Routine
        (T, Errors_Are_Silent'Access,
         "Errors are silent");
   end Register_Tests;

end Synapse.Hooks.Before_Command.Tests;
