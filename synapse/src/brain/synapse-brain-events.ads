with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Brain_Settings;
with Synapse.Brain.Base;
with Synapse.Brain.Entries;
with Synapse.Core.Text_Lists;

--  What happened in the brain, as a person would tell it. An event is made of
--  one or more entries of the record; those that only the runs in the
--  background need give none. A use that a deep sleep finds in an old episode
--  counts in the story, but is no event.
--
--  The entries name a trigger only by its id. So a reader replays the record
--  from its beginning and knows at each entry what the base held then.

package Synapse.Brain.Events is

   use Ada.Strings.Unbounded;

   --  What happened, as a person would name it.
   type Event_Kind is
     (Came_Up, Used, Stopped, Asked, Found_Nothing, Learned, Corrected,
      Remembered, Forgotten, Pinned, Unpinned, Cue_Added, Cue_Dropped,
      Joined, Linked, Unlinked, Slept, Done);

   --  In lower case, as in "came_up".
   function Image (K : Event_Kind) return String;

   --  One thing that happened.
   type Event is record
      Kind    : Event_Kind := Came_Up;

      --  RFC 3339.
      At_Time : Unbounded_String;

      --  Where it happened, else that of what it is about.
      Topic   : Unbounded_String;

      Origin  : Unbounded_String;
      Episode : Unbounded_String;

      --  What it is about, and the other one of a Corrected (the new one),
      --  Joined (the one that is gone), Linked, Unlinked or Done (the
      --  experience the intention left, if any).
      Id      : Unbounded_String;
      Other   : Unbounded_String;

      --  The words of the cue, with a space between them, or "".
      Cue     : Unbounded_String;

      --  Of an Asked and a Found_Nothing.
      Query   : Unbounded_String;
   end record;

   --  Events in the order they happened.
   package Event_Vectors is new Ada.Containers.Vectors (Positive, Event);

   --  What happened to one fragment, experience or intention so far.
   type Story is record
      Uses       : Natural := 0;
      Last_Used  : Unbounded_String;

      --  When it last came up, and the cue that woke it then, or "".
      Last_Woken : Unbounded_String;
      Last_Cue   : Unbounded_String;
   end record;

   --  Knows what the entries before said. Empty by default.
   type Reader is private;

   --  Works Items in, in their order, and gives their events. Known and
   --  Intended are the experiences and the intentions there are now, whose
   --  cues are not in the record.
   procedure Take
     (R        : in out Reader;
      Items    : Entries.Entry_Vectors.Vector;
      Known    : Base.Experience_Maps.Map;
      Intended : Base.Intention_Maps.Map;
      Settings : Adapters.Brain_Settings.Settings;
      Found    : out Event_Vectors.Vector);

   --  That of Id, or an empty one when nothing happened to it. A fragment that
   --  was deleted and is learned again starts with an empty one.
   function Story_Of (R : Reader; Id : String) return Story;

   --  How often the cue of an experience or an intention brought it up, and
   --  how often a use in the same episode followed. The base counts only
   --  those of fragments.
   function Count_Of (R : Reader; Trigger_Id : String) return Base.Count;

private

   --  Something came up in an episode.
   type Waking is record
      --  The cue of the last time.
      Cue     : Unbounded_String;

      --  The triggers of an experience or an intention that no use has
      --  followed yet, once for each time.
      Waiting : Core.Text_Lists.Vector;
   end record;

   --  Wakings by episode and id.
   package Waking_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Waking);
   --  Stories by id.
   package Story_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Story);

   --  What a reader holds between two calls of Take.
   type Reader is record
      B : Base.Base;

      --  By id.
      Stories : Story_Maps.Map;

      --  By the id of a trigger of an experience or an intention.
      Counts : Base.Count_Maps.Map;

      --  By episode and id.
      Wakings : Waking_Maps.Map;

      --  The entry that was worked in last.
      Previous : Entries.Item;
   end record;

end Synapse.Brain.Events;
