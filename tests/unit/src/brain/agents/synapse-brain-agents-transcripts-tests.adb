with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Agents.Conversations;
with Synapse.Brain.Lookups;
with Synapse.Core.UTF8;

package body Synapse.Brain.Agents.Transcripts.Tests is

   use Ada.Strings.Fixed;
   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Conversations;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   subtype Known_Harness is Harness_Kind range Claude .. Opencode;

   function Sample (H : Known_Harness) return String is
     (Synapse.Adapters.File_Bytes.Read
        ("fixtures/brain/transcripts/" & Image (H)
         & (if H = Opencode then ".json" else ".jsonl"),
         100_000));

   --  The turns, each as its kind and text on a line.
   function Listed (Turns : Turn_Vectors.Vector) return String is
      Result : Unbounded_String;
   begin
      for T of Turns loop
         Append (Result, T.Kind'Image & " " & To_String (T.Text) & LF);
      end loop;
      return To_String (Result);
   end Listed;

   procedure Check (H : Known_Harness; Text, Expected : String) is
      Got : constant String := Listed (Read (H, Text));
   begin
      Assert (Got = Expected, Image (H) & " got: " & Got);
   end Check;

   ---------------------------------------------------------------------------
   --  Small transcripts. Texts are written into the JSON as they are.
   ---------------------------------------------------------------------------

   --  A line of Claude Code; Flags are more members, each with its comma.
   function Claude_Prompt (Text : String; Flags : String := "") return String
   is
     ("{""type"":""user""," & Flags & """message"":{""content"":""" & Text
      & """}}" & LF);

   function Claude_Call (Id, Tool, Command : String) return String is
     ("{""type"":""assistant"",""message"":{""content"":[{""type"":"
      & """tool_use"",""id"":""" & Id & """,""name"":""" & Tool
      & """,""input"":{""command"":""" & Command & """}}]}}" & LF);

   function Claude_Result
     (Id, Text : String; Failed : Boolean := False) return String
   is
     ("{""type"":""user"",""message"":{""content"":[{""type"":"
      & """tool_result"",""tool_use_id"":""" & Id & """,""content"":"""
      & Text & """,""is_error"":" & (if Failed then "true" else "false")
      & "}]}}" & LF);

   function Codex_Item (Item : String) return String is
     ("{""type"":""event_msg"",""payload"":{""type"":""item_completed"","
      & """item"":{" & Item & "}}}" & LF);

   function Codex_Prompt (Text : String) return String is
     (Codex_Item
        ("""type"":""UserMessage"",""content"":[{""type"":""text"","
         & """text"":""" & Text & """}]"));

   function Opencode_Session (Messages : String) return String is
     ("{""info"":{},""messages"":[" & Messages & "]}");

   function Opencode_Prompt (Text : String) return String is
     ("{""type"":""user"",""text"":""" & Text & """}");

   function Opencode_Tool (Name, State : String) return String is
     ("{""type"":""assistant"",""content"":[{""type"":""tool"",""name"":"""
      & Name & """,""state"":{""input"":{""command"":""run it""}," & State
      & "}}]}");

   --  The transcript of H with one prompt.
   function One_Prompt (H : Known_Harness; Text : String) return String is
     (case H is
         when Claude   => Claude_Prompt (Text),
         when Codex    => Codex_Prompt (Text),
         when Opencode => Opencode_Session (Opencode_Prompt (Text)));

   ---------------------------------------------------------------------------
   --  Tests
   ---------------------------------------------------------------------------

   procedure All_Three_Give_The_Same_Turns (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Expected : constant String :=
        "PERSON Run the tests of the parser." & LF
        & "COMMAND make test-parser" & LF
        & "ERROR make: *** No rule to make target 'test-parser'.  Stop." & LF
        & "AGENT There is no such target. I will run all tests." & LF
        & "PERSON No, use `just test-one parser` instead." & LF
        & "COMMAND just test-one parser" & LF
        & "RESULT 12 tests passed" & LF
        & "AGENT The tests of the parser pass." & LF;
   begin
      for H in Known_Harness loop
         Check (H, Sample (H), Expected);
         Assert
           (Turn_Vectors."=" (Read (H, Sample (H)),
                              Read (Claude, Sample (Claude))),
            Image (H) & " has the times of the others");
      end loop;
      Assert
        (Read (Opencode, Sample (Opencode)) (2).At_Time =
           "2026-01-31T09:30:02.000Z",
         "the time of a command");
      Assert (Read (Unknown, Sample (Claude)).Is_Empty, "no known harness");
   end All_Three_Give_The_Same_Turns;

   procedure A_Secret_Is_Taken_Out (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      for H in Known_Harness loop
         Check
           (H, One_Prompt (H, "use password=made-up here"),
            "PERSON use password=[secret] here" & LF);
         --  Also one that the cut would have taken apart.
         declare
            Long : constant String :=
              To_String
                (Read
                   (H,
                    One_Prompt
                      (H, (Longest_Turn - 12) * "x" & " token=made-up-word"))
                   (1).Text);
         begin
            Assert (Index (Long, "made") = 0, Image (H) & " got: " & Long);
         end;
      end loop;
   end A_Secret_Is_Taken_Out;

   procedure Added_Text_Is_Not_The_Persons (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Kept : constant String := "PERSON my words" & LF;
   begin
      for H in Known_Harness loop
         Check
           (H,
            One_Prompt
              (H, "<system-reminder>\nnot mine\n</system-reminder>my words"),
            Kept);
         Check
           (H, One_Prompt (H, "my words\n\n[SYNAPSE-STOP-NUDGE]\nnot mine"),
            Kept);
         Check
           (H, One_Prompt (H, "my words\n" & Lookups.Heading & "\n- not mine"),
            Kept);
         Check
           (H, One_Prompt (H, "the block [SYNAPSE-X] in a line"),
            "PERSON the block [SYNAPSE-X] in a line" & LF);
         Check (H, One_Prompt (H, "<system-reminder>not mine"), "");
      end loop;
   end Added_Text_Is_Not_The_Persons;

   procedure What_Claude_Code_Adds (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Human : constant String := """origin"":{""kind"":""human""},";
   begin
      Check
        (Claude,
         Claude_Prompt ("not mine", """isMeta"":true,")
         & Claude_Prompt ("not mine", """isSidechain"":true,")
         & Claude_Prompt ("not mine", """isCompactSummary"":true,")
         & Claude_Prompt ("not mine", """isApiErrorMessage"":true,")
         & Claude_Prompt ("not mine", """origin"":{""kind"":""peer""},"),
         "");
      Check
        (Claude,
         Claude_Prompt
           ("<command-message>loop</command-message>\n<command-name>/loop"
            & "</command-name>\n<command-args>my words</command-args>",
            Human)
         & Claude_Prompt ("<bash-stdout>x</bash-stdout><bash-stderr>"
                          & "</bash-stderr>")
         & Claude_Prompt ("[Request interrupted by user for tool use]"),
         "PERSON my words" & LF);
      --  A prompt that waited while the agent worked.
      Check
        (Claude,
         "{""type"":""attachment"",""attachment"":{""type"":"
         & """queued_command""," & Human & """prompt"":""stop that""}}" & LF
         & "{""type"":""attachment"",""attachment"":{""type"":"
         & """queued_command"",""prompt"":""<task-notification>x"
         & "</task-notification>""}}",
         "PERSON stop that" & LF);
   end What_Claude_Code_Adds;

   procedure A_Damaged_Transcript (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      for H in Claude .. Codex loop
         declare
            Text : constant String := Sample (H);
            Cut  : constant String := Text (Text'First .. Text'Last - 40);
            All_Turns : constant Turn_Vectors.Vector := Read (H, Text);
         begin
            Assert
              (Natural (Read (H, Cut).Length) in 7 .. 8,
               Image (H) & " loses only the line that is cut off");
            Assert
              (Turn_Vectors."="
                 (Read (H, "no JSON" & LF & LF & "[1]" & LF
                           & "{""type"":7,""payload"":[]}" & LF & Text),
                  All_Turns),
               Image (H) & " skips lines it does not know");
         end;
      end loop;
      Assert
        (Read (Opencode, "{""messages"":[{""type"":""user""").Is_Empty,
         "an export that is cut off");
      for H in Known_Harness loop
         Assert (Read (H, "").Is_Empty, "an empty text");
         Assert (Read (H, "{}").Is_Empty, "an empty object");
      end loop;
   end A_Damaged_Transcript;

   procedure A_Command_Needs_Its_Outcome (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check (Claude, Claude_Call ("a", "Bash", "run it"), "");
      --  Two at once: each stands before its own result.
      Check
        (Claude,
         Claude_Call ("a", "Bash", "one") & Claude_Call ("b", "Bash", "two")
         & Claude_Result ("b", "2") & Claude_Result ("a", "1"),
         "COMMAND two" & LF & "RESULT 2" & LF & "COMMAND one" & LF
         & "RESULT 1" & LF);
      Check
        (Claude,
         Claude_Call ("a", "Bash", "true")
         & Claude_Result ("a", "(Bash completed with no output)"),
         "COMMAND true" & LF & "RESULT " & LF);
      Check
        (Opencode,
         Opencode_Session (Opencode_Tool ("shell", """status"":""running""")),
         "");
      Check
        (Opencode,
         Opencode_Session
           (Opencode_Tool
              ("shell",
               """status"":""error"",""error"":{""message"":""no shell""}")),
         "COMMAND run it" & LF & "ERROR no shell" & LF);
      Check
        (Codex,
         Codex_Item
           ("""type"":""CommandExecution"",""command"":[""ls"",""-l""],"
            & """aggregated_output"":"""",""status"":""declined"""),
         "COMMAND ls -l" & LF & "ERROR " & LF);
   end A_Command_Needs_Its_Outcome;

   procedure Other_Tools_And_Stops (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Stop : constant String := Stop_Heading & "\n- a fragment";
   begin
      Check
        (Claude,
         Claude_Call ("a", "Read", "x")
         & Claude_Result ("a", "a file", Failed => True)
         & Claude_Call ("b", "Bash", "git push")
         & Claude_Result
             ("b", "PreToolUse:Bash hook error: " & Stop, Failed => True),
         "");
      Check
        (Opencode,
         Opencode_Session
           (Opencode_Tool ("read", """status"":""completed""") & ","
            & Opencode_Tool
                ("shell",
                 """status"":""error"",""error"":{""message"":""" & Stop
                 & """}")),
         "");
   end Other_Tools_And_Stops;

   procedure A_Long_Text_Is_Cut (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      --  Two bytes each, after one byte: the cut falls inside a character.
      Wide : constant String :=
        "x" & Longest_Turn * (Character'Val (16#C3#) & Character'Val (16#A9#));
   begin
      for H in Known_Harness loop
         declare
            Got : constant String :=
              To_String (Read (H, One_Prompt (H, Wide)) (1).Text);
         begin
            Assert (Got'Length = Longest_Turn - 1, Got'Length'Image);
            Assert (Synapse.Core.UTF8.Is_Valid (Got), "whole characters");
         end;
         Assert
           (Length (Read (H, One_Prompt (H, Longest_Turn * "x")) (1).Text) =
              Longest_Turn,
            "one that just fits");
      end loop;
   end A_Long_Text_Is_Cut;

   procedure A_Harness_Is_Its_Image_And_Back (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      for H in Harness_Kind loop
         Assert (Harness_Of (Image (H)) = H, Image (H));
      end loop;
      Assert (Image (Claude) = "claude", "lower case");
      Assert (Harness_Of ("vim") = Unknown, "another program");
      Assert (Harness_Of ("") = Unknown, "no program");
      for H in Harness_Kind loop
         Assert (Harness_Of (Origin_Of (H)) = H, "as an origin");
      end loop;
      Assert (Length (Origin_Of (Unknown)) = 0, "none is no origin");
   end A_Harness_Is_Its_Image_And_Back;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Agents.Transcripts");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Harness_Is_Its_Image_And_Back'Access,
         "A harness is its image and back");
      Register_Routine
        (T, All_Three_Give_The_Same_Turns'Access,
         "all three harnesses give the same turns");
      Register_Routine
        (T, A_Secret_Is_Taken_Out'Access, "a secret is taken out");
      Register_Routine
        (T, Added_Text_Is_Not_The_Persons'Access,
         "text a hook added is not the person's");
      Register_Routine
        (T, What_Claude_Code_Adds'Access,
         "what Claude Code adds to prompts is left out");
      Register_Routine
        (T, A_Damaged_Transcript'Access,
         "unknown and cut-off lines are skipped");
      Register_Routine
        (T, A_Command_Needs_Its_Outcome'Access,
         "a command comes with its outcome");
      Register_Routine
        (T, Other_Tools_And_Stops'Access,
         "other tools and stopped commands give no turn");
      Register_Routine
        (T, A_Long_Text_Is_Cut'Access,
         "a long text is cut at a character");
   end Register_Tests;

end Synapse.Brain.Agents.Transcripts.Tests;
