with Ada.Characters.Handling;

with Synapse.Brain.Experiences;
with Synapse.Brain.Fragments;

package body Synapse.Brain.Events is

   use all type Entries.Entry_Kind;

   function Image (K : Event_Kind) return String is
     (Ada.Characters.Handling.To_Lower (K'Image));

   function Is_Experience (Id : Unbounded_String) return Boolean is
     (Head (Id, 2) = "e-");

   function Is_Intention (Id : Unbounded_String) return Boolean is
     (Head (Id, 2) = "i-");

   --  Whether Id is one of the brain's own, and not the locator of a note.
   function Is_Memory (Id : Unbounded_String) return Boolean is
     (Head (Id, 2) = "f-" or else Is_Experience (Id)
      or else Is_Intention (Id));

   function Waking_Key (Episode, Id : Unbounded_String) return String is
     (To_String (Episode) & Character'Val (10) & To_String (Id));

   function Words_Of (T : Fragments.Trigger) return Unbounded_String is
      Result : Unbounded_String;
   begin
      for Term of T.Terms loop
         if Result /= "" then
            Append (Result, ' ');
         end if;
         Append (Result, Term);
      end loop;
      return Result;
   end Words_Of;

   --  The words of the trigger of the fragment, experience or intention Id,
   --  or "" when nobody knows it any more.
   function Cue_Of
     (B              : Base.Base;
      Known          : Base.Experience_Maps.Map;
      Intended       : Base.Intention_Maps.Map;
      Id, Trigger_Id : Unbounded_String) return Unbounded_String
   is
      Key : constant String := To_String (Id);

      function Cue_In (F : Fragments.Fragment) return Unbounded_String is
      begin
         for T of F.Triggers loop
            if T.Id = Trigger_Id then
               return Words_Of (T);
            end if;
         end loop;
         return Null_Unbounded_String;
      end Cue_In;
   begin
      if Trigger_Id = "" then
         return Null_Unbounded_String;
      elsif B.Fragments.Contains (Key) then
         return Cue_In (B.Fragments (Key));
      elsif Known.Contains (Key) then
         return Cue_In (Known (Key).What);
      elsif Intended.Contains (Key) then
         return Cue_In (Intended (Key).What);
      end if;
      for L of B.Left loop
         if L.Trigger.Id = Trigger_Id then
            return Words_Of (L.Trigger);
         end if;
      end loop;
      return Null_Unbounded_String;
   end Cue_Of;

   function Topic_Of
     (B        : Base.Base;
      Known    : Base.Experience_Maps.Map;
      Intended : Base.Intention_Maps.Map;
      Id       : Unbounded_String) return Unbounded_String
   is
      Key : constant String := To_String (Id);
   begin
      return
        (if B.Fragments.Contains (Key) then B.Fragments (Key).Topic
         elsif Known.Contains (Key) then Known (Key).What.Topic
         elsif Intended.Contains (Key) then Intended (Key).What.Topic
         else Null_Unbounded_String);
   end Topic_Of;

   function Story_Of (R : Reader; Id : String) return Story is
     (if R.Stories.Contains (Id) then R.Stories (Id) else (others => <>));

   function Count_Of (R : Reader; Trigger_Id : String) return Base.Count is
     (if R.Counts.Contains (Trigger_Id) then R.Counts (Trigger_Id)
      else (others => <>));

   --  Other went into Target.
   procedure Join_Stories (R : in out Reader; Target, Other : String) is
      Into : Story := Story_Of (R, Target);
      Gone : constant Story := Story_Of (R, Other);

      function Is_Later (Left, Right : Unbounded_String) return Boolean is
        (Experiences.Instant (Left) > Experiences.Instant (Right));
   begin
      if not R.Stories.Contains (Other) then
         return;
      end if;
      Into.Uses := Into.Uses + Gone.Uses;
      if Is_Later (Gone.Last_Used, Into.Last_Used) then
         Into.Last_Used := Gone.Last_Used;
      end if;
      if Is_Later (Gone.Last_Woken, Into.Last_Woken) then
         Into.Last_Woken := Gone.Last_Woken;
         Into.Last_Cue   := Gone.Last_Cue;
      end if;
      R.Stories.Include (Target, Into);
      --  Empty and not gone, because Start_Anew looks for it.
      R.Stories.Include (Other, (others => <>));
   end Join_Stories;

   --  Whether F, which is about to be made, is new to the base. The id of a
   --  fragment comes from its text, so one that was deleted has the same id
   --  when it is learned again. One that was pushed out of the full list goes
   --  on where it was when the base still has the counts of its triggers.
   function Is_New (B : Base.Base; F : Fragments.Fragment) return Boolean is
     (not B.Fragments.Contains (To_String (F.Id))
      and then
        (for all T of F.Triggers => not B.Counts.Contains (To_String (T.Id))));

   --  Nothing has happened to Id yet. What came up under this id before was
   --  another one.
   procedure Start_Anew (R : in out Reader; Id : Unbounded_String) is
      Ending : constant String := Waking_Key (Null_Unbounded_String, Id);
      Gone   : Core.Text_Lists.Set;
   begin
      --  Each waking has left a story, so there is mostly nothing to look for.
      if not R.Stories.Contains (To_String (Id)) then
         return;
      end if;
      R.Stories.Delete (To_String (Id));
      for C in R.Wakings.Iterate loop
         if Tail (To_Unbounded_String (Waking_Maps.Key (C)), Ending'Length)
           = Ending
         then
            Gone.Include (Waking_Maps.Key (C));
         end if;
      end loop;
      for Key of Gone loop
         R.Wakings.Delete (Key);
      end loop;
   end Start_Anew;

   --  Counts E, a Fired of an experience or an intention.
   procedure Count_Firing (R : in out Reader; E : Entries.Item) is
      Trigger : constant String := To_String (E.Trigger_Id);
      Now     : Base.Count := Count_Of (R, Trigger);
   begin
      Now.Fired := Now.Fired + 1;
      R.Counts.Include (Trigger, Now);
      if E.Episode /= "" then
         R.Wakings (Waking_Key (E.Episode, E.Target)).Waiting.Append
           (E.Trigger_Id);
      end if;
   end Count_Firing;

   --  Every trigger that waits in W has helped.
   procedure Credit (R : in out Reader; W : in out Waking) is
   begin
      for Trigger of W.Waiting loop
         R.Counts (To_String (Trigger)).Helped :=
           R.Counts (To_String (Trigger)).Helped + 1;
      end loop;
      W.Waiting.Clear;
   end Credit;

   procedure Take
     (R        : in out Reader;
      Items    : Entries.Entry_Vectors.Vector;
      Known    : Base.Experience_Maps.Map;
      Intended : Base.Intention_Maps.Map;
      Settings : Adapters.Brain_Settings.Settings;
      Found    : out Event_Vectors.Vector)
   is
      --  Adds the event of E about Id. Topic is that of what it is about.
      procedure Add
        (E       : Entries.Item;
         Kind    : Event_Kind;
         Id      : Unbounded_String := Null_Unbounded_String;
         Topic   : Unbounded_String := Null_Unbounded_String;
         Other   : Unbounded_String := Null_Unbounded_String;
         Cue     : Unbounded_String := Null_Unbounded_String;
         Query   : Unbounded_String := Null_Unbounded_String) is
      begin
         Found.Append
           (Event'
              (Kind    => Kind,
               At_Time => E.At_Time,
               Topic   => (if E.Topic /= "" then E.Topic else Topic),
               Origin  => E.Origin,
               Episode => E.Episode,
               Id      => Id,
               Other   => Other,
               Cue     => Cue,
               Query   => Query));
      end Add;

      --  The same about the target of E.
      procedure Add_Target
        (E     : Entries.Item;
         Kind  : Event_Kind;
         Other : Unbounded_String := Null_Unbounded_String;
         Cue   : Unbounded_String := Null_Unbounded_String) is
      begin
         Add
           (E, Kind, E.Target, Topic_Of (R.B, Known, Intended, E.Target),
            Other => Other,
            Cue   => Cue);
      end Add_Target;

      --  Whether the entry before E is about the same waking. A lookup writes
      --  a Fired for each trigger that fits.
      function Goes_On (E : Entries.Item) return Boolean is
        (R.Previous.Kind = Fired
         and then R.Previous.Target = E.Target
         and then R.Previous.Episode = E.Episode
         and then R.Previous.At_Time = E.At_Time);

      procedure Wake (E : Entries.Item) is
         Id  : constant String := To_String (E.Target);
         Cue : constant Unbounded_String :=
           Cue_Of (R.B, Known, Intended, E.Target, E.Trigger_Id);
      begin
         if not Goes_On (E) then
            Add_Target (E, Came_Up, Cue => Cue);
            declare
               S : Story := Story_Of (R, Id);
            begin
               S.Last_Woken := E.At_Time;
               S.Last_Cue   := Cue;
               R.Stories.Include (Id, S);
            end;
            if E.Episode /= "" then
               declare
                  Key : constant String := Waking_Key (E.Episode, E.Target);
                  W   : Waking;
               begin
                  if R.Wakings.Contains (Key) then
                     W := R.Wakings (Key);
                  end if;
                  W.Cue := Cue;
                  R.Wakings.Include (Key, W);
               end;
            end if;
         end if;
         if (Is_Experience (E.Target) or else Is_Intention (E.Target))
           and then E.Trigger_Id /= ""
         then
            Count_Firing (R, E);
         end if;
      end Wake;

      --  E is a use of Id, which is its target or comes from it. It always
      --  counts, and is an event when Is_Told.
      procedure Use_One
        (E : Entries.Item; Id : Unbounded_String; Is_Told : Boolean)
      is
         Key : constant String := Waking_Key (E.Episode, Id);
         Cue : Unbounded_String;
         S   : Story := Story_Of (R, To_String (Id));
      begin
         if E.Episode /= "" and then R.Wakings.Contains (Key) then
            declare
               W : Waking := R.Wakings (Key);
            begin
               --  What a search found was not brought up by its cue.
               if E.Found_By = "" then
                  Cue := W.Cue;
               end if;
               Credit (R, W);
               R.Wakings.Include (Key, W);
            end;
         end if;
         if Is_Told then
            Add (E, Used, Id, Topic_Of (R.B, Known, Intended, Id), Cue => Cue);
         end if;
         S.Uses      := S.Uses + 1;
         S.Last_Used := E.At_Time;
         R.Stories.Include (To_String (Id), S);
      end Use_One;

      procedure Use_Target (E : Entries.Item; Is_Told : Boolean) is
      begin
         if Is_Memory (E.Target) then
            Use_One (E, E.Target, Is_Told);
         elsif E.Target /= "" then
            for F of R.B.Fragments loop
               if F.Source = E.Target then
                  Use_One (E, F.Id, Is_Told);
               end if;
            end loop;
         end if;
      end Use_Target;

      --  Whether the entry after the one at Place says that its search found
      --  nothing.
      function Found_None (Place : Positive) return Boolean is
        (Place < Items.Last_Index
         and then Items (Place + 1).Kind = Gap
         and then Items (Place + 1).Query = Items (Place).Query
         and then Items (Place + 1).At_Time = Items (Place).At_Time);

      --  Whether the use at Place was found by a deep sleep in an old episode.
      --  Its time is that of the sleep. The sleep writes such uses in one
      --  batch with what it learned from the episode, and a Replayed ends it.
      function Is_From_Replay (Place : Positive) return Boolean is
         E : constant Entries.Item := Items (Place);
      begin
         for I in Place + 1 .. Items.Last_Index loop
            exit when Items (I).Episode /= E.Episode
              or else Items (I).At_Time /= E.At_Time
              or else Items (I).Origin /= E.Origin;
            case Items (I).Kind is
               when Replayed =>
                  return True;
               when Entries.Used | Fragment_Made =>
                  null;
               when others =>
                  return False;
            end case;
         end loop;
         return False;
      end Is_From_Replay;

      --  Before E, the entry at Place, is worked into the base.
      procedure Look_At (E : Entries.Item; Place : Positive) is
      begin
         case E.Kind is
            when Fired =>
               if Is_Memory (E.Target) then
                  Wake (E);
               end if;

            when Entries.Used =>
               Use_Target (E, Is_Told => not Is_From_Replay (Place));

            when Entries.Stopped =>
               Add_Target (E, Stopped);

            when Searched =>
               if not Found_None (Place) then
                  Add (E, Asked, Query => E.Query);
               end if;

            when Gap =>
               Add (E, Found_Nothing, Query => E.Query);

            when Fragment_Made | Taken_In =>
               if Is_New (R.B, E.Made) then
                  Start_Anew (R, E.Made.Id);
               end if;
               Add (E, Learned, E.Made.Id, E.Made.Topic);

            when Retired =>
               if E.Other /= "" then
                  Add_Target (E, Corrected, Other => E.Other);
               else
                  Add_Target (E, Forgotten);
               end if;

            when Entries.Forgotten =>
               Add_Target (E, Forgotten);

            when Entries.Remembered | Stand_Written | Intention_Made =>
               Add_Target (E, Remembered);

            when Intention_Done =>
               Add_Target (E, Done, Other => E.Other);

            when Intention_Dropped | Intention_Missed =>
               Add_Target (E, Forgotten);

            when Trigger_Set =>
               Add_Target (E, Cue_Added, Cue => Words_Of (E.New_Trigger));

            when Trigger_Dropped =>
               Add_Target
                 (E, Cue_Dropped,
                  Cue =>
                    Cue_Of (R.B, Known, Intended, E.Target, E.Trigger_Id));

            when Entries.Pinned =>
               Add_Target (E, Pinned);

            when Entries.Unpinned =>
               Add_Target (E, Unpinned);

            when Entries.Joined =>
               Add_Target (E, Joined, Other => E.Other);

            when Entries.Linked =>
               Add_Target (E, Linked, Other => E.Other);

            when Entries.Unlinked =>
               Add_Target (E, Unlinked, Other => E.Other);

            when Entries.Slept =>
               Add (E, Slept);

            when Episode_Began | Note_Changed | Contradiction | Replayed
               | Entries.Asked | Condensed | Compared | Stand_Read =>
               null;
         end case;
      end Look_At;
   begin
      Found.Clear;
      for I in 1 .. Items.Last_Index loop
         declare
            E : constant Entries.Item := Items (I);
         begin
            Look_At (E, I);
            Base.Apply (R.B, E, R.B.Ordinal + 1, Settings);
            --  The base can refuse to join them, and then Other lives on.
            if E.Kind = Entries.Joined
              and then not R.B.Fragments.Contains (To_String (E.Other))
            then
               Join_Stories (R, To_String (E.Target), To_String (E.Other));
            end if;
            R.Previous := E;
         end;
      end loop;
   end Take;

end Synapse.Brain.Events;
