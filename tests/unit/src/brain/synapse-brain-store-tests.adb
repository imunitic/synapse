with AUnit.Assertions;

with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Fragments;
with Synapse.Brain.Memory_Source;
with Synapse.Brain.Record_File;
with Synapse.Test_Scratch;

package body Synapse.Brain.Store.Tests is

   use Ada.Strings.Unbounded;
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
      F.Source := +"session claude s1";
      F.Triggers.Append (T);
      return
        Entries.Entry_Vectors.To_Vector
          ((Kind => Entries.Fragment_Made, Session => +"s1", Made => F,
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

   procedure Two_Sessions_Append_At_Once (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Each : constant := 500;
      Dir  : constant Scratch := Make;
      Root : constant String  := Path (Dir, "work");

      task type Session (Letter : Character) is
         entry Finish (Fine : out Boolean);
      end Session;

      task body Session is
         All_Written : Boolean := True;
      begin
         for I in 1 .. Each loop
            declare
               E : Entries.Item (Entries.Searched);
            begin
               E.Session := +[Letter];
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
      end Session;

      A, B  : Boolean;
      Items : Entries.Entry_Vectors.Vector;
      Next  : Natural;
      Seen  : array (Character range 'a' .. 'b') of Natural :=
        [others => 0];
   begin
      declare
         First  : Session ('a');
         Second : Session ('b');
      begin
         First.Finish (A);
         Second.Finish (B);
      end;
      Assert (A and then B, "every batch was written");
      Record_File.Read_From (Record_Path (Root), 0, Items, Next);
      Assert
        (Natural (Items.Length) = 2 * Each, "read:" & Items.Length'Image);
      --  In the order each session wrote them, and whole.
      for E of Items loop
         declare
            Letter : constant Character := Element (E.Session, 1);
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
   end Two_Sessions_Append_At_Once;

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
      Assert (Add (Root, Made ("three")), "a session goes on");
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
        (T, The_Record_Counts_Before_And_After_A_Nap'Access,
         "The record counts before and after a nap");
      Register_Routine
        (T, A_Base_That_Cannot_Be_Read'Access, "A base that cannot be read");
      Register_Routine
        (T, A_Nap_Is_Due_After_Enough'Access, "A nap is due after enough");
      Register_Routine (T, One_Nap_At_A_Time'Access, "One nap at a time");
      Register_Routine
        (T, A_New_Record_Beside_An_Old_Base'Access,
         "A new record beside an old base");
      Register_Routine
        (T, Two_Sessions_Append_At_Once'Access,
         "Two sessions append at once");
      Register_Routine
        (T, A_Crash_In_The_Middle_Of_A_Write'Access,
         "A crash in the middle of a write");
      Register_Routine
        (T, A_Base_Replaced_While_It_Is_Read'Access,
         "A base replaced while it is read");
   end Register_Tests;

end Synapse.Brain.Store.Tests;
