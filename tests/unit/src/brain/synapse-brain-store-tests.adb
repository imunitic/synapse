with AUnit.Assertions;

with Ada.Calendar;
with Ada.Directories;
with Ada.Strings.Fixed;
with GNAT.OS_Lib;

with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Fragments;
with Synapse.Brain.Memory_Source;
with Synapse.Brain.Record_File;
with Synapse.Test_Scratch;

package body Synapse.Brain.Store.Tests is

   use AUnit.Assertions;
   use Synapse.Test_Scratch;
   use type Ada.Directories.File_Size;
   use type Base.Base;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   LF : constant Character := Character'Val (10);

   Monday  : constant String := "2026-01-05T10:00:00Z";
   Tuesday : constant String := "2026-01-06T10:00:00Z";

   Usual : constant Adapters.Brain_Settings.Settings := (others => <>);

   No_Words : Core.Text_Lists.Set renames Core.Text_Lists.Sets.Empty_Set;

   --  The entry that makes the fragment "f-" & Name.
   function Made (Name : String) return Entries.Entry_Vectors.Vector is
      F : Fragments.Fragment;
      T : Fragments.Trigger;
   begin
      T.Id := +("t-" & Name);
      T.Terms.Append (+Name);
      F.Id := +("f-" & Name);
      F.Text := +("text of " & Name);
      F.Source := +"episode claude:s1";
      F.Triggers.Append (T);
      return
        Entries.Entry_Vectors.To_Vector
          ((Kind => Entries.Fragment_Made, Episode => +"s1", Made => F,
            others => <>),
           1);
   end Made;

   --  An entry of a little more than Size bytes that finds nothing in a base.
   function Long (Size : Positive) return Entries.Entry_Vectors.Vector is
      E : Entries.Item (Entries.Used);
   begin
      E.Target := Size * 'x';
      return Entries.Entry_Vectors.To_Vector (E, 1);
   end Long;

   procedure Put_Note (S : in out Memory_Source.Memory_Source) is
      Names : Source.Name_Vectors.Vector;
   begin
      Names.Append (Source.Name'(Source.Exact, +"wd-1"));
      S.Put
        ((Id      => +"wd-1",
          Title   => +"Gradle cache",
          Locator => +"a",
          Changed => +Monday,
          others  => <>),
         "", Names);
   end Put_Note;

   function Nap
     (Root    : String;
      From    : in out Memory_Source.Memory_Source;
      Rebuild : Boolean := False) return Nap_Result
   is (Run_Nap (Root, From, Tuesday, Rebuild, No_Words, Usual));

   procedure Assert_State (Root : String; Expected : State; Why : String) is
      Got : constant State := Open (Root, Usual).State;
   begin
      Assert (Got = Expected, Why & ": " & Got'Image);
   end Assert_State;

   function Knows (Root, Name : String) return Boolean is
     (Open (Root, Usual).Base.Fragments.Contains ("f-" & Name));

   function Is_Due (Root : String) return Boolean is
     (Nap_Due (Root, Open (Root, Usual)));

   procedure No_Brain_Yet (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");
      S    : Memory_Source.Memory_Source;
   begin
      Assert_State (Root, No_Brain, "no folder");
      Assert (not Is_Due (Root), "nothing to nap for");
      Assert (not Current_Base (Root).Found, "no base");
      Assert (Add (Root, Entries.Entry_Vectors.Empty_Vector), "no items");
      Assert (not Ada.Directories.Exists (Root), "nothing was made");

      Assert_State ("", No_Brain, "no root");
      Assert (not Add ("", Made ("one")), "no root to add to");
      Assert (not Is_Due (""), "no root to nap in");
      Assert (Nap ("", S) = Failed, "a nap without a root");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end No_Brain_Yet;

   procedure The_Record_Counts_Before_And_After_A_Nap
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");
      S    : Memory_Source.Memory_Source;
   begin
      Put_Note (S);
      Assert (Add (Root, Made ("one")), "added");
      Assert_State (Root, Ready, "a record alone");
      Assert (Knows (Root, "one"), "known before the first nap");
      Assert (not Current_Base (Root).Found, "no base before it");

      Assert (Nap (Root, S) = Done, "the first nap");
      Assert (not Ada.Directories.Exists (Nap_Lock (Root)), "lock released");
      declare
         Now : constant Opened := Open (Root, Usual);
      begin
         Assert (Now.State = Ready, "ready after it");
         Assert (Now.Base = Current_Base (Root).Value, "nothing is newer");
         Assert
           (Now.Next = Natural (Ada.Directories.Size (Record_Path (Root))),
            "the end of the record");
         Assert (Now.Base.Offset = Now.Next, "all worked in");
         Assert (Now.Base.Built = Tuesday, "built");
         Assert (Now.Base.Items.Contains ("a"), "the note");
         Assert (Now.Base.Fragments.Contains ("f-one"), "the fragment");
      end;

      Assert (Add (Root, Made ("two")), "added after it");
      Assert (Knows (Root, "two"), "known at once");
      Assert
        (not Current_Base (Root).Value.Fragments.Contains ("f-two"),
         "not in the base of the nap");
      Assert (Nap (Root, S) = Done, "the second nap");
      declare
         In_Steps : constant Base.Base := Current_Base (Root).Value;
      begin
         Assert (In_Steps.Fragments.Contains ("f-two"), "worked in");
         Assert (Nap (Root, S, Rebuild => True) = Done, "a rebuild");
         Assert (Current_Base (Root).Value = In_Steps, "the same base");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Record_Counts_Before_And_After_A_Nap;

   procedure A_Nap_Takes_In_A_Note (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use type Base.Fragment_Maps.Map;
      use type Base.Intake_Maps.Map;

      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");
      S    : Memory_Source.Memory_Source;

      --  How many notes the record says were taken in.
      function Taken_In return Natural is
         use type Entries.Entry_Kind;
         Items  : Entries.Entry_Vectors.Vector;
         Next   : Natural;
         Result : Natural := 0;
      begin
         Record_File.Read_From (Record_Path (Root), 0, Items, Next);
         for E of Items loop
            if E.Kind = Entries.Taken_In then
               Result := Result + 1;
            end if;
         end loop;
         return Result;
      end Taken_In;
   begin
      S.Put
        ((Title   => +"Gradle cache",
          Locator => +"a",
          Changed => +Monday,
          others  => <>),
         "The cache is warm.");
      for Episode of Core.Text_Lists.Set'["s1", "s2"] loop
         Assert
           (Add
              (Root,
               [(Kind    => Entries.Used,
                 Episode => +Episode,
                 Target  => +"a",
                 others  => <>)]),
            "opened");
      end loop;
      Assert (Nap (Root, S) = Done, "a nap");
      Assert (Taken_In = 1, "in the record");
      Assert
        (Current_Base (Root).Value.Fragments.Is_Empty,
         "not yet in the base of the nap");
      Assert
        (Open (Root, Usual).Base.Fragments.First_Element.Text
         = "The cache is warm.",
         "known at once");

      Assert (Nap (Root, S) = Done, "a second nap");
      Assert (Taken_In = 1, "takes in nothing more");
      declare
         In_Steps : constant Base.Base := Current_Base (Root).Value;
         Again    : Base.Base;
      begin
         Assert (Nap (Root, S, Rebuild => True) = Done, "a rebuild");
         Again := Current_Base (Root).Value;
         Assert (Taken_In = 1, "neither does it");
         Assert
           (not Again.Fragments.Is_Empty
            and then Again.Fragments = In_Steps.Fragments
            and then Again.Taken = In_Steps.Taken,
            "the same fragments");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Nap_Takes_In_A_Note;

   procedure A_Base_That_Cannot_Be_Read (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");
      S    : Memory_Source.Memory_Source;
   begin
      Assert (Add (Root, Made ("one")), "added");
      Adapters.File_Bytes.Write (Base_Path (Root), "no base");
      Assert_State (Root, Unreadable, "damaged");
      Assert (not Current_Base (Root).Found, "no current base");
      Assert (Is_Due (Root), "a nap is due");
      Assert (Nap (Root, S) = Done, "it is built again");
      Assert_State (Root, Ready, "ready again");
      Assert (Knows (Root, "one"), "from the whole record");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Base_That_Cannot_Be_Read;

   procedure Two_Reports_Of_A_Day (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");
      Date : constant String  := "2026-01-05";
   begin
      Assert (Add_Report (Root, Date, "One." & LF), "the first");
      Assert (Add_Report (Root, Date, "Two." & LF), "the second");
      Assert
        (Adapters.File_Bytes.Read (Report_Path (Root, Date), 100)
         = "One." & LF & LF & "Two." & LF,
         "share a file, the first one on top");

      Ada.Directories.Create_Path (Report_Path (Root, "2026-01-06"));
      Assert
        (not Add_Report (Root, "2026-01-06", "One."), "cannot be written");
      Assert (not Add_Report ("", Date, "One."), "no root");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Two_Reports_Of_A_Day;

   procedure A_Nap_Is_Due_After_Enough (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");
      S    : Memory_Source.Memory_Source;
   begin
      Assert (Add (Root, Long (Most_Waiting / 2)), "half");
      Assert (not Is_Due (Root), "not yet");
      Assert (Add (Root, Long (Most_Waiting / 2)), "the other half");
      Assert (Is_Due (Root), "due without a base");
      Assert (Nap (Root, S) = Done, "a nap");
      Assert (not Is_Due (Root), "not after it");
      Assert (Add (Root, Long (Most_Waiting)), "more");
      Assert (Is_Due (Root), "due past the offset of the base");
      declare
         Known : constant Opened := Open (Root, Usual);
      begin
         Ada.Directories.Delete_File (Base_Path (Root));
         Adapters.File_Bytes.Write (Base_Path (Root), "no base");
         Assert (Nap_Due (Root, Known), "due by what was opened");
         Assert (Nap (Root, S) = Done, "a nap");
         Assert
           (not Nap_Due (Root, Open (Root, Usual)), "worked in by then");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Nap_Is_Due_After_Enough;

   procedure One_Nap_At_A_Time (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");
      S    : Memory_Source.Memory_Source;
   begin
      Assert (Add (Root, Made ("one")), "added");
      Ada.Directories.Create_Directory (Nap_Lock (Root));
      Assert (Nap (Root, S) = Held, "another nap");
      Assert (not Ada.Directories.Exists (Base_Path (Root)), "no base");
      Assert
        (Ada.Directories.Exists (Nap_Lock (Root)), "its lock is left alone");
      Ada.Directories.Delete_Directory (Nap_Lock (Root));
      Assert (Nap (Root, S) = Done, "after it");

      Ada.Directories.Delete_File (Base_Path (Root));
      Ada.Directories.Create_Directory (Base_Path (Root));
      Assert (Nap (Root, S) = Failed, "the base cannot be written");
      Assert (not Ada.Directories.Exists (Nap_Lock (Root)), "lock released");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end One_Nap_At_A_Time;

   procedure A_New_Record_Beside_An_Old_Base (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");
      S    : Memory_Source.Memory_Source;
   begin
      Assert (Add (Root, Made ("one")), "added");
      Assert (Add (Root, Long (1_000)), "more");
      Assert (Nap (Root, S) = Done, "a nap");
      Ada.Directories.Delete_File (Record_Path (Root));
      Assert (Add (Root, Made ("two")), "a new record");
      Assert (Knows (Root, "one"), "what the base knew");
      Assert (Knows (Root, "two"), "what the new record says");
      Assert (Nap (Root, S) = Done, "a nap on both");
      Assert (Knows (Root, "one") and then Knows (Root, "two"), "both");
      Assert
        (Current_Base (Root).Value.Offset
         = Natural (Ada.Directories.Size (Record_Path (Root))),
         "the offset is that of the new record");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_New_Record_Beside_An_Old_Base;

   procedure Two_Episodes_Append_At_Once (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Each : constant := 500;
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");

      task type Episode (Letter : Character) is
         entry Finish (Fine : out Boolean);
      end Episode;

      task body Episode is
         All_Written : Boolean := True;
      begin
         for I in 1 .. Each loop
            declare
               E : Entries.Item (Entries.Searched);
            begin
               E.Episode := +[Letter];
               E.Query :=
                 +(Ada.Strings.Fixed.Trim (I'Image, Ada.Strings.Left)
                   & Ada.Strings.Fixed."*" (200, Letter));
               All_Written :=
                 Add (Root, Entries.Entry_Vectors.To_Vector (E, 1))
                 and then All_Written;
            end;
         end loop;
         accept Finish (Fine : out Boolean) do
            Fine := All_Written;
         end Finish;
      exception
         when others =>
            accept Finish (Fine : out Boolean) do
               Fine := False;
            end Finish;
      end Episode;

      A, B  : Boolean;
      Items : Entries.Entry_Vectors.Vector;
      Next  : Natural;
      Seen  : array (Character range 'a' .. 'b') of Natural :=
        [others => 0];
   begin
      declare
         First  : Episode ('a');
         Second : Episode ('b');
      begin
         First.Finish (A);
         Second.Finish (B);
      end;
      Assert (A and then B, "every batch was written");
      Record_File.Read_From (Record_Path (Root), 0, Items, Next);
      Assert
        (Natural (Items.Length) = 2 * Each, "read:" & Items.Length'Image);
      --  In the order each episode wrote them, and whole.
      for E of Items loop
         declare
            Letter : constant Character := Element (E.Episode, 1);
         begin
            Seen (Letter) := Seen (Letter) + 1;
            Assert
              (To_String (E.Query)
               = Ada.Strings.Fixed.Trim
                   (Seen (Letter)'Image, Ada.Strings.Left)
                 & Ada.Strings.Fixed."*" (200, Letter),
               "whole: " & To_String (E.Query));
         end;
      end loop;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Two_Episodes_Append_At_Once;

   procedure A_Crash_In_The_Middle_Of_A_Write
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");
      S    : Memory_Source.Memory_Source;
   begin
      Assert (Add (Root, Made ("one")), "added");
      Assert (Nap (Root, S) = Done, "a nap");
      Assert (Add (Root, Made ("two")), "added after it");
      Adapters.File_Bytes.Write
        (Record_Path (Root),
         Adapters.File_Bytes.Read (Record_Path (Root), Natural'Last)
         & LF & "{""kind"":""fragment-made"",""ma");
      Adapters.File_Bytes.Write (Base_Path (Root) & ".tmp", "SYNBRAIN half");

      Assert_State (Root, Ready, "after the crash");
      Assert
        (Knows (Root, "one") and then Knows (Root, "two"), "all is there");
      Assert (Add (Root, Made ("three")), "an episode goes on");
      Assert (Knows (Root, "three"), "its batch is read");
      Assert (Nap (Root, S) = Done, "a nap over the half file");
      Assert
        (not Ada.Directories.Exists (Base_Path (Root) & ".tmp"),
         "the half file is gone");
      declare
         After : constant Base.Base := Current_Base (Root).Value;
      begin
         Assert
           (After.Fragments.Contains ("f-one")
            and then After.Fragments.Contains ("f-two")
            and then After.Fragments.Contains ("f-three"),
            "all three are worked in");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Crash_In_The_Middle_Of_A_Write;

   procedure A_Base_Replaced_While_It_Is_Read (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");
      S    : Memory_Source.Memory_Source;

      task Reader is
         entry Start;
         entry Finish (Opens, Bad : out Natural; Last : out State);
      end Reader;

      task body Reader is
         Total, Wrong : Natural := 0;
         Last_Wrong   : State := Ready;
         Over         : Boolean := False;
      begin
         accept Start;
         while not Over loop
            declare
               Now : constant Opened := Open (Root, Usual);
            begin
               Total := Total + 1;
               if Now.State /= Ready
                 or else not Now.Base.Fragments.Contains ("f-one")
               then
                  Wrong := Wrong + 1;
                  Last_Wrong := Now.State;
               end if;
            end;
            select
               accept Finish (Opens, Bad : out Natural; Last : out State) do
                  Opens := Total;
                  Bad   := Wrong;
                  Last  := Last_Wrong;
               end Finish;
               Over := True;
            else
               null;
            end select;
         end loop;
      exception
         when others =>
            accept Finish (Opens, Bad : out Natural; Last : out State) do
               Opens := Total;
               Bad   := Wrong + 1;
               Last  := Last_Wrong;
            end Finish;
      end Reader;

      Naps_Done  : Natural := 0;
      Opens, Bad : Natural;
      Last       : State;
   begin
      Put_Note (S);
      if Add (Root, Made ("one")) and then Nap (Root, S) = Done then
         Naps_Done := 1;
      end if;
      Reader.Start;
      for I in 1 .. 200 loop
         if Add (Root, Long (10 + I)) and then Nap (Root, S) = Done then
            Naps_Done := Naps_Done + 1;
         end if;
      end loop;
      Reader.Finish (Opens, Bad, Last);
      Assert (Naps_Done = 201, "naps done:" & Naps_Done'Image);
      Assert (Opens > 1, "opened:" & Opens'Image);
      Assert
        (Bad = 0,
         "not ready:" & Bad'Image & " of" & Opens'Image & ", the last "
         & Last'Image);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Base_Replaced_While_It_Is_Read;

   ---------------------------------------------------------------------------
   --  Experiences
   ---------------------------------------------------------------------------

   No_Experience : constant Adapters.Brain_Settings.Settings :=
     (Experience => False, others => <>);

   function Holds (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   --  An experience of Episode as a command hands it to Remember.
   function Lived
     (Matter  : String;
      At_Time : String := Monday;
      Episode : String := "s1") return Experiences.Experience
   is
      Cue    : Fragments.Trigger;
      Result : Experiences.Experience;
   begin
      Cue.Terms.Append (+Matter);
      Result.Made         := +At_Time;
      Result.Changed      := +At_Time;
      Result.What.Title   := +Matter;
      Result.What.Text    := +("what happened to " & Matter);
      Result.What.Topic   := +"demo";
      Result.What.Source  := +("episode claude:" & Episode);
      Result.What.Triggers.Append (Cue);
      return Result;
   end Lived;

   --  Remembers E and returns its id.
   function Kept (Root : String; E : Experiences.Experience) return String is
      Id, Why : Unbounded_String;
   begin
      Remember (Root, E, "", Usual, Id, Why);
      Assert (Why = "", "is remembered, but: " & To_String (Why));
      return To_String (Id);
   end Kept;

   --  A use of the experience Id by Episode.
   function Use_Of
     (Id, Episode : String) return Entries.Entry_Vectors.Vector
   is
      E : Entries.Item (Entries.Used);
   begin
      E.At_Time := +Monday;
      E.Origin  := +"claude";
      E.Episode := +Episode;
      E.Target  := +Id;
      return Entries.Entry_Vectors.To_Vector (E, 1);
   end Use_Of;

   --  The experiences Open gives.
   function Known (Root : String) return Base.Experience_Maps.Map is
     (Open (Root, Usual).Base.Experiences);

   function Text_Of (Path : String) return String is
     (Adapters.File_Bytes.Read (Path, Natural'Last));

   procedure Remember_And_Open (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use type Entries.Entry_Kind;
      Dir   : constant Scratch := Make;
      Root  : constant String  := Path (Dir, "work");
      Id    : constant String  := Kept (Root, Lived ("nap lock"));
      Items : Entries.Entry_Vectors.Vector;
      Next  : Natural;
   begin
      Assert_State (Root, Ready, "a record with an experience");
      Assert (Known (Root).Contains (Id), "is opened");
      Assert
        (Known (Root) (Id).What.Text = "what happened to nap lock",
         "with its text");
      Assert
        (not Base.Holders (Open (Root, Usual).Base, "nap").Is_Empty,
         "its words are held");

      Record_File.Read_From (Record_Path (Root), 0, Items, Next);
      Assert (Natural (Items.Length) = 1, "one entry");
      Assert (Items (1).Kind = Entries.Remembered, "that it was remembered");
      Assert (Items (1).Target = Id, "its id");
      Assert
        (Items (1).Origin = "claude" and then Items (1).Episode = "s1",
         "the episode");
      Assert
        (Items (1).Topic = "demo" and then Items (1).At_Time = Monday,
         "the project and the time");
      Assert
        (not Holds (Text_Of (Record_Path (Root)), "happened"),
         "the record has no text");
      Assert
        (not Ada.Directories.Exists (Experience_Lock (Root)),
         "lock released");

      --  A line that is none does not hide the others.
      Adapters.File_Bytes.Write
        (Experience_Path (Root),
         "broken" & LF & LF & Text_Of (Experience_Path (Root)));
      Assert (Known (Root).Contains (Id), "beside a broken line");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Remember_And_Open;

   procedure A_Stand_That_Is_Not_The_Episodes_Own
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use type Entries.Entry_Kind;
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");

      Items         : Entries.Entry_Vectors.Vector;
      Next          : Natural;
      First, Second : Unbounded_String;
      Refused, Why  : Unbounded_String;

      function Stand
        (Text : String; Is_Private : Boolean := False)
         return Experiences.Experience
      is
         Result : Experiences.Experience := Lived ("");
      begin
         Result.Kind            := Experiences.Stand;
         Result.What.Text       := +Text;
         Result.What.Is_Private := Is_Private;
         return Result;
      end Stand;
   begin
      Assert (Add (Root, Made ("one")), "a record");
      Remember
        (Root, Stand ("The parser is next.", Is_Private => True), "", Usual,
         First, Why, By_Episode => False);
      Assert (Why = "", "is written, but: " & To_String (Why));
      Assert
        (Holds (Text_Of (Experience_Path (Root)), "The parser is next."),
         "is in the file");

      Remember
        (Root, Stand ("The parser is done."), To_String (First), Usual,
         Second, Why, By_Episode => False);
      Assert (Why = "", "is replaced, but: " & To_String (Why));
      Assert (Second /= First, "with a new id");
      Assert
        (Known (Root) (To_String (Second)).What.Is_Private,
         "a private stand stays private");

      Remember
        (Root, Stand ("The parser is late."), To_String (First), Usual,
         Refused, Why, By_Episode => False);
      Assert (Why /= "", "the stand was replaced in the meantime");
      Assert (Refused = "", "so there is no id");
      Assert (Natural (Known (Root).Length) = 1, "one stand");
      Assert
        (Known (Root) (To_String (Second)).What.Text = "The parser is done.",
         "and it stays as it was");

      Record_File.Read_From (Record_Path (Root), 0, Items, Next);
      Assert
        (Natural (Items.Length) = 3
         and then Items (1).Kind = Entries.Fragment_Made
         and then Items (2).Kind = Entries.Stand_Written
         and then Items (2).Target = First
         and then Items (3).Kind = Entries.Stand_Written
         and then Items (3).Target = Second,
         "one entry for each that was written, and none is a Remembered");
      Assert
        (Items (3).Topic = "demo" and then Items (3).At_Time = Monday,
         "its topic and time");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Stand_That_Is_Not_The_Episodes_Own;

   --  Every hook opens the brain, so a file that was never written must not
   --  cost each of them a pause. The fastest of some counts, because a busy
   --  machine makes single ones slow.
   procedure No_Wait_Without_Experiences (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use type Ada.Calendar.Time;
      Dir     : constant Scratch := Make;
      Root    : constant String  := Path (Dir, "work");
      S       : Memory_Source.Memory_Source;
      Fastest : Duration := Duration'Last;
      Began   : Ada.Calendar.Time;
   begin
      Put_Note (S);
      Assert (Add (Root, Made ("one")), "added");
      Assert (Nap (Root, S) = Done, "a base");
      Assert
        (not Ada.Directories.Exists (Experience_Path (Root)),
         "no experience was ever kept");
      for I in 1 .. 20 loop
         Began := Ada.Calendar.Clock;
         Assert_State (Root, Ready, "without experiences");
         Fastest := Duration'Min (Fastest, Ada.Calendar.Clock - Began);
      end loop;
      Assert
        (GNAT.OS_Lib.Directory_Separator = '\' or else Fastest < 0.015,
         "no pause, but the fastest took" & Fastest'Image);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end No_Wait_Without_Experiences;

   procedure Two_Episodes_Remember_At_Once (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Each : constant := 5;
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");

      task type Episode (Letter : Character) is
         entry Finish (Fine : out Boolean);
      end Episode;

      task body Episode is
         All_Written : Boolean := True;
         Id, Why     : Unbounded_String;
      begin
         for I in 1 .. Each loop
            Remember
              (Root,
               Lived ("matter " & Letter & I'Image, Episode => [Letter]),
               "", Usual, Id, Why);
            All_Written := All_Written and then Why = "";
         end loop;
         accept Finish (Fine : out Boolean) do
            Fine := All_Written;
         end Finish;
      exception
         when others =>
            accept Finish (Fine : out Boolean) do
               Fine := False;
            end Finish;
      end Episode;

      A, B : Boolean;
   begin
      declare
         First  : Episode ('a');
         Second : Episode ('b');
      begin
         First.Finish (A);
         Second.Finish (B);
      end;
      Assert (A and then B, "every one was taken");
      Assert
        (Natural (Known (Root).Length) = 2 * Each,
         "there:" & Known (Root).Length'Image);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Two_Episodes_Remember_At_Once;

   procedure A_Forgotten_One_Is_Gone (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use type Entries.Entry_Kind;
      Dir   : constant Scratch := Make;
      Root  : constant String  := Path (Dir, "work");
      S     : Memory_Source.Memory_Source;
      Id    : constant String  := Kept (Root, Lived ("walrus"));
      Other : constant String  := Kept (Root, Lived ("nap lock"));
      Why   : Unbounded_String;

      procedure Check_File (File : Ada.Directories.Directory_Entry_Type) is
      begin
         Assert
           (not Holds (Text_Of (Ada.Directories.Full_Name (File)), "walrus"),
            "not in " & Ada.Directories.Simple_Name (File));
      end Check_File;

      --  The one Forgotten in the record.
      procedure Check_Record (What : String) is
         Items : Entries.Entry_Vectors.Vector;
         Next  : Natural;
         Found : Natural := 0;
      begin
         Record_File.Read_From (Record_Path (Root), 0, Items, Next);
         for E of Items loop
            if E.Kind = Entries.Forgotten then
               Found := Found + 1;
               Assert
                 (E.Target = Id and then E.Topic = "demo"
                  and then E.At_Time = Tuesday and then E.Other = "",
                  What & ": its id, topic and time");
            end if;
         end loop;
         Assert (Found = 1, What & ":" & Found'Image);
      end Check_Record;
   begin
      Assert (Add (Root, Use_Of (Id, "s2")), "used");
      Assert (Nap (Root, S) = Done, "a nap that knows it");
      Forget (Root, Id, Tuesday, Why);
      Assert (Why = "", "forgotten, but: " & To_String (Why));
      Check_Record ("one entry");
      Assert (not Known (Root).Contains (Id), "not opened");
      Assert (Known (Root).Contains (Other), "the other one stays");
      Ada.Directories.Search
        (Folder (Root), "",
         [Ada.Directories.Ordinary_File => True, others => False],
         Check_File'Access);
      Assert (Nap (Root, S) = Done, "a nap after it");
      Assert
        (not Current_Base (Root).Value.Acts.Contains (Id),
         "its uses are gone");

      Forget (Root, Id, Tuesday, Why);
      Assert (Why = "there is no experience " & Id, "got: " & To_String (Why));
      Check_Record ("none for one that is not there");
      Forget (Path (Dir, "none"), Id, Tuesday, Why);
      Assert (Why /= "", "without a brain");
      Assert
        (not Ada.Directories.Exists (Path (Dir, "none")), "nothing was made");

      --  A folder in its place is a record that cannot be written.
      Ada.Directories.Delete_File (Record_Path (Root));
      Ada.Directories.Create_Directory (Record_Path (Root));
      Forget (Root, Other, Tuesday, Why);
      Assert
        (Why
         = "it was deleted, but " & Record_Path (Root) & " cannot be written",
         "got: " & To_String (Why));
      Assert
        (not Holds (Text_Of (Experience_Path (Root)), "nap lock"),
         "it is gone all the same");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Forgotten_One_Is_Gone;

   procedure A_Nap_Forgets_And_Marks (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir     : constant Scratch := Make;
      Root    : constant String  := Path (Dir, "work");
      S       : Memory_Source.Memory_Source;
      Expired : constant String  :=
        Kept (Root, Lived ("old thing", "2025-11-01T10:00:00Z"));
      Used    : constant String  := Kept (Root, Lived ("used thing"));
      Plain   : constant String  := Kept (Root, Lived ("plain thing"));
      Why     : Unbounded_String;
   begin
      Assert (Add (Root, Use_Of (Used, "s2")), "used");
      Assert (Add (Root, Use_Of (Used, "s3")), "used again");
      Assert (Add (Root, Use_Of (Expired, "s2")), "the old one too");
      Assert (Known (Root).Contains (Expired), "there before the nap");

      Assert (Nap (Root, S) = Done, "a nap");
      Assert (not Known (Root).Contains (Expired), "its time is over");
      Assert (Known (Root) (Used).Marked = Tuesday, "a candidate");
      Assert (Known (Root) (Plain).Marked = "", "no candidate");
      declare
         Acts : constant Experiences.Act_Maps.Map :=
           Current_Base (Root).Value.Acts;
      begin
         Assert (Acts.Contains (Used), "the uses are kept");
         Assert (not Acts.Contains (Expired), "not those of the old one");
      end;
      Assert
        (not Ada.Directories.Exists (Experience_Lock (Root)),
         "lock released");

      --  While another program writes them, they wait and all uses stay.
      Assert (Add (Root, Use_Of (Expired, "s2")), "used after it was gone");
      Ada.Directories.Create_Directory (Experience_Lock (Root));
      Assert (Nap (Root, S) = Done, "a nap without the lock");
      Assert
        (Current_Base (Root).Value.Acts.Contains (Expired), "all uses");
      Ada.Directories.Delete_Directory (Experience_Lock (Root));

      Unmark (Root, Used, Tuesday, Why);
      Assert (Why = "", "unmarked, but: " & To_String (Why));
      Assert (Known (Root) (Used).Marked = "", "no mark");
      Assert (Known (Root) (Used).Decided = Tuesday, "decided");
      Assert (Nap (Root, S) = Done, "a nap after it");
      Assert (Known (Root) (Used).Marked = "", "is not marked again");

      Mark (Root, Plain, Tuesday, Why);
      Assert (Why = "", "marked, but: " & To_String (Why));
      Assert (Known (Root) (Plain).Marked = Tuesday, "marked by hand");
      Mark (Root, Expired, Tuesday, Why);
      Assert (Why /= "", "there is none to mark");
      Unmark (Root, Expired, Tuesday, Why);
      Assert (Why /= "", "there is none to unmark");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Nap_Forgets_And_Marks;

   procedure A_Rebuild_Marks_The_Same (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      Root   : constant String  := Path (Dir, "work");
      S      : Memory_Source.Memory_Source;
      Id     : constant String  := Kept (Root, Lived ("used thing"));
      Before : constant String  := Text_Of (Experience_Path (Root));
   begin
      Assert (Add (Root, Use_Of (Id, "s2")), "used");
      Assert (Nap (Root, S) = Done, "a nap after one use");
      Assert (Known (Root) (Id).Marked = "", "one use is not enough");
      Assert (Add (Root, Use_Of (Id, "s3")), "used again");
      Assert (Nap (Root, S) = Done, "a nap after the second");
      declare
         In_Steps : constant Base.Base := Current_Base (Root).Value;
         Marked   : constant String    := Text_Of (Experience_Path (Root));
      begin
         Assert (Known (Root) (Id).Marked = Tuesday, "a candidate");
         Adapters.File_Bytes.Write (Experience_Path (Root), Before);
         Assert (Nap (Root, S, Rebuild => True) = Done, "a rebuild");
         Assert (Text_Of (Experience_Path (Root)) = Marked, "the same mark");
         Assert (Current_Base (Root).Value = In_Steps, "the same base");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Rebuild_Marks_The_Same;

   procedure Experience_Switched_Off (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      Root   : constant String  := Path (Dir, "work");
      S      : Memory_Source.Memory_Source;
      Id     : constant String  :=
        Kept (Root, Lived ("old thing", "2025-11-01T10:00:00Z"));
      Before : constant String  := Text_Of (Experience_Path (Root));
   begin
      Assert (Add (Root, Use_Of (Id, "s2")), "used");
      Assert
        (Open (Root, No_Experience).Base.Experiences.Is_Empty,
         "nothing is opened");
      Assert
        (Run_Nap (Root, S, Tuesday, False, No_Words, No_Experience) = Done,
         "a nap");
      Assert
        (Text_Of (Experience_Path (Root)) = Before, "the file is as it was");
      Assert (Current_Base (Root).Value.Acts.Contains (Id), "its use is kept");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Experience_Switched_Off;

   procedure Experience_Cannot_Be_Written (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir     : constant Scratch := Make;
      Root    : constant String  := Path (Dir, "work");
      Id, Why : Unbounded_String;
   begin
      Remember ("", Lived ("nap lock"), "", Usual, Id, Why);
      Assert (Why /= "" and then Id = "", "no root");

      --  A file where the folder should be: nothing can be made in it, on
      --  every system and for every user.
      Ada.Directories.Create_Path (Root);
      Adapters.File_Bytes.Write (Folder (Root), "a file");
      Remember (Root, Lived ("nap lock"), "", Usual, Id, Why);
      Assert
        (Holds (To_String (Why), "cannot be written") and then Id = "",
         "no folder: " & To_String (Why));
      Ada.Directories.Delete_File (Folder (Root));

      --  What is there but cannot be read is not written over.
      Ada.Directories.Create_Path (Experience_Path (Root));
      Remember (Root, Lived ("nap lock"), "", Usual, Id, Why);
      Assert (Why /= "" and then Id = "", "no file");
      Assert
        (not Ada.Directories.Exists (Record_Path (Root)),
         "nothing in the record");
      Ada.Directories.Delete_Directory (Experience_Path (Root));

      Ada.Directories.Create_Directory (Experience_Lock (Root));
      Remember (Root, Lived ("nap lock"), "", Usual, Id, Why);
      Assert
        (Holds (To_String (Why), "try again"), "locked: " & To_String (Why));
      Ada.Directories.Delete_Directory (Experience_Lock (Root));

      Ada.Directories.Create_Directory (Record_Path (Root));
      Remember (Root, Lived ("nap lock"), "", Usual, Id, Why);
      Assert
        (Holds (To_String (Why), "it was written as e-") and then Id = "",
         "no record: " & To_String (Why));
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Experience_Cannot_Be_Written;

   ---------------------------------------------------------------------------
   --  The personality
   ---------------------------------------------------------------------------

   Seed_Text : constant String := "Dry, curious and fond of old maps.";

   Wednesday : constant String := "2026-01-07T10:00:00Z";

   function Character_Of (Root : String) return Personalities.Personality is
     (Personalities.State_Of (Personality_Changes (Root)));

   procedure Seed (Root : String) is
      Why : Unbounded_String;
   begin
      Seed_Personality (Root, Seed_Text, Monday, Why);
      Assert (Why = "", "is seeded, but: " & To_String (Why));
   end Seed;

   --  Notices Text in Episode at Now, and gives how many changes that made.
   function Noticed
     (Root, Text, Episode, Now : String; Why : out Unbounded_String)
      return Natural
   is
      Added : Personalities.Change_Vectors.Vector;
   begin
      Notice_Traits
        (Root,
         [Personalities.Sighting'
            (Text    => +Text,
             Episode => +Fragments.Episode_Source ("one", Episode),
             Shown   => +Now,
             others  => <>)],
         Now, Usual, Added, Why);
      return Natural (Added.Length);
   end Noticed;

   procedure Notice_One (Root, Text, Episode, Now : String) is
      Why   : Unbounded_String;
      Count : constant Natural := Noticed (Root, Text, Episode, Now, Why);
   begin
      Assert (Why = "", "is noticed, but: " & To_String (Why));
      Assert (Count > 0, "something was added for " & Text);
   end Notice_One;

   procedure No_Personality_Yet (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");
      Why  : Unbounded_String;
   begin
      Assert (Personality_Changes ("").Is_Empty, "no root");
      Assert (Personality_Changes (Root).Is_Empty, "no folder");
      Assert (Noticed (Root, "Hums.", "s1", Monday, Why) = 0, "none added");
      Assert (Why /= "", "nothing to notice a trait of");
      Reset_Personality (Root, "", Monday, Why);
      Assert (Why /= "", "nothing to reset");
      Assert (not Ada.Directories.Exists (Root), "nothing was made");
      Seed_Personality ("", Seed_Text, Monday, Why);
      Assert (Why /= "", "no root to seed in");

      Ada.Directories.Create_Path (Folder (Root));
      Assert (Personality_Changes (Root).Is_Empty, "no file");
      Assert (Noticed (Root, "Hums.", "s1", Monday, Why) = 0, "none here");
      Assert (Why /= "", "a folder is no personality");
      Seed_Personality (Root, "", Monday, Why);
      Assert (Why /= "", "an empty seed");
      Assert
        (not Ada.Directories.Exists (Personality_Path (Root)),
         "no file was made");

      Seed (Root);
      Assert_State (Root, No_Brain, "only a personality");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end No_Personality_Yet;

   procedure A_Seed_Is_Kept (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");
      Why  : Unbounded_String;
   begin
      Seed (Root);
      Assert (Character_Of (Root).Seed = Seed_Text, "is there");
      declare
         Before : constant String := Text_Of (Personality_Path (Root));
      begin
         Seed_Personality (Root, "Another one.", Tuesday, Why);
         Assert
           (Holds (To_String (Why), "already"),
            "a second one: " & To_String (Why));
         Assert
           (Text_Of (Personality_Path (Root)) = Before,
            "the file is as it was");
      end;
      Assert
        (not Ada.Directories.Exists (Personality_Lock (Root)),
         "lock released");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Seed_Is_Kept;

   procedure Traits_Are_Kept (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");
      Why  : Unbounded_String;
   begin
      Seed (Root);
      Notice_One (Root, "Hums.", "s1", Monday);
      Assert
        (Character_Of (Root).Candidates (1).Text = "Hums.", "is noted");
      declare
         Before : constant String := Text_Of (Personality_Path (Root));
      begin
         Assert
           (Noticed (Root, "Hums.", "s1", Tuesday, Why) = 0
            and then Why = "",
            "the same episode again is no failure");
         Assert
           (Text_Of (Personality_Path (Root)) = Before,
            "and writes nothing");
      end;
      Notice_One (Root, "Hums.", "s2", Tuesday);
      Notice_One (Root, "Hums.", "s3", Wednesday);
      Assert (Character_Of (Root).Candidates.Is_Empty, "is none any more");
      Assert (Character_Of (Root).Traits (1).Text = "Hums.", "has entered");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Traits_Are_Kept;

   procedure Two_Episodes_Notice_At_Once (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Each : constant := 5;
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");

      task type Episode (Letter : Character) is
         entry Finish (Fine : out Boolean);
      end Episode;

      task body Episode is
         All_Written : Boolean := True;
         Why         : Unbounded_String;
      begin
         for I in 1 .. Each loop
            All_Written :=
              Noticed
                (Root, "Trait " & Letter & I'Image, [Letter], Monday, Why) = 1
              and then Why = ""
              and then All_Written;
         end loop;
         accept Finish (Fine : out Boolean) do
            Fine := All_Written;
         end Finish;
      exception
         when others =>
            accept Finish (Fine : out Boolean) do
               Fine := False;
            end Finish;
      end Episode;

      A, B : Boolean;
   begin
      Seed (Root);
      declare
         First  : Episode ('a');
         Second : Episode ('b');
      begin
         First.Finish (A);
         Second.Finish (B);
      end;
      Assert (A and then B, "every one was taken");
      Assert
        (Natural (Character_Of (Root).Candidates.Length) = 2 * Each,
         "there:" & Character_Of (Root).Candidates.Length'Image);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Two_Episodes_Notice_At_Once;

   procedure A_Personality_Is_Reset (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");
      Why  : Unbounded_String;
   begin
      Seed (Root);
      Notice_One (Root, "Hums.", "s1", Tuesday);
      Notice_One (Root, "Whistles.", "s2", Wednesday);
      declare
         Before : constant String := Text_Of (Personality_Path (Root));
      begin
         Reset_Personality (Root, "2026-01-04", Wednesday, Why);
         Assert
           (Holds (To_String (Why), "2026-01-04"),
            "before the seed: " & To_String (Why));
         Assert
           (Text_Of (Personality_Path (Root)) = Before,
            "the file is as it was");
      end;

      Reset_Personality (Root, "2026-01-06", Wednesday, Why);
      Assert (Why = "", "to a date, but: " & To_String (Why));
      declare
         Now_Is : constant Personalities.Personality := Character_Of (Root);
      begin
         Assert (Natural (Now_Is.Candidates.Length) = 1, "one is left");
         Assert
           (Now_Is.Candidates (1).Text = "Hums.", "as it was on Tuesday");
      end;

      Reset_Personality (Root, "", Wednesday, Why);
      Assert (Why = "", "to the seed, but: " & To_String (Why));
      Assert (Character_Of (Root).Candidates.Is_Empty, "nothing but the seed");
      Assert (Character_Of (Root).Seed = Seed_Text, "the seed");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Personality_Is_Reset;

   procedure Lines_That_Are_No_Change (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");
   begin
      Seed (Root);
      declare
         Cut_Off : constant String :=
           "from a later version" & LF & Text_Of (Personality_Path (Root))
           & "{""kind"":""noti";
      begin
         Adapters.File_Bytes.Write (Personality_Path (Root), Cut_Off);
         Notice_One (Root, "Hums.", "s1", Tuesday);
         Assert
           (Ada.Strings.Fixed.Index
              (Text_Of (Personality_Path (Root)), Cut_Off & LF) = 1,
            "what was there stays, with its line ended");
      end;
      Assert (Character_Of (Root).Candidates (1).Text = "Hums.", "is noted");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Lines_That_Are_No_Change;

   procedure A_Personality_That_Cannot_Be_Read (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");
      Why  : Unbounded_String;
   begin
      Ada.Directories.Create_Path (Personality_Path (Root));
      Assert (Personality_Changes (Root).Is_Empty, "none");
      Seed_Personality (Root, Seed_Text, Monday, Why);
      Assert (Why /= "", "is not written over");
      Assert
        (not Ada.Directories.Exists (Personality_Lock (Root)),
         "lock released");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Personality_That_Cannot_Be_Read;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Store");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, No_Brain_Yet'Access, "No brain yet");
      Register_Routine
        (T, No_Wait_Without_Experiences'Access,
         "No wait for experiences that were never written");
      Register_Routine
        (T, The_Record_Counts_Before_And_After_A_Nap'Access,
         "The record counts before and after a nap");
      Register_Routine
        (T, A_Nap_Takes_In_A_Note'Access, "A nap takes in a note");
      Register_Routine
        (T, A_Base_That_Cannot_Be_Read'Access, "A base that cannot be read");
      Register_Routine
        (T, Two_Reports_Of_A_Day'Access, "Two reports of a day");
      Register_Routine
        (T, A_Nap_Is_Due_After_Enough'Access, "A nap is due after enough");
      Register_Routine (T, One_Nap_At_A_Time'Access, "One nap at a time");
      Register_Routine
        (T, A_New_Record_Beside_An_Old_Base'Access,
         "A new record beside an old base");
      Register_Routine
        (T, Two_Episodes_Append_At_Once'Access,
         "Two episodes append at once");
      Register_Routine
        (T, A_Crash_In_The_Middle_Of_A_Write'Access,
         "A crash in the middle of a write");
      Register_Routine
        (T, A_Base_Replaced_While_It_Is_Read'Access,
         "A base replaced while it is read");
      Register_Routine
        (T, Remember_And_Open'Access, "Remember and open");
      Register_Routine
        (T, A_Stand_That_Is_Not_The_Episodes_Own'Access,
         "A stand that is not the episode's own");
      Register_Routine
        (T, Two_Episodes_Remember_At_Once'Access,
         "Two episodes remember at once");
      Register_Routine
        (T, A_Forgotten_One_Is_Gone'Access, "A forgotten one is gone");
      Register_Routine
        (T, A_Nap_Forgets_And_Marks'Access, "A nap forgets and marks");
      Register_Routine
        (T, A_Rebuild_Marks_The_Same'Access, "A rebuild marks the same");
      Register_Routine
        (T, Experience_Switched_Off'Access, "Experience switched off");
      Register_Routine
        (T, Experience_Cannot_Be_Written'Access,
         "Experience cannot be written");
      Register_Routine
        (T, No_Personality_Yet'Access, "No personality yet");
      Register_Routine (T, A_Seed_Is_Kept'Access, "A seed is kept");
      Register_Routine (T, Traits_Are_Kept'Access, "Traits are kept");
      Register_Routine
        (T, Two_Episodes_Notice_At_Once'Access,
         "Two episodes notice at once");
      Register_Routine
        (T, A_Personality_Is_Reset'Access, "A personality is reset");
      Register_Routine
        (T, Lines_That_Are_No_Change'Access, "Lines that are no change");
      Register_Routine
        (T, A_Personality_That_Cannot_Be_Read'Access,
         "A personality that cannot be read");
   end Register_Tests;

end Synapse.Brain.Store.Tests;
