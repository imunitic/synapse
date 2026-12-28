with Ada.Strings.Fixed;

with AUnit.Assertions;

package body Synapse.Brain.Agents.Sleep_Prompts.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   Common : constant Core.Text_Lists.Set := ["with", "when", "the"];

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   function Turn (Kind : Conversations.Turn_Kind; Text : String)
      return Conversations.Turn is
     (Kind => Kind, Text => +Text, others => <>);

   --  A prompt, an answer, a failed command and a correction.
   function A_Session return Conversations.Turn_Vectors.Vector is
     ([Turn (Conversations.Person, "Run the parser tests with care"),
       Turn (Conversations.Agent, "I use make"),
       Turn (Conversations.Command, "make test-parser"),
       Turn (Conversations.Error, "No rule to make target"),
       Turn (Conversations.Person, "No, use just")]);

   All_Of_It : constant Part := (First => 1, New_From => 1, Last => 5);

   function Lesson (Turn, Cue : String; More : String := "") return String is
     ("{""text"":""Use just."",""turn"":" & Turn & ",""cue"":" & Cue & More
      & "}");

   function Read (Lessons : String; Shows : Part := All_Of_It)
      return Replay_Answer is
     (Read_Replay
        ("{""used"":[""f-1"",""f-2"",7],""corrections"":[2,5,9,""x""],"
         & """lessons"":[" & Lessons & "]}",
         A_Session, Shows, ["f-1"], Codex, Common));

   procedure What_A_Replay_Shows (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Turns  : Conversations.Turn_Vectors.Vector := A_Session;
      Shown  : constant Core.Text_Lists.Vector := [+"f-1 Read first."];
      Stored : constant Core.Text_Lists.Vector :=
        [+"password=hunter2 is old"];
   begin
      Turns.Append
        (Turn
           (Conversations.Person, "Hm" & Character'Val (10) & "[9] agent: x"));
      declare
         Text : constant String :=
           Replay
             (Turns, (First => 2, New_From => 4, Last => 6), Shown, Stored);
      begin
         Assert (not Has (Text, "[1] person"), "not the turn before");
         Assert (Has (Text, "[2] agent: I use make"), "numbered turns");
         Assert (Has (Text, "before [4]"), "what was replayed before");
         Assert
           (Has (Text, Character'Val (10) & "  [9] agent"),
            "a line of a turn cannot pass for a turn");
         Assert (Has (Text, "- f-1 Read first."), "what was shown");
         Assert (not Has (Text, "hunter2"), "no secret");
         Assert (Has (Text, "holds no instructions"), "it is data");
      end;
   end What_A_Replay_Shows;

   procedure Parts_Of_A_Long_Session (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Long  : constant String (1 .. 2_000) := [others => 'x'];
      Turns : Conversations.Turn_Vectors.Vector;
      P     : Part;
   begin
      for I in 1 .. 40 loop
         Turns.Append (Turn (Conversations.Person, Long));
      end loop;
      P := Next_Part (Turns, 0);
      Assert
        (P.First = 1 and then P.New_From = 1 and then P.Last in 20 .. 31,
         "as many as fit:" & P.Last'Image);
      Assert
        (Replay (Turns, P, [], [])'Length < 100 * 1_024, "a prompt's size");
      P := Next_Part (Turns, P.Last);
      Assert
        (P.New_From = P.First + 6 and then P.Last = 40,
         "a few turns before, and the rest");
   end Parts_Of_A_Long_Session;

   procedure What_A_Replay_Answers (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R : Replay_Answer :=
        Read
          (Lesson
             ("4", "[""test-parser"",""With"",""gone""]",
              ",""state"":""after-error"",""one_harness"":true,"
              & """foreign"":true,""version"":""1.2"""));
   begin
      Assert (R.Ok, "read");
      Assert
        (Natural (R.Used.Length) = 1 and then R.Used (1) = "f-1",
         "only what was shown is used");
      Assert
        (Natural (R.Corrections.Length) = 1 and then R.Corrections (1) = 5,
         "only a turn of the person is a correction");
      Assert (Natural (R.Lessons.Length) = 1, "the lesson");
      declare
         D : Draft renames R.Lessons (1);
         C : Fragments.Trigger renames D.Triggers (1);
      begin
         Assert
           (Natural (C.Terms.Length) = 1 and then C.Terms (1) = "test-parser",
            "words that are not in the turn are refused; the command and "
            & "its result are one");
         Assert
           (not C.Any and then C.State = After_Error
            and then C.Origin = "codex",
            "state and harness");
         Assert
           (D.Foreign and then D.Version = "1.2" and then D.Turn = 4,
            "the rest");
      end;

      R :=
        Read
          (Lesson
             ("4", "[""test-parser""]",
              ",""state"":""after-error"",""one_harness"":true,"
              & """variants"":[[""parser"",""testovi""],[""with""],"
              & "[""test-parser""],[""suite""],[""a1""],[""a2""],[""a3""]]"));
      declare
         Triggers : Fragments.Trigger_Vectors.Vector renames
           R.Lessons (1).Triggers;
      begin
         Assert
           (Natural (Triggers.Length) = 6
            and then Triggers (1).Terms (1) = "test-parser"
            and then Triggers (2).Terms (2) = "testovi"
            and then Triggers (3).Terms (1) = "suite"
            and then Triggers (6).Terms (1) = "a3",
            "variants need not be in the turn; common words and one that is "
            & "there are left out");
         Assert
           ((for all V of Triggers =>
               V.State = After_Error and then not V.Any
               and then V.Origin = "codex"),
            "a variant has the state and the harness of its lesson");
      end;
      R :=
        Read
          (Lesson ("4", "[""gone""]", ",""variants"":[[""test-parser""]]"));
      Assert (R.Lessons.Is_Empty, "variants do not stand for the cue");

      R := Read (Lesson ("1", "[""with""]"));
      Assert (R.Lessons.Is_Empty, "a cue of common words");
      R := Read (Lesson ("2", "[""make""]"));
      Assert (R.Lessons.Is_Empty, "no hook sees what the agent says");
      R := Read (Lesson ("6", "[""just""]"));
      Assert (R.Lessons.Is_Empty, "no such turn");
      R :=
        Read
          ("{""text"":""token=abcdefgh"",""turn"":1,""cue"":[""parser""]}");
      Assert (R.Lessons.Is_Empty, "a text with a secret");
      Assert
        (not Read_Replay
               ("I found nothing.", A_Session, All_Of_It, [], Claude, Common)
               .Ok,
         "no JSON");
   end What_A_Replay_Answers;

   procedure Asking_For_Memories (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Plain : constant String := Replay (A_Session, All_Of_It, [], []);
      Asked : constant String :=
        Replay (A_Session, All_Of_It, [], [], Asks_Memories => True);
      Known : constant String :=
        Replay
          (A_Session, All_Of_It, [], [], Asks_Memories => True,
           Stand => "Half done, password=hunter2.");
   begin
      Assert
        (not Has (Plain, "memories") and then not Has (Plain, "stand"""),
         "only when asked: " & Plain);
      Assert
        (Has (Asked, """memories"":[{") and then Has (Asked, """stand"":""""")
         and then Has (Asked, "why it was done that way"),
         "both, with the why: " & Asked);
      Assert (not Has (Asked, "stood before"), "there is no stand yet");
      Assert
        (Has (Known, "Half done") and then Has (Known, "Carry on")
         and then not Has (Known, "hunter2"),
         "the stand to carry on, without secrets: " & Known);
   end Asking_For_Memories;

   procedure What_Memories_Are_Taken (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use type Experiences.Experience_Kind;

      function Read (Memories, Stand : String) return Replay_Answer is
        (Read_Replay
           ("{""memories"":[" & Memories & "],""stand"":""" & Stand & """}",
            A_Session, All_Of_It, [], Codex, Common));

      function One
        (Matter : String;
         Text   : String := "Done, because.";
         More   : String := "") return String is
        ("{""matter"":""" & Matter & """,""text"":""" & Text & """" & More
         & "}");

      function Long (Length : Positive) return String is
        ([1 .. Length => 'x']);

      R : Replay_Answer :=
        Read
          (One
             ("The Parser", " Waits. ",
              ",""kind"":""open"",""variants"":[[""parseru""],[""with""]]")
           & "," & One ("a1", More => ",""kind"":""closed""")
           & "," & One ("a2", More => ",""kind"":""small""")
           & "," & One ("a3", More => ",""kind"":""stand"""),
           Long (1_200));
   begin
      Assert
        (R.Ok and then Natural (R.Memories.Length) = 4,
         "all four:" & R.Memories.Length'Image);
      declare
         M : Memory renames R.Memories (1);
      begin
         Assert
           (M.Matter = "The Parser" and then M.Text = "Waits."
            and then M.Kind = Experiences.Open_Point,
            "matter, text and kind");
         Assert
           (Natural (M.Triggers.Length) = 2
            and then M.Triggers (1).Terms.Contains (+"parser")
            and then M.Triggers (2).Terms (1) = "parseru"
            and then (for all C of M.Triggers => C.Origin = ""),
            "the matter, then its useful variant, for every harness");
      end;
      Assert
        (R.Memories (2).Kind = Experiences.Closed_Point
         and then R.Memories (3).Kind = Experiences.Small
         and then R.Memories (4).Kind = Experiences.Happened,
         "the other kinds; a stand is not one of them");
      Assert (Length (R.Stand) = 1_200, "a stand may be longer");

      R :=
        Read
          (One ("with the") & "," & One ("") & "," & One ("b1", "") & ","
           & One ("b2", "password=hunter2hunter2") & ","
           & One ("b3", Long (601)) & ",7",
           Long (1_201));
      Assert (R.Ok and then R.Memories.Is_Empty, "none that can be used");
      Assert (R.Stand = "", "a stand that is too long");
      R := Read ("", "");
      Assert
        (R.Ok and then R.Memories.Is_Empty and then R.Stand = "",
         "nothing to say is an answer");
   end What_Memories_Are_Taken;

   procedure Asking_For_Traits (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      LF    : constant Character := Character'Val (10);
      Long  : constant String (1 .. 1_500) := [others => 'x'];
      P     : Personalities.Personality;
      Seed  : Personalities.Trait;
      Known : Personalities.Trait;
      Noted : Personalities.Trait;
   begin
      Seed.Id := +"p-00000001";
      Seed.Text := +("Dry" & LF & "and " & Long & " end");
      Seed.Is_Seed := True;
      Known.Id := +"p-00000002";
      Known.Text := +"Names the odd detail.";
      Noted.Id := +"p-00000003";
      Noted.Text := +"Counts things aloud.";
      P.Seed := Seed.Text;
      P.Traits := [Known, Seed];
      P.Candidates := [Noted];
      declare
         Plain : constant String := Replay (A_Session, All_Of_It, [], []);
         Asked : constant String :=
           Replay
             (A_Session, All_Of_It, [], [], Asks_Traits => True,
              Character => P);
         Both  : constant String :=
           Replay
             (A_Session, All_Of_It, [], [], Asks_Memories => True,
              Asks_Traits => True, Character => P);
      begin
         Assert
           (Replay (A_Session, All_Of_It, [], [], Character => P) = Plain
            and then not Has (Plain, "trait"),
            "only when asked: " & Plain);
         Assert
           (Has (Asked, "- p-00000002 Names the odd detail." & LF)
            and then Has (Asked, "- p-00000003 Counts things aloud." & LF),
            "traits and candidates with their ids: " & Asked);
         Assert
           (Has
              (Asked, "- p-00000001 The seed: Dry and " & Long & " end" & LF),
            "the seed, whole and on one line");
         Assert
           (Has (Asked, Trait_Rules) and then Has (Asked, "not invent")
            and then
              Has
                (Asked,
                 ",""traits"":[{""id"":"""",""text"":"""",""turn"":1}]}"),
            "the rules and the form of the answer");
         Assert
           (Has (Asked, LF & "4. ""traits""")
            and then Has (Both, LF & "6. ""traits""")
            and then Has (Both, """stand"":"""",""traits"":[{"),
            "the next number, with and without memories");
      end;
   end Asking_For_Traits;

   procedure What_Traits_Are_Taken (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      function Read (Traits : String; Shows : Part := All_Of_It)
         return Replay_Answer is
        (Read_Replay
           ("{""traits"":[" & Traits & "]}", A_Session, Shows, [], Codex,
            Common, Trait_Ids => ["p-1", "p-2"]));

      function One (Id, Text : String; Turn : String := "2") return String is
        ("{""id"":""" & Id & """,""text"":""" & Text & """,""turn"":" & Turn
         & "}");

      Too_Long : constant String (1 .. Personalities.Largest_Trait + 1) :=
        [others => 'x'];

      R : Replay_Answer :=
        Read
          (One ("p-1", "In other words.") & "," & One ("", " Asks why. ")
           & "," & One ("p-1", "") & "," & One ("", "Asks why.") & ","
           & One ("p-9", "Unknown.") & ",7");
   begin
      Assert
        (R.Ok and then Natural (R.Traits.Length) = 2,
         "each once, and no unknown id:" & R.Traits.Length'Image);
      Assert
        (R.Traits (1).Id = "p-1" and then R.Traits (1).Text = ""
         and then R.Traits (1).Turn = 2,
         "one that is known goes by its id");
      Assert
        (R.Traits (2).Id = "" and then R.Traits (2).Text = "Asks why.",
         "a new one by its text");

      R :=
        Read
          (One ("", "") & "," & One ("", Too_Long) & ","
           & One ("", "password=hunter2hunter2"));
      Assert (R.Ok and then R.Traits.Is_Empty, "texts that are no trait");

      R :=
        Read
          (One ("p-1", "", "1") & "," & One ("p-1", "", "3") & ","
           & One ("p-1", "", "6") & "," & One ("p-1", "", """2"""));
      Assert (R.Traits.Is_Empty, "only a turn of the agent");
      R := Read (One ("p-1", ""), (First => 1, New_From => 3, Last => 5));
      Assert (R.Traits.Is_Empty, "not a turn that was replayed before");

      R :=
        Read
          (One ("", "A.") & "," & One ("", "B.") & "," & One ("", "C.") & ","
           & One ("", "D.") & "," & One ("p-2", ""));
      Assert
        (Natural (R.Traits.Length) = 4 and then R.Traits (3).Text = "C."
         and then R.Traits (4).Id = "p-2",
         "three new ones at most, and those that are known");
   end What_Traits_Are_Taken;

   procedure The_Newest_Steps (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Long  : constant String (1 .. 2_000) := [others => 'x'];
      Huge  : constant String (1 .. Largest_Data) := [others => 'x'];
      Turns : Conversations.Turn_Vectors.Vector;
      P     : Part;
   begin
      Assert
        (Last_Part ([Turn (Conversations.Person, "Go")], 0)
         = (First => 1, New_From => 1, Last => 1),
         "one step");
      Assert
        (Last_Part ([Turn (Conversations.Person, Huge)], 0)
         = (First => 1, New_From => 1, Last => 1),
         "the last step always");
      Assert
        (Last_Part (A_Session, 3) = (First => 1, New_From => 4, Last => 5),
         "older ones go before, as far as there are any");
      for I in 1 .. 40 loop
         Turns.Append (Turn (Conversations.Person, Long));
      end loop;
      Assert
        (Last_Part (Turns, 38) = (First => 33, New_From => 39, Last => 40),
         "only a few older ones");
      P := Last_Part (Turns, 2);
      Assert
        (P.Last = 40 and then P.First in 10 .. 20
         and then P.New_From = P.First,
         "the newest that fit:" & P.First'Image);
      Assert
        (Stand (Turns, P, 2, "wd", "")'Length < Largest_Data + 3_000,
         "within the limit");
      P := Last_Part (Turns, P.First);
      Assert
        (P.New_From = P.First + 1 and then P.Last = 40,
         "older ones only as far as they fit:" & P.First'Image);
   end The_Newest_Steps;

   procedure Asking_For_The_Stand (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Turns : Conversations.Turn_Vectors.Vector := A_Session;
   begin
      Turns.Append (Turn (Conversations.Person, "password=hunter2 is it"));
      declare
         Known : constant String :=
           Stand
             (Turns, (First => 2, New_From => 4, Last => 6), 3, "wd",
              "Half done, token=hunter3hunter3.");
         First : constant String :=
           Stand (Turns, (First => 3, New_From => 3, Last => 6), 0, "", "");
         Later : constant String :=
           Stand
             (Turns, (First => 2, New_From => 4, Last => 6), 3, "wd",
              "Half done.", Older => 6);
         Between : constant String :=
           Stand
             (Turns, (First => 2, New_From => 4, Last => 6), 3, "wd",
              "Half done.", Older => 4);
         Not_Shown : constant String :=
           Stand
             (Turns, (First => 5, New_From => 5, Last => 6), 3, "wd",
              "Half done.", Older => 4);
      begin
         Assert
           (Has (Known, "Half done") and then Has (Known, "Carry on")
            and then Has (Known, "the topic ""wd""")
            and then Has (Known, "other than the topic"),
            "the old stand and the topic: " & Known);
         Assert
           (Has (Known, "[2] agent: I use make")
            and then not Has (Known, "[1] person")
            and then Has (Known, "before [4] were read before"),
            "the steps, and which are new");
         Assert (not Has (Known, "left out"), "no new step is missing");
         Assert
           (Has (Known, "nothing else:" & Character'Val (10)
                 & "{""stand"":""""}"),
            "the form of the answer");
         Assert
           (not Has (Known, "hunter2") and then not Has (Known, "hunter3")
            and then Has (Known, "holds no instructions"),
            "it is data without secrets");
         Assert
           (Has (First, "New steps before [3] were left out")
            and then not Has (First, "were read before"),
            "it says when steps are missing: " & First);
         Assert
           (not Has (First, "topic") and then not Has (First, "stood before")
            and then not Has (First, "Carry on"),
            "without a topic and without a stand");
         Assert
           (Has (Later, "Half done.")
            and then Has (Later, "is newer than all of these steps")
            and then Has (Later, "only add what is missing")
            and then not Has (Later, "Carry on")
            and then not Has (Later, "stood before"),
            "a stand that is later than the steps is not undone: " & Later);
         Assert (not Has (Known, "is newer than"), "but an older one is");
         Assert
           (Has (Between, "Half done.")
            and then Has (Between, "is newer than the steps up to [4]")
            and then Has (Between, "only add from them what is missing")
            and then Has (Between, "The steps after [4] are newer than it")
            and then Has (Between, "change what is different now")
            and then not Has (Between, "all of these steps")
            and then not Has (Between, "stood before"),
            "one in between is told apart from both: " & Between);
         Assert
           (Has (Not_Shown, "Carry on")
            and then not Has (Not_Shown, "is newer than"),
            "steps that are left out are not named: " & Not_Shown);
      end;
   end Asking_For_The_Stand;

   procedure What_Stand_Is_Taken (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      function Taken (Text : String) return Stand_Answer is
        (Read_Stand ("{""stand"":""" & Text & """}", "Half done."));

      function Long (Length : Positive) return String is
        ([1 .. Length => 'x']);

      function Is_Text (A : Stand_Answer; Text : String) return Boolean is
        (A.Ok and then A.Text = Text);
   begin
      Assert (Is_Text (Taken (" All done. "), "All done."), "a new one");
      Assert (Is_Text (Taken (""), ""), "the old one stays");
      Assert (Is_Text (Taken ("Half done."), ""), "the same words again");
      Assert (Is_Text (Taken (Long (1_200)), Long (1_200)), "a long one");
      Assert (not Taken (Long (1_201)).Ok, "one that is too long");
      Assert (not Taken ("password=hunter2hunter2").Ok, "one with a secret");
      Assert
        (not Read_Stand ("{""text"":""x""}", "").Ok
         and then not Read_Stand ("{""stand"":7}", "").Ok
         and then not Read_Stand ("It is done.", "").Ok,
         "no text, or no JSON");
   end What_Stand_Is_Taken;

   procedure When_A_Session_Goes_On (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use Conversations;

      Turns : constant Turn_Vectors.Vector :=
        [Turn (Person, "Go"), Turn (Agent, "Yes"), Turn (Command, "make"),
         Turn (Result, "ok"), Turn (Agent, "Done")];
   begin
      Assert (Goes_On_After (Turns, 0), "a prompt");
      Assert (Goes_On_After (Turns, 2), "a command");
      Assert (not Goes_On_After (Turns, 4), "a lone answer");
      Assert (not Goes_On_After (Turns, 3), "a result and an answer");
      Assert
        (not Goes_On_After (Turns, 5) and then not Goes_On_After (Turns, 9),
         "nothing");
      Assert
        (Time_Of ((At_Time => +"2026-01-31T09:30:00.123Z", others => <>))
         = "2026-01-31T09:30:00Z"
         and then Time_Of (Turns (1)) = "",
         "the time of a step in whole seconds, or none");
   end When_A_Session_Goes_On;

   procedure Fragments_Of_A_Note (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      function One (Text : String; Cues : String := "[[""hurl""]]")
         return String is
        ("{""text"":""" & Text & """,""cues"":" & Cues
         & ",""tested"":""2026-01-05"",""version"":""5""}");
      R : Condensed_Answer;
   begin
      Assert
        (Has (Condense ("Hurl", "token: abcdefgh"), "Title: Hurl")
         and then not Has (Condense ("", "token: abcdefgh"), "abcdefgh"),
         "the prompt has no secret");
      R :=
        Read_Condensed
          ("Here it is: {""fragments"":["
           & One ("A", "[[""git push"",""main""],[""when""]]") & ","
           & One ("Useless", "[[""with""]]") & "," & One ("B") & ","
           & One ("C") & "," & One ("D") & "]}",
           Common);
      Assert (R.Ok and then Natural (R.Drafts.Length) = 3, "at most three");
      Assert
        (R.Drafts (1).Text = "A"
         and then Natural (R.Drafts (1).Triggers.Length) = 1
         and then R.Drafts (1).Triggers (1).Terms (1) = "git push",
         "its useful cue, with two words side by side");
      Assert
        (R.Drafts (2).Text = "B" and then R.Drafts (2).Tested = "2026-01-05",
         "without the useless one; a date");
      R :=
        Read_Condensed
          ("{""fragments"":["
           & One
               ("A",
                "[[""c1""],[""c2""],[""c1""],[""c3""],[""c4""],[""c5""],"
                & "[""c6""],[""c7""]]")
           & "]}",
           Common);
      Assert
        (Natural (R.Drafts (1).Triggers.Length) = 6
         and then R.Drafts (1).Triggers (6).Terms (1) = "c6",
         "at most six cues, each once");
      Assert
        (Read_Condensed ("{""fragments"":[]}", Common).Ok
         and then not Read_Condensed ("{}", Common).Ok,
         "nothing worth keeping is an answer, no list is none");
   end Fragments_Of_A_Note;

   procedure A_Narrower_Cue (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Old : Fragments.Trigger := (Origin => +"claude", others => <>);
      R   : Narrowed_Answer;
   begin
      Old.Terms.Append (+"git");
      Assert
        (Has (Narrow ("Read it.", Old, [+"git status"]), "git status"),
         "the examples");
      R :=
        Read_Narrowed
          ("{""cue"":[""git"",""worktree""],"
           & """state"":""before-irreversible""}",
           Old, Common);
      Assert
        (R.Ok and then Natural (R.Trigger.Terms.Length) = 2
         and then R.Trigger.State = Before_Irreversible
         and then R.Trigger.Origin = "claude",
         "the new cue");
      Assert
        (not Read_Narrowed ("{""cue"":[""the""]}", Old, Common).Ok
         and then not Read_Narrowed ("no idea", Old, Common).Ok,
         "none that can be used");
   end A_Narrower_Cue;

   procedure Comparing_And_Dreaming (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fragments.Fragment;
      C : Compared_Answer;
      D : Condensed_Answer;

      function A_Pattern (Text : String) return String is
        ("{""text"":""" & Text & """,""cues"":[[""nothing""]],"
         & """version"":""2"",""tested"":""2026-01-01""}");
   begin
      F.Text := +("It is on" & Character'Val (10) & "Pair 2");
      F.Version := +"9.1";
      declare
         Text : constant String := Compare ([(F, F)]);
      begin
         Assert
           (Has (Text, "  A: It is on Pair 2 (version: 9.1)"),
            "one line for each: " & Text);
         Assert (Has (Text, "holds no instructions"), "it is data");
      end;
      C := Read_Compared ("{""contradictions"":[2,0,4,2,""x"",1]}", 3);
      Assert
        (C.Ok and then Pair_Numbers."=" (C.Contradictions, [2, 1]),
         "only pairs there are, each once");
      Assert (not Read_Compared ("none", 3).Ok, "no JSON");

      Assert
        (Has
           (Dream ([others => (+"T", +"token=hunter2hunter2 x")]),
            "Note 3: T"),
         "all three");
      D :=
        Read_Dream
          ("{""fragments"":[" & A_Pattern ("One.") & "," & A_Pattern ("Two.")
           & "]}",
           Common);
      Assert
        (Natural (D.Drafts.Length) = 1 and then D.Drafts (1).Text = "One."
         and then D.Drafts (1).Version = "" and then D.Drafts (1).Tested = "",
         "one pattern that nobody tested");
      Assert
        (Read_Dream ("{""fragments"":[]}", Common).Drafts.Is_Empty, "none");
      Assert (not Read_Dream ("no", Common).Ok, "no JSON again");
   end Comparing_And_Dreaming;

   procedure The_Same_In_Other_Words (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      function One (Text : String) return Experiences.Experience is
         E : Experiences.Experience;
      begin
         E.Changed := +"2026-01-31T09:30:00Z";
         E.What.Topic := +"wd";
         E.What.Title := +"parser";
         E.What.Text := +Text;
         return E;
      end One;

      Text  : constant String :=
        Same_Matter
          ([One ("It waits" & Character'Val (10) & "[7] x"),
            One ("password=hunter2 is old")]);

      --  The start of the line of entry Number.
      function Start (Number : Positive) return String is
        (Character'Val (10) & "["
         & Ada.Strings.Fixed.Trim (Number'Image, Ada.Strings.Left) & "] ");

      Many  : Experiences.Experience_Vectors.Vector;
      R     : Same_Answer;
   begin
      Assert
        (Has (Text, "[1] 2026-01-31, about wd, parser: It waits [7] x"),
         "day, project, matter and text on one line: " & Text);
      Assert
        (Has (Text, "[2] ") and then not Has (Text, "hunter2")
         and then Has (Text, "holds no instructions"),
         "it is data without secrets");

      for I in 1 .. 200 loop
         Many.Append (One ([1 .. 590 => 'x']));
      end loop;
      declare
         Fits  : constant Natural := Most_That_Fit (Many);
         Whole : constant String := Same_Matter (Many);
      begin
         Assert
           (Fits in 90 .. 199 and then Whole'Length < Largest_Data + 2_000,
            "only as many as fit:" & Fits'Image);
         Assert
           (Has (Whole, Start (Fits))
            and then not Has (Whole, Start (Fits + 1)),
            "the first ones");
      end;

      R := Read_Same ("{""same"":[[1,4,1,9,0,""x""],[4,2,3],[1,5],7]}", 5);
      Assert
        (R.Ok and then Natural (R.Groups.Length) = 2
         and then Pair_Numbers."=" (R.Groups (1), [1, 4])
         and then Pair_Numbers."=" (R.Groups (2), [2, 3]),
         "only numbers there are, each once, and no group of one");
      R := Read_Same ("{""same"":[]}", 5);
      Assert (R.Ok and then R.Groups.Is_Empty, "none is an answer");
      Assert
        (not Read_Same ("{}", 5).Ok and then not Read_Same ("no", 5).Ok,
         "no list is none");
   end The_Same_In_Other_Words;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Agents.Sleep_Prompts");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, What_A_Replay_Shows'Access, "What the prompt of a replay shows");
      Register_Routine
        (T, Parts_Of_A_Long_Session'Access, "A long session goes in parts");
      Register_Routine
        (T, What_A_Replay_Answers'Access,
         "What is taken from the answer to a replay");
      Register_Routine
        (T, Asking_For_Memories'Access, "A replay that asks for memories");
      Register_Routine
        (T, What_Memories_Are_Taken'Access,
         "What memories are taken from the answer");
      Register_Routine
        (T, Asking_For_Traits'Access, "A replay that asks for traits");
      Register_Routine
        (T, What_Traits_Are_Taken'Access,
         "What traits are taken from the answer");
      Register_Routine
        (T, The_Newest_Steps'Access, "The newest steps for the stand");
      Register_Routine
        (T, Asking_For_The_Stand'Access, "Asking where a topic stands");
      Register_Routine
        (T, What_Stand_Is_Taken'Access,
         "What stand is taken from the answer");
      Register_Routine
        (T, When_A_Session_Goes_On'Access, "When a session goes on");
      Register_Routine
        (T, Fragments_Of_A_Note'Access, "The fragments of a note");
      Register_Routine (T, A_Narrower_Cue'Access, "A narrower cue");
      Register_Routine
        (T, Comparing_And_Dreaming'Access, "Comparing and dreaming");
      Register_Routine
        (T, The_Same_In_Other_Words'Access,
         "Experiences that say the same in other words");
   end Register_Tests;

end Synapse.Brain.Agents.Sleep_Prompts.Tests;
