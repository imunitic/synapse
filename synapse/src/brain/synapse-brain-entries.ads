with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Brain.Fragments;
with Synapse.Core.Options;
with Synapse.Core.Text_Lists;

--  The entries of the record: what happened in the episodes, each as one line
--  of JSON.

package Synapse.Brain.Entries is

   use Ada.Strings.Unbounded;

   --  What an entry records.
   type Entry_Kind is
     (
      --  An episode began, or went on with an empty context.
      Episode_Began,

      --  A fragment or a pointer to a note was shown because of a trigger.
      Fired,

      --  A pinned fragment held something back once.
      Stopped,

      --  A fragment or a note was opened, asked for or acted on.
      Used,

      --  The brain and the vault were searched; a Gap found nothing.
      Searched, Gap,

      --  A note was written, renamed or deleted.
      Note_Changed,

      --  A fragment is new, or replaces the one with the same id.
      Fragment_Made,

      --  A nap took in how an item begins, as a new fragment or in place of
      --  the one it made before.
      Taken_In,

      --  A fragment got a trigger, or lost one.
      Trigger_Set, Trigger_Dropped,

      --  A person pinned a fragment, or took the pin away. A Pinned for one
      --  that is pinned already only changes its severity.
      Pinned, Unpinned,

      --  A fragment is no longer true; another took its place.
      Retired,

      --  Two fragments contradict each other, for a person to decide.
      Contradiction,

      --  Two fragments say the same: Other went into Target.
      Joined,

      --  When Target was shown, a single word brings up Other, because
      --  Target is mostly used together with it; or no longer.
      Linked, Unlinked,

      --  The trace of an episode was replayed.
      Replayed,

      --  A sleep run started.
      Slept,

      --  A sleep run asked a model.
      Asked,

      --  A sleep run took from a note what is worth a fragment. At_Time is
      --  when it read the note.
      Condensed,

      --  A sleep run asked whether two fragments contradict each other.
      Compared,

      --  An episode wrote an experience. Its text is never in the record, so
      --  that it is gone when the experience is deleted.
      Remembered,

      --  A run in the background brought the stand of the topic up to the
      --  step Count of the trace, or found that it was still right.
      Stand_Read,

      --  A person or an episode deleted the fragment or the experience Target.
      --  Other is the locator of the note a fragment came from, or "".
      Forgotten,

      --  A run in the background wrote the stand Target.
      Stand_Written,

      --  The intention Target is new, or replaces the one with the same id.
      --  Like that of an experience, its text is never in the record.
      Intention_Made,

      --  The intention Target is gone. A done one may have left the
      --  experience Other. A missed one was not done in time.
      Intention_Done, Intention_Dropped, Intention_Missed);

   --  The kinds that say an intention is gone.
   subtype Intention_End is
     Entry_Kind range Intention_Done .. Intention_Missed;

   --  Numbers of steps in a trace, counted from 1.
   package Step_Numbers is new Ada.Containers.Vectors (Positive, Positive);

   --  One entry, with the members its kind uses. The default is there so that
   --  a vector can hold entries of every kind.
   type Item (Kind : Entry_Kind := Episode_Began) is record
      --  RFC 3339.
      At_Time : Unbounded_String;

      Origin  : Unbounded_String;
      Episode : Unbounded_String;
      Topic   : Unbounded_String;

      --  Without `others`, so that a new kind does not compile until its
      --  members are decided.
      case Kind is
         when Episode_Began =>
            Cleared    : Boolean := False;
            Trace : Unbounded_String;

         when Searched | Gap =>
            Query : Unbounded_String;

         when Fragment_Made | Taken_In =>
            Made : Fragments.Fragment;

         when Replayed | Stand_Read =>
            --  How many steps were read, from the first one on.
            Count : Natural := 0;

            case Kind is
               when Replayed =>
                  --  Those since the last replay in which something was
                  --  corrected, counted from 1 in the whole trace.
                  Corrections : Step_Numbers.Vector;

               when others =>
                  null;
            end case;

         when Slept =>
            --  The report file.
            Text : Unbounded_String;

         when Asked =>
            Cost : Natural := 0;

         when Fired | Stopped | Used | Note_Changed | Trigger_Set
            | Trigger_Dropped | Pinned | Unpinned | Retired | Contradiction
            | Joined | Linked | Unlinked | Condensed | Compared
            | Remembered | Forgotten | Stand_Written | Intention_Made
            | Intention_Done | Intention_Dropped | Intention_Missed =>
            --  A fragment id. For Fired and Used also a locator, and for
            --  Note_Changed and Condensed always one. For Remembered and
            --  Stand_Written, and also for Fired, Used and Forgotten, the id
            --  of an experience. For the four kinds of an intention, and also
            --  for Fired and Stopped, the id of an intention.
            Target : Unbounded_String;

            case Kind is
               when Note_Changed | Retired | Contradiction | Joined | Linked
                  | Unlinked | Compared | Forgotten | Intention_Done =>
                  --  The new locator of a renamed note, the note of a
                  --  Forgotten fragment, the other fragment, or the experience
                  --  of a done intention. "" for a Retired one that nothing
                  --  replaced, and for an intention that left none.
                  Other : Unbounded_String;

               when Fired | Stopped | Trigger_Dropped =>
                  --  "" for a Stopped, and for a Fired without a trigger.
                  Trigger_Id : Unbounded_String;

                  --  For Fired and Stopped: the telling words of the fragment
                  --  that stood in the text already.
                  There : Core.Text_Lists.Set;

               when Used =>
                  --  What was searched for on purpose when a search found the
                  --  target, or "" when it was opened or acted on.
                  Found_By : Unbounded_String;

               when Trigger_Set =>
                  New_Trigger : Fragments.Trigger;

               when Pinned =>
                  Severity : Brain.Severity := Warn;

               when others =>
                  null;
            end case;
      end case;
   end record;

   --  Entries in the order of the record.
   package Entry_Vectors is new Ada.Containers.Vectors (Positive, Item);

   --  An entry that may be missing.
   package Item_Options is new Synapse.Core.Options (Item);

   --  An entry, or nothing.
   subtype Maybe_Item is Item_Options.Option;

   --  The name of a severity in the record: "warn" or "ask".
   function Image (S : Severity) return String;

   --  E as one line of JSON, without a line feed. A member with its default
   --  value is left out. Secrets are taken out of everything that is free
   --  text: Query, Found_By, Text, and the text, title, version and terms of
   --  a fragment. Ids and locators stay as they are. A byte that is not UTF-8
   --  becomes U+FFFD.
   function To_Line (E : Item) return String;

   --  The entry in Line, or nothing when it is no JSON object, has an unknown
   --  kind or a member of the wrong type. A member that is unknown or belongs
   --  to another kind is ignored.
   function From_Line (Line : String) return Maybe_Item;

end Synapse.Brain.Entries;
