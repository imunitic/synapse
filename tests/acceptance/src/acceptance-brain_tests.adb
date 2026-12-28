with Ada.Calendar;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with GNAT.OS_Lib;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Core.Text_Lists;

with Acceptance.Fixtures;

package body Acceptance.Brain_Tests is

   use Acceptance.Fixtures;
   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use type Synapse.Core.JSON.Member_Array;

   package JSON renames Synapse.Core.JSON;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   type Harness is (Claude, Codex, OpenCode);

   --  The name that `--harness` and `--session` take.
   function Image (H : Harness) return String is
     (case H is
         when Claude   => "claude",
         when Codex    => "codex",
         when OpenCode => "opencode");

   type Moment is (Start, Prompt, Before_Command);

   ---------------------------------------------------------------------------
   --  Payloads
   ---------------------------------------------------------------------------

   function Text (Value : String) return JSON.Value renames JSON.Make_String;

   function Sample (File : String) return JSON.Value is
      Parsed : constant JSON.Parse_Result :=
        JSON.Parse
          (Read_File
             (Checkout & "/tests/unit/fixtures/brain/hooks/" & File
              & ".json"));
   begin
      Assert (Parsed.Ok, "the sample is JSON: " & File);
      return Parsed.Item;
   end Sample;

   --  V with the members of New_Ones, which replace those of the same key.
   function Merged
     (V : JSON.Value; New_Ones : JSON.Member_Array) return JSON.Value
   is
      Old : JSON.Member_Array (1 .. JSON.Length (V));
   begin
      for I in Old'Range loop
         Old (I) :=
           (To_Unbounded_String (JSON.Member_Key (V, I)),
            JSON.Member_At (V, I));
      end loop;
      return JSON.Make_Object (Old & New_Ones);
   end Merged;

   --  What the hook program gets from H at M: the sample payload with this
   --  Session, and the checkout of the test as its directory. The samples of
   --  OpenCode are the events its plugin gets, so for them this is what the
   --  plugin makes of one; `ci/opencode-plugin.test.cjs` checks that it does.
   function Payload
     (F : Fixture; H : Harness; M : Moment; Session, Said : String)
      return String
   is
      Common : constant JSON.Member_Array :=
        [(To_Unbounded_String ("session_id"), Text (Session)),
         (To_Unbounded_String ("cwd"), Text (Repo (F)))];
      Asked  : constant JSON.Member :=
        (To_Unbounded_String ("prompt"), Text (Said));
   begin
      if H = OpenCode then
         return
           JSON.To_String
             (JSON.Make_Object
                (Common
                 & (case M is
                       when Start          =>
                         JSON.Member'
                           (To_Unbounded_String ("source"),
                            Text ("startup")),
                       when Prompt         => Asked,
                       when Before_Command =>
                         JSON.Member'
                           (To_Unbounded_String ("tool_input"),
                            JSON.Member_Value
                              (Sample ("opencode-execute.before"),
                               "input")))));
      end if;
      return
        JSON.To_String
          (case M is
              when Start          =>
                Merged (Sample (Image (H) & "-SessionStart"), Common),
              when Prompt         =>
                Merged
                  (Sample (Image (H) & "-UserPromptSubmit"), Common & Asked),
              when Before_Command =>
                Merged (Sample (Image (H) & "-PreToolUse"), Common));
   end Payload;

   --  What the hook of H prints at M. With Names_Harness False it is called
   --  as a setup from before the brain does.
   function Hook
     (F             : Fixture;
      H             : Harness;
      M             : Moment;
      Session       : String;
      Said          : String := "";
      Names_Harness : Boolean := True) return String
   is
      R : constant Result :=
        Run_Hook_Stdin
          (F,
           Payload (F, H, M, Session, Said),
           (case M is
               when Start          => "session-start",
               when Prompt         => "prompt-context",
               when Before_Command => "before-command"),
           (if Names_Harness then "--harness" else ""),
           (if Names_Harness then Image (H) else ""));
   begin
      Assert_Exit (R, 0, Image (H) & " " & M'Image);
      return To_String (R.Output);
   end Hook;

   --  The member Key of the hook's answer, or "" when it said nothing.
   function Said_In (Output, Key : String) return String is
   begin
      if Output = "" then
         return "";
      end if;
      declare
         Parsed : constant JSON.Parse_Result := JSON.Parse (Output);
         Inner  : JSON.Value;
      begin
         Assert (Parsed.Ok, "the answer is JSON: " & Output);
         Inner := JSON.Member_Value (Parsed.Item, "hookSpecificOutput");
         return
           (if JSON.Has_Member (Inner, Key)
            then JSON.As_String (JSON.Member_Value (Inner, Key))
            else "");
      end;
   end Said_In;

   --  What the agent of H is told with a prompt.
   function Told
     (F : Fixture; H : Harness; Session, Said : String) return String is
     (Said_In (Hook (F, H, Prompt, Session, Said), "additionalContext"));

   ---------------------------------------------------------------------------
   --  The brain
   ---------------------------------------------------------------------------

   function Brain_Dir (F : Fixture) return String is
     (Work_Root (F) & "/brain");

   function Has_Base (F : Fixture) return Boolean is
     (Exists (Brain_Dir (F) & "/base.bin"));

   function Record_Text (F : Fixture) return String is
     (Read_File (Brain_Dir (F) & "/record.jsonl"));

   procedure Use_Work_Root (F : in out Fixture) is
   begin
      Set_Env (F, "SYNAPSE_WORK_DIR", Work_Root (F));
   end Use_Work_Root;

   --  A checkout whose code index is current, so that no hook starts a
   --  refresh.
   procedure Set_Up (F : in out Fixture) is
   begin
      Use_Work_Root (F);
      Make_Repo (F);
      Write_Code_Index
        (F, Work (F), Repo_Name (F), "src", "Source", "src/foo.aa");
   end Set_Up;

   --  Runs `synapse` with Stdin, and returns what it printed.
   function Synapse_Says
     (F : Fixture; Argv : Synapse.Core.Text_Lists.Vector; Stdin : String := "")
      return String
   is
      R : constant Result :=
        Run (F, Synapse_Bin, Argv, Repo (F), Stdin, Piped => True);
   begin
      Assert_Exit (R, 0, "synapse " & To_String (Argv.First_Element));
      return To_String (R.Output);
   end Synapse_Says;

   --  Learns Lesson in a session of H, and returns the fragment's id.
   function Learn
     (F : Fixture; H : Harness; Session, Cue, Lesson : String) return String is
     (Trim
        (Synapse_Says
           (F,
            Args
              ("brain", "learn", "--cue", Cue, "--session",
               Image (H) & ":" & Session),
            Lesson & LF)));

   procedure Nap (F : Fixture) is
   begin
      Assert_Equal (Synapse_Says (F, Args ("brain", "nap")), "", "a nap");
      Assert (Has_Base (F), "the nap leaves a base");
   end Nap;

   procedure Write_Note
     (F : Fixture; Id, Title : String; Project : String := "other")
   is
      Ignored : constant String :=
        Synapse_Says
          (F,
           Args ("vault-write", "research/" & Title & ".md"),
           "---" & LF & "title: """ & Title & """" & LF & "note_id: """ & Id
           & """" & LF & "project: """ & Project & """" & LF & "---" & LF & LF
           & "# " & Title & LF & LF & "What is known about it." & LF);
      pragma Unreferenced (Ignored);
   begin
      null;
   end Write_Note;

   ---------------------------------------------------------------------------
   --  Tests
   ---------------------------------------------------------------------------

   --  A lesson learned in a session of From comes up in the other two.
   procedure Check_Wakes_Elsewhere (From : Harness) is
      F      : Fixture;
      Lesson : constant String := "Look in the archive first.";
      Asked  : constant String := "Where is the kestrel manual?";

      procedure Check (Id, Moment_Name : String) is
      begin
         for H in Harness loop
            if H /= From then
               Assert_Contains
                 (Told (F, H, Image (H) & "-" & Moment_Name, Asked),
                  "- Check first (learned once): " & Lesson
                  & " [" & Id & "; episode " & Image (From)
                  & ":teacher]",
                  Image (From) & " to " & Image (H) & ", " & Moment_Name);
            end if;
         end loop;
      end Check;
   begin
      Set_Up (F);
      declare
         Id : constant String :=
           Learn (F, From, "teacher", "kestrel manual", Lesson);
      begin
         Check (Id, "before a nap");
         Assert (not Has_Base (F), "there was no nap yet");
         Nap (F);
         Check (Id, "after a nap");
      end;
      Assert_Equal
        (Told (F, From, "unrelated", "Where is the falcon manual?"), "",
         "another prompt");
   end Check_Wakes_Elsewhere;

   procedure From_Claude_Code (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Wakes_Elsewhere (Claude);
   end From_Claude_Code;

   procedure From_Codex (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Wakes_Elsewhere (Codex);
   end From_Codex;

   procedure From_OpenCode (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Wakes_Elsewhere (OpenCode);
   end From_OpenCode;

   procedure A_Ticket_Number_Gives_One_Line (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      Write_Note (F, "other-007", "WD-73 retry limit");
      Nap (F);
      for H in Harness loop
         declare
            Context : constant String :=
              Told (F, H, Image (H) & "-1", "Go on with WD-73 please.");
         begin
            Assert_Contains
              (Context, "other-007 ""WD-73 retry limit"", synapse vault-read "
               & """research/WD-73 retry limit.md""", Image (H));
            Assert
              (Ada.Strings.Fixed.Count (Context, LF & "- ") = 1,
               Image (H) & ": one line: " & Context);
         end;
      end loop;
   end A_Ticket_Number_Gives_One_Line;

   procedure A_Pin_Stops_Once_In_Each (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      declare
         --  The command of all three samples is `echo hello-ok`.
         Id      : constant String :=
           Learn (F, Claude, "teacher", "echo hello-ok", "Ask before that.");
         Ignored : constant String :=
           Synapse_Says (F, Args ("brain", "pin", Id));
         pragma Unreferenced (Ignored);
      begin
         for H in Harness loop
            declare
               Session : constant String := Image (H) & "-1";
               First   : constant String :=
                 Hook (F, H, Before_Command, Session);
            begin
               Assert_Equal
                 (Said_In (First, "permissionDecision"), "deny", Image (H));
               Assert_Contains
                 (Said_In (First, "permissionDecisionReason"),
                  "Ask before that. [" & Id, Image (H));
               Assert_Equal
                 (Hook (F, H, Before_Command, Session), "",
                  Image (H) & ", the same command again");
            end;
         end loop;
      end;
   end A_Pin_Stops_Once_In_Each;

   --  Claude Code keeps an intention. Every harness is shown it at its start
   --  and then stopped once before its command.
   procedure An_Intention_Stops_Once_In_Each (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F    : Fixture;
      What : constant String := "Check the wrappers first.";
   begin
      Set_Up (F);
      declare
         --  The command of all three samples is `echo hello-ok`.
         Id : constant String :=
           Trim
             (Synapse_Says
                (F,
                 Args
                   ("brain", "remember", "--open", "--matter", "wrappers",
                    "--before", "echo hello-ok", "--session",
                    "claude:teacher"),
                 What & LF));
      begin
         for H in Harness loop
            declare
               Session : constant String := Image (H) & "-1";
            begin
               Assert_Contains
                 (Said_In
                    (Hook (F, H, Start, Session), "additionalContext"),
                  What & " (before echo hello-ok) [" & Id,
                  Image (H) & ", at the start");
               declare
                  First : constant String :=
                    Hook (F, H, Before_Command, Session);
               begin
                  Assert_Equal
                    (Said_In (First, "permissionDecision"), "deny",
                     Image (H));
                  Assert_Contains
                    (Said_In (First, "permissionDecisionReason"),
                     What & " (before echo hello-ok) [" & Id, Image (H));
               end;
               Assert_Equal
                 (Hook (F, H, Before_Command, Session), "",
                  Image (H) & ", the same command again");
            end;
         end loop;
      end;
   end An_Intention_Stops_Once_In_Each;

   procedure A_New_Note_Wakes_After_A_Nap (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F     : Fixture;
      Asked : constant String := "Is retry_budget set anywhere?";
   begin
      Set_Up (F);
      Nap (F);
      --  A title wakes only in the project of its note: the first is of this
      --  checkout, the second is not.
      Write_Note (F, "repo-008", "The retry_budget setting", "repo");
      Write_Note (F, "other-008", "The backoff_factor setting");
      Assert_Contains
        (Record_Text (F), "The retry_budget setting.md",
         "the write told the brain");
      for H in Harness loop
         Assert_Equal
           (Told (F, H, Image (H) & "-1", Asked), "",
            Image (H) & " before the nap");
      end loop;
      Nap (F);
      for H in Harness loop
         Assert_Contains
           (Told (F, H, Image (H) & "-1", Asked),
            "repo-008 ""The retry_budget setting""",
            Image (H) & " after the nap");
         Assert_Equal
           (Told (F, H, Image (H) & "-1", "Is backoff_factor set anywhere?"),
            "", Image (H) & ", a note of another project");
      end loop;
   end A_New_Note_Wakes_After_A_Nap;

   --  Claude Code remembers where the work stands and one matter. The other
   --  two get the first at their start and the second with a prompt.
   procedure The_Stand_Goes_To_The_Others (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F      : Fixture;
      Asked  : constant String := "What about the kestrel export?";
      Stands : constant String := "The export is half done, tests come next.";
      Reason : constant String := "It has its own file, the old one is full.";

      --  Remembers Text in the session of Claude Code, and returns its id.
      function Remember
        (Argv : Synapse.Core.Text_Lists.Vector; Text : String)
         return String is
        (Trim (Synapse_Says (F, Argv, Text & LF)));

      function At_Start (H : Harness; Session : String) return String is
        (Said_In (Hook (F, H, Start, Session), "additionalContext"));
   begin
      Set_Up (F);
      Nap (F);
      declare
         Stand_Id  : constant String :=
           Remember
             (Args
                ("brain", "remember", "--stand", "--session",
                 "claude:teacher"),
              Stands);
         Matter_Id : constant String :=
           Remember
             (Args
                ("brain", "remember", "--matter", "kestrel export",
                 "--session", "claude:teacher"),
              Reason);
      begin
         for H in Codex .. OpenCode loop
            declare
               Session : constant String := Image (H) & "-1";
               First   : constant String := At_Start (H, Session);
            begin
               Assert_Contains
                 (First, " stood on ", Image (H));
               Assert_Contains
                 (First,
                  Stands & " [" & Stand_Id & "; episode claude:teacher]",
                  Image (H) & ", the stand");
               Assert_Lacks
                 (First, Reason, Image (H) & ", the matter at the start");
               Assert_Contains
                 (Told (F, H, Session, Asked),
                  "kestrel export: " & Reason & " [" & Matter_Id
                  & "; episode claude:teacher]",
                  Image (H) & ", the matter");
               Assert_Equal
                 (Told (F, H, Session, Asked), "",
                  Image (H) & ", the same prompt again");
            end;
         end loop;

         Assert_Equal
           (Synapse_Says (F, Args ("brain", "forget", Stand_Id))
            & Synapse_Says (F, Args ("brain", "forget", Matter_Id)),
            "", "forget");
      end;
      for H in Codex .. OpenCode loop
         declare
            Session : constant String := Image (H) & "-2";
         begin
            Assert_Lacks
              (At_Start (H, Session), Stands, Image (H) & ", forgotten");
            Assert_Equal
              (Told (F, H, Session, Asked), "",
               Image (H) & ", the forgotten matter");
         end;
      end loop;
   end The_Stand_Goes_To_The_Others;

   --  Nothing here sets SYNAPSE_BRAIN_SLEEP, so the light sleep is on by
   --  default.
   procedure A_Light_Sleep_Joins_Two_Lessons (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;

      --  How many fragments `synapse brain list` has.
      function Listed return Natural is
        (Ada.Strings.Fixed.Count
           (Synapse_Says (F, Args ("brain", "list")), LF & "  f-"));
   begin
      Set_Up (F);
      declare
         First  : constant String :=
           Learn
             (F, Claude, "one", "kestrel manual",
              "Look in the archive first.");
         Second : constant String :=
           Learn
             (F, Codex, "two", "falcon handbook",
              "look in the Archive first, please.");
      begin
         Nap (F);
         Assert (Listed = 2, "two fragments before the sleep");
         Assert_Equal
           (Synapse_Says (F, Args ("brain", "sleep")), "", "a light sleep");
         Assert (Listed = 1, "one fragment after it");
         declare
            --  Which one stays depends on the second each was made in.
            List   : constant String :=
              Synapse_Says (F, Args ("brain", "list"));
            Stays  : constant String :=
              (if Contains (List, First) then First else Second);
            Goes   : constant String :=
              (if Stays = First then Second else First);
            Report : constant String :=
              Synapse_Says (F, Args ("brain", "report"));
         begin
            Assert_Contains (List, Stays, "the one that stays");
            Assert_Contains
              (Told (F, Claude, "three", "Where is the kestrel manual?"),
               Stays, "the cue of the first");
            Assert_Contains
              (Told (F, Codex, "four", "Where is the falcon handbook?"),
               Stays, "the cue of the second");
            Assert_Contains (Report, "# Light sleep of ", "the report");
            Assert_Contains
              (Report, "## Joined" & LF & LF & "- """, "the section");
            Assert_Contains (Report, "(" & Goes & ", ", "what went");
            Assert_Contains
              (Report, " says the same as """, "what was done");
            Assert_Contains (Report, "(" & Stays & ", ", "what stayed");
         end;
      end;
   end A_Light_Sleep_Joins_Two_Lessons;

   procedure Switched_Off_It_Is_As_Before (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F     : Fixture;
      Asked : constant String := "Where is the kestrel manual?";

      --  Compares both hooks of every harness with a setup from before the
      --  brain.
      procedure Check (What : String) is
      begin
         for H in Harness loop
            declare
               Session : constant String := Image (H) & "-1";
               Today   : constant String :=
                 Hook (F, H, Start, Session, Names_Harness => False);
            begin
               Assert_Contains (Today, "The folders of this vault.", "today");
               Assert_Equal
                 (Hook (F, H, Start, Session), Today,
                  What & ", session start, " & Image (H));
               Assert_Equal
                 (Hook (F, H, Prompt, Session, Asked), "",
                  What & ", prompt, " & Image (H));
            end;
         end loop;
      end Check;
   begin
      --  No repository here: the start of a session would refresh its index.
      Use_Work_Root (F);
      Set_Env (F, "SYNAPSE_CONTENT_ROOT", Checkout & "/packages/synapse");
      Write_File
        (Vault (F) & "/Index.md",
         "# Index" & LF & LF & "The folders of this vault." & LF);

      Set_Env (F, "SYNAPSE_BRAIN", "off");
      Check ("no brain");
      Write_Note (F, "other-009", "A plain note");
      Assert (not Exists (Brain_Dir (F)), "nothing is written");

      --  The same beside a brain that would have something to say.
      Unset_Env (F, "SYNAPSE_BRAIN");
      declare
         Ignored : constant String :=
           Learn (F, Claude, "teacher", "kestrel manual", "In the archive.");
         pragma Unreferenced (Ignored);
         Before  : constant String := Record_Text (F);
      begin
         Set_Env (F, "SYNAPSE_BRAIN", "off");
         Check ("a brain switched off");
         Assert_Equal (Record_Text (F), Before, "the record");
         Assert (not Has_Base (F), "no nap was started");
      end;
      Unset_Env (F, "SYNAPSE_BRAIN");
      Assert_Contains
        (Told (F, Codex, "codex-1", Asked), "In the archive.",
         "switched on again");
   end Switched_Off_It_Is_As_Before;

   procedure The_Log_Is_Followed (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Set_Up (F);
      declare
         use type Ada.Calendar.Time;
         use type GNAT.OS_Lib.Process_Id;

         Id     : constant String :=
           Learn (F, Claude, "teacher", "kestrel manual", "In the archive.");
         Output : constant String := Root (F) & "/log.txt";
         Argv   : GNAT.OS_Lib.Argument_List :=
           [new String'("brain"), new String'("log"),
            new String'("--follow"), new String'("--format"),
            new String'("json")];
         Child  : constant GNAT.OS_Lib.Process_Id :=
           GNAT.OS_Lib.Non_Blocking_Spawn (Synapse_Bin, Argv, Output);

         --  Waits until the log has a line with Event about Id.
         procedure Await_Event (Event : String) is
            Limit : constant Ada.Calendar.Time := Ada.Calendar.Clock + 10.0;

            function Is_There return Boolean is
              (Exists (Output)
               and then
                 (for some Line of Lines (Read_File (Output)) =>
                    Contains
                      (To_String (Line), """event"":""" & Event & """")
                    and then
                      Contains (To_String (Line), """id"":""" & Id & """")));
         begin
            while not Is_There loop
               Assert
                 (Ada.Calendar.Clock < Limit,
                  "no " & Event & " in the log: "
                  & (if Exists (Output) then Read_File (Output) else ""));
               delay 0.1;
            end loop;
         end Await_Event;
      begin
         for A of Argv loop
            GNAT.OS_Lib.Free (A);
         end loop;
         Assert (Child /= GNAT.OS_Lib.Invalid_Pid, "the log was started");
         begin
            --  Then it has read the record, and what comes next is new.
            Await_Event ("learned");
            Assert_Contains
              (Told (F, Codex, "codex-1", "Where is the kestrel manual?"),
               Id, "the hook brings it up");
            Await_Event ("came_up");
         exception
            when others =>
               GNAT.OS_Lib.Kill (Child);
               raise;
         end;
         GNAT.OS_Lib.Kill (Child);
      end;
   end The_Log_Is_Followed;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Acceptance: brain");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, From_Claude_Code'Access,
         "a lesson from Claude Code wakes in Codex and OpenCode");
      Register_Routine
        (T, From_Codex'Access,
         "a lesson from Codex wakes in Claude Code and OpenCode");
      Register_Routine
        (T, From_OpenCode'Access,
         "a lesson from OpenCode wakes in Claude Code and Codex");
      Register_Routine
        (T, A_Ticket_Number_Gives_One_Line'Access,
         "a ticket number in a prompt gives one line with the note");
      Register_Routine
        (T, A_Pin_Stops_Once_In_Each'Access,
         "a pinned fragment stops a command once in each harness");
      Register_Routine
        (T, An_Intention_Stops_Once_In_Each'Access,
         "an intention shows and stops its command once in each harness");
      Register_Routine
        (T, A_New_Note_Wakes_After_A_Nap'Access,
         "a note written with vault-write wakes after a nap");
      Register_Routine
        (T, The_Stand_Goes_To_The_Others'Access,
         "where the work stands goes from one harness to the next");
      Register_Routine
        (T, A_Light_Sleep_Joins_Two_Lessons'Access,
         "a light sleep joins two lessons and says so");
      Register_Routine
        (T, Switched_Off_It_Is_As_Before'Access,
         "SYNAPSE_BRAIN=off leaves the hooks as they were and writes nothing");
      Register_Routine
        (T, The_Log_Is_Followed'Access,
         "a log that is followed prints what a hook brings up");
   end Register_Tests;

end Acceptance.Brain_Tests;
