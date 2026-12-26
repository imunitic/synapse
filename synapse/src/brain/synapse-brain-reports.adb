with Ada.Strings.Fixed;

with Synapse.Brain.Lookups;
with Synapse.Brain.Secrets;

package body Synapse.Brain.Reports is

   LF : constant Standard.Character := Standard.Character'Val (10);

   function Image (N : Natural) return String is
     (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));

   --  "1 note", "2 notes".
   function Counted (N : Natural; What : String) return String is
     (Image (N) & " " & What & (if N = 1 then "" else "s"));

   function One_Line (Text : String) return String is
      Result : String := Text;
   begin
      for C of Result loop
         if C < ' ' then
            C := ' ';
         end if;
      end loop;
      return Result;
   end One_Line;

   procedure Add (R : in out Report; S : Section; Line : String) is
      Whole : constant Unbounded_String :=
        To_Unbounded_String (One_Line (Line));
   begin
      if not R.Lines (S).Contains (Whole) then
         R.Lines (S).Append (Whole);
      end if;
   end Add;

   function Quoted (Text : Unbounded_String) return String is
     ('"' & To_String (Text) & '"');

   --  The text of F, its id and where it comes from.
   function Named (B : Base.Base; F : Fragments.Fragment) return String is
      From : constant String := Lookups.Origin (B, F);
   begin
      return
        Quoted (F.Text) & " (" & To_String (F.Id)
        & (if From = "" then "" else ", from " & From)
        & (if F.Foreign then ", written by others" else "") & ")";
   end Named;

   function Cue_Of (T : Fragments.Trigger) return String is
      Result : Unbounded_String;
   begin
      for Term of T.Terms loop
         Append (Result, (if Result = "" then "" else ", ") & Term);
      end loop;
      return Quoted (Result);
   end Cue_Of;

   procedure Note
     (R : in out Report; E : Entries.Item; B : Base.Base)
   is
      use all type Entries.Entry_Kind;

      function Has (Id : Unbounded_String) return Boolean is
        (B.Fragments.Contains (To_String (Id)));

      function Get (Id : Unbounded_String) return Fragments.Fragment is
        (B.Fragments (To_String (Id)));

      function Firings_Of (Trigger_Id : Unbounded_String) return Natural is
        (if B.Counts.Contains (To_String (Trigger_Id))
         then B.Counts (To_String (Trigger_Id)).Fired
         else 0);
   begin
      case E.Kind is
         when Fragment_Made =>
            if E.Made.Guess then
               Add
                 (R, Guessed,
                  "This may be a pattern: " & Named (B, E.Made)
                  & ". Nobody has checked it, and it goes after three sleep "
                  & "runs unless it is used.");
            elsif not Has (E.Made.Id) then
               Add (R, Added, Named (B, E.Made) & ".");
            elsif Get (E.Made.Id).Text /= E.Made.Text then
               Add
                 (R, Added,
                  Named (B, E.Made) & ". Before it said "
                  & Quoted (Get (E.Made.Id).Text) & ".");
            end if;

         when Trigger_Set =>
            if Has (E.Target) and then E.Origin = "" then
               Add
                 (R, Learned,
                  "The cue " & Cue_Of (E.New_Trigger) & " for "
                  & Named (B, Get (E.Target))
                  & ", because a search with these words found it and it was "
                  & "then used.");
            elsif Has (E.Target) then
               Add
                 (R, Added,
                  "The narrower cue " & Cue_Of (E.New_Trigger) & " for "
                  & Named (B, Get (E.Target)) & ".");
            end if;

         when Trigger_Dropped =>
            if Has (E.Target) then
               for T of Get (E.Target).Triggers loop
                  if T.Id = E.Trigger_Id then
                     Add
                       (R, Dropped,
                        "The cue " & Cue_Of (T) & " of "
                        & Named (B, Get (E.Target))
                        & (if E.Origin = ""
                           then
                             ", because it came up "
                             & Counted (Firings_Of (T.Id), "time")
                             & " and never helped."
                           else
                             ", because it came up mostly for nothing or has "
                             & "only common words."));
                  end if;
               end loop;
            end if;

         when Retired =>
            if Has (E.Target) then
               if Has (E.Other) then
                  Add
                    (R, Contradicted,
                     Named (B, Get (E.Target)) & " gave way to "
                     & Named (B, Get (E.Other))
                     & ", which was tested later with the same version.");
                  Note_Correction
                    (R, B, Get (E.Target), To_String (Get (E.Other).Text));
               elsif Get (E.Target).Guess then
                  Add
                    (R, Dropped,
                     "The guess " & Named (B, Get (E.Target))
                     & ", because nobody used it.");
               else
                  Add
                    (R, Dropped,
                     Named (B, Get (E.Target))
                     & ", because its note no longer says so.");
               end if;
            end if;

         when Entries.Contradiction =>
            if Has (E.Target) and then Has (E.Other) then
               Add
                 (R, Contradicted,
                  Named (B, Get (E.Target)) & " and "
                  & Named (B, Get (E.Other))
                  & " cannot both be right. Please decide: correct the note "
                  & "of the wrong one, or give the right text to `synapse "
                  & "brain learn --corrects` with its id.");
            end if;

         when Entries.Joined =>
            if Has (E.Target) and then Has (E.Other) then
               Add
                 (R, Joined,
                  Named (B, Get (E.Other)) & " says the same as "
                  & Named (B, Get (E.Target)) & ", so they are one now.");
            end if;

         when Entries.Linked =>
            if Has (E.Target) and then Has (E.Other) then
               Add
                 (R, Linked,
                  Named (B, Get (E.Target)) & " brings up "
                  & Named (B, Get (E.Other))
                  & " by a single word now, because it is mostly used "
                  & "together with it.");
            end if;

         when Unlinked =>
            if Has (E.Target) and then Has (E.Other) then
               Add
                 (R, Dropped,
                  Named (B, Get (E.Target)) & " no longer brings up "
                  & Named (B, Get (E.Other))
                  & " by a single word, because it is mostly used without "
                  & "it.");
            end if;

         when Episode_Began | Fired | Stopped | Entries.Used | Searched
            | Gap | Note_Changed | Taken_In | Pinned | Unpinned | Replayed
            | Slept | Asked | Condensed | Compared | Entries.Remembered
            | Stand_Read | Forgotten | Stand_Written | Intention_Made
            | Intention_Done | Intention_Dropped | Intention_Missed =>
            null;
      end case;
   end Note;

   procedure Note_Memory (R : in out Report; E : Experiences.Experience) is
      Day : constant String := To_String (Head (E.Changed, 10));
   begin
      Add
        (R, Remembered,
         (case E.Kind is
             when Experiences.Stand                        =>
               "Where the work stood on " & Day,
             when Experiences.Happened | Experiences.Small =>
               "A memory of " & Day,
             when Experiences.Open_Point                   =>
               "An open point of " & Day,
             when Experiences.Closed_Point                 =>
               "A closed point of " & Day)
         & (if E.What.Topic = "" then ""
            else ", about " & To_String (E.What.Topic))
         & " (" & To_String (E.What.Id) & ", from "
         & To_String (E.What.Source) & ").");
   end Note_Memory;

   procedure Note_Candidate
     (R         : in out Report;
      Group     : Experiences.Experience_Vectors.Vector;
      Candidate : Experiences.Experience)
   is
      Told : Unbounded_String;
   begin
      for E of Group loop
         Append
           (Told,
            (if Told = "" then "" else ", ") & To_String (E.What.Id)
            & " of " & To_String (Head (E.Changed, 10)));
      end loop;
      Add
        (R, Could_Be_Facts,
         (if Candidate.What.Topic = "" then "These"
          else "About " & To_String (Candidate.What.Topic) & " these")
         & " say the same: " & To_String (Told) & ". An episode will be asked "
         & "whether " & To_String (Candidate.What.Id) & " is a fact by now.");
   end Note_Candidate;

   procedure Note_Character
     (R              : in out Report;
      Added          : Personalities.Change_Vectors.Vector;
      Before, Now_Is : Personalities.Personality)
   is
      --  The trait Id as First has it, or else as Second does, with what
      --  Added says of it. Without a text when neither knows it.
      function Trait_Of
        (Id : Unbounded_String; First, Second : Personalities.Personality)
         return Personalities.Trait
      is
         use type Personalities.Trait_Vectors.Vector;
         Known  : constant Personalities.Trait_Vectors.Vector :=
           First.Traits & First.Candidates & Second.Traits
           & Second.Candidates;
         Result : Personalities.Trait;
      begin
         for T of Known loop
            if T.Id = Id then
               Result := T;
               exit;
            end if;
         end loop;
         for C of Added loop
            if C.Kind in Personalities.Noticed and then C.Id = Id then
               if not Result.Episodes.Contains (C.Episode) then
                  Result.Episodes.Append (C.Episode);
               end if;
               if Experiences.Instant (C.Shown)
                 > Experiences.Instant (Result.Last_Shown)
               then
                  Result.Last_Shown := C.Shown;
               end if;
            end if;
         end loop;
         return Result;
      end Trait_Of;

      procedure Note_Entered (T : Personalities.Trait) is
         Told : Unbounded_String;
      begin
         for Episode of T.Episodes loop
            Append (Told, (if Told = "" then "" else ", ") & Episode);
         end loop;
         Add
           (R, Character,
            Quoted (T.Text) & " is a part of it now. It showed in "
            & To_String (Told) & ".");
      end Note_Entered;

      procedure Note_Left (T : Personalities.Trait) is
      begin
         Add
           (R, Character,
            Quoted (T.Text) & " is no longer a part of it. It last showed on "
            & To_String (Head (T.Last_Shown, 10)) & "."
            & (if T.Is_Seed
               then " It was the seed, of which nothing is left."
               else ""));
      end Note_Left;
   begin
      for C of Added loop
         case C.Kind is
            when Personalities.Entered =>
               Note_Entered (Trait_Of (C.Id, Now_Is, Before));

            when Personalities.Left    =>
               Note_Left (Trait_Of (C.Id, Before, Now_Is));

            when Personalities.Seeded | Personalities.Noticed
               | Personalities.Reset   =>
               null;
         end case;
      end loop;
   end Note_Character;

   procedure Note_Gap (R : in out Report; Query : String) is
   begin
      Add (R, Not_Found, '"' & Query & '"');
   end Note_Gap;

   procedure Note_Correction
     (R     : in out Report;
      B     : Base.Base;
      Wrong : Fragments.Fragment;
      Right : String)
   is
      From : constant String := Lookups.Origin (B, Wrong);
   begin
      if From /= ""
        and then not Fragments.Is_Episode (To_String (Wrong.Source))
      then
         Add
           (R, To_Correct,
            From & " gave " & Quoted (Wrong.Text) & ", which is wrong by now"
            & (if Right = "" then "" else ": """ & Right & '"')
            & ". Please check the note.");
      end if;
   end Note_Correction;

   procedure Note_Mistake
     (R        : in out Report;
      B        : Base.Base;
      F        : Fragments.Fragment;
      T        : Fragments.Trigger;
      Episodes : Positive)
   is
      From : constant String := Lookups.Origin (B, F);
   begin
      Add
        (R, Mistakes,
         "Commands with " & Cue_Of (T) & " failed in "
         & Counted (Episodes, "episode") & ". Look at "
         & (if From = "" then To_String (F.Id) else From)
         & " first: " & Quoted (F.Text));
   end Note_Mistake;

   procedure Note_Use
     (R            : in out Report;
      Cost, Budget : Natural;
      Unit         : String;
      Left         : Left_Over;
      Problem      : String)
   is
      Rest : Unbounded_String;

      procedure Leave (N : Natural; What : String) is
      begin
         if N > 0 then
            Append
              (Rest, (if Rest = "" then "" else ", ") & Counted (N, What));
         end if;
      end Leave;
   begin
      Add
        (R, Used,
         "The run cost " & Counted (Cost, Unit) & " of the "
         & Image (Budget) & " that were left for the day.");
      Leave (Left.Episodes, "episode");
      Leave (Left.Notes, "note");
      Leave (Left.Cues, "cue");
      Leave (Left.Pairs, "pair");
      Add
        (R, Used,
         (if Rest = "" then "Nothing was left for next time."
          else "Left for next time: " & To_String (Rest) & "."));
      if Problem /= "" then
         Add (R, Used, "Something went wrong: " & Problem);
      end if;
   end Note_Use;

   function Nothing (S : Section) return String is
     (case S is
         when Joined         => "No two fragments said the same.",
         when Linked         => "Nothing was linked.",
         when Learned        => "No cue was learned.",
         when Added          => "Nothing was added.",
         when Remembered     => "Nothing was remembered.",
         when Contradicted   => "No two fragments contradicted each other.",
         when Guessed        => "Nothing was guessed.",
         when Dropped        => "Nothing was dropped.",
         when Not_Found      => "Every search found something.",
         when To_Correct     => "No note needs a correction.",
         when Mistakes       => "No command failed often.",
         when Could_Be_Facts => "Nothing looks like a fact yet.",
         when Character      => "The personality did not change.",
         when Used           => "Nothing was used.");

   --  Whether a report of the kind that Origin says has S.
   function Is_In (S : Section; Origin : String) return Boolean is
     (if Origin = "" then S in Joined | Linked | Learned | Dropped
      else S not in Joined | Linked | Learned);

   function Text
     (R : Report; Origin, At_Time : String) return String
   is
      Result : Unbounded_String;
   begin
      Append
        (Result,
         (if Origin = "" then "# Light sleep of " else "# Sleep run of ")
         & (if At_Time'Length < 16 then At_Time
            else
              At_Time (At_Time'First .. At_Time'First + 9) & ", "
              & At_Time (At_Time'First + 11 .. At_Time'First + 15))
         & (if Origin = "" then "" else ", with " & Origin) & LF);
      for S in Section when Is_In (S, Origin) loop
         Append (Result, LF & "## " & Heading (S) & LF & LF);
         if R.Lines (S).Is_Empty then
            Append (Result, Nothing (S) & LF);
         end if;
         for Line of R.Lines (S) loop
            Append (Result, "- " & Line & LF);
         end loop;
         if S in Remembered | Could_Be_Facts
           and then not R.Lines (S).Is_Empty
         then
            Append
              (Result, LF & "`synapse brain list` shows what they say." & LF);
         end if;
      end loop;
      return Secrets.Redacted (To_String (Result));
   end Text;

end Synapse.Brain.Reports;
