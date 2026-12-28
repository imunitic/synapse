with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Ordered_Sets;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Exceptions;

with Synapse.Adapters.Dir_Lock;
with Synapse.Brain.Base;
with Synapse.Brain.Cues;
with Synapse.Brain.Entries;
with Synapse.Brain.Experiences;
with Synapse.Brain.Fragments;
with Synapse.Brain.Record_File;
with Synapse.Brain.Reports;
with Synapse.Brain.Sameness;
with Synapse.Brain.Secrets;
with Synapse.Brain.Store;
with Synapse.Brain.Uses;

package body Synapse.Brain.Light_Sleeps is

   use Ada.Strings.Unbounded;

   package Dir_Lock renames Synapse.Adapters.Dir_Lock;

   Unwritten : exception;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   package Set_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps
       (String, Core.Text_Lists.Set, "=" => Core.Text_Lists.Sets."=");
   package Text_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Unbounded_String);
   package Place_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Positive);

   ---------------------------------------------------------------------------
   --  What the record tells
   ---------------------------------------------------------------------------

   --  A search on purpose found the fragment.
   type Finding is record
      Fragment_Id : Unbounded_String;
      Query       : Unbounded_String;
   end record;

   package Finding_Vectors is new Ada.Containers.Vectors (Positive, Finding);
   package Finding_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps
       (String, Finding_Vectors.Vector, "=" => Finding_Vectors."=");

   type History is record
      --  By fragment id or locator: the episodes that opened it or acted on
      --  it, each as in the Source of a fragment.
      Users : Set_Maps.Map;

      --  By fragment id or locator: the place in the record where it was
      --  made or used first.
      Began : Place_Maps.Map;

      --  By episode, as in Users: the place of its last use.
      Last_Use : Place_Maps.Map;

      --  By fragment id: where it comes from.
      Sources : Text_Maps.Map;

      --  By fragment id: the ids and the locators of what went into it.
      Parts : Set_Maps.Map;

      --  By fragment id: the one it went into.
      Into : Text_Maps.Map;

      --  Those whose episode then used what was found.
      Helped : Finding_Vectors.Vector;

      --  The ids of the triggers that were dropped.
      Dropped : Core.Text_Lists.Set;
   end record;

   procedure Include
     (Map : in out Set_Maps.Map; Key : String; Items : Core.Text_Lists.Set) is
   begin
      if Map.Contains (Key) then
         Map.Reference (Key).Union (Items);
      else
         Map.Insert (Key, Items);
      end if;
   end Include;

   --  The fragment Id and the item it comes from, if any, also of everything
   --  that went into it. A use of one of them is a use of the fragment.
   function Names_Of
     (H : History; Id : String; Origin_Of_It : Unbounded_String)
      return Core.Text_Lists.Set
   is
      Result : Core.Text_Lists.Set :=
        (if H.Parts.Contains (Id) then H.Parts (Id)
         else Core.Text_Lists.Sets.Empty_Set);
   begin
      Result.Include (Id);
      if Origin_Of_It /= ""
        and then not Fragments.Is_Episode (To_String (Origin_Of_It))
      then
         Result.Include (To_String (Origin_Of_It));
      end if;
      return Result;
   end Names_Of;

   function Read (Items : Entries.Entry_Vectors.Vector) return History is
      use all type Entries.Entry_Kind;

      Result : History;

      --  By episode.
      Found  : Finding_Maps.Map;

      --  Of the entry looked at.
      Place  : Positive := 1;

      procedure Begin_At (Name : String; At_Place : Positive) is
      begin
         if not Result.Began.Contains (Name) then
            Result.Began.Insert (Name, At_Place);
         elsif At_Place < Result.Began (Name) then
            Result.Began (Name) := At_Place;
         end if;
      end Begin_At;

      function Source_Of (Id : String) return Unbounded_String is
        (if Result.Sources.Contains (Id) then Result.Sources (Id)
         else Null_Unbounded_String);

      procedure Look_At_Use (E : Entries.Item) is
         Target  : constant String := To_String (E.Target);
         Episode : constant String :=
           Fragments.Episode_Source
             (To_String (E.Origin), To_String (E.Episode));
      begin
         if E.Episode = "" or else Target = "" then
            return;
         end if;
         if E.Found_By /= "" then
            if not Found.Contains (Episode) then
               Found.Insert (Episode, Finding_Vectors.Empty_Vector);
            end if;
            Found (Episode).Append (Finding'(E.Target, E.Found_By));
            return;
         end if;
         Include (Result.Users, Target, [Episode]);
         Begin_At (Target, Place);
         Result.Last_Use.Include (Episode, Place);
         if Found.Contains (Episode) then
            for F of Found (Episode) loop
               if (F.Fragment_Id = E.Target
                   or else Source_Of (To_String (F.Fragment_Id)) = E.Target)
                 and then not Result.Helped.Contains (F)
               then
                  Result.Helped.Append (F);
               end if;
            end loop;
         end if;
      end Look_At_Use;

      procedure Rename (Old_Locator, New_Locator : String) is
      begin
         if Result.Users.Contains (Old_Locator) then
            declare
               Users : constant Core.Text_Lists.Set :=
                 Result.Users (Old_Locator);
               Began : constant Positive := Result.Began (Old_Locator);
            begin
               Result.Users.Delete (Old_Locator);
               Include (Result.Users, New_Locator, Users);
               Begin_At (New_Locator, Began);
               Result.Began.Delete (Old_Locator);
            end;
         end if;
         for Source of Result.Sources loop
            if Source = Old_Locator then
               Source := +New_Locator;
            end if;
         end loop;
         for Parts of Result.Parts loop
            if Parts.Contains (Old_Locator) then
               Parts.Delete (Old_Locator);
               Parts.Include (New_Locator);
            end if;
         end loop;
      end Rename;

      procedure Join (Target, Other : String) is
      begin
         if Target = Other then
            return;
         end if;
         --  Only one of the two sources stays that of the fragment.
         Include
           (Result.Parts, Target,
            Names_Of (Result, Target, Source_Of (Target)).Union
              (Names_Of (Result, Other, Source_Of (Other))));
         Result.Into.Include (Other, +Target);
         --  Target is there, so it went nowhere. This also keeps Into without
         --  a circle, whatever the record says.
         Result.Into.Exclude (Target);
      end Join;
   begin
      for E of Items loop
         case E.Kind is
            when Used =>
               Look_At_Use (E);

            when Note_Changed =>
               if E.Other /= "" and then E.Other /= E.Target then
                  Rename (To_String (E.Target), To_String (E.Other));
               end if;

            when Fragment_Made | Taken_In =>
               Result.Sources.Include (To_String (E.Made.Id), E.Made.Source);
               Result.Into.Exclude (To_String (E.Made.Id));
               Begin_At (To_String (E.Made.Id), Place);

            when Trigger_Dropped =>
               Result.Dropped.Include (To_String (E.Trigger_Id));

            when Joined =>
               Join (To_String (E.Target), To_String (E.Other));

            when Episode_Began | Fired | Stopped | Searched | Gap
               | Trigger_Set | Pinned | Unpinned | Retired | Contradiction
               | Linked | Unlinked | Replayed | Slept | Asked | Condensed
               | Compared | Remembered | Stand_Read | Forgotten
               | Stand_Written | Intention_Made | Intention_Done
               | Intention_Dropped | Intention_Missed =>
               null;
         end case;
         Place := Place + 1;
      end loop;
      return Result;
   end Read;

   ---------------------------------------------------------------------------
   --  Groups of fragments that say the same
   ---------------------------------------------------------------------------

   type Member is record
      Made : Long_Long_Integer := Experiences.No_Time;
      Id   : Unbounded_String;
   end record;

   --  The one that was made last comes first.
   function "<" (Left, Right : Member) return Boolean is
     (if Left.Made /= Right.Made then Left.Made > Right.Made
      else Left.Id < Right.Id);

   package Member_Sets is new Ada.Containers.Ordered_Sets (Member);
   package Group_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps
       (String, Member_Sets.Set, "=" => Member_Sets."=");

   --  A fragment that enough episodes used.
   type Candidate is record
      Id    : Unbounded_String;
      Names : Core.Text_Lists.Set;
      Users : Core.Text_Lists.Set;

      --  The place in the record where it was made or used first.
      Began : Positive := Positive'Last;
   end record;

   package Candidate_Vectors is new
     Ada.Containers.Vectors (Positive, Candidate);

   ---------------------------------------------------------------------------

   function Run
     (Root, Now : String;
      Stopwords : Core.Text_Lists.Set;
      Settings  : Adapters.Brain_Settings.Settings) return Outcome
   is
      Lock   : Dir_Lock.Lock;
      Result : Outcome;
      B      : Base.Base;

      --  The whole record, with what this run added.
      Items : Entries.Entry_Vectors.Vector;

      --  What B knows already and the record does not, and the report with it.
      Pending : Entries.Entry_Vectors.Vector;
      Draft   : Reports.Report;

      --  What is in the record.
      Report : Reports.Report;

      --  Works E into B at once, so that the next choice sees it.
      procedure Put (E : Entries.Item) is
         Whole : Entries.Item := E;
      begin
         Whole.At_Time := +Now;
         Reports.Note (Draft, Whole, B);
         Base.Apply (B, Whole, B.Ordinal + 1, Settings);
         Pending.Append (Whole);
      end Put;

      --  Ends a step.
      procedure Write_Pending is
      begin
         if not Store.Add (Root, Pending) then
            raise Unwritten with "the record cannot be written";
         end if;
         Items.Append_Vector (Pending);
         Pending.Clear;
         Report := Draft;
      end Write_Pending;

      function Is_Pinned (Id : Unbounded_String) return Boolean is
        (B.Pins.Contains (To_String (Id)));

      function Topic_Of (Id : Unbounded_String) return Unbounded_String is
        (B.Fragments (To_String (Id)).Topic);

      procedure Join_The_Same is
         Groups : Group_Maps.Map;

         --  Other goes into the first one before it that may take it.
         procedure Join (Group : Member_Sets.Set; Other : Member) is
         begin
            for First of Group loop
               exit when First.Id = Other.Id;
               if Base.May_Join
                    (B, To_String (First.Id), To_String (Other.Id))
               then
                  Put
                    (Entries.Item'
                       (Kind   => Entries.Joined,
                        Topic  => Topic_Of (First.Id),
                        Target => First.Id,
                        Other  => Other.Id,
                        others => <>));
                  return;
               end if;
            end loop;
         end Join;
      begin
         for F of B.Fragments loop
            declare
               Key : constant String :=
                 Sameness.Key_Of (To_String (F.Text));
            begin
               if Key /= "" then
                  if not Groups.Contains (Key) then
                     Groups.Insert (Key, Member_Sets.Empty_Set);
                  end if;
                  Groups (Key).Include
                    (Member'
                       (Made =>
                          Experiences.Instant
                            (B.Pasts (To_String (F.Id)).Made),
                        Id   => F.Id));
               end if;
            end;
         end loop;
         for Group of Groups loop
            for Other of Group loop
               Join (Group, Other);
            end loop;
         end loop;
      end Join_The_Same;

      procedure Link_What_Is_Used_Together (Past : History) is
         Often : Candidate_Vectors.Vector;

         function Brings_Up (From, To : Candidate) return Boolean is
           (B.Links.Contains (To_String (To.Id))
            and then
              B.Links (To_String (To.Id)).Contains (To_String (From.Id)));

         --  How many episodes used From and not To. One that was over before
         --  To was there does not count: it had no choice.
         function Without (From, To : Candidate) return Natural is
            Result : Natural := 0;
         begin
            for Episode of From.Users loop
               if not To.Users.Contains (Episode)
                 and then Past.Last_Use (Episode) > To.Began
               then
                  Result := Result + 1;
               end if;
            end loop;
            return Result;
         end Without;

         procedure Look_At (From, To : Candidate; Together : Natural) is
            Alone : constant Natural := Without (From, To);
         begin
            if Brings_Up (From, To) then
               if not Is_As_Strong (Together, Alone, Percent_To_Keep) then
                  Put
                    (Entries.Item'
                       (Kind   => Entries.Unlinked,
                        Topic  => Topic_Of (From.Id),
                        Target => From.Id,
                        Other  => To.Id,
                        others => <>));
               end if;
            elsif Together >= Episodes_For_A_Link
              and then Is_As_Strong (Together, Alone, Percent_To_Link)
            then
               Put
                 (Entries.Item'
                    (Kind   => Entries.Linked,
                     Topic  => Topic_Of (From.Id),
                     Target => From.Id,
                     Other  => To.Id,
                     others => <>));
            end if;
         end Look_At;
      begin
         for F of B.Fragments loop
            if not Is_Pinned (F.Id) then
               declare
                  C : Candidate :=
                    (Id     => F.Id,
                     Names  => Names_Of (Past, To_String (F.Id), F.Source),
                     others => <>);
               begin
                  for Name of C.Names loop
                     if Past.Users.Contains (Name) then
                        C.Users.Union (Past.Users (Name));
                     end if;
                     if Past.Began.Contains (Name) then
                        C.Began :=
                          Positive'Min (C.Began, Past.Began (Name));
                     end if;
                  end loop;
                  if Natural (C.Users.Length) >= Episodes_For_A_Link then
                     Often.Append (C);
                  end if;
               end;
            end if;
         end loop;
         for I in 1 .. Often.Last_Index loop
            for J in I + 1 .. Often.Last_Index loop
               --  Opening an item uses all that comes from it, which says
               --  nothing about two of them.
               if not Often (I).Names.Overlap (Often (J).Names) then
                  declare
                     Together : constant Natural :=
                       Natural
                         (Often (I).Users.Intersection
                            (Often (J).Users).Length);
                  begin
                     if Together > 0 then
                        Look_At (Often (I), Often (J), Together);
                        Look_At (Often (J), Often (I), Together);
                     end if;
                  end;
               end if;
            end loop;
         end loop;
      end Link_What_Is_Used_Together;

      --  The telling words of Query, each once, as a trigger without an id.
      function Cue_From (Query : String) return Fragments.Trigger is
         Telling : constant Core.Text_Lists.Set :=
           Uses.Telling_Words (Query).Difference (Stopwords);
         T       : Fragments.Trigger;
      begin
         for Word of Cues.Words_Of (Query) loop
            if Telling.Contains (To_String (Word))
              and then not T.Terms.Contains (Word)
            then
               T.Terms.Append (Word);
            end if;
         end loop;
         return T;
      end Cue_From;

      procedure Learn_From_Searches (Past : History) is

         procedure Learn (Search : Finding) is
            Query : constant String := To_String (Search.Query);
            Words : constant Core.Text_Lists.Vector := Cues.Words_Of (Query);
            T     : Fragments.Trigger := Cue_From (Query);
            Id    : Unbounded_String := Search.Fragment_Id;

            function Wakes_Already (Old : Fragments.Trigger) return Boolean is
              (not Old.Terms.Is_Empty
               and then
                 (for all Term of Old.Terms =>
                    Cues.Occurs (To_String (Term), Words)));
         begin
            if Natural (T.Terms.Length) not in 1 .. Most_Words
              or else Index (Search.Query, "[secret]") > 0
            then
               return;
            end if;
            --  The fragment may have gone into another one since, where the
            --  same trigger has another id.
            loop
               T.Id := +Fragments.Id_For (T, To_String (Id));
               if Past.Dropped.Contains (To_String (T.Id)) then
                  return;
               end if;
               exit when not Past.Into.Contains (To_String (Id));
               Id := Past.Into (To_String (Id));
            end loop;
            if not B.Fragments.Contains (To_String (Id))
              or else Is_Pinned (Id)
            then
               return;
            end if;
            declare
               F : constant Fragments.Fragment :=
                 B.Fragments (To_String (Id));
            begin
               if Natural (F.Triggers.Length) < Most_Cues
                 and then not (for some Old of F.Triggers =>
                                 Wakes_Already (Old))
               then
                  Put
                    (Entries.Item'
                       (Kind        => Entries.Trigger_Set,
                        Topic       => F.Topic,
                        Target      => Id,
                        New_Trigger => T,
                        others      => <>));
               end if;
            end;
         end Learn;
      begin
         for Search of Past.Helped loop
            Learn (Search);
         end loop;
      end Learn_From_Searches;

      procedure Let_Go_Of_Cues is
         Drops : Entries.Entry_Vectors.Vector;

         function Is_In_Vain (T : Fragments.Trigger) return Boolean is
           (B.Counts.Contains (To_String (T.Id))
            and then B.Counts (To_String (T.Id)).Fired >= Firings_In_Vain
            and then B.Counts (To_String (T.Id)).Helped = 0);
      begin
         for F of B.Fragments loop
            for T of F.Triggers loop
               if not Is_Pinned (F.Id) and then Is_In_Vain (T) then
                  Drops.Append
                    (Entries.Item'
                       (Kind       => Entries.Trigger_Dropped,
                        Topic      => F.Topic,
                        Target     => F.Id,
                        Trigger_Id => T.Id,
                        others     => <>));
               end if;
            end loop;
         end loop;
         for E of Drops loop
            Put (E);
         end loop;
      end Let_Go_Of_Cues;

      procedure Write_Report is
      begin
         if (for some Lines of Report.Lines => not Lines.Is_Empty)
           and then
             not Store.Add_Report
                   (Root, To_String (Head (+Now, 10)),
                    Reports.Text (Report, "", Now))
           and then Result.Problem = ""
         then
            Result.Problem := +"the report cannot be written";
         end if;
      end Write_Report;

      Next : Natural;
   begin
      if Root = "" or else not Ada.Directories.Exists (Store.Folder (Root))
      then
         Result.Problem := +"there is no brain yet";
         return Result;
      end if;
      Dir_Lock.Try_Acquire
        (Store.Sleep_Lock (Root), Store.Sleep_Stale_After, Lock);
      if not Dir_Lock.Held (Lock) then
         if Ada.Directories.Exists (Store.Sleep_Lock (Root)) then
            Result.State := Held;
         else
            Result.Problem := +"the folder of the brain cannot be written";
         end if;
         return Result;
      end if;

      declare
         Opened : constant Store.Opened := Store.Open (Root, Settings);
      begin
         case Opened.State is
            when Store.No_Brain =>
               Result.Problem := +"there is no brain yet";
               return Result;

            when Store.Unreadable =>
               Result.Problem :=
                 +("the brain cannot be read; `synapse brain nap` builds it "
                   & "again");
               return Result;

            when Store.Ready =>
               B := Opened.Base;
         end case;
      end;
      Record_File.Read_From (Store.Record_Path (Root), 0, Items, Next);

      --  At the start, so that a run that fails is not repeated today. It
      --  names no report, because there may be none.
      Put (Entries.Item'(Kind => Entries.Slept, others => <>));
      Write_Pending;

      Join_The_Same;
      Write_Pending;
      declare
         Past : constant History := Read (Items);
      begin
         Link_What_Is_Used_Together (Past);
         Write_Pending;
         Learn_From_Searches (Past);
         Write_Pending;
      end;
      Let_Go_Of_Cues;
      Write_Pending;

      Result.State := Done;
      Write_Report;
      return Result;
   exception
      when Error : others =>
         Result.State := Failed;
         Result.Problem :=
           +Secrets.Redacted (Ada.Exceptions.Exception_Message (Error));
         Write_Report;
         return Result;
   end Run;

end Synapse.Brain.Light_Sleeps;
