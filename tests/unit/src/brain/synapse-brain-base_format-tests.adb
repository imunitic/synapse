with Ada.Strings.Unbounded;
with Ada.Strings.Fixed;
with AUnit.Assertions;

with Synapse.Adapters.Brain_Settings;
with Synapse.Brain.Entries;
with Synapse.Brain.Experiences;
with Synapse.Brain.Fragments;

package body Synapse.Brain.Base_Format.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use type Base.Base;
   use all type Entries.Entry_Kind;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   --  A base with something in every member.
   function Sample return Base.Base is
      B : Base.Base;

      procedure Next (E : Entries.Item) is
         Settings : constant Adapters.Brain_Settings.Settings :=
           (Size => 2, others => <>);
      begin
         Base.Apply (B, E, B.Ordinal + 1, Settings);
      end Next;

      procedure Make (Id : String) is
         T : Fragments.Trigger :=
           (Id      => +("t-" & Id),
            Any     => False,
            State   => Before_Irreversible,
            Origin  => +"opencode",
            others  => <>);
         F : Fragments.Fragment :=
           (Id      => +("f-" & Id),
            Text    => +("one" & Character'Val (10) & "two"),
            Source  => +"notes/a.md",
            Title   => +"A",
            Tested  => +"2026-12-23",
            Version => +"2.1",
            Foreign => True,
            Guess   => True,
            others  => <>);
      begin
         T.Terms.Append (+("git " & Id));
         F.Triggers.Append (T);
         Next
           ((Kind    => Fragment_Made,
             At_Time => +"2026-12-23T07:00:00Z",
             Episode => +"s1",
             Made    => F,
             others  => <>));
      end Make;

      procedure Take_In (Id, Source : String) is
         F : Fragments.Fragment;
      begin
         F.Id     := +Id;
         F.Source := +Source;
         Next
           ((Kind    => Taken_In,
             At_Time => +"2026-12-23T07:30:00Z",
             Made    => F,
             others  => <>));
      end Take_In;

      P : Base.Pointer;
   begin
      Take_In ("f-wrong", "notes/wrong.md");
      Next
        ((Kind    => Retired,
          At_Time => +"2026-12-23T08:30:00Z",
          Target  => +"f-wrong",
          others  => <>));
      Make ("a");
      Make ("b");
      Make ("c");
      Make ("d");
      Next ((Kind => Pinned, Target => +"f-b", others => <>));
      Next
        ((Kind     => Pinned,
          Target   => +"f-c",
          Severity => Ask,
          others   => <>));
      Make ("e");
      Take_In ("f-e", "notes/taken.md");
      Next
        ((Kind    => Used,
          Origin  => +"claude",
          Episode => +"s1",
          Target  => +"notes/opened.md",
          others  => <>));
      Next
        ((Kind       => Episode_Began,
          Episode    => +"s2",
          Trace => +"/tmp/s2.jsonl",
          others     => <>));
      Next
        ((Kind       => Fired,
          Episode    => +"s2",
          Target     => +"f-d",
          Trigger_Id => +"t-d",
          There      => ["--force", "main"],
          others     => <>));
      Next
        ((Kind    => Stopped,
          Episode => +"s2",
          Target  => +"f-c",
          others  => <>));
      Next
        ((Kind    => Replayed,
          Episode => +"s2",
          Count   => 3,
          others  => <>));
      Next
        ((Kind    => Used,
          Episode => +"s3",
          Target  => +"f-d",
          others  => <>));
      Next
        ((Kind    => Used,
          At_Time => +"2026-12-23T09:00:00+01:00",
          Origin  => +"claude",
          Episode => +"s3",
          Target  => +"e-a",
          others  => <>));
      Next
        ((Kind   => Entries.Contradiction,
          Target => +"f-d",
          Other  => +"f-e",
          others => <>));
      Next
        ((Kind   => Linked,
          Target => +"f-d",
          Other  => +"f-e",
          others => <>));
      Next ((Kind => Gap, Query => +"how", others => <>));
      Next
        ((Kind    => Slept,
          Origin  => +"claude",
          At_Time => +"2026-12-23T09:00:00+01:00",
          others  => <>));

      P.Terms.Append (+"TKT-73");
      P.Exact := True;
      P.Items.Append (+"notes/a.md");
      P.Topic := +"wd";
      B.Pointers.Append (P);
      B.Items.Insert
        ("notes/a.md",
         (Id      => +"wd-1",
          Title   => +"A",
          Link    => +"synapse://note/wd-1",
          Topic   => +"wd",
          Locator => +"notes/a.md",
          Changed => +"2026-12-23T08:00:00Z"));
      B.Document_Counts.Insert ("word", 4);
      B.Documents := 9;
      B.Offset    := Natural'Last;
      B.Built     := +"2026-12-23T10:00:00Z";
      Base.Compile (B);
      return B;
   end Sample;

   function Is_Read (Bytes : String) return Boolean is
     (From_Bytes (Bytes).Found);

   procedure There_And_Back (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B     : constant Base.Base  := Sample;
      Bytes : constant String     := To_Bytes (B);
      Back  : constant Maybe_Base := From_Bytes (Bytes);
      Empty : Base.Base;

      Warning : Base.Base := B;
   begin
      Assert
        (not B.Left.Is_Empty and then not B.Pins.Is_Empty
         and then not B.Counts.Is_Empty and then not B.Open.Is_Empty
         and then B.Links ("f-e").Contains ("f-d")
         and then not B.Gaps.Is_Empty and then not B.Last_Sleep.Is_Empty
         and then not B.Acts.Is_Empty
         and then not B.Openers ("notes/opened.md").Is_Empty
         and then B.Taken ("notes/taken.md").Id = "f-e"
         and then B.Taken ("notes/wrong.md").At_Time /= ""
         and then not B.Fragments.Is_Empty and then not B.Words.Is_Empty
         and then (for some P of B.Pasts =>
                     P.Made /= "" and then not P.Users.Is_Empty)
         and then not B.Episodes ("s2").Firings.Is_Empty
         and then not B.Episodes ("s2").Waiting ("f-d").Is_Empty,
         "the sample has something everywhere");
      Assert (Back.Found, "is read");
      Assert (Back.Value = B, "is the same");
      Assert
        (Back.Value.Pins ("f-c") = Ask, "a pin has its severity");
      Warning.Pins ("f-c") := Warn;
      Assert (From_Bytes (To_Bytes (Warning)).Value = Warning, "also this");
      Assert (To_Bytes (Back.Value) = Bytes, "gives the same bytes");
      Assert (From_Bytes (To_Bytes (Empty)).Value = Empty, "an empty one");
   end There_And_Back;

   procedure No_Experience_In_The_Bytes (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Without : constant Base.Base := Sample;
      B       : Base.Base := Without;
      E       : Experiences.Experience;
      Cue     : Fragments.Trigger;
      Items   : Experiences.Experience_Vectors.Vector;
   begin
      Cue.Id := +"t-memory";
      Cue.Terms.Append (+"solin git");
      E.What.Id   := +"e-memory";
      E.What.Text := +"It was sunny.";
      E.What.Triggers.Append (Cue);
      Items.Append (E);
      Base.Set_Experiences (B, Items);
      Assert (not Base.Holders (B, "solin").Is_Empty, "the base holds it");
      Assert
        (To_Bytes (B) = To_Bytes (Without),
         "neither its text, its id nor its words are written");
      Assert
        (Ada.Strings.Fixed.Index (To_Bytes (B), "e-a") > 0,
         "the uses are");
   end No_Experience_In_The_Bytes;

   procedure Another_Version (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Bytes : String := To_Bytes (Sample);
   begin
      Assert (Bytes (1 .. 8) = "SYNBRAIN", "the magic bytes");
      Assert (Bytes (9) = Character'Val (Version), "the version");
      Bytes (9) := Character'Val (Version + 1);
      Assert (not Is_Read (Bytes), "a later version");
      Bytes (9) := Character'Val (Version - 1);
      Assert (not Is_Read (Bytes), "an earlier version");
   end Another_Version;

   procedure A_Wrong_Length (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Bytes : constant String := To_Bytes (Sample);
   begin
      for Length in 0 .. Bytes'Length - 1 loop
         Assert
           (not Is_Read (Bytes (1 .. Length)), "cut after" & Length'Image);
      end loop;
      Assert (not Is_Read (Bytes & ' '), "one byte too many");
   end A_Wrong_Length;

   procedure One_Byte_Changed (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Bytes : String := To_Bytes (Sample);
   begin
      for C of Bytes loop
         declare
            Before : constant Character := C;
         begin
            C := Character'Val ((Character'Pos (C) + 1) mod 256);
            Assert (not Is_Read (Bytes), "a changed byte is noticed");
            C := Before;
         end;
      end loop;
      Assert (Is_Read (Bytes), "unchanged again");
   end One_Byte_Changed;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Base_Format");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, There_And_Back'Access, "There and back");
      Register_Routine
        (T, No_Experience_In_The_Bytes'Access,
         "No experience is in the bytes");
      Register_Routine (T, Another_Version'Access, "Another version");
      Register_Routine (T, A_Wrong_Length'Access, "A wrong length");
      Register_Routine (T, One_Byte_Changed'Access, "One byte changed");
   end Register_Tests;

end Synapse.Brain.Base_Format.Tests;
