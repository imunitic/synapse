with Ada.Directories;
with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Adapters.Fake_Clock;
with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Entries;
with Synapse.Brain.Experiences;
with Synapse.Brain.Record_File;
with Synapse.Brain.Store;
with Synapse.Core.JSON;
with Synapse.Core.Text_Lists;
with Synapse.Test_Scratch;

package body Synapse.Brain.Agents.Stand_Runs.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Test_Scratch;
   use type Entries.Entry_Kind;
   use type Experiences.Experience_Kind;

   package Process_Runner renames Synapse.Ports.Process_Runner;
   package JSON renames Synapse.Core.JSON;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   --  Writes the stand of Topic as the session By did at At_Time, in place of
   --  the one that is there.
   procedure Write_Stand
     (Root, Text, At_Time : String;
      By                  : String := "claude:s1";
      Topic               : String := "wd";
      Is_Private          : Boolean := False)
   is
      Set      : Adapters.Brain_Settings.Settings;
      E        : Experiences.Experience;
      Replaces : Unbounded_String;
      Id, Why  : Unbounded_String;
   begin
      for Old of Store.Open (Root, Set).Base.Experiences loop
         if Old.Kind = Experiences.Stand and then Old.What.Topic = Topic then
            Replaces := Old.What.Id;
         end if;
      end loop;
      E.Kind := Experiences.Stand;
      E.What.Text := +Text;
      E.What.Topic := +Topic;
      E.What.Is_Private := Is_Private;
      E.What.Source := +("episode " & By);
      E.Made := +At_Time;
      E.Changed := +At_Time;
      Store.Remember (Root, E, To_String (Replaces), Set, Id, Why);
      Assert (Why = "", To_String (Why));
   end Write_Stand;

   ---------------------------------------------------------------------------
   --  A brain with a session and a scripted model
   ---------------------------------------------------------------------------

   type Scripted is limited new Sleeps.Model with record
      --  What it answers next.
      Says    : Unbounded_String;
      Prompts : Core.Text_Lists.Vector;
      Broken  : Boolean := False;

      --  Unless "", another session writes this stand in the brain of Root
      --  while the model is asked.
      Root, Meanwhile : Unbounded_String;
   end record;

   overriding
   function Ask (M : in out Scripted; Prompt : String) return Models.Reply is
   begin
      M.Prompts.Append (+Prompt);
      if M.Meanwhile /= "" then
         Write_Stand
           (To_String (M.Root), To_String (M.Meanwhile),
            "2026-01-31T09:50:00Z", By => "codex:other");
         M.Meanwhile := Null_Unbounded_String;
      end if;
      return
        (if M.Broken
         then
           (Succeeded => False, Message => +"claude: no", others => <>)
         else (Succeeded => True, Tokens => 100, Answer => M.Says));
   end Ask;

   --  Starts nothing.
   type No_Runner is limited new Process_Runner.Runner with null record;

   overriding
   function Run
     (R       : in out No_Runner;
      Program : String;
      Args    : Core.Text_Lists.Vector;
      Opts    : Process_Runner.Options) return Process_Runner.Result is
     (raise Process_Runner.Process_Failure with "cannot run " & Program);

   type World is limited record
      Dir        : Scratch := Make;
      Model      : Scripted;
      Runner     : No_Runner;
      Clock      : Adapters.Fake_Clock.Fake_Clock :=
        (Now => +"2026-01-31T10:00:00Z");
      Set        : Adapters.Brain_Settings.Settings;
      Transcript : Unbounded_String;
   end record;

   function Root (W : World) return String is (Path (W.Dir, "wroot"));

   --  The person says Text at Minute after nine, or at no time with "".
   procedure Say (W : in out World; Text : String; Minute : String) is
   begin
      Append
        (W.Transcript,
         "{""type"":""user"",""isSidechain"":false,"
         & (if Minute = "" then ""
            else """timestamp"":""2026-01-31T09:" & Minute & ":00.000Z"",")
         & """message"":{""role"":""user"",""content"":"
         & JSON.To_String (JSON.Make_String (Text))
         & "},""origin"":{""kind"":""human""},""promptSource"":""typed""}"
         & LF);
      Adapters.File_Bytes.Write
        (Path (W.Dir, "s1.jsonl"), To_String (W.Transcript));
   end Say;

   --  The session s1 of Claude Code in Topic.
   procedure Begin_Session (W : in out World; Topic : String := "wd") is
   begin
      W.Model.Root := +Root (W);
      Assert
        (Store.Add
           (Root (W),
            [Entries.Item'
               (Kind    => Entries.Episode_Began,
                At_Time => +"2026-01-31T09:00:00Z",
                Origin  => +"claude",
                Episode => +"s1",
                Topic   => +Topic,
                Trace   => +Path (W.Dir, "s1.jsonl"),
                others  => <>)]),
         "the session");
   end Begin_Session;

   --  One run, for which the model has the stand Text.
   function Ended
     (W       : in out World;
      Text    : String := "";
      Episode : String := "s1";
      Harness : Models.Asked_Harness := Claude) return Outcome is
   begin
      W.Model.Says := +("{""stand"":""" & Text & """}");
      return
        Run
          (Root (W), Harness, Episode, W.Model, W.Runner, W.Clock, W.Set,
           Tries => 1);
   end Ended;

   procedure Check (Got : Outcome; Expected : State; What : String) is
   begin
      Assert
        (Got.State = Expected
         and then (Got.Problem /= "") = (Expected = Failed),
         What & ": " & Got.State'Image & " " & To_String (Got.Problem));
   end Check;

   function Questions (W : World) return Natural is
     (Natural (W.Model.Prompts.Length));

   function Last_Prompt (W : World) return String is
     (To_String (W.Model.Prompts.Last_Element));

   --  The one experience there is.
   function Stand_Of (W : World) return Experiences.Experience is
      Result : Experiences.Maybe_Experience;
   begin
      for E of Store.Open (Root (W), W.Set).Base.Experiences loop
         Assert (not Result.Found, "only one");
         Result := (Found => True, Value => E);
      end loop;
      Assert (Result.Found, "there is a stand");
      return Result.Value;
   end Stand_Of;

   function Text_Of (W : World) return String is
     (To_String (Stand_Of (W).What.Text));

   function Recorded
     (W : World; Kind : Entries.Entry_Kind)
      return Entries.Entry_Vectors.Vector
   is
      Items  : Entries.Entry_Vectors.Vector;
      Next   : Natural;
      Result : Entries.Entry_Vectors.Vector;
   begin
      Record_File.Read_From (Store.Record_Path (Root (W)), 0, Items, Next);
      for E of Items loop
         if E.Kind = Kind then
            Result.Append (E);
         end if;
      end loop;
      return Result;
   end Recorded;

   function Count (W : World; Kind : Entries.Entry_Kind) return Natural is
     (Natural (Recorded (W, Kind).Length));

   ---------------------------------------------------------------------------

   procedure A_First_Stand (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      Begin_Session (W);
      Say (W, "Fix the parser", "10");
      Say (W, "Now the lexer", "20");
      Check (Ended (W, "The lexer is next."), Written, "the run");
      declare
         E : constant Experiences.Experience := Stand_Of (W);
      begin
         Assert
           (E.Kind = Experiences.Stand
            and then E.What.Text = "The lexer is next."
            and then E.What.Topic = "wd"
            and then E.What.Source = "episode claude:s1",
            "what it is");
         Assert (not E.What.Is_Private, "open");
         Assert
           (E.Made = "2026-01-31T09:20:00Z" and then E.Changed = E.Made,
            "of the last step: " & To_String (E.Changed));
      end;
      Assert
        (Count (W, Entries.Remembered) = 0
         and then Count (W, Entries.Asked) = 0,
         "neither the session's own nor paid by the sleep");
      Assert (Count (W, Entries.Stand_Written) = 1, "it was written once");
      declare
         E : constant Entries.Item :=
           Recorded (W, Entries.Stand_Written).First_Element;
      begin
         Assert
           (E.Target = Stand_Of (W).What.Id and then E.Topic = "wd"
            and then E.Origin = "claude" and then E.Episode = "s1",
            "what was written, and from which session");
      end;
      Assert (Count (W, Entries.Stand_Read) = 1, "one entry");
      declare
         E : constant Entries.Item :=
           Recorded (W, Entries.Stand_Read).First_Element;
      begin
         Assert
           (E.Count = 2 and then E.Episode = "s1" and then E.Topic = "wd"
            and then E.Origin = "claude"
            and then E.At_Time = "2026-01-31T10:00:00Z",
            "how far it read");
      end;
      Assert
        (not Ada.Directories.Exists (Store.Stand_Lock (Root (W), "wd")),
         "the lock is free again");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end A_First_Stand;

   procedure The_Next_Run (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      Begin_Session (W);
      Say (W, "Fix the parser", "10");
      Check (Ended (W, "The parser is next."), Written, "the first");
      Check (Ended (W, "Nonsense."), Nothing_New, "nothing happened");
      Assert (Questions (W) = 1, "so nobody was asked");

      Say (W, "Now the lexer", "20");
      Check (Ended (W, "The lexer is next."), Written, "the next");
      Assert
        (Has (Last_Prompt (W), "The parser is next.")
         and then Has (Last_Prompt (W), "The steps before [2] were read"),
         "it carries the old one on: " & Last_Prompt (W));
      Assert (Text_Of (W) = "The lexer is next.", "in its place");

      Say (W, "Thanks", "30");
      Check (Ended (W, ""), Unchanged, "still right");
      Assert (Text_Of (W) = "The lexer is next.", "it stays");
      Assert
        (Count (W, Entries.Stand_Written) = 2, "and was not written again");
      Assert
        (Recorded (W, Entries.Stand_Read).Last_Element.Count = 3,
         "the steps count as read");
      Check (Ended (W, "Nonsense."), Nothing_New, "and are not read again");
      Assert (Questions (W) = 3, "three questions in all");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end The_Next_Run;

   procedure Without_A_Time (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      Begin_Session (W, Topic => "");
      Say (W, "Fix the parser", "");
      Check (Ended (W, "The parser is next."), Written, "the run");
      Assert
        (Stand_Of (W).Changed = "2026-01-31T10:00:00Z", "that of the clock");
      Assert (not Stand_Of (W).What.Is_Private, "open without a topic");
      Say (W, "Now the lexer", "");
      Check (Ended (W, "The lexer is next."), Written, "a step is new");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end Without_A_Time;

   procedure Written_By_The_Agent (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      Begin_Session (W);
      Say (W, "Fix the parser", "10");
      Say (W, "Keep where we are", "20");
      Write_Stand (Root (W), "By the agent.", "2026-01-31T09:20:30Z");
      Check (Ended (W, "Nonsense."), Nothing_New, "it is in there already");
      Assert (Questions (W) = 0, "nobody is asked");

      Say (W, "Now the lexer", "30");
      Check (Ended (W, "The lexer is next."), Written, "a later step");
      Assert
        (Has (Last_Prompt (W), "The steps before [3] were read"),
         "only that is new: " & Last_Prompt (W));
      Assert (not Stand_Of (W).What.Is_Private, "an open one stays open");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end Written_By_The_Agent;

   procedure Of_Another_Session (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      Begin_Session (W);
      Write_Stand
        (Root (W), "By another.", "2026-01-31T09:40:00Z",
         By => "codex:other", Is_Private => True);
      Say (W, "Fix the parser", "10");
      Check (Ended (W, "The parser is next."), Written, "the run");
      Assert
        (not Has (Last_Prompt (W), "were read before"),
         "it hides no step of this one: " & Last_Prompt (W));
      Assert
        (Has (Last_Prompt (W), "is newer than all of these steps")
         and then not Has (Last_Prompt (W), "Carry on"),
         "the steps only add to it: " & Last_Prompt (W));
      Assert
        (Stand_Of (W).Changed = "2026-01-31T09:40:00Z",
         "its date does not go back: " & To_String (Stand_Of (W).Changed));
      Assert (Stand_Of (W).What.Is_Private, "a private one stays private");

      Say (W, "Now the lexer", "50");
      Check (Ended (W, "The lexer is next."), Written, "a later step");
      Assert
        (Has (Last_Prompt (W), "Carry on")
         and then not Has (Last_Prompt (W), "is newer than"),
         "that one carries it on: " & Last_Prompt (W));
      Assert
        (Stand_Of (W).Changed = "2026-01-31T09:50:00Z", "with its own date");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end Of_Another_Session;

   procedure Between_The_Steps (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      Begin_Session (W);
      Say (W, "It is not committed", "10");
      Say (W, "Without a time", "");
      Say (W, "Wait for the other one", "40");
      Write_Stand
        (Root (W), "It is committed.", "2026-01-31T09:40:00Z",
         By => "codex:other");
      Say (W, "Now the lexer", "50");
      Check (Ended (W, "The lexer is next."), Written, "the run");
      Assert
        (Has (Last_Prompt (W), "is newer than the steps up to [3]")
         and then Has (Last_Prompt (W), "The steps after [3] are newer"),
         "it says which steps are older: " & Last_Prompt (W));
      Assert
        (Has (Last_Prompt (W), "It is not committed")
         and then not Has (Last_Prompt (W), "were read before"),
         "and hides none: " & Last_Prompt (W));
      Assert
        (Stand_Of (W).Changed = "2026-01-31T09:50:00Z",
         "the date of the last step");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end Between_The_Steps;

   procedure Replaced_Meanwhile (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      Begin_Session (W);
      Say (W, "Fix the parser", "10");
      W.Model.Meanwhile := +"By another.";
      Check (Ended (W, "Too late."), Failed, "it is refused");
      Assert (Text_Of (W) = "By another.", "the other one stays");
      Assert (Count (W, Entries.Stand_Read) = 0, "nothing counts as read");
      Say (W, "Now the lexer", "55");
      Check (Ended (W, "Both."), Written, "the next run");
      Assert
        (Has (Last_Prompt (W), "By another.")
         and then Has (Last_Prompt (W), "Fix the parser"),
         "starts from it: " & Last_Prompt (W));
      Assert
        (Has (Last_Prompt (W), "is newer than the steps up to [1]"),
         "the step it read in vain is older: " & Last_Prompt (W));
      Assert (Text_Of (W) = "Both.", "and replaces it");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end Replaced_Meanwhile;

   procedure No_Answer (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      Begin_Session (W);
      Say (W, "Fix the parser", "10");
      Check (Ended (W, "The parser is next."), Written, "the first");
      Say (W, "Now the lexer", "20");

      W.Model.Broken := True;
      declare
         Got : constant Outcome := Ended (W);
      begin
         Check (Got, Failed, "no answer");
         Assert (Got.Problem = "claude: no", "it says why");
      end;
      W.Model.Broken := False;
      Check (Ended (W, "a "" quote"), Failed, "a broken answer");
      Assert
        (Text_Of (W) = "The parser is next."
         and then Count (W, Entries.Stand_Read) = 1,
         "nothing changed");

      Check (Ended (W, "The lexer is next."), Written, "the next run");
      Assert
        (Has (Last_Prompt (W), "The steps before [2] were read"),
         "shows the step again: " & Last_Prompt (W));
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end No_Answer;

   procedure One_Run_For_A_Topic (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      Begin_Session (W);
      Say (W, "Fix the parser", "10");
      Ada.Directories.Create_Path (Store.Stand_Lock (Root (W), "wd"));
      Check (Ended (W, "Nonsense."), Held, "another one is at work");
      Assert
        (Questions (W) = 0 and then Count (W, Entries.Stand_Read) = 0,
         "so nothing is done");
      Ada.Directories.Delete_Directory (Store.Stand_Lock (Root (W), "wd"));
      Ada.Directories.Create_Path (Store.Stand_Lock (Root (W), "other"));
      Ada.Directories.Create_Path (Store.Sleep_Lock (Root (W)));
      Check
        (Ended (W, "The parser is next."), Written,
         "one of another topic and a sleep do not matter");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end One_Run_For_A_Topic;

   procedure Nothing_To_Read (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      W : World;
   begin
      Check (Ended (W), Failed, "without a brain");
      Assert (not Ada.Directories.Exists (Root (W)), "and none is made");
      Begin_Session (W);
      Check (Ended (W), Failed, "without a transcript");
      Say (W, "Fix the parser", "10");
      Check (Ended (W, Episode => "s2"), Failed, "an unknown session");
      Check (Ended (W, Harness => Codex), Failed, "of another harness");
      Assert (Questions (W) = 0, "nobody is asked");
      Remove (W.Dir);
   exception
      when others =>
         Remove (W.Dir);
         raise;
   end Nothing_To_Read;

   ---------------------------------------------------------------------------

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Agents.Stand_Runs");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_First_Stand'Access, "A first stand is open");
      Register_Routine
        (T, The_Next_Run'Access, "The next run reads only what is new");
      Register_Routine
        (T, Without_A_Time'Access, "Steps without a time");
      Register_Routine
        (T, Written_By_The_Agent'Access,
         "A stand the agent wrote hides the steps before it");
      Register_Routine
        (T, Of_Another_Session'Access,
         "One of another session hides none and stays private");
      Register_Routine
        (T, Between_The_Steps'Access,
         "One of another session from between the new steps");
      Register_Routine
        (T, Replaced_Meanwhile'Access,
         "One that was replaced while the model was asked stays");
      Register_Routine
        (T, No_Answer'Access, "Without an answer nothing changes");
      Register_Routine
        (T, One_Run_For_A_Topic'Access, "One run for a topic at a time");
      Register_Routine
        (T, Nothing_To_Read'Access,
         "Without the session or its transcript it fails");
   end Register_Tests;

end Synapse.Brain.Agents.Stand_Runs.Tests;
