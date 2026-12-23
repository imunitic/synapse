with Ada.Strings.Unbounded;

with GNAT.OS_Lib;

with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Fragments;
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
      Project : String  := "")
   is
      T : Fragments.Trigger;
      F : Fragments.Fragment;
   begin
      T.Id := +("t-" & Name);
      T.Terms := Synapse.Core.Text_Lists.Vectors.To_Vector (+Cue, 1);
      T.Any := Any;
      T.State := State;
      F.Id := +("f-" & Name);
      F.Text := +("Text of " & Name);
      F.Source := +"session claude s0";
      F.Foreign := Foreign;
      F.Project := +Project;
      F.Triggers.Append (T);
      Add (Dir, (Kind => Entries.Fragment_Made, Made => F, others => <>));
   end Learn;

   procedure Pin (Dir : Scratch; Name : String) is
   begin
      Add
        (Dir,
         (Kind => Entries.Pinned, Target => +("f-" & Name), others => <>));
   end Pin;

   procedure Clear_Session (Dir : Scratch; Session : String) is
   begin
      Add
        (Dir,
         (Kind    => Entries.Session_Started,
          Session => +Session,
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
