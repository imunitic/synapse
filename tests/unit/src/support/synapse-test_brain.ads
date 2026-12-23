with Ada.Strings.Unbounded;

with Synapse.Brain.Entries;
with Synapse.Brain.Experiences;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;

--  A brain on disk for a hook under test: its record is written entry by
--  entry, in the work directory `Dir/wroot`.
package Synapse.Test_Brain is

   --  Points the variables of F at the vault, the home and the work directory
   --  of Dir. There is no brain yet.
   procedure Use_Brain
     (F   : in out Synapse.Test_Environment.Fixture;
      Dir : Synapse.Test_Scratch.Scratch);

   --  The fragment "f-" with Name, with Text or else "Text of " and Name. Its
   --  one trigger is Cue, and it is general knowledge without a Topic.
   procedure Learn
     (Dir     : Synapse.Test_Scratch.Scratch;
      Name    : String;
      Cue     : String;
      Any     : Boolean := True;
      State   : Synapse.Brain.Situation := Synapse.Brain.Neither;
      Foreign : Boolean := False;
      Topic   : String  := "";
      Text    : String  := "");

   procedure Pin
     (Dir      : Synapse.Test_Scratch.Scratch;
      Name     : String;
      Severity : Synapse.Brain.Severity := Synapse.Brain.Warn);

   --  Writes an experience of the claude session Session, changed at Changed,
   --  with "Memory of " and Matter as its text and the matter as its trigger.
   --  A Stand has no matter, so there Matter is only in the text. With a
   --  Marked it is a candidate since then.
   procedure Remember
     (Dir     : Synapse.Test_Scratch.Scratch;
      Matter      : String;
      Id          : out Ada.Strings.Unbounded.Unbounded_String;
      Kind        : Synapse.Brain.Experiences.Experience_Kind :=
        Synapse.Brain.Experiences.Happened;
      Topic       : String := "";
      Session     : String := "s0";
      Changed     : String := "2026-12-22T10:00:00+01:00";
      Marked      : String := "";
      Private_One : Boolean := False);

   --  Starts the personality with the seed Text.
   procedure Seed (Dir : Synapse.Test_Scratch.Scratch; Text : String);

   --  The trait Text shows in so many claude sessions, each on a day of its
   --  own from 2026-12-20 on. With three it enters the personality.
   procedure Show_Trait
     (Dir      : Synapse.Test_Scratch.Scratch;
      Text     : String;
      Sessions : Positive := 3);

   --  The session goes on with an empty context.
   procedure Clear_Session
     (Dir : Synapse.Test_Scratch.Scratch; Session : String);

   --  Puts a base there that cannot be read.
   procedure Break_Base (Dir : Synapse.Test_Scratch.Scratch);

   --  Makes the record one that can be read but not written, or takes that
   --  back.
   procedure Lock_Record (Dir : Synapse.Test_Scratch.Scratch);
   procedure Unlock_Record (Dir : Synapse.Test_Scratch.Scratch);

   --  The entries of Kind in the record, in their order.
   function Recorded
     (Dir  : Synapse.Test_Scratch.Scratch;
      Kind : Synapse.Brain.Entries.Entry_Kind)
      return Synapse.Brain.Entries.Entry_Vectors.Vector;

end Synapse.Test_Brain;
