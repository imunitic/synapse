package body Synapse.Brain.Sleep_History is

   use all type Entries.Entry_Kind;

   package Episode_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Episode);

   function Is_Newer (Left, Right : Episode) return Boolean is
     (Left.Place > Right.Place);

   package Sorting is new Episode_Vectors.Generic_Sorting (Is_Newer);

   procedure Add_Once
     (List : in out Core.Text_Lists.Vector; Text : Unbounded_String) is
   begin
      if not List.Contains (Text) then
         List.Append (Text);
      end if;
   end Add_Once;

   function Read
     (Items : Entries.Entry_Vectors.Vector; Today : String) return History
   is
      Result   : History;
      Episodes : Episode_Maps.Map;

      --  The fragments that a person or an episode made. A sleep run that
      --  makes one again only confirms it.
      By_Others : Core.Text_Lists.Set;

      --  Calls Change with the episode of E, when it has one that started.
      procedure With_Episode
        (E      : Entries.Item;
         Change : not null access procedure (S : in out Episode))
      is
         Key : constant String := To_String (E.Episode);
      begin
         if Key /= "" and then Episodes.Contains (Key) then
            Change (Episodes.Reference (Key));
         end if;
      end With_Episode;

      procedure With_Note
        (Locator : String;
         Change  : not null access procedure (N : in out Note))
      is
         New_One : Note;
      begin
         if not Result.Notes.Contains (Locator) then
            Result.Notes.Insert (Locator, New_One);
         end if;
         Change (Result.Notes.Reference (Locator));
      end With_Note;

      procedure Look_At (E : Entries.Item; Place : Positive) is

         procedure See (S : in out Episode) is
         begin
            Add_Once (S.Seen, E.Target);
         end See;

         procedure Keep (S : in out Episode) is
         begin
            Add_Once (S.Kept, E.Made.Text);
         end Keep;

         procedure Note_Experience (S : in out Episode) is
         begin
            S.Remembers := True;
         end Note_Experience;

         procedure Replay (S : in out Episode) is
         begin
            S.Replayed := E.Count;
            S.Corrections.Append_Vector (E.Corrections);
         end Replay;

         procedure Read_For_Stand (S : in out Episode) is
         begin
            S.Stand_Steps := E.Count;
         end Read_For_Stand;

         procedure Note_Use (N : in out Note) is
         begin
            N.Used := Place;
         end Note_Use;

         procedure Note_Condensing (N : in out Note) is
         begin
            N.Condensed := Place;
            N.Read_At   := E.At_Time;
         end Note_Condensing;

         procedure Note_Fragment (N : in out Note) is
         begin
            N.Gave_Fragments := True;
         end Note_Fragment;

         procedure Note_Forgetting (N : in out Note) is
         begin
            N.Forgotten_At := E.At_Time;
         end Note_Forgetting;

         procedure Remember (F : Fragments.Fragment) is
            Id    : constant String := To_String (F.Id);
            State : Fragment_State := (Last => F, Since => Place);
            Fresh : Guess;
         begin
            if Result.Known.Contains (Id)
              and then Result.Known (Id).Last.Text = F.Text
            then
               State.Since := Result.Known (Id).Since;
            end if;
            Result.Known.Include (Id, State);
            if not F.Guess then
               Result.Guesses.Exclude (Id);
            elsif not Result.Guesses.Contains (Id) then
               Result.Guesses.Insert (Id, Fresh);
            end if;
         end Remember;

         --  Takes the trigger T_Id from the fragment Id.
         procedure Drop_Trigger (Id : String; T_Id : Unbounded_String) is
         begin
            if Result.Known.Contains (Id) then
               declare
                  Triggers : Fragments.Trigger_Vectors.Vector renames
                    Result.Known (Id).Last.Triggers;
               begin
                  for I in reverse 1 .. Triggers.Last_Index loop
                     if Triggers (I).Id = T_Id then
                        Triggers.Delete (I);
                     end if;
                  end loop;
               end;
            end if;
         end Drop_Trigger;

         procedure Set_Trigger (Id : String; T : Fragments.Trigger) is
         begin
            Drop_Trigger (Id, T.Id);
            if Result.Known.Contains (Id) then
               Result.Known (Id).Last.Triggers.Append (T);
            end if;
         end Set_Trigger;

         --  Other went into Target, which is a guess only when both were.
         procedure Join_Guesses (Target, Other : String) is
         begin
            if not Result.Guesses.Contains (Other) then
               Result.Guesses.Exclude (Target);
            elsif Result.Guesses.Contains (Target)
              and then Result.Guesses (Other).Was_Used
            then
               Result.Guesses (Target).Was_Used := True;
            end if;
            Result.Guesses.Exclude (Other);
         end Join_Guesses;

         --  The triggers of Other have other ids in Target. One that is new
         --  stays so.
         procedure Join_Triggers (Target, Other : String) is
         begin
            if not Result.Known.Contains (Other) then
               return;
            end if;
            for Old of Fragments.Trigger_Vectors.Vector'
                         (Result.Known (Other).Last.Triggers)
            loop
               declare
                  T : Fragments.Trigger := Old;
               begin
                  T.Id := To_Unbounded_String (Fragments.Id_For (T, Target));
                  if Result.New_Triggers.Contains (To_String (Old.Id)) then
                     Result.New_Triggers.Include (To_String (T.Id));
                  end if;
                  Set_Trigger (Target, T);
               end;
            end loop;
         end Join_Triggers;

         procedure Use_Guesses is
            Target  : constant String := To_String (E.Target);
            Episode : constant String := To_String (E.Episode);
         begin
            for C in Result.Guesses.Iterate loop
               declare
                  Id : constant String := Guess_Maps.Key (C);
               begin
                  if Id = Target
                    or else
                      (Result.Known (Id).Last.Source = E.Target
                       and then Episodes.Contains (Episode)
                       and then
                         Episodes (Episode).Seen.Contains
                           (To_Unbounded_String (Id)))
                  then
                     Result.Guesses (C).Was_Used := True;
                  end if;
               end;
            end loop;
         end Use_Guesses;
      begin
         case E.Kind is
            when Episode_Began =>
               if E.Episode /= "" then
                  declare
                     Key : constant String := To_String (E.Episode);
                     S   : Episode;
                  begin
                     if Episodes.Contains (Key) then
                        S := Episodes (Key);
                     end if;
                     S.Started := E;
                     S.Place   := Place;
                     Episodes.Include (Key, S);
                  end;
               end if;

            when Fired | Stopped =>
               With_Episode (E, See'Access);

            when Used =>
               With_Episode (E, See'Access);
               With_Note (To_String (E.Target), Note_Use'Access);
               Use_Guesses;

            when Note_Changed =>
               if E.Other /= "" then
                  for S of Result.Known loop
                     if S.Last.Source = E.Target then
                        S.Last.Source := E.Other;
                     end if;
                  end loop;
               end if;
               if E.Other /= ""
                 and then Result.Notes.Contains (To_String (E.Target))
               then
                  Result.Notes.Include
                    (To_String (E.Other),
                     Result.Notes.Element (To_String (E.Target)));
                  Result.Notes.Exclude (To_String (E.Target));
               end if;

            when Fragment_Made | Taken_In =>
               With_Episode (E, Keep'Access);
               --  A guess says nothing about what the note itself gives, and
               --  neither does its beginning.
               if E.Kind = Fragment_Made and then not E.Made.Guess then
                  With_Note (To_String (E.Made.Source), Note_Fragment'Access);
               end if;
               Remember (E.Made);
               --  Only a sleep run has an origin and no episode. A nap has
               --  neither.
               if E.Origin = "" or else E.Episode /= "" then
                  By_Others.Include (To_String (E.Made.Id));
               elsif not By_Others.Contains (To_String (E.Made.Id)) then
                  Result.From_Notes.Include (To_String (E.Made.Id));
               end if;
               for T of E.Made.Triggers loop
                  Result.New_Triggers.Include (To_String (T.Id));
               end loop;

            when Trigger_Set =>
               Result.New_Triggers.Include (To_String (E.New_Trigger.Id));
               Set_Trigger (To_String (E.Target), E.New_Trigger);

            when Trigger_Dropped =>
               Drop_Trigger (To_String (E.Target), E.Trigger_Id);

            when Replayed =>
               With_Episode (E, Replay'Access);

            when Remembered =>
               With_Episode (E, Note_Experience'Access);

            when Stand_Read =>
               With_Episode (E, Read_For_Stand'Access);

            when Slept =>
               --  A light sleep has no origin. It looks at none of this.
               if E.Origin /= "" then
                  Result.New_Triggers.Clear;
                  Result.Gaps.Clear;
                  Result.Corrected.Clear;
                  for G of Result.Guesses loop
                     G.Runs := G.Runs + 1;
                  end loop;
               end if;

            when Asked =>
               if Head (E.At_Time, 10) = Today then
                  Result.Spent :=
                    (if E.Cost > Natural'Last - Result.Spent
                     then Natural'Last
                     else Result.Spent + E.Cost);
               end if;

            when Condensed =>
               With_Note (To_String (E.Target), Note_Condensing'Access);

            when Compared =>
               Result.Compared.Include
                 (Pair_Key (To_String (E.Target), To_String (E.Other)),
                  Place);

            when Gap =>
               Add_Once (Result.Gaps, E.Query);

            when Retired =>
               By_Others.Exclude (To_String (E.Target));
               --  A sleep run has an origin and no episode.
               if E.Other /= ""
                 and then (E.Origin = "" or else E.Episode /= "")
                 and then Result.Known.Contains (To_String (E.Target))
               then
                  Result.Corrected.Append
                    (Correction'
                       (Result.Known (To_String (E.Target)).Last, E.Other));
               end if;

            when Forgotten =>
               By_Others.Exclude (To_String (E.Target));
               if E.Other /= "" then
                  With_Note (To_String (E.Other), Note_Forgetting'Access);
               end if;

            when Joined =>
               --  It now also stands for what a person or an episode said.
               if By_Others.Contains (To_String (E.Other)) then
                  By_Others.Include (To_String (E.Target));
                  Result.From_Notes.Exclude (To_String (E.Target));
               end if;
               if E.Target /= E.Other then
                  Join_Guesses (To_String (E.Target), To_String (E.Other));
                  Join_Triggers (To_String (E.Target), To_String (E.Other));
               end if;

            when Searched | Pinned | Unpinned | Contradiction | Linked
               | Unlinked | Stand_Written | Intention_Made | Intention_Done
               | Intention_Dropped | Intention_Missed =>
               null;
         end case;
      end Look_At;
   begin
      for I in 1 .. Items.Last_Index loop
         if Result.Began = "" then
            Result.Began := Items (I).At_Time;
         end if;
         Look_At (Items (I), I);
      end loop;
      for S of Episodes loop
         Result.Episodes.Append (S);
      end loop;
      Sorting.Sort (Result.Episodes);
      return Result;
   end Read;

end Synapse.Brain.Sleep_History;
