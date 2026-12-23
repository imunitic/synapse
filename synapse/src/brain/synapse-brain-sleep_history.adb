package body Synapse.Brain.Sleep_History is

   use all type Entries.Entry_Kind;

   package Session_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Session);

   function Is_Newer (Left, Right : Session) return Boolean is
     (Left.Place > Right.Place);

   package Sorting is new Session_Vectors.Generic_Sorting (Is_Newer);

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
      Sessions : Session_Maps.Map;

      --  Calls Change with the session of E, when it has one that started.
      procedure With_Session
        (E      : Entries.Item;
         Change : not null access procedure (S : in out Session))
      is
         Key : constant String := To_String (E.Session);
      begin
         if Key /= "" and then Sessions.Contains (Key) then
            Change (Sessions.Reference (Key));
         end if;
      end With_Session;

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

         procedure See (S : in out Session) is
         begin
            Add_Once (S.Seen, E.Target);
         end See;

         procedure Keep (S : in out Session) is
         begin
            Add_Once (S.Kept, E.Made.Text);
         end Keep;

         procedure Note_Experience (S : in out Session) is
         begin
            S.Remembers := True;
         end Note_Experience;

         procedure Replay (S : in out Session) is
         begin
            S.Replayed := E.Count;
            S.Corrections.Append_Vector (E.Corrections);
         end Replay;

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

         procedure Use_Guesses is
            Target  : constant String := To_String (E.Target);
            Session : constant String := To_String (E.Session);
         begin
            for C in Result.Guesses.Iterate loop
               declare
                  Id : constant String := Guess_Maps.Key (C);
               begin
                  if Id = Target
                    or else
                      (Result.Known (Id).Last.Source = E.Target
                       and then Sessions.Contains (Session)
                       and then
                         Sessions (Session).Seen.Contains
                           (To_Unbounded_String (Id)))
                  then
                     Result.Guesses (C).Was_Used := True;
                  end if;
               end;
            end loop;
         end Use_Guesses;
      begin
         case E.Kind is
            when Session_Started =>
               if E.Session /= "" then
                  declare
                     Key : constant String := To_String (E.Session);
                     S   : Session;
                  begin
                     if Sessions.Contains (Key) then
                        S := Sessions (Key);
                     end if;
                     S.Started := E;
                     S.Place   := Place;
                     Sessions.Include (Key, S);
                  end;
               end if;

            when Fired | Stopped =>
               With_Session (E, See'Access);

            when Used =>
               With_Session (E, See'Access);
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

            when Fragment_Made =>
               With_Session (E, Keep'Access);
               --  A guess says nothing about what the note itself gives.
               if not E.Made.Guess then
                  With_Note (To_String (E.Made.Source), Note_Fragment'Access);
               end if;
               Remember (E.Made);
               --  Only a sleep run has an origin and no session.
               if E.Origin /= "" and then E.Session = "" then
                  Result.From_Notes.Include (To_String (E.Made.Id));
               end if;
               for T of E.Made.Triggers loop
                  Result.New_Triggers.Include (To_String (T.Id));
               end loop;

            when Trigger_Set =>
               Result.New_Triggers.Include (To_String (E.New_Trigger.Id));

            when Replayed =>
               With_Session (E, Replay'Access);

            when Remembered =>
               With_Session (E, Note_Experience'Access);

            when Slept =>
               Result.New_Triggers.Clear;
               Result.Gaps.Clear;
               Result.Corrected.Clear;
               for G of Result.Guesses loop
                  G.Runs := G.Runs + 1;
               end loop;

            when Asked =>
               if Head (E.At_Time, 10) = Today then
                  Result.Spent :=
                    (if E.Tokens > Natural'Last - Result.Spent
                     then Natural'Last
                     else Result.Spent + E.Tokens);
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
               --  A sleep run has an origin and no session.
               if E.Other /= ""
                 and then (E.Origin = "" or else E.Session /= "")
                 and then Result.Known.Contains (To_String (E.Target))
               then
                  Result.Corrected.Append
                    (Correction'
                       (Result.Known (To_String (E.Target)).Last, E.Other));
               end if;

            when Searched | Trigger_Dropped | Pinned | Unpinned
               | Contradiction =>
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
      for S of Sessions loop
         Result.Sessions.Append (S);
      end loop;
      Sorting.Sort (Result.Sessions);
      return Result;
   end Read;

end Synapse.Brain.Sleep_History;
