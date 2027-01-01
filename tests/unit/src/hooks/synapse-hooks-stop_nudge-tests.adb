with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with GNAT.OS_Lib;
with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Agents;
with Synapse.Brain.Experiences;
with Synapse.Brain.Personalities;
with Synapse.Commands.Turn_Counts;
with Synapse.Hooks.Common;
with Synapse.Test_Brain;
with Synapse.Test_Environment;
with Synapse.Test_Repo;
with Synapse.Test_Scratch;
with Synapse.Test_Vault;
with AUnit.Assertions;

package body Synapse.Hooks.Stop_Nudge.Tests is

   package Agents renames Synapse.Brain.Agents;

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   use Ada.Strings.Unbounded;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;
   use Synapse.Test_Repo;
   use Synapse.Test_Vault;

   LF : constant Character := Character'Val (10);
   HT : constant Character := ASCII.HT;

   Remote : constant String := "https://example.com/o/widget.git";

   Engine_Source : constant String :=
     "pub fn start() void {}" & LF & "pub fn stop() void {}" & LF &
     "const x = 1;" & LF;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   --  That Text, as the hook prints it, asks for what is to be done in the
   --  name of Session.
   procedure Assert_Intentions (Text, Session : String) is
   begin
      Assert
        (Has
           (Text,
            "`synapse brain remember --open --matter \""<words>\"" "
            & "--session " & Session & "`")
         and then Has (Text, "without being asked")
         and then Has (Text, "next action you state")
         and then Has (Text, "`--before <command>`")
         and then Has (Text, "`--from <date>`")
         and then Has (Text, "`--until <date>`")
         and then Has (Text, "`--closed`")
         and then Has (Text, "`--dropped`"),
         "what is to be done: " & Text);
   end Assert_Intentions;

   procedure Work (Dir : Scratch; Name, Text : String) is
   begin
      Ada.Directories.Create_Path
        (Ada.Directories.Containing_Directory (Path (Dir, Synapse.Test_Repo.Work_Rel & "/" & Name)));
      Synapse.Adapters.File_Bytes.Write (Path (Dir, Synapse.Test_Repo.Work_Rel & "/" & Name), Text);
   end Work;

   function Node (Dir : Scratch; File : String) return String is
     (Synapse.Adapters.File_Bytes.Read
        (Path (Dir, "vault/synapse/widget@main/" & File), 1_000_000));

   --  The context pinned to a checkout on `main`; no graph yet.
   procedure Pin (F : aliased in out Fixture; Dir : Scratch) is
   begin
      Use_Vault (F, Dir);
      F.Clock.Now := To_Unbounded_String ("2026-09-07T14:32:05+02:00");
      F.Vars.Set ("SYNAPSE_WORK_DIR", Path (Dir, Synapse.Test_Repo.Root_Rel));
      F.Vars.Set ("SYNAPSE_NAMESPACE", Synapse.Test_Repo.Namespace);
      Put_File (Dir, "src/engine.ext", Engine_Source);
      Put_File (Dir, "src/render.ext", "paint" & LF);
      Put_File (Dir, "README.md", "hello" & LF);
      Commit_All (Dir);
      F.Vars.Set ("SYNAPSE_NAMESPACE", "widget@main");
      F.Vars.Set ("SYNAPSE_REPO_ROOT", Repo (Dir));
      F.Vars.Set ("SYNAPSE_BRANCH", "main");
      F.Vars.Set ("SYNAPSE_REMOTE", Remote);
   end Pin;

   procedure Feed (F : aliased in out Fixture; Text : String) is
   begin
      F.Console.Set_Stdin (Text);
   end Feed;

   function Quote (Text : String) return String is ("""" & Text & """");

   procedure The_Nudge_Comes_On_The_Twenty_Fifth_Turn_And_Again_On_The_Fiftieth
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Feed (F, "{""session_id"": ""s1""}");
      Use_Vault (F, Dir);
      for I in 1 .. 24 loop
         Feed (F, "{""session_id"": ""s1""}");
         Run (Env (F), Agents.Unknown);
      end loop;
      Assert (F.Console.Out_Text = "", "quiet until then");
      Feed (F, "{""session_id"": ""s1""}");
      Run (Env (F), Agents.Unknown);
      Assert
        (Has (F.Console.Out_Text, """hookEventName"":""Stop"""), "the event");
      Assert
        (Has
           (F.Console.Out_Text,
            "This session has grown substantial (25 turns, re-armed at the 25-turn mark)."),
         "the count: " & F.Console.Out_Text);
      Assert
        (Has
           (F.Console.Out_Text,
            "persisting to Synapse Vault (" & Path (Dir, "vault") & ")?"),
         "names the vault");
      Assert
        (Has
           (F.Console.Out_Text,
            "see the global CLAUDE.md \""Synapse Vault as permanent memory\"" section"),
         "the heading: " & F.Console.Out_Text);
      F.Console.Clear;
      for I in 1 .. 24 loop
         Feed (F, "{""session_id"": ""s1""}");
         Run (Env (F), Agents.Unknown);
      end loop;
      Assert (F.Console.Out_Text = "", "quiet again");
      Feed (F, "{""session_id"": ""s1""}");
      Run (Env (F), Agents.Unknown);
      Assert
        (Has (F.Console.Out_Text, "(50 turns, re-armed"),
         "and the total keeps counting: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Nudge_Comes_On_The_Twenty_Fifth_Turn_And_Again_On_The_Fiftieth;

   procedure Sessions_Count_Apart_And_Without_A_Vault_The_Nudge_Says_So
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      F.Vars.Set ("HOME", Path (Dir, "home"));
      F.Vars.Set ("SYNAPSE_VAULT_DIR", "");
      declare
         A : Tick_Result;
      begin
         for I in 1 .. 25 loop
            A := Tick (Env (F), Path (Dir, "home"), "one");
         end loop;
         Assert (A.Due and then A.Total = 25, "one is due");
         Assert
           (Has
              (To_String (A.Nudge),
               "persisting to Synapse Vault (the vault)?"),
            "no path to lie about");
         Assert
           (Has (To_String (A.Nudge), "use the synapse-note skill)")
            and then not Has (To_String (A.Nudge), "/synapse-note"),
            "the skill is named, not a slash command: "
            & To_String (A.Nudge));
         Assert
           (not Tick (Env (F), Path (Dir, "home"), "two").Due
            and then Tick (Env (F), Path (Dir, "home"), "two").Total = 2,
            "two has just begun");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Sessions_Count_Apart_And_Without_A_Vault_The_Nudge_Says_So;

   procedure The_Counters_Are_Files_In_The_State_Directory
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      F.Vars.Set ("HOME", Path (Dir, "home"));
      declare
         Ignored : constant Tick_Result :=
           Tick (Env (F), Path (Dir, "home"), "abc");
         pragma Unreferenced (Ignored);
      begin
         Assert
           (Synapse.Adapters.File_Bytes.Read
              (Path (Dir, "home/.claude/state/synapse-stop-nudge-total-abc"),
               100) =
            "1" & LF,
            "total");
         Assert
           (Synapse.Adapters.File_Bytes.Read
              (Path (Dir, "home/.claude/state/synapse-stop-nudge-since-abc"),
               100) =
            "1" & LF,
            "since");
         Assert
           (not Ada.Directories.Exists
              (Path
                 (Dir, "home/.claude/state/synapse-stop-nudge-total-abc.tmp")),
            "no temporary file left");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Counters_Are_Files_In_The_State_Directory;

   procedure A_Counter_That_Cannot_Be_Read_Starts_Again_From_Zero_And_Says_So
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      F.Vars.Set ("HOME", Path (Dir, "home"));
      Ada.Directories.Create_Path (Path (Dir, "home/.claude/state"));
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "home/.claude/state/synapse-stop-nudge-total-s"),
         "zzz" & LF);
      declare
         Done : constant Tick_Result :=
           Tick (Env (F), Path (Dir, "home"), "s");
      begin
         Assert (Done.Total = 1, "from zero");
         Assert
           (Has
              (F.Console.Err_Text,
               "synapse-hook: corrupt stop-nudge counter, restarting from 0 ("),
            "said: " & F.Console.Err_Text);
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Counter_That_Cannot_Be_Read_Starts_Again_From_Zero_And_Says_So;

   procedure Nothing_Is_Counted_Without_A_Home (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      F.Vars.Set ("HOME", Path (Dir, "home"));
      Run (Env (F), Agents.Unknown);
      Assert (F.Console.Out_Text = "", "quiet");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Nothing_Is_Counted_Without_A_Home;

   procedure With_A_Brain_It_Asks_For_The_Kind_Of_Knowledge
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      --  What the twenty-fifth turn of a session gives.
      function Nudge
        (Sid : String; Harness : Agents.Harness_Kind) return String is
      begin
         F.Console.Clear;
         for I in 1 .. 25 loop
            Assert (F.Console.Out_Text = "", "quiet until then");
            Feed (F, "{""session_id"": """ & Sid & """}");
            Run (Env (F), Harness);
         end loop;
         return F.Console.Out_Text;
      end Nudge;

      Old : constant String := "did this session produce a debugging/";
   begin
      Synapse.Test_Brain.Use_Brain (F, Dir);
      F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE", "off");
      Assert
        (Has (Nudge ("s0", Agents.Claude), Old),
         "the old text while the brain knows nothing");
      Synapse.Test_Brain.Learn (Dir, "1", "deploy");
      declare
         Text : constant String := Nudge ("s1", Agents.Codex);
      begin
         Assert (Has (Text, "(25 turns, re-armed"), "the turns: " & Text);
         Assert
           (Has
              (Text, "a note in Synapse Vault (" & Path (Dir, "vault") & ")"),
            "a note: " & Text);
         Assert
           (Has
              (Text,
               "`synapse brain learn --cue \""<words>\"" --session codex:s1`"),
            "a lesson: " & Text);
         Assert
           (Has (Text, "a `--cue` for each way the person may say it"),
            "variants: " & Text);
         Assert
           (Has (Text, "takes `--topic <name>`")
            and then not Has (Text, "--project"),
            "the option for another topic: " & Text);
         Assert (Has (Text, "Everything else goes nowhere."), "nowhere");
         Assert (not Has (Text, Old), "and not the old question");
         Assert
           (not Has (Text, "synapse brain remember --matter")
            and then not Has (Text, "synapse brain remember --stand"),
            "nothing on experience when that is off: " & Text);
         Assert_Intentions (Text, "codex:s1");
      end;
      Assert
        (Has (Nudge ("s2", Agents.Unknown), Old), "without a harness");
      Synapse.Test_Brain.Break_Base (Dir);
      Assert
        (Has (Nudge ("s3", Agents.Claude), Old),
         "with a base that cannot be read");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end With_A_Brain_It_Asks_For_The_Kind_Of_Knowledge;

   --  What the hook prints for the next turns of the Claude session Sid, the
   --  last of them only.
   function After_Turns
     (F : aliased in out Fixture; Sid : String; Turns : Positive)
      return String is
   begin
      for I in 1 .. Turns loop
         F.Console.Clear;
         Feed
           (F,
            "{""session_id"": """ & Sid
            & """, ""cwd"": ""/home/user/project""}");
         Run (Env (F), Agents.Claude);
         Assert
           (I = Turns or else F.Console.Out_Text = "",
            "quiet at turn" & I'Image & ": " & F.Console.Out_Text);
      end loop;
      return F.Console.Out_Text;
   end After_Turns;

   procedure The_Eighth_Turn_Asks_Once_And_Only_For_Experience
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir     : constant Scratch := Make;
      F       : aliased Fixture;
      Ignored : Unbounded_String;
   begin
      Synapse.Test_Brain.Use_Brain (F, Dir);
      Assert (After_Turns (F, "s1", 8) = "", "there is no brain yet");
      Synapse.Test_Brain.Learn (Dir, "1", "deploy");
      declare
         Text : constant String := After_Turns (F, "s2", 8);
      begin
         Assert
           (not Has (Text, "--private"),
            "what a session keeps is open: " & Text);
         Assert
           (Has (Text, "has reached 8 turns and has kept no experience yet"),
            "it says when: " & Text);
         Assert
           (Has
              (Text,
               "`synapse brain remember --stand --session claude:s2`. Then"),
            "the stand, with nothing to replace: " & Text);
         Assert
           (Has (Text, "at most 5 more in the whole session")
            and then
              Has
                (Text,
                 "`synapse brain remember --matter \""<words>\"" "
                 & "--session claude:s2`"),
            "what happened: " & Text);
         Assert_Intentions (Text, "claude:s2");
         Assert
           (not Has (Text, "synapse brain learn")
            and then not Has (Text, "Synapse Vault"),
            "and nothing else: " & Text);
      end;
      declare
         Text : constant String := After_Turns (F, "s2", 17);
      begin
         Assert
           (Has (Text, "(25 turns, re-armed")
            and then Has (Text, "synapse brain learn")
            and then Has (Text, "synapse brain remember --stand"),
            "the 25th turn asks for everything: " & Text);
         Assert_Intentions (Text, "claude:s2");
      end;
      Synapse.Test_Brain.Remember (Dir, "lookup", Ignored, Session => "s3");
      Assert
        (Has (After_Turns (F, "s3", 25), "(25 turns, re-armed"),
         "not at the 8th when the session wrote one");
      F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE", "off");
      declare
         Text : constant String := After_Turns (F, "s4", 25);
      begin
         Assert
           (not Has (Text, "synapse brain remember --matter")
            and then not Has (Text, "synapse brain remember --stand"),
            "nor when experience is switched off: " & Text);
         Assert_Intentions (Text, "claude:s4");
      end;
      F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE", "on");
      F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE_SESSION", "3");
      Assert
        (Has (After_Turns (F, "s5", 8), "at most 3 more"),
         "the number comes from the setting: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Eighth_Turn_Asks_Once_And_Only_For_Experience;

   procedure It_Asks_To_Carry_The_Stand_On (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      F     : aliased Fixture;
      Id    : Unbounded_String;
      Other : Unbounded_String;
   begin
      Synapse.Test_Brain.Use_Brain (F, Dir);
      Synapse.Test_Brain.Remember
        (Dir, "elsewhere", Other, Synapse.Brain.Experiences.Stand, "other");
      Synapse.Test_Brain.Remember
        (Dir, "here", Id, Synapse.Brain.Experiences.Stand, Session => "s1");
      declare
         Text : constant String := After_Turns (F, "s2", 8);
      begin
         Assert
           (Has
              (Text,
               "--stand --session claude:s2 --replaces " & To_String (Id)
               & "`. Carry on the one that is there"),
            "the stand that is there: " & Text);
         Assert
           (Has (Text, "This is its text now:")
            and then Has (Text, "Memory of here [" & To_String (Id)),
            "with its text: " & Text);
         Assert
           (not Has (Text, To_String (Other)), "not of another topic");
      end;
      declare
         Text : constant String := After_Turns (F, "s1", 25);
      begin
         Assert
           (Has (Text, "--replaces " & To_String (Id))
            and then Has (Text, "Memory of here [" & To_String (Id)),
            "also with its text when this session is its source, because the "
            & "sleep run may have written it: " & Text);
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end It_Asks_To_Carry_The_Stand_On;

   procedure It_Names_The_Candidate_That_Waited_Longest
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir           : constant Scratch := Make;
      F             : aliased Fixture;
      Newer, Older  : Unbounded_String;
      Plain, Abroad : Unbounded_String;
   begin
      Synapse.Test_Brain.Use_Brain (F, Dir);
      Synapse.Test_Brain.Remember (Dir, "plain", Plain);
      Assert
        (not Has (After_Turns (F, "s1", 8), "may have become a fact"),
         "none is marked");
      Synapse.Test_Brain.Remember
        (Dir, "newer", Newer, Marked => "2026-12-23T08:00:00+01:00");
      --  Earlier as an instant, though not as a text.
      Synapse.Test_Brain.Remember
        (Dir, "older", Older, Marked => "2026-12-23T09:00:00+03:00");
      Synapse.Test_Brain.Remember
        (Dir, "abroad", Abroad, Topic => "other",
         Marked => "2026-12-20T08:00:00+01:00", Private_One => True);
      declare
         Text : constant String := After_Turns (F, "s2", 8);
         Id   : constant String := To_String (Older);
      begin
         Assert
           (Has (Text, "This memory may have become a fact:")
            and then Has (Text, "Memory of older [" & Id),
            "its id and text: " & Text);
         Assert
           (Has (Text, "`synapse brain forget " & Id & "`")
            and then
              Has (Text, "--session claude:s2 --from " & Id & "`")
            and then Has (Text, "`synapse brain unmark " & Id & "`"),
            "the three ways: " & Text);
         Assert
           (not Has (Text, "Memory of newer")
            and then not Has (Text, "Memory of abroad")
            and then not Has (Text, "Memory of plain"),
            "and no other: " & Text);
      end;
      --  Nobody is ever in a repository of a holiday.
      Synapse.Test_Brain.Remember
        (Dir, "away", Abroad, Topic => "holiday",
         Marked => "2026-12-21T08:00:00+01:00");
      Assert
        (Has
           (After_Turns (F, "s3", 8),
            "About holiday: Memory of away [" & To_String (Abroad)),
         "one of any topic, in a session without one");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end It_Names_The_Candidate_That_Waited_Longest;

   procedure With_A_Personality_It_Asks_For_A_Trait
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      function Id (Text : String) return String is
        ("[" & Synapse.Brain.Personalities.Id_For (Text) & "] ");

      --  The end of the line the hook prints.
      Rest : constant String := """}}" & LF;

      --  What it adds in the session Sid, as the hook prints it.
      function Question (Sid : String) return String is
        ("\n\nDid a trait of your own character show in this session? Most "
         & "sessions show nothing new, and then nothing is the right answer: "
         & "notice, do not invent. Name at most one, with `synapse "
         & "personality notice \""<trait>\"" --session claude:" & Sid
         & "`. When it is one of those below, give its id in place of the "
         & "text, also when your words would differ. " & Agents.Trait_Rules
         & "\nPart of your character:"
         & "\n- " & Id ("Jokes.") & "Jokes."
         & "\n- " & Id ("Curious.") & "The seed: Curious."
         & "\nNoted, but not a part of it yet:"
         & "\n- " & Id ("Argues.") & "Argues." & Rest);

      --  Whether Text is Before with the question at its end.
      function Adds (Text, Before, Sid : String) return Boolean is
        (Text
         = Before (Before'First .. Before'Last - Rest'Length)
           & Question (Sid));

      --  What After_Turns gives with the switch Off off. The switch is on
      --  again after it, and no turn is counted.
      function Without
        (Sid : String; Turns : Positive; Off : String) return String is
      begin
         F.Vars.Set (Off, "off");
         return Text : constant String := After_Turns (F, Sid, Turns) do
            F.Vars.Set (Off, "on");
            Ada.Directories.Delete_Tree (Path (Dir, "home/.claude/state"));
         end return;
      end Without;

      Off : constant String := "SYNAPSE_PERSONALITY";
   begin
      Synapse.Test_Brain.Use_Brain (F, Dir);
      F.Vars.Set ("HOME", Path (Dir, "home"));
      declare
         Unseeded : constant String := After_Turns (F, "s0", 25);
      begin
         Assert
           (not Has (Unseeded, "personality"), "no seed: " & Unseeded);
         Ada.Directories.Delete_Tree (Path (Dir, "home/.claude/state"));
         Synapse.Test_Brain.Seed (Dir, "Curious.");
         Synapse.Test_Brain.Show_Trait (Dir, "Jokes.");
         Synapse.Test_Brain.Show_Trait (Dir, "Argues.", Sessions => 1);
         Assert
           (Without ("s0", 25, Off) = Unseeded,
            "switched off it is the text of before");
         Assert
           (Adds (After_Turns (F, "s0", 25), Unseeded, "s0"),
            "also while the brain knows nothing: " & F.Console.Out_Text);
      end;
      Synapse.Test_Brain.Learn (Dir, "1", "deploy");
      declare
         Before : constant String := Without ("s1", 8, Off);
      begin
         Assert
           (Has (Before, "no experience yet")
            and then not Has (Before, "personality"),
            "the 8th turn when it is off: " & Before);
         Assert
           (Adds (After_Turns (F, "s1", 8), Before, "s1"),
            "the 8th turn: " & F.Console.Out_Text);
      end;
      F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE", "off");
      declare
         Before : constant String := Without ("s2", 25, Off);
      begin
         Assert
           (Adds (After_Turns (F, "s2", 25), Before, "s2"),
            "without experience, at the 25th only: " & F.Console.Out_Text);
      end;
      for I in 1 .. 25 loop
         F.Console.Clear;
         Feed (F, "{""session_id"": ""s3"", ""agent_id"": ""a""}");
         Run (Env (F), Agents.Claude);
      end loop;
      Assert
        (Has (F.Console.Out_Text, "(25 turns")
         and then not Has (F.Console.Out_Text, "personality"),
         "not in a subagent: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end With_A_Personality_It_Asks_For_A_Trait;

   --  Turns on the brain that writes the stand by itself.
   procedure Use_Deep_Brain (F : aliased in out Fixture; Dir : Scratch) is
   begin
      Synapse.Test_Brain.Use_Brain (F, Dir);
      F.Vars.Set ("HOME", Path (Dir, "home"));
      F.Vars.Set ("SYNAPSE_BRAIN_SLEEP", "deep");
   end Use_Deep_Brain;

   --  Counts a turn of the Claude session Sid, or of a subagent of it, and
   --  says whether the stand is due.
   function Stand_Due
     (F        : aliased in out Fixture;
      Dir      : Scratch;
      Sid      : String;
      Subagent : Boolean := False) return Boolean is
   begin
      Feed
        (F,
         "{""session_id"": """ & Sid & """"
         & (if Subagent then ", ""agent_id"": ""a""" else "") & "}");
      return
        Tick
          (Env (F), Path (Dir, "home"), Sid,
           Brain_Support.Session_Of
             (Env (F), Common.Event (Common.Read (Env (F), Agents.Claude)),
              Agents.Claude)).Stand_Due;
   end Stand_Due;

   procedure The_Stand_Is_Due_Every_Fifth_Turn
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Deep_Brain (F, Dir);
      for I in 1 .. 25 loop
         Assert
           (Stand_Due (F, Dir, "s1") = (I mod 5 = 0),
            "every 5th turn, also with a check-in:" & I'Image);
      end loop;
      for I in 1 .. 3 loop
         Assert (not Stand_Due (F, Dir, "s1"), "not yet");
      end loop;
      Synapse.Commands.Turn_Counts.Restart_Stand (Env (F), "s1");
      for I in 1 .. 5 loop
         Assert
           (Stand_Due (F, Dir, "s1") = (I = 5),
            "5 more turns after a stand was written:" & I'Image);
      end loop;
      F.Vars.Set ("SYNAPSE_BRAIN_STAND_TURNS", "3");
      for I in 1 .. 6 loop
         Assert
           (Stand_Due (F, Dir, "s2") = (I mod 3 = 0),
            "the number comes from the setting:" & I'Image);
      end loop;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Stand_Is_Due_Every_Fifth_Turn;

   procedure The_Stand_Is_Never_Due_Without_The_Deep_Sleep
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      procedure Never
        (Sid, Name, Value : String; Subagent : Boolean := False) is
      begin
         Use_Deep_Brain (F, Dir);
         if Name /= "" then
            F.Vars.Set (Name, Value);
         end if;
         for I in 1 .. 10 loop
            Assert
              (not Stand_Due (F, Dir, Sid, Subagent),
               Sid & " at turn" & I'Image);
         end loop;
         Assert
           (not Ada.Directories.Exists
              (Synapse.Commands.Turn_Counts.Path
                 (Path (Dir, "home"), Sid,
                  Synapse.Commands.Turn_Counts.Stand)),
            "and no count is made: " & Sid);
      end Never;
   begin
      Never ("subagent", "", "", Subagent => True);
      Never ("light", "SYNAPSE_BRAIN_SLEEP", "light");
      Never ("zero", "SYNAPSE_BRAIN_STAND_TURNS", "0");
      F.Vars.Set ("SYNAPSE_BRAIN_STAND_TURNS", "5");
      Never ("experience", "SYNAPSE_BRAIN_EXPERIENCE", "off");
      F.Vars.Set ("SYNAPSE_BRAIN_EXPERIENCE", "on");
      Never ("brain", "SYNAPSE_BRAIN", "off");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Stand_Is_Never_Due_Without_The_Deep_Sleep;

   procedure It_Starts_The_Run_For_The_Stand_And_Says_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      F    : aliased Fixture;
      Hook : Environment := Env (F);
      Ran  : constant String := Path (Dir, "ran.txt");

      --  What the fake `synapse` beside the hook was started with so far.
      function Started return String is
        (if Ada.Directories.Exists (Ran)
         then Synapse.Adapters.File_Bytes.Read (Ran, 1_000)
         else "");
   begin
      if GNAT.OS_Lib.Directory_Separator = '\' then
         Remove (Dir);
         return;
      end if;
      Use_Deep_Brain (F, Dir);
      Ada.Directories.Create_Path (Path (Dir, "bin"));
      Synapse.Adapters.File_Bytes.Write
        (Path (Dir, "bin/synapse"),
         "#!/bin/sh" & LF & "echo ""$*"" >> '" & Ran & "'" & LF);
      GNAT.OS_Lib.Set_Executable (Path (Dir, "bin/synapse"));
      Hook.Argv0 := To_Unbounded_String (Path (Dir, "bin/synapse-hook"));
      for I in 1 .. 5 loop
         Assert (Started = "", "nothing before the 5th turn");
         Feed (F, "{""session_id"": ""s1""}");
         Run (Hook, Agents.Claude);
      end loop;
      Assert
        (F.Console.Out_Text = "" and then F.Console.Err_Text = "",
         "nothing is said");
      for Attempt in 1 .. 50 loop
         exit when Started /= "";
         delay 0.1;
      end loop;
      Assert
        (Started = "brain stand --session claude:s1" & LF,
         "the run: " & Started);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end It_Starts_The_Run_For_The_Stand_And_Says_Nothing;

   procedure It_Does_Not_Ask_For_A_Stand_The_Brain_Writes
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
      Id  : Unbounded_String;

      --  The question at the 8th turn with the setting Name at Value, from a
      --  count that begins.
      function At_The_Eighth (Name, Value : String) return String is
      begin
         F.Vars.Set (Name, Value);
         if Ada.Directories.Exists (Path (Dir, "home/.claude/state")) then
            Ada.Directories.Delete_Tree (Path (Dir, "home/.claude/state"));
         end if;
         return After_Turns (F, "s1", 8);
      end At_The_Eighth;
   begin
      Use_Deep_Brain (F, Dir);
      Synapse.Test_Brain.Seed (Dir, "Curious.");
      Synapse.Test_Brain.Remember
        (Dir, "here", Id, Synapse.Brain.Experiences.Stand);
      declare
         --  Quiet up to the 24th turn, so also at the 8th.
         Text : constant String := After_Turns (F, "s1", 25);
      begin
         Assert
           (not Has (Text, "--stand")
            and then not Has (Text, "Memory of here"),
            "not the stand: " & Text);
         Assert
           (Has (Text, "\n\nKeep what happened, at most 5 more")
            and then Has (Text, "synapse brain remember --matter")
            and then
              Has (Text, "name it in the command with `--topic <name>`"),
            "what happened, in one command: " & Text);
         Assert
           (Has (Text, "synapse brain learn")
            and then Has (Text, "a note in Synapse Vault")
            and then Has (Text, "Did a trait of your own character show"),
            "and everything else: " & Text);
      end;
      declare
         Light : constant String :=
           At_The_Eighth ("SYNAPSE_BRAIN_SLEEP", "light");
      begin
         Assert
           (Has (Light, "has reached 8 turns")
            and then Has (Light, "synapse brain remember --stand")
            and then Has (Light, "Then keep what happened, at most")
            and then Has (Light, "name it in both commands with `--topic"),
            "light asks at the 8th turn as before: " & Light);
         Assert
           (Has (After_Turns (F, "s1", 17), "synapse brain remember --stand"),
            "and at the 25th");
         F.Vars.Set ("SYNAPSE_BRAIN_SLEEP", "deep");
         Assert
           (At_The_Eighth ("SYNAPSE_BRAIN_STAND_TURNS", "0") = Light,
            "and so does deep with 0 turns");
         Assert
           (Has (After_Turns (F, "s1", 17), "synapse brain remember --stand"),
            "also at the 25th");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end It_Does_Not_Ask_For_A_Stand_The_Brain_Writes;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Hooks.Stop_Nudge");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T,
         The_Nudge_Comes_On_The_Twenty_Fifth_Turn_And_Again_On_The_Fiftieth'
           Access,
         "The nudge comes on the twenty fifth turn and again on the fiftieth");
      Register_Routine
        (T, Sessions_Count_Apart_And_Without_A_Vault_The_Nudge_Says_So'Access,
         "Sessions count apart and without a vault the nudge says so");
      Register_Routine
        (T, The_Counters_Are_Files_In_The_State_Directory'Access,
         "The counters are files in the state directory");
      Register_Routine
        (T,
         A_Counter_That_Cannot_Be_Read_Starts_Again_From_Zero_And_Says_So'
           Access,
         "A counter that cannot be read starts again from zero and says so");
      Register_Routine
        (T, Nothing_Is_Counted_Without_A_Home'Access,
         "Nothing is counted without a home");
      Register_Routine
        (T, With_A_Brain_It_Asks_For_The_Kind_Of_Knowledge'Access,
         "With a brain it asks for the kind of knowledge");
      Register_Routine
        (T, The_Eighth_Turn_Asks_Once_And_Only_For_Experience'Access,
         "The eighth turn asks once and only for experience");
      Register_Routine
        (T, It_Asks_To_Carry_The_Stand_On'Access,
         "It asks to carry the stand on");
      Register_Routine
        (T, It_Names_The_Candidate_That_Waited_Longest'Access,
         "It names the candidate that waited longest");
      Register_Routine
        (T, With_A_Personality_It_Asks_For_A_Trait'Access,
         "With a personality it asks for a trait");
      Register_Routine
        (T, The_Stand_Is_Due_Every_Fifth_Turn'Access,
         "The stand is due every fifth turn");
      Register_Routine
        (T, The_Stand_Is_Never_Due_Without_The_Deep_Sleep'Access,
         "The stand is never due without the deep sleep");
      Register_Routine
        (T, It_Starts_The_Run_For_The_Stand_And_Says_Nothing'Access,
         "It starts the run for the stand and says nothing");
      Register_Routine
        (T, It_Does_Not_Ask_For_A_Stand_The_Brain_Writes'Access,
         "It does not ask for a stand the brain writes");
   end Register_Tests;

end Synapse.Hooks.Stop_Nudge.Tests;
