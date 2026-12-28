with GNAT.OS_Lib;

with Synapse.Adapters.Brain_Settings;
with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Fragments;
with Synapse.Brain.Personalities;
with Synapse.Brain.Record_File;
with Synapse.Brain.Store;
with Synapse.Core.Text_Lists;
with Synapse.Test_Repo;
with Synapse.Test_Vault;

package body Synapse.Test_Brain is

   use Ada.Strings.Unbounded;
   use Synapse.Test_Scratch;

   package Entries renames Synapse.Brain.Entries;
   package Fragments renames Synapse.Brain.Fragments;
   package Store renames Synapse.Brain.Store;

   use type Entries.Entry_Kind;
   use type Synapse.Brain.Experiences.Experience_Kind;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   function Root (Dir : Scratch) return String is
     (Path (Dir, Synapse.Test_Repo.Root_Rel));

   procedure Add (Dir : Scratch; E : Entries.Item) is
   begin
      if not Store.Add
               (Root (Dir), Entries.Entry_Vectors.To_Vector (E, 1))
      then
         raise Program_Error with "the record cannot be written";
      end if;
   end Add;

   procedure Use_Brain
     (F   : in out Synapse.Test_Environment.Fixture; Dir : Scratch) is
   begin
      Synapse.Test_Vault.Use_Vault (F, Dir);
      F.Vars.Set ("SYNAPSE_WORK_DIR", Root (Dir));
      F.Clock.Now := +"2026-12-23T10:00:00+01:00";
   end Use_Brain;

   procedure Learn
     (Dir     : Scratch;
      Name    : String;
      Cue     : String;
      Any     : Boolean := True;
      State   : Synapse.Brain.Situation := Synapse.Brain.Neither;
      Foreign : Boolean := False;
      Topic   : String  := "";
      Text    : String  := "")
   is
      T : Fragments.Trigger;
      F : Fragments.Fragment;
   begin
      T.Id := +("t-" & Name);
      T.Terms := Synapse.Core.Text_Lists.Vectors.To_Vector (+Cue, 1);
      T.Any := Any;
      T.State := State;
      F.Id := +("f-" & Name);
      F.Text := +(if Text = "" then "Text of " & Name else Text);
      F.Source := +"episode claude:s0";
      F.Foreign := Foreign;
      F.Topic := +Topic;
      F.Triggers.Append (T);
      Add (Dir, (Kind => Entries.Fragment_Made, Made => F, others => <>));
   end Learn;

   procedure Pin
     (Dir      : Scratch;
      Name     : String;
      Severity : Synapse.Brain.Severity := Synapse.Brain.Warn) is
   begin
      Add
        (Dir,
         (Kind     => Entries.Pinned,
          Target   => +("f-" & Name),
          Severity => Severity,
          others   => <>));
   end Pin;

   procedure Remember
     (Dir     : Scratch;
      Matter      : String;
      Id          : out Unbounded_String;
      Kind        : Synapse.Brain.Experiences.Experience_Kind :=
        Synapse.Brain.Experiences.Happened;
      Topic       : String := "";
      Session     : String := "s0";
      Changed     : String := "2026-12-22T10:00:00+01:00";
      Marked      : String := "";
      Private_One : Boolean := False)
   is
      Settings : constant Synapse.Adapters.Brain_Settings.Settings :=
        (others => <>);
      E        : Synapse.Brain.Experiences.Experience;
      T        : Fragments.Trigger;
      Why      : Unbounded_String;
   begin
      E.Kind := Kind;
      E.What.Text := +("Memory of " & Matter);
      E.What.Source :=
        +Fragments.Episode_Source ("claude", Session);
      E.What.Topic := +Topic;
      E.What.Is_Private := Private_One;
      E.Made := +Changed;
      E.Changed := +Changed;
      if Kind /= Synapse.Brain.Experiences.Stand then
         E.What.Title := +Matter;
         T.Terms := Synapse.Core.Text_Lists.Vectors.To_Vector (+Matter, 1);
         E.What.Triggers.Append (T);
      end if;
      Store.Remember (Root (Dir), E, "", Settings, Id, Why);
      if Why = "" and then Marked /= "" then
         Store.Mark (Root (Dir), To_String (Id), Marked, Why);
      end if;
      if Why /= "" then
         raise Program_Error with To_String (Why);
      end if;
   end Remember;

   procedure Seed (Dir : Scratch; Text : String) is
      Why : Unbounded_String;
   begin
      Store.Seed_Personality
        (Root (Dir), Text, "2026-12-19T10:00:00+01:00", Why);
      if Why /= "" then
         raise Program_Error with To_String (Why);
      end if;
   end Seed;

   procedure Show_Trait
     (Dir : Scratch; Text : String; Sessions : Positive := 3)
   is
      package Personalities renames Synapse.Brain.Personalities;

      Settings : constant Synapse.Adapters.Brain_Settings.Settings :=
        (others => <>);
      Seen     : Personalities.Sighting_Vectors.Vector;
      Added    : Personalities.Change_Vectors.Vector;
      Why      : Unbounded_String;
   begin
      for I in 1 .. Sessions loop
         declare
            Digit : constant Character := Character'Val (47 + I);
         begin
            Seen.Append
              (Personalities.Sighting'
                 (Text    => +Text,
                  Episode => +Fragments.Episode_Source ("claude", [Digit]),
                  Shown   => +("2026-12-2" & Digit & "T10:00:00+01:00"),
                  others  => <>));
         end;
      end loop;
      Store.Notice_Traits
        (Root (Dir), Seen, "2026-12-23T09:00:00+01:00", Settings, Added,
         Why);
      if Why /= "" then
         raise Program_Error with To_String (Why);
      end if;
   end Show_Trait;

   procedure Clear_Session (Dir : Scratch; Session : String) is
   begin
      Add
        (Dir,
         (Kind    => Entries.Episode_Began,
          Episode => +Session,
          Cleared => True,
          others  => <>));
   end Clear_Session;

   procedure Break_Base (Dir : Scratch) is
   begin
      Synapse.Adapters.File_Bytes.Write
        (Store.Base_Path (Root (Dir)), "no base");
   end Break_Base;

   procedure Lock_Record (Dir : Scratch) is
   begin
      GNAT.OS_Lib.Set_Non_Writable (Store.Record_Path (Root (Dir)));
   end Lock_Record;

   procedure Unlock_Record (Dir : Scratch) is
   begin
      GNAT.OS_Lib.Set_Writable (Store.Record_Path (Root (Dir)));
   end Unlock_Record;

   function Recorded
     (Dir : Scratch; Kind : Entries.Entry_Kind)
      return Entries.Entry_Vectors.Vector
   is
      Read   : Entries.Entry_Vectors.Vector;
      Next   : Natural;
      Result : Entries.Entry_Vectors.Vector;
   begin
      Synapse.Brain.Record_File.Read_From
        (Store.Record_Path (Root (Dir)), 0, Read, Next);
      for E of Read loop
         if E.Kind = Kind then
            Result.Append (E);
         end if;
      end loop;
      return Result;
   end Recorded;

end Synapse.Test_Brain;
