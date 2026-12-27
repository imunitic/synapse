with Ada.Strings.Unbounded;

with Synapse.Adapters.Brain_Settings;
with Synapse.Brain.Base;
with Synapse.Brain.Base_Format;
with Synapse.Brain.Entries;
with Synapse.Brain.Experiences;
with Synapse.Brain.Fragments;
with Synapse.Brain.Intentions;
with Synapse.Brain.Personalities;
with Synapse.Brain.Source;
with Synapse.Core.Text_Lists;

--  The brain on disk: the record, the base, the experiences, the intentions,
--  the personality and what belongs to them, in one folder. Every program
--  reaches these files through this unit.
--
--  The experiences and the intentions are each in a file of their own, which
--  is rewritten as a whole, and nowhere else. So one that is deleted is gone.
--
--  The personality is a file of changes that only grows. It is no part of the
--  base and of what Open gives.
--
--  Root is always that of Adapters.Work_Dirs. With "", which is no root,
--  there is no brain and nothing is written. Nothing here raises.

package Synapse.Brain.Store is

   use Ada.Strings.Unbounded;

   --  Where things are under Root.
   function Folder (Root : String) return String is (Root & "/brain");
   --  The file of the record.
   function Record_Path (Root : String) return String is
     (Folder (Root) & "/record.jsonl");
   --  The file of the base.
   function Base_Path (Root : String) return String is
     (Folder (Root) & "/base.bin");
   --  The lock a nap holds.
   function Nap_Lock (Root : String) return String is
     (Folder (Root) & "/nap.lock");
   --  The lock a sleep holds.
   function Sleep_Lock (Root : String) return String is
     (Folder (Root) & "/sleep.lock");

   --  When a sleep that holds the lock and has not renewed it counts as dead.
   --  All kinds of sleep share the lock, so they need the same time.
   Sleep_Stale_After : constant Duration := 2.0 * 3_600.0;

   --  There while a run writes the stand of Topic.
   function Stand_Lock (Root, Topic : String) return String is
     (Folder (Root) & "/stand-" & Fragments.Short_Hash (Topic) & ".lock");

   --  A run that takes longer may be overtaken. Its stand is then refused,
   --  because it has the id of the old one.
   Stand_Stale_After : constant Duration := 600.0;

   --  The file of the experiences.
   function Experience_Path (Root : String) return String is
     (Folder (Root) & "/experience.jsonl");
   --  The lock for changing the experiences.
   function Experience_Lock (Root : String) return String is
     (Folder (Root) & "/experience.lock");
   --  The file of the intentions.
   function Intention_Path (Root : String) return String is
     (Folder (Root) & "/intention.jsonl");
   --  The lock for changing the intentions.
   function Intention_Lock (Root : String) return String is
     (Folder (Root) & "/intention.lock");
   --  The file of the changes of the personality.
   function Personality_Path (Root : String) return String is
     (Folder (Root) & "/personality.jsonl");
   --  The lock for changing the personality.
   function Personality_Lock (Root : String) return String is
     (Folder (Root) & "/personality.lock");
   --  The folder of the reports.
   function Reports (Root : String) return String is
     (Folder (Root) & "/reports");

   --  The report of the sleep runs of Date, as in `2026-01-31`.
   function Report_Path (Root, Date : String) return String is
     (Reports (Root) & "/" & Date & ".md");

   --  What there is of a brain under a root.
   type State is
     (
      --  There is a base, a record or intentions.
      Ready,

      --  There is none of them.
      No_Brain,

      --  There is a base, but of another version or damaged. The next nap
      --  builds it again.
      Unreadable);

   --  The brain as it was read.
   type Opened is record
      State : Store.State := No_Brain;

      --  Everything the record says, also what no nap has worked in yet.
      --  Empty unless Ready. Before the first nap its Built is "" and it
      --  knows no names of the source. The experiences are in it when
      --  Settings.Experience is on, the intentions in any case.
      Base : Synapse.Brain.Base.Base;

      --  The offset in the record after what Base knows.
      Next : Natural := 0;
   end record;

   --  Reads the brain under Root.
   function Open
     (Root : String; Settings : Adapters.Brain_Settings.Settings)
      return Opened;

   --  The base as the last nap left it, or nothing when it is missing or
   --  Unreadable. A nap replaces the file as a whole, so this is the last
   --  good one while another is written.
   function Current_Base (Root : String) return Base_Format.Maybe_Base;

   --  Appends Items to the record, and creates the folder when it is missing.
   --  Whether everything was written.
   function Add
     (Root : String; Items : Entries.Entry_Vectors.Vector) return Boolean;

   --  Adds Text to the report of Date, which is created when it is missing.
   --  What is in it stays on top. Whether it was written.
   function Add_Report (Root, Date, Text : String) return Boolean;

   --  How many bytes of the record may wait for a nap.
   Most_Waiting : constant := 64 * 1_024;

   --  Whether more than that waits, or the base is Unreadable. Known is what
   --  Open gave for Root, so that a hook reads the base only once.
   function Nap_Due (Root : String; Known : Opened) return Boolean;

   --  Held: another nap is at work, which is no error.
   type Nap_Result is (Done, Held, Failed);

   --  Works what is new in the record and in From into a new base. Now and
   --  Stopwords are those of Naps.Napped. Without a base that can be read it
   --  is a rebuild in any case. When it fails, the old base stays.
   --
   --  What Naps.Intakes gives is added to the record after that, so Open knows
   --  it and the next nap works it in. When it cannot be added, the next nap
   --  tries again.
   --
   --  With Settings.Experience on, the experiences grow old too, and the uses
   --  of those that are gone are dropped. When another program is writing them
   --  they are left to the next nap.
   function Run_Nap
     (Root      : String;
      From      : in out Source.Source'Class;
      Now       : String;
      Rebuild   : Boolean;
      Stopwords : Core.Text_Lists.Set;
      Settings  : Adapters.Brain_Settings.Settings) return Nap_Result;

   --  The four below change the file of the experiences. Why is "" when it was
   --  done, and else says what is against it, for a person.

   --  Works New_One in as Experiences.Remember does. With By_Episode it adds a
   --  Remembered to the record, which says that the episode kept experience
   --  itself, and else a Stand_Written. Id is that of the experience, "" when
   --  Why is not.
   procedure Remember
     (Root       : String;
      New_One    : Experiences.Experience;
      Replaces   : String;
      Settings   : Adapters.Brain_Settings.Settings;
      Id, Why    : out Unbounded_String;
      By_Episode : Boolean := True);

   --  Deletes the experience Id, and adds a Forgotten to the record.
   procedure Forget (Root, Id, Now : String; Why : out Unbounded_String);

   --  Takes the mark of a candidate away, as Experiences.Unmark does.
   procedure Unmark (Root, Id, Now : String; Why : out Unbounded_String);

   --  Makes the experience Id a candidate since Now.
   procedure Mark (Root, Id, Now : String; Why : out Unbounded_String);

   --  The intentions there are, whatever the state of the base. Fine is False
   --  when their file is there and cannot be read.
   procedure Read_Intentions
     (Root  : String;
      Items : out Intentions.Intention_Vectors.Vector;
      Fine  : out Boolean);

   --  The two below change the file of the intentions. Why is "" when it was
   --  done, and else says what is against it, for a person.

   --  Works New_One in as Intentions.Remember does, and adds an
   --  Intention_Made to the record. Id is that of the intention, "" when Why
   --  is not.
   procedure Remember_Intention
     (Root     : String;
      New_One  : Intentions.Intention;
      Settings : Adapters.Brain_Settings.Settings;
      Id, Why  : out Unbounded_String);

   --  Deletes the intention Id, and adds to the record that it ended as How.
   --  Experience is the one a done intention left, or "".
   procedure Forget_Intention
     (Root, Id, Now : String;
      How           : Entries.Intention_End;
      Why           : out Unbounded_String;
      Experience    : String := "");

   --  Deletes every intention of exactly Topic that is missed on Today, a date
   --  as in `2026-01-31`, and adds an Intention_Missed to the record for each.
   --  Taken are those, so each is given to one caller only. It is empty when
   --  the file cannot be changed.
   procedure Take_Missed
     (Root, Topic, Today, Now : String;
      Taken                   : out Intentions.Intention_Vectors.Vector);

   --  Every change of the personality, or none when there is no file.
   function Personality_Changes
     (Root : String) return Personalities.Change_Vectors.Vector;

   --  The three below write one after the other: each waits for the one
   --  before it, so none is lost and the last one wins. Why is "" when it was
   --  done.

   --  Refuses when there is a personality.
   procedure Seed_Personality
     (Root, Text, Now : String; Why : out Unbounded_String);

   --  Works Seen in as Personalities.Notice does. Added is what came to the
   --  file. Refuses when there is no personality.
   procedure Notice_Traits
     (Root     : String;
      Seen     : Personalities.Sighting_Vectors.Vector;
      Now      : String;
      Settings : Adapters.Brain_Settings.Settings;
      Added    : out Personalities.Change_Vectors.Vector;
      Why      : out Unbounded_String);

   --  To is a date, or "" for the seed. Refuses when there is no personality,
   --  or none yet on that date.
   procedure Reset_Personality
     (Root, To, Now : String; Why : out Unbounded_String);

end Synapse.Brain.Store;
