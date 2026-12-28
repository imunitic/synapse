with AUnit.Assertions;

with Ada.Strings.Fixed;

package body Synapse.Brain.Entries.Tests is

   use AUnit.Assertions;
   use type Maybe_Item;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   function Holds (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   function A_Trigger return Fragments.Trigger is
      Result : Fragments.Trigger :=
        (Id      => +"t-00000001",
         Any     => False,
         State   => Before_Irreversible,
         Origin  => +"codex",
         others  => <>);
   begin
      Result.Terms.Append (+"git push");
      Result.Terms.Append (+"main");
      return Result;
   end A_Trigger;

   function A_Fragment return Fragments.Fragment is
      Any_Time : Fragments.Trigger;
      Result   : Fragments.Fragment :=
        (Id      => +"f-00000001",
         Text    => +("Say ""no""." & Character'Val (10) & "Then ask."),
         Topic   => +"wd",
         Source  => +"notes/Basic auth.md",
         Title   => +"Pushing",
         Tested  => +"2026-12-23",
         Version => +"2.1",
         Foreign => True,
         Guess   => True,
         others  => <>);
   begin
      Any_Time.Id := +"t-00000002";
      Any_Time.Terms.Append (+"push");
      Result.Triggers.Append (A_Trigger);
      Result.Triggers.Append (Any_Time);
      return Result;
   end A_Fragment;

   --  An entry with every member that its kind uses.
   function Sample (Kind : Entry_Kind) return Item is
      Result : Item (Kind);
   begin
      Result.At_Time := +"2026-12-23T13:00:00+01:00";
      Result.Origin  := +"claude";
      Result.Episode := +"s-1";
      Result.Topic   := +"wd";
      case Kind is
         when Episode_Began =>
            Result.Cleared    := True;
            Result.Trace := +"/tmp/s-1.jsonl";

         when Fired =>
            Result.Target     := +"f-00000001";
            Result.Trigger_Id := +"t-00000001";
            Result.There      := ["--force", "main"];

         when Stopped =>
            Result.Target := +"f-00000001";
            Result.There  := ["main"];

         when Used =>
            Result.Target   := +"f-00000001";
            Result.Found_By := +"how to push";

         when Unpinned | Condensed =>
            Result.Target := +"f-00000001";

         when Pinned =>
            Result.Target   := +"f-00000001";
            Result.Severity := Ask;

         when Remembered | Stand_Written =>
            Result.Target := +"e-00000001";

         when Intention_Made | Intention_Dropped | Intention_Missed =>
            Result.Target := +"i-00000001";

         when Intention_Done =>
            Result.Target := +"i-00000001";
            Result.Other  := +"e-00000001";

         when Searched | Gap =>
            Result.Query := +"how to push";

         when Note_Changed | Retired | Contradiction | Joined | Linked
            | Unlinked | Compared | Forgotten =>
            Result.Target := +"notes/Basic a.md";
            Result.Other  := +"notes/b.md";

         when Fragment_Made | Taken_In =>
            Result.Made := A_Fragment;

         when Trigger_Set =>
            Result.Target      := +"f-00000001";
            Result.New_Trigger := A_Trigger;

         when Trigger_Dropped =>
            Result.Target     := +"f-00000001";
            Result.Trigger_Id := +"t-00000001";

         when Replayed =>
            Result.Count := 12;
            Result.Corrections := [3, 9];

         when Stand_Read =>
            Result.Count := 12;

         when Slept =>
            Result.Text := +"reports/2026-12-23.md";

         when Asked =>
            Result.Cost := 1_200;
      end case;
      return Result;
   end Sample;

   procedure Every_Kind_There_And_Back (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      for Kind in Entry_Kind loop
         declare
            Line : constant String     := To_Line (Sample (Kind));
            Back : constant Maybe_Item := From_Line (Line);
         begin
            Assert (Back.Found, "is read: " & Line);
            Assert (Back.Value = Sample (Kind), "is the same: " & Line);
            Assert
              (not Holds (Line, [1 => Character'Val (10)]),
               "is one line: " & Line);
         end;
      end loop;
   end Every_Kind_There_And_Back;

   procedure The_Members_Of_A_Line (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Line : constant String := To_Line (Sample (Fired));
   begin
      Assert
        (Line
         = "{""kind"":""fired"",""at"":""2026-12-23T13:00:00+01:00"","
           & """origin"":""claude"",""episode"":""s-1"",""topic"":""wd"","
           & """target"":""f-00000001"",""trigger_id"":""t-00000001"","
           & """there"":[""--force"",""main""]}",
         "got: " & Line);
      Assert
        (From_Line ("{""kind"":""gap"",""later"":[1]}").Found,
         "an unknown member is ignored");
   end The_Members_Of_A_Line;

   procedure What_Was_There_And_What_Found_It (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Shown  : Item (Fired);
      Opened : Item (Used);
   begin
      Shown.Target := +"f-1";
      Assert
        (To_Line (Shown) = "{""kind"":""fired"",""target"":""f-1""}",
         "no words are left out: " & To_Line (Shown));
      Assert
        (From_Line ("{""kind"":""fired"",""target"":""f-1""}")
         = (Found => True, Value => Shown),
         "an old line of a firing");
      Assert
        (From_Line ("{""kind"":""fired"",""target"":""f-1"",""there"":[]}")
         = (Found => True, Value => Shown),
         "an empty list");
      Opened.Target := +"f-1";
      Assert
        (To_Line (Opened) = "{""kind"":""used"",""target"":""f-1""}",
         "no search is left out: " & To_Line (Opened));
      Assert
        (From_Line ("{""kind"":""used"",""target"":""f-1""}")
         = (Found => True, Value => Opened),
         "an old line of a use");
      Opened.Found_By := +"how to push";
      Assert
        (To_Line (Opened)
         = "{""kind"":""used"",""target"":""f-1"","
           & """found_by"":""how to push""}",
         "a search: " & To_Line (Opened));
   end What_Was_There_And_What_Found_It;

   procedure The_Severity_Of_A_Pin (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Pin : Item (Pinned);
   begin
      Pin.Target := +"f-1";
      Assert
        (To_Line (Pin) = "{""kind"":""pinned"",""target"":""f-1""}",
         "a warning is left out: " & To_Line (Pin));
      Assert
        (From_Line (To_Line (Pin)) = (Found => True, Value => Pin),
         "a warning and back");
      Assert
        (From_Line
           ("{""kind"":""pinned"",""target"":""f-1"",""severity"":""warn""}")
         = (Found => True, Value => Pin),
         "a warning that is written out");
      Pin.Severity := Ask;
      Assert
        (To_Line (Pin)
         = "{""kind"":""pinned"",""target"":""f-1"",""severity"":""ask""}",
         "asking: " & To_Line (Pin));
      Assert
        (From_Line (To_Line (Pin)) = (Found => True, Value => Pin),
         "asking and back");
   end The_Severity_Of_A_Pin;

   procedure A_Member_Of_Another_Kind (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Used : Item (Entries.Used);
   begin
      Used.Target := +"f-00000001";
      Assert
        (From_Line
           ("{""kind"":""used"",""target"":""f-00000001"",""other"":""b"","
            & """query"":""how"",""count"":3}")
         = (Found => True, Value => Used),
         "is ignored");
      Assert
        (From_Line
           ("{""kind"":""used"",""target"":""f-00000001"",""count"":-1,"
            & """cleared"":""yes"",""fragment"":7}")
         = (Found => True, Value => Used),
         "is ignored with a value it cannot have");
   end A_Member_Of_Another_Kind;

   procedure A_Line_That_Is_No_Entry (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check (Line : String) is
      begin
         Assert (not From_Line (Line).Found, "is no entry: " & Line);
      end Check;
   begin
      Check ("");
      Check ("{""kind"":""used"",""tar");
      Check ("[1]");
      Check ("{}");
      Check ("{""kind"":""dreamt""}");
      Check ("{""kind"":7}");
      Check ("{""kind"":""used"",""target"":7}");
      Check ("{""kind"":""fired"",""there"":""main""}");
      Check ("{""kind"":""fired"",""there"":[""main"",1]}");
      Check ("{""kind"":""stopped"",""there"":{}}");
      Check ("{""kind"":""used"",""found_by"":[""how""]}");
      Check ("{""kind"":""pinned"",""target"":""f-1"",""severity"":""no""}");
      Check ("{""kind"":""pinned"",""target"":""f-1"",""severity"":""""}");
      Check ("{""kind"":""pinned"",""target"":""f-1"",""severity"":1}");
      Check ("{""kind"":""episode_began"",""cleared"":""yes""}");
      Check ("{""kind"":""replayed"",""count"":-1}");
      Check ("{""kind"":""replayed"",""count"":99999999999}");
      Check ("{""kind"":""fragment_made""}");
      Check ("{""kind"":""fragment_made"",""fragment"":{""triggers"":[1]}}");
      Check ("{""kind"":""trigger_set"",""trigger"":{""terms"":[1]}}");
      Check
        ("{""kind"":""trigger_set"",""trigger"":"
         & "{""terms"":[],""state"":""asleep""}}");
   end A_Line_That_Is_No_Entry;

   procedure Secrets_Are_Taken_Out (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Search : Item (Gap) := Sample (Gap);
      Found  : Item (Used) := Sample (Used);
      Slept  : Item (Entries.Slept) := Sample (Entries.Slept);
      Made   : Item (Fragment_Made) := Sample (Fragment_Made);
   begin
      Search.Query := +"why does password=made-up fail";
      Assert
        (From_Line (To_Line (Search)).Value.Query
         = "why does password=[secret] fail",
         "in a query");
      Found.Found_By := +"why does password=made-up fail";
      Assert
        (From_Line (To_Line (Found)).Value.Found_By
         = "why does password=[secret] fail",
         "in a search that found something");
      Slept.Text := +"token=made-up";
      Assert (not Holds (To_Line (Slept), "made-up"), "in a text");
      Made.Made.Text    := +"use ghp_made0up";
      Made.Made.Title   := +"token: made0up";
      Made.Made.Version := +"sk-made0up";
      Made.Made.Triggers (1).Terms.Append (+"glpat-made0up");
      Assert (not Holds (To_Line (Made), "made0up"), "in a fragment");
      Assert
        (From_Line (To_Line (Made)).Value.Made.Source = "notes/Basic auth.md",
         "a locator stays as it is");
   end Secrets_Are_Taken_Out;

   procedure Bytes_That_Are_Not_UTF_8 (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Search : Item (Searched) := Sample (Searched);
   begin
      Search.Query := +("caf" & Character'Val (16#E9#) & " here");
      Assert
        (From_Line (To_Line (Search)).Value.Query
         = "caf" & Character'Val (16#EF#) & Character'Val (16#BF#)
           & Character'Val (16#BD#) & " here",
         "become U+FFFD");
   end Bytes_That_Are_Not_UTF_8;

   procedure An_Intention_That_Is_Gone (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Done : Item (Intention_Done);
   begin
      Done.Target := +"i-1";
      Assert
        (To_Line (Done) = "{""kind"":""intention_done"",""target"":""i-1""}",
         "one that left no experience: " & To_Line (Done));
      Done.Other := +"e-1";
      Assert
        (To_Line (Done)
         = "{""kind"":""intention_done"",""target"":""i-1"","
           & """other"":""e-1""}",
         "one that did: " & To_Line (Done));
      Assert
        (From_Line (To_Line (Done)) = (Found => True, Value => Done),
         "and back");
   end An_Intention_That_Is_Gone;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Entries");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Every_Kind_There_And_Back'Access, "Every kind there and back");
      Register_Routine
        (T, The_Members_Of_A_Line'Access, "The members of a line");
      Register_Routine
        (T, What_Was_There_And_What_Found_It'Access,
         "What was there and what found it");
      Register_Routine
        (T, The_Severity_Of_A_Pin'Access, "The severity of a pin");
      Register_Routine
        (T, A_Member_Of_Another_Kind'Access, "A member of another kind");
      Register_Routine
        (T, A_Line_That_Is_No_Entry'Access, "A line that is no entry");
      Register_Routine
        (T, Secrets_Are_Taken_Out'Access, "Secrets are taken out");
      Register_Routine
        (T, Bytes_That_Are_Not_UTF_8'Access, "Bytes that are not UTF 8");
      Register_Routine
        (T, An_Intention_That_Is_Gone'Access, "An intention that is gone");
   end Register_Tests;

end Synapse.Brain.Entries.Tests;
