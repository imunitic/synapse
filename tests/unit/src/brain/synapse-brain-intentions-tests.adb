with Ada.Directories;
with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Base;
with Synapse.Brain.Entries;
with Synapse.Brain.Layers;
with Synapse.Brain.Memory_Source;
with Synapse.Brain.Record_File;
with Synapse.Brain.Store;
with Synapse.Core.Text_Lists;
with Synapse.Test_Scratch;

package body Synapse.Brain.Intentions.Tests is

   use AUnit.Assertions;
   use Synapse.Test_Scratch;
   use type Store.State;
   use type Store.Nap_Result;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   Usual : constant Adapters.Brain_Settings.Settings := (others => <>);

   Monday  : constant String := "2026-01-05T10:00:00Z";
   Tuesday : constant String := "2026-01-06T10:00:00Z";

   function Made
     (Matter : String;
      Topic  : String := "widget";
      At_Time : String := Monday;
      First, Last, Command : String := "") return Intention
   is
      T : Fragments.Trigger;
   begin
      return Result : Intention do
         T.Terms.Append (+Matter);
         Result.What.Title := +Matter;
         Result.What.Text := +("do " & Matter);
         Result.What.Topic := +Topic;
         Result.What.Source := +"episode claude:s1";
         Result.What.Triggers.Append (T);
         Result.Made := +At_Time;
         Result.When_Due := (+First, +Last, +Command);
      end return;
   end Made;

   procedure Put
     (Items   : in out Intention_Vectors.Vector;
      New_One : Intention;
      Id      : out Unbounded_String;
      Settings : Adapters.Brain_Settings.Settings := Usual)
   is
      Why : Unbounded_String;
   begin
      Remember (Items, New_One, Settings, Id, Why);
      Assert (Why = "", "kept: " & To_String (Why));
   end Put;

   procedure A_Line_Is_Read_As_It_Was_Written (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Items : Intention_Vectors.Vector;
      Id    : Unbounded_String;
      N     : Intention :=
        Made ("release notes", First => "2026-02-01", Last => "2026-02-03",
              Command => "gh release");
   begin
      N.What.Is_Private := True;
      Put (Items, N, Id);
      declare
         Read : constant Maybe_Intention :=
           From_Line (To_Line (Items (1)));
      begin
         Assert (Read.Found, "it is one");
         Assert (Read.Value = Items (1), "with all it had");
      end;
      Assert (Length (Id) = 10 and then Slice (Id, 1, 2) = "i-", "the id");
      Assert (not From_Line ("{}").Found, "nothing without a fragment");
      Assert (not From_Line ("half a li").Found, "nor from a broken line");
   end A_Line_Is_Read_As_It_Was_Written;

   procedure A_Line_Holds_No_Secret (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      N : constant Intention :=
        Made ("password=hunter2", Command => "deploy token=hunter2");
      Line : constant String := To_Line (N);
   begin
      Assert
        (Ada.Strings.Fixed.Index (Line, "hunter2") = 0,
         "in no member: " & Line);
   end A_Line_Holds_No_Secret;

   procedure A_Later_One_Replaces (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Items          : Intention_Vectors.Vector;
      First, Second  : Unbounded_String;
      Old            : Intention := Made ("the release");
      New_One        : Intention :=
        Made ("The Release", At_Time => Tuesday, Command => "gh release");
   begin
      Old.What.Is_Private := True;
      Put (Items, Old, First);
      New_One.What.Text := +"tag it";
      Put (Items, New_One, Second);
      Assert (Natural (Items.Length) = 1 and then First = Second, "one, same");
      Assert (Items (1).What.Text = "tag it", "the new text");
      Assert (Items (1).Made = Tuesday, "the new day");
      Assert (Items (1).When_Due.Command = "gh release", "the new trigger");
      Assert (Items (1).What.Is_Private, "private stays private");
      Put (Items, Old, Second);
      Assert (Items (1).What.Text = "tag it", "an older one changes nothing");
      Put (Items, Made ("the release", Topic => "widget2"), Second);
      Put (Items, Made ("the release", Topic => ""), Second);
      Assert (Natural (Items.Length) = 3, "other topics have their own");
   end A_Later_One_Replaces;

   procedure A_Text_That_Cannot_Be_Kept (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Items   : Intention_Vectors.Vector;
      Id, Why : Unbounded_String;
      N       : Intention := Made ("long");
   begin
      N.What.Text := To_Unbounded_String (String'(1 .. 601 => 'x'));
      Remember (Items, N, Usual, Id, Why);
      Assert (Why /= "" and then Id = "" and then Items.Is_Empty, "too long");
   end A_Text_That_Cannot_Be_Kept;

   procedure A_Topic_Holds_So_Many (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Two     : constant Adapters.Brain_Settings.Settings :=
        (Intention_Size => 2, others => <>);
      Items   : Intention_Vectors.Vector;
      Id, Why : Unbounded_String;
   begin
      Assert (Usual.Intention_Size = 10, "10 by itself");
      Put (Items, Made ("one"), Id, Two);
      Put (Items, Made ("two", Last => "2026-01-05"), Id, Two);
      Remember (Items, Made ("three"), Two, Id, Why);
      Assert
        (To_String (Why) =
         "there are 2 open intentions about widget already, so close or drop"
         & " one of them first: one; two",
         To_String (Why));
      Assert (Id = "" and then Natural (Items.Length) = 2, "not kept");
      Put (Items, Made ("one"), Id, Two);
      Put (Items, Made ("three", Topic => "gadget"), Id, Two);
      --  Two is missed on Tuesday and takes no place.
      Put (Items, Made ("three", At_Time => Tuesday), Id, Two);
      Remember (Items, Made ("two", At_Time => Tuesday), Two, Id, Why);
      Assert (Why /= "", "a missed one made anew needs a place");
      Put (Items, Made ("four", Topic => ""), Id, Two);
      Put (Items, Made ("five", Topic => ""), Id, Two);
      Remember (Items, Made ("six", Topic => ""), Two, Id, Why);
      Assert
        (Ada.Strings.Fixed.Index (To_String (Why), "without a topic") > 0,
         "those without a topic count together: " & To_String (Why));
   end A_Topic_Holds_So_Many;

   procedure Due_And_Missed_By_The_Day (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Both : constant Intention :=
        Made ("a", First => "2026-02-01", Last => "2026-02-03");
      Open_Ended : constant Intention := Made ("b", Command => "git merge");
   begin
      Assert (not Is_Due (Both, "2026-01-31"), "before the first day");
      Assert (Is_Due (Both, "2026-02-01"), "on the first day");
      Assert (Is_Due (Both, "2026-02-03"), "on the last day");
      Assert (not Is_Missed (Both, "2026-02-03"), "not missed on it");
      Assert (not Is_Due (Both, "2026-02-04"), "not after it");
      Assert (Is_Missed (Both, "2026-02-04"), "missed after it");
      Assert (Is_Due (Open_Ended, "2000-01-01"), "a command sets no day");
      Assert (not Is_Missed (Open_Ended, "2999-01-01"), "never missed");
   end Due_And_Missed_By_The_Day;

   procedure The_File_Outlasts_A_Nap (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Root : constant String := Path (Dir);
      Off  : constant Adapters.Brain_Settings.Settings :=
        (Experience => False, others => <>);
      Id, Gone, Why : Unbounded_String;
      From : Memory_Source.Memory_Source;
   begin
      Store.Remember_Intention
        (Root, Made ("old", Last => "2026-01-05"), Off, Id, Why);
      Assert (Why = "", To_String (Why));
      Store.Remember_Intention (Root, Made ("other"), Off, Gone, Why);
      declare
         Opened : constant Store.Opened := Store.Open (Root, Off);
      begin
         Assert (Opened.State = Store.Ready, "a brain");
         Assert
           (Natural (Opened.Base.Intentions.Length) = 2,
            "given with experiences off");
         Assert
           (Base.Has (Opened.Base, Layers.Intentions, To_String (Id)),
            "in their layer");
         Assert
           (not Base.Holders (Opened.Base, "old").Is_Empty, "with its words");
      end;
      Store.Forget_Intention
        (Root, To_String (Gone), Tuesday, Entries.Intention_Dropped, Why);
      Assert (Why = "", "forgotten: " & To_String (Why));
      Assert
        (Ada.Strings.Fixed.Index
           (Adapters.File_Bytes.Read
              (Store.Intention_Path (Root), 10_000),
            "other") = 0,
         "gone from the file");
      Store.Forget_Intention
        (Root, To_String (Gone), Tuesday, Entries.Intention_Dropped, Why);
      Assert
        (To_String (Why) = "there is no intention " & To_String (Gone),
         To_String (Why));
      declare
         Before : constant String :=
           Adapters.File_Bytes.Read (Store.Intention_Path (Root), 10_000);
      begin
         Assert
           (Store.Run_Nap
              (Root, From, "2027-01-01T10:00:00Z", False,
               Core.Text_Lists.Sets.Empty_Set, Usual) = Store.Done,
            "a nap");
         Assert
           (Adapters.File_Bytes.Read (Store.Intention_Path (Root), 10_000)
            = Before,
            "which neither deletes nor ages one, also a missed one");
         Assert
           (Store.Open (Root, Usual).Base.Intentions.Contains
              (To_String (Id)),
            "and it is given with the base too");
      end;
      Assert
        (not Ada.Directories.Exists (Store.Intention_Lock (Root)),
         "the lock is given back");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_File_Outlasts_A_Nap;

   procedure What_Happens_Is_Recorded (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use all type Entries.Entry_Kind;
      Dir          : constant Scratch := Make;
      Root         : constant String := Path (Dir);
      A, B, C, Why : Unbounded_String;
      Items        : Entries.Entry_Vectors.Vector;
      Next         : Natural;

      procedure Check
        (Place : Positive; Kind : Entries.Entry_Kind; Id : Unbounded_String;
         At_Time : String)
      is
         E : constant Entries.Item := Items (Place);
      begin
         Assert (E.Kind = Kind, "kind of" & Place'Image & ": " & E.Kind'Image);
         Assert (E.At_Time = At_Time, "its time");
         Assert (E.Topic = "widget", "the topic of the intention");
         Assert (E.Target = Id, "its id");
      end Check;
   begin
      Store.Remember_Intention (Root, Made ("alpha"), Usual, A, Why);
      Store.Remember_Intention (Root, Made ("beta"), Usual, B, Why);
      Store.Remember_Intention (Root, Made ("gamma"), Usual, C, Why);
      Store.Forget_Intention
        (Root, To_String (A), Tuesday, Entries.Intention_Done, Why, "e-1");
      Assert (Why = "", To_String (Why));
      Store.Forget_Intention
        (Root, To_String (B), Tuesday, Entries.Intention_Dropped, Why);
      Store.Forget_Intention
        (Root, To_String (C), Tuesday, Entries.Intention_Missed, Why);
      Store.Forget_Intention
        (Root, To_String (C), Tuesday, Entries.Intention_Missed, Why);
      Record_File.Read_From (Store.Record_Path (Root), 0, Items, Next);
      Assert
        (Natural (Items.Length) = 6,
         "one for each, none for what was not there:" & Items.Length'Image);
      Check (1, Intention_Made, A, Monday);
      Assert
        (Items (1).Origin = "claude" and then Items (1).Episode = "s1",
         "the session that made it");
      Check (4, Intention_Done, A, Tuesday);
      Assert (Items (4).Other = "e-1", "the experience it left");
      Check (5, Intention_Dropped, B, Tuesday);
      Check (6, Intention_Missed, C, Tuesday);
      Assert
        (Ada.Strings.Fixed.Index
           (Adapters.File_Bytes.Read (Store.Record_Path (Root), 10_000),
            "do alpha") = 0,
         "never the text");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end What_Happens_Is_Recorded;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Intentions");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Line_Is_Read_As_It_Was_Written'Access,
         "A line is read as it was written");
      Register_Routine
        (T, A_Line_Holds_No_Secret'Access, "A line holds no secret");
      Register_Routine
        (T, A_Later_One_Replaces'Access,
         "A later one on the same matter replaces");
      Register_Routine
        (T, A_Text_That_Cannot_Be_Kept'Access, "A text that cannot be kept");
      Register_Routine
        (T, A_Topic_Holds_So_Many'Access, "A topic holds so many open ones");
      Register_Routine
        (T, Due_And_Missed_By_The_Day'Access, "Due and missed by the day");
      Register_Routine
        (T, The_File_Outlasts_A_Nap'Access,
         "The file outlasts a nap, and a deleted one is gone");
      Register_Routine
        (T, What_Happens_Is_Recorded'Access, "What happens is recorded");
   end Register_Tests;

end Synapse.Brain.Intentions.Tests;
