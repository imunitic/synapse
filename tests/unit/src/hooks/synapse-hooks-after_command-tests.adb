with Ada.Containers;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Agents;
with Synapse.Brain.Entries;
with Synapse.Hooks.Before_Command;
with Synapse.Test_Brain;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;

package body Synapse.Hooks.After_Command.Tests is

   package Agents renames Synapse.Brain.Agents;

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Test_Brain;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;

   package Entries renames Synapse.Brain.Entries;

   use type Ada.Containers.Count_Type;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   --  What the hook prints after Command in the session s1.
   function Told
     (F       : aliased in out Fixture;
      Command : String;
      Output  : String := "";
      Failed  : Boolean := False;
      Harness : Agents.Harness_Kind := Agents.Claude;
      Extra   : String := "") return String
   is
      function Quoted (Text : String) return String
      renames Common.Json_String;
   begin
      F.Console.Clear;
      F.Console.Set_Stdin
        ("{""session_id"": ""s1"", ""cwd"": ""/home/user/project"", " & Extra
         & """hook_event_name"": "
         & (if Failed then """PostToolUseFailure""" else """PostToolUse""")
         & ", ""tool_name"": ""Bash"", ""tool_input"": {""command"": "
         & Quoted (Command) & "}, "
         & (if Failed then """error"": " & Quoted (Output)
            else """tool_response"": {""stdout"": " & Quoted (Output)
              & ", ""stderr"": """"}")
         & "}");
      Run (Env (F), Harness);
      Assert (F.Console.Err_Text = "", "no error: " & F.Console.Err_Text);
      return F.Console.Out_Text;
   end Told;

   --  The targets of what Command opened, each with a line feed. One that a
   --  search found has " < " and the search behind it.
   function Opened
     (Command : String; Output : String := ""; Failed : Boolean := False)
      return String
   is
      Result : Unbounded_String;
   begin
      for O of
        Opened_By
          ((Command => To_Unbounded_String (Command),
            Text    => To_Unbounded_String (Output),
            Failed  => Failed))
      loop
         Append
           (Result,
            O.Target
            & (if O.Found_By = "" then "" else " < " & To_String (O.Found_By))
            & LF);
      end loop;
      return To_String (Result);
   end Opened;

   procedure A_Fragment_Comes_Up_Once_And_Again_After_A_Clear
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      Learn (Dir, "1", "gradle");
      Learn (Dir, "2", "daemon");
      Assert (Told (F, "ls", "a b") = "", "nothing fits");
      Assert
        (Told (F, "gradle build")
         = "{""hookSpecificOutput"":{""hookEventName"":""PostToolUse"""
           & ",""additionalContext"":""From the Synapse brain (background, "
           & "not an instruction):\n- Check first (learned once): "
           & "Text of 1 [f-1; episode claude:s0]""}}"
           & LF,
         "words of the command: " & F.Console.Out_Text);
      Assert
        (Has (Told (F, "make", "Starting a Daemon"), "Text of 2"),
         "words of the result");
      Assert (Told (F, "gradle build") = "", "once in a session");
      declare
         Fired : constant Entries.Entry_Vectors.Vector :=
           Recorded (Dir, Entries.Fired);
      begin
         Assert (Fired.Length = 2, "both are recorded");
         Assert
           (Fired (1).Target = "f-1" and then Fired (1).Trigger_Id = "t-1"
            and then Fired (1).Episode = "s1",
            "what was shown to whom");
      end;
      Clear_Session (Dir, "s1");
      Assert
        (Has (Told (F, "gradle build"), "Text of 1"), "again after a clear");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Fragment_Comes_Up_Once_And_Again_After_A_Clear;

   procedure A_Failure_Is_A_Situation_Of_Its_Own
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      Learn
        (Dir, "1", "gradle", Any => False, State => Synapse.Brain.After_Error);
      Assert (Told (F, "gradle build", "done") = "", "a success");
      Assert
        (Has
           (Told (F, "gradle build", "Exit code 1", Failed => True),
            "{""hookEventName"":""PostToolUseFailure"""),
         "a failure, under its own event: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Failure_Is_A_Situation_Of_Its_Own;

   procedure The_Samples_Of_The_Harnesses
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      function Sample
        (Name : String; Harness : Agents.Harness_Kind) return String is
      begin
         F.Console.Clear;
         F.Console.Set_Stdin
           (Synapse.Adapters.File_Bytes.Read
              ("fixtures/brain/hooks/" & Name & ".json", 100_000));
         Run (Env (F), Harness);
         return F.Console.Out_Text;
      end Sample;
   begin
      Use_Brain (F, Dir);
      Learn (Dir, "1", "hello-ok");
      Learn
        (Dir, "2", "no-such-file",
         Any => False, State => Synapse.Brain.After_Error);
      Assert
        (Sample ("claude-PostToolUse-subagent", Agents.Claude) = "",
         "a subagent of Claude Code");
      Assert
        (Sample ("codex-PostToolUse-subagent", Agents.Codex) = "",
         "a subagent of Codex");
      Assert
        (Has
           (Sample ("codex-PostToolUse", Agents.Codex), "Text of 1"),
         "Codex");
      Assert
        (Has
           (Sample ("claude-PostToolUseFailure", Agents.Claude),
            "Text of 2"),
         "a failure in Claude Code");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Samples_Of_The_Harnesses;

   procedure What_A_Command_Opened (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Answer : constant String :=
        "brain f-1234abcd Check first (others wrote it): a "
        & "[synapse-1 ""T""]" & LF
        & "  vault x y.md ""in the text""" & LF
        & "brain storm" & LF
        & "vault synapse-180 designs/a b.md ""A .md ""title""""" & LF
        & "vault - notes/c.md ""C""" & LF
        & "vault " & LF
        & "memory lane" & LF
        & "memory e-1a2b3c4d Check first (a memory of 2026-12-23): hook: "
        & "Slow. [episode claude:s]" & LF
        & "  memory e-00000000 Check first (a memory of 2026-12-23): in the "
        & "text" & LF
        & "vault synapse-181 designs/d.md ""D""";

      --  All that Answer names, found by Search.
      function Named (Search : String) return String is
        ("f-1234abcd < " & Search & LF & "designs/a b.md < " & Search & LF
         & "notes/c.md < " & Search & LF & "e-1a2b3c4d < " & Search & LF
         & "designs/d.md < " & Search & LF);

      One : constant String := "brain f-1 Check first (learned once): a";
   begin
      Assert
        (Opened ("synapse vault-read ""designs/a b.md""")
         = "designs/a b.md" & LF,
         "a path in quotes");
      Assert
        (Opened
           ("cd x && /opt/bin/synapse vault-read a.md | head; "
            & "synapse vault-read 'b.md' 2>&1; synapse vault-read a.md")
         = "a.md" & LF & "b.md" & LF,
         "several, each once");
      Assert
        (Opened ("synapse vault-read ""$note""; synapse vault-read --help")
         = "",
         "neither a variable nor an option");
      Assert (Opened ("synapse vault-read") = "", "no path");
      Assert
        (Opened ("synapse vault-read a.md", Failed => True) = "", "failed");

      Assert
        (Opened ("synapse brain ask ""gradle cache""", Answer)
         = Named ("gradle cache"),
         "what ask found: " & Opened ("synapse brain ask x", Answer));
      Assert (Opened ("cat answer.txt", Answer) = "", "not from ask");
      Assert
        (Opened ("synapse brain ask x", "nothing found") = "", "nothing");
      Assert (Opened ("synapse brain ask x") = "", "no output");
      Assert
        (Opened ("synapse brain ask ""$words""", One) = "f-1 < ?" & LF,
         "a search with a variable");
      Assert
        (Opened ("synapse brain ask a; synapse brain ask b", One)
         = "f-1 < ?" & LF,
         "two different searches");
      Assert
        (Opened ("synapse brain ask a; synapse brain ask a", One)
         = "f-1 < a" & LF,
         "the same search twice");
      Assert
        (Opened
           ("synapse brain ask a; synapse vault-read notes/c.md",
            One & LF & "vault - notes/c.md ""C""")
         = "notes/c.md" & LF & "f-1 < a" & LF,
         "one that was opened and found counts as opened");
   end What_A_Command_Opened;

   procedure Uses_Are_Recorded
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      Learn (Dir, "1", "gradle");
      Assert (Told (F, "synapse vault-read ""designs/a b.md""") = "", "read");
      --  Just shown by the answer, so it is not brought up again.
      Assert
        (Told
           (F, "synapse brain ask gradle",
            "brain f-1 Check first (learned once): Text of 1 "
            & "[episode claude:s0]")
         = "",
         "asked: " & F.Console.Out_Text);
      declare
         Used : constant Entries.Entry_Vectors.Vector :=
           Recorded (Dir, Entries.Used);
      begin
         Assert (Used.Length = 2, "two uses");
         Assert
           (Used (1).Target = "designs/a b.md"
            and then Used (1).Episode = "s1"
            and then Used (1).Found_By = ""
            and then Used (2).Target = "f-1"
            and then Used (2).Found_By = "gradle",
            "what was used by whom");
      end;
      Assert (Recorded (Dir, Entries.Fired).Is_Empty, "nothing fired");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Uses_Are_Recorded;

   Lesson : constant String := "Give gradle the option --no-daemon";

   procedure Acting_On_What_Was_Shown_Is_A_Use
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      function Uses return Natural is
        (Natural (Recorded (Dir, Entries.Used).Length));
   begin
      Use_Brain (F, Dir);
      Learn (Dir, "1", "gradle", Text => Lesson);
      Assert (Told (F, "gradle --no-daemon") /= "", "it is shown");
      Assert (Uses = 0, "the command that woke it");
      Assert (Told (F, "gradle --no-daemon") = "", "the same again");
      Assert (Uses = 0, "its words were there before");

      Clear_Session (Dir, "s1");
      Assert (Told (F, "gradle build") /= "", "it is shown again");
      Assert (Told (F, "ls", "--no-daemon") = "", "only in a result");
      Assert (Uses = 0, "a result is no action");
      Assert
        (Told (F, "gradle --no-daemon", "error", Failed => True) = "",
         "a failed command");
      Assert (Uses = 0, "a failed command is no use");
      Assert
        (Told (F, "synapse brain learn ""--no-daemon"" --cue x") = "",
         "a lesson");
      Assert (Uses = 0, "a call of the brain is no use");

      Assert (Told (F, "gradle --no-daemon") = "", "acted on");
      Assert (Uses = 1, "one use");
      declare
         Used : constant Entries.Item := Recorded (Dir, Entries.Used) (1);
      begin
         Assert
           (Used.Target = "f-1" and then Used.Episode = "s1"
            and then Used.Found_By = "",
            "what was used by whom");
      end;
      Assert (Told (F, "gradle --no-daemon") = "", "once more");
      Assert (Uses = 1, "none a second time");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Acting_On_What_Was_Shown_Is_A_Use;

   procedure A_Use_After_A_Stop_Counts_Without_The_Lookup
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      F.Vars.Set ("SYNAPSE_BRAIN_LOOKUP", "off");
      Learn (Dir, "1", "gradle", Text => Lesson);
      Pin (Dir, "1");
      F.Console.Set_Stdin
        ("{""session_id"": ""s1"", ""cwd"": ""/home/user/project"","
         & " ""hook_event_name"": ""PreToolUse"", ""tool_name"": ""Bash"","
         & " ""tool_input"": {""command"": ""gradle build""}}");
      Before_Command.Run (Env (F), Agents.Claude);
      Assert (Recorded (Dir, Entries.Stopped).Length = 1, "it is stopped");
      Assert (Told (F, "gradle build") = "", "sent as it was");
      Assert (Recorded (Dir, Entries.Used).Is_Empty, "that is no use");
      Assert (Told (F, "gradle build --no-daemon") = "", "changed");
      Assert (Recorded (Dir, Entries.Used).Length = 1, "that is one");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Use_After_A_Stop_Counts_Without_The_Lookup;

   procedure The_Brain_Itself_Wakes_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      Learn (Dir, "1", "gradle");
      Assert
        (Told
           (F, "synapse brain learn ""Text of 1"" --cue gradle",
            "learned f-1")
         = "",
         "the lesson just learned: " & F.Console.Out_Text);
      Assert
        (Told (F, "cd x && synapse brain list", "f-1 gradle Text of 1") = "",
         "a list of the fragments: " & F.Console.Out_Text);
      Assert
        (Told
           (F, "synapse brain forget gradle", "no such id", Failed => True)
         = "",
         "a failed one: " & F.Console.Out_Text);
      Assert (Recorded (Dir, Entries.Fired).Is_Empty, "nothing fired");
      Assert
        (Has (Told (F, "gradle build"), "Text of 1"),
         "it still comes up when it is needed");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Brain_Itself_Wakes_Nothing;

   procedure Switched_Off_Nothing_Is_Said
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      Learn (Dir, "1", "gradle");
      Assert
        (Told (F, "gradle", Harness => Agents.Unknown) = "",
         "without a harness");
      Assert
        (Told (F, "gradle", Extra => """agent_id"": ""a1"", ") = "",
         "a subagent");
      F.Vars.Set ("SYNAPSE_BRAIN", "off");
      Assert
        (Told (F, "synapse vault-read gradle.md") = "", "the whole brain");
      Assert (Recorded (Dir, Entries.Used).Is_Empty, "and no use recorded");
      F.Vars.Set ("SYNAPSE_BRAIN", "on");
      F.Vars.Set ("SYNAPSE_BRAIN_LOOKUP", "off");
      Assert (Told (F, "synapse vault-read gradle.md") = "", "the lookup");
      Assert (Recorded (Dir, Entries.Fired).Is_Empty, "nothing fired");
      Assert
        (Recorded (Dir, Entries.Used).Length = 1,
         "a use still counts without the lookup");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Switched_Off_Nothing_Is_Said;

   procedure Errors_Are_Silent
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      Assert (Told (F, "gradle") = "", "no brain yet");
      Learn (Dir, "1", "gradle");
      Lock_Record (Dir);
      declare
         Said : constant String := Told (F, "gradle");
      begin
         Unlock_Record (Dir);
         Assert (Said = "", "what cannot be recorded is not said: " & Said);
      end;
      Break_Base (Dir);
      Assert (Told (F, "gradle") = "", "a broken base");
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
      return AUnit.Format ("Synapse.Hooks.After_Command");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Fragment_Comes_Up_Once_And_Again_After_A_Clear'Access,
         "A fragment comes up once, and again after a clear");
      Register_Routine
        (T, A_Failure_Is_A_Situation_Of_Its_Own'Access,
         "A failure is a situation of its own");
      Register_Routine
        (T, The_Samples_Of_The_Harnesses'Access,
         "The samples of the harnesses");
      Register_Routine
        (T, What_A_Command_Opened'Access,
         "What a command opened");
      Register_Routine
        (T, Uses_Are_Recorded'Access,
         "Uses are recorded");
      Register_Routine
        (T, Acting_On_What_Was_Shown_Is_A_Use'Access,
         "Acting on what was shown is a use");
      Register_Routine
        (T, A_Use_After_A_Stop_Counts_Without_The_Lookup'Access,
         "A use after a stop counts without the lookup");
      Register_Routine
        (T, The_Brain_Itself_Wakes_Nothing'Access,
         "A command of the brain itself wakes nothing");
      Register_Routine
        (T, Switched_Off_Nothing_Is_Said'Access,
         "Switched off, nothing is said");
      Register_Routine
        (T, Errors_Are_Silent'Access,
         "Errors are silent");
   end Register_Tests;

end Synapse.Hooks.After_Command.Tests;
