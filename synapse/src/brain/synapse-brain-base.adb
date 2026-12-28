with Synapse.Brain.Cues;

package body Synapse.Brain.Base is

   use type Interfaces.Unsigned_32;

   subtype Brain_Settings is Adapters.Brain_Settings.Settings;

   ---------------------------------------------------------------------------
   --  The table of words
   ---------------------------------------------------------------------------

   --  FNV-1a. It is written out here because the hash is part of the file,
   --  and the one of the run-time library may change with the compiler.
   function Key_Of (Word : String) return Word_Key is
      Hash : Interfaces.Unsigned_32 := 16#811C_9DC5#;
   begin
      for C of Word loop
         Hash := (Hash xor Character'Pos (C)) * 16#0100_0193#;
      end loop;
      return (Hash, To_Unbounded_String (Word));
   end Key_Of;

   procedure Hold
     (B : in out Base; Terms : Core.Text_Lists.Vector; By : Holder) is
   begin
      for Term of Terms loop
         for Word of Cues.Words_Of (To_String (Term)) loop
            declare
               Key : constant Word_Key := Key_Of (To_String (Word));
            begin
               if not B.Words.Contains (Key) then
                  B.Words.Insert (Key, Holder_Sets.Empty_Set);
               end if;
               B.Words (Key).Include (By);
            end;
         end loop;
      end loop;
   end Hold;

   --  Holds the words of F, which is in the layer K.
   procedure Hold
     (B : in out Base; K : Layers.Layer_Kind; F : Fragments.Fragment) is
   begin
      for T of F.Triggers loop
         Hold (B, T.Terms, (Holder_Of (K), F.Id, 0));
      end loop;
   end Hold;

   procedure Hold (B : in out Base; L : Leftover) is
   begin
      Hold (B, L.Trigger.Terms, (Of_Leftover, L.Trigger.Id, 0));
   end Hold;

   procedure Compile (B : in out Base) is
   begin
      B.Words.Clear;
      for F of B.Fragments loop
         Hold (B, Layers.Facts, F);
      end loop;
      for E of B.Experiences loop
         Hold (B, Layers.Experience, E.What);
      end loop;
      for N of B.Intentions loop
         Hold (B, Layers.Intentions, N.What);
      end loop;
      for L of B.Left loop
         Hold (B, L);
      end loop;
      for I in B.Pointers.First_Index .. B.Pointers.Last_Index loop
         Hold
           (B, B.Pointers (I).Terms, (Of_Pointer, Null_Unbounded_String, I));
      end loop;
   end Compile;

   procedure Set_Experiences
     (B : in out Base; Items : Experiences.Experience_Vectors.Vector) is
   begin
      B.Experiences.Clear;
      for E of Items loop
         B.Experiences.Include (To_String (E.What.Id), E);
         Hold (B, Layers.Experience, E.What);
      end loop;
   end Set_Experiences;

   procedure Set_Intentions
     (B : in out Base; Items : Intentions.Intention_Vectors.Vector) is
   begin
      B.Intentions.Clear;
      for N of Items loop
         B.Intentions.Include (To_String (N.What.Id), N);
         Hold (B, Layers.Intentions, N.What);
      end loop;
   end Set_Intentions;

   function Holders (B : Base; Word : String) return Holder_Sets.Set is
      Found : constant Word_Maps.Cursor := B.Words.Find (Key_Of (Word));
   begin
      return
        (if Word_Maps.Has_Element (Found) then Word_Maps.Element (Found)
         else Holder_Sets.Empty_Set);
   end Holders;

   ---------------------------------------------------------------------------
   --  Fragments that come and go
   ---------------------------------------------------------------------------

   function Has_Trigger
     (F : Fragments.Fragment; Id : Unbounded_String) return Boolean is
     (for some T of F.Triggers => T.Id = Id);

   --  Closes what is open about the fragment Id.
   procedure Close (B : in out Base; Id : String) is
   begin
      for I in reverse 1 .. B.Open.Last_Index loop
         if B.Open (I).Target = Id or else B.Open (I).Other = Id then
            B.Open.Delete (I);
         end if;
      end loop;
   end Close;

   --  From no longer brings up To.
   procedure Unlink (B : in out Base; From, To : String) is
   begin
      if B.Links.Contains (To) then
         B.Links (To).Exclude (From);
         if B.Links (To).Is_Empty then
            B.Links.Delete (To);
         end if;
      end if;
   end Unlink;

   --  The ids of those that the fragment Id brings up.
   function Brought_Up_By (B : Base; Id : String) return Core.Text_Lists.Set
   is
      Result : Core.Text_Lists.Set;
   begin
      for C in B.Links.Iterate loop
         if B.Links (C).Contains (Id) then
            Result.Include (Link_Maps.Key (C));
         end if;
      end loop;
      return Result;
   end Brought_Up_By;

   --  Takes away every link from and to the fragment Id.
   procedure Unlink (B : in out Base; Id : String) is
   begin
      for Other of Brought_Up_By (B, Id) loop
         Unlink (B, From => Id, To => Other);
      end loop;
      B.Links.Exclude (Id);
   end Unlink;

   --  Takes the fragment Id out, but not the counts of its triggers.
   procedure Take_Out (B : in out Base; Id : String) is
   begin
      Lists.Remove (B.List, Id);
      Close (B, Id);
      Unlink (B, Id);
      B.Pins.Exclude (Id);
      B.Pasts.Exclude (Id);
      for S of B.Episodes loop
         S.Waiting.Exclude (Id);
      end loop;
      B.Fragments.Delete (Id);
   end Take_Out;

   --  Nothing is taken in any more as the fragment Id, except from the item at
   --  Kept.
   procedure Forget_Intake
     (B    : in out Base;
      Id   : Unbounded_String;
      Kept : Unbounded_String := Null_Unbounded_String)
   is
      Gone : Core.Text_Lists.Set;
   begin
      for C in B.Taken.Iterate loop
         if B.Taken (C).Id = Id and then Intake_Maps.Key (C) /= Kept then
            Gone.Include (Intake_Maps.Key (C));
         end if;
      end loop;
      for Locator of Gone loop
         B.Taken.Delete (Locator);
      end loop;
   end Forget_Intake;

   --  The fragment Id was pushed out of its list. Its triggers stay behind
   --  when there is something they can point to.
   procedure Push_Out (B : in out Base; Id : String) is
      F      : constant Fragments.Fragment := B.Fragments (Id);
      Points : constant Boolean :=
        F.Source /= ""
        and then not Fragments.Is_Episode (To_String (F.Source));
   begin
      Forget_Intake (B, F.Id);
      Take_Out (B, Id);
      for T of reverse F.Triggers loop
         if Points then
            B.Left.Prepend (Leftover'(T, F.Source, F.Topic));
            Hold (B, B.Left.First_Element);
         else
            B.Counts.Exclude (To_String (T.Id));
         end if;
      end loop;
      while Natural (B.Left.Length) > Max_Leftovers loop
         B.Counts.Exclude (To_String (B.Left.Last_Element.Trigger.Id));
         B.Left.Delete_Last;
      end loop;
   end Push_Out;

   --  Brings the list back to its size.
   procedure Fit
     (B        : in out Base;
      Ordinal  : Natural;
      Settings : Brain_Settings)
   is
      Layer : constant Layers.Layer :=
        Layers.Described (Layers.Facts, Settings);
   begin
      case Layer.Forgets is
         when Layers.By_Use =>
            loop
               declare
                  Gone : constant String :=
                    Lists.Evict
                      (B.List, Layer.Limit, Settings.Evict, Ordinal);
               begin
                  exit when Gone = "";
                  Push_Out (B, Gone);
               end;
            end loop;

         when Layers.By_Time | Layers.When_Done =>
            null;
      end case;
   end Fit;

   --  Puts the fragment Id into the list, where one that is there already
   --  keeps its place.
   procedure Enlist
     (B        : in out Base;
      Id       : String;
      E        : Entries.Item;
      Ordinal  : Natural;
      Settings : Brain_Settings) is
   begin
      Lists.Add (B.List, Id, To_String (E.Episode));
      Fit (B, Ordinal, Settings);
   end Enlist;

   procedure Remove_Leftover (B : in out Base; Trigger_Id : Unbounded_String)
   is
   begin
      for I in reverse 1 .. B.Left.Last_Index loop
         if B.Left (I).Trigger.Id = Trigger_Id then
            B.Left.Delete (I);
         end if;
      end loop;
   end Remove_Leftover;

   procedure Make
     (B        : in out Base;
      E        : Entries.Item;
      Ordinal  : Natural;
      Settings : Brain_Settings)
   is
      F  : Fragments.Fragment renames E.Made;
      Id : constant String := To_String (F.Id);
   begin
      if Id = "" then
         return;
      end if;
      if B.Fragments.Contains (Id) then
         declare
            Old : constant Fragments.Fragment := B.Fragments (Id);
         begin
            for T of Old.Triggers loop
               if not Has_Trigger (F, T.Id) then
                  B.Counts.Exclude (To_String (T.Id));
               end if;
            end loop;
            if Old.Text /= F.Text then
               Close (B, Id);
               B.Pasts.Exclude (Id);
            end if;
         end;
      end if;
      for T of F.Triggers loop
         Remove_Leftover (B, T.Id);
      end loop;
      B.Fragments.Include (Id, F);
      if not B.Pasts.Contains (Id) then
         B.Pasts.Insert (Id, (others => <>));
      end if;
      B.Pasts (Id).Made := E.At_Time;
      Hold (B, Layers.Facts, F);
      if not B.Pins.Contains (Id) then
         Enlist (B, Id, E, Ordinal, Settings);
      end if;
   end Make;

   --  E took in the item that its fragment comes from.
   procedure Take_In
     (B        : in out Base;
      E        : Entries.Item;
      Ordinal  : Natural;
      Settings : Brain_Settings)
   is
      Locator : constant String := To_String (E.Made.Source);
   begin
      if E.Made.Id = "" or else Locator = "" then
         return;
      end if;
      --  Before Make, which can push the new fragment out again.
      B.Taken.Include (Locator, (E.Made.Id, E.At_Time));
      B.Openers.Exclude (Locator);
      Make (B, E, Ordinal, Settings);
   end Take_In;

   procedure Retire (B : in out Base; Id : String; At_Time : Unbounded_String)
   is
   begin
      if B.Fragments.Contains (Id) then
         for I of B.Taken loop
            if I.Id = Id then
               I := (Null_Unbounded_String, At_Time);
            end if;
         end loop;
         for T of B.Fragments.Element (Id).Triggers loop
            B.Counts.Exclude (To_String (T.Id));
         end loop;
         Take_Out (B, Id);
      end if;
   end Retire;

   --  The fragment Id was deleted. Nothing is taken in from the item at
   --  Locator, where it came from, until that changes.
   procedure Forget
     (B       : in out Base;
      Id      : String;
      Locator : String;
      At_Time : Unbounded_String) is
   begin
      Retire (B, Id, At_Time);
      if Locator /= "" then
         B.Taken.Include (Locator, (Null_Unbounded_String, At_Time));
         B.Openers.Exclude (Locator);
      end if;
   end Forget;

   procedure Drop_Trigger (B : in out Base; Id : String; T : Unbounded_String)
   is
   begin
      if B.Fragments.Contains (Id) then
         declare
            Triggers : Fragments.Trigger_Vectors.Vector renames
              B.Fragments (Id).Triggers;
         begin
            for I in reverse 1 .. Triggers.Last_Index loop
               if Triggers (I).Id = T then
                  Triggers.Delete (I);
               end if;
            end loop;
         end;
      end if;
      Remove_Leftover (B, T);
      B.Counts.Exclude (To_String (T));
   end Drop_Trigger;

   procedure Set_Trigger (B : in out Base; Id : String; T : Fragments.Trigger)
   is
   begin
      if not B.Fragments.Contains (Id) then
         return;
      end if;
      declare
         Triggers : Fragments.Trigger_Vectors.Vector renames
           B.Fragments (Id).Triggers;
         Place    : Natural := 0;
      begin
         for I in 1 .. Triggers.Last_Index loop
            if Triggers (I).Id = T.Id then
               Place := I;
            end if;
         end loop;
         if Place = 0 then
            Triggers.Append (T);
         else
            Triggers.Replace_Element (Place, T);
         end if;
      end;
      Hold (B, T.Terms, (Of_Fragment, To_Unbounded_String (Id), 0));
   end Set_Trigger;

   ---------------------------------------------------------------------------
   --  Episodes
   ---------------------------------------------------------------------------

   --  The episode Id is at work. The one that has been quiet the longest goes
   --  when there are too many.
   procedure See (B : in out Base; Id : String; Ordinal : Natural) is
      Unknown : Episode;
      Quiet   : Episode_Maps.Cursor;
   begin
      if not B.Episodes.Contains (Id) then
         B.Episodes.Insert (Id, Unknown);
      end if;
      B.Episodes (Id).Last := Ordinal;
      if Natural (B.Episodes.Length) > Max_Episodes then
         Quiet := B.Episodes.First;
         for C in B.Episodes.Iterate loop
            if B.Episodes (C).Last < B.Episodes (Quiet).Last then
               Quiet := C;
            end if;
         end loop;
         B.Episodes.Delete (Quiet);
      end if;
   end See;

   --  Whether the trigger still belongs to Target, or is left over.
   function Is_Known
     (B : Base; Trigger_Id, Target : Unbounded_String) return Boolean is
     ((B.Fragments.Contains (To_String (Target))
       and then Has_Trigger (B.Fragments (To_String (Target)), Trigger_Id))
      or else (for some L of B.Left => L.Trigger.Id = Trigger_Id));

   --  The episode was shown Target and has not acted on it yet. There are the
   --  words of it that say nothing about a use, because they were there
   --  before. Only a fragment waits.
   procedure Wait
     (B          : in out Base;
      Episode_Id : String;
      Target     : String;
      There      : Core.Text_Lists.Set) is
   begin
      if B.Episodes.Contains (Episode_Id)
        and then B.Fragments.Contains (Target)
      then
         declare
            Waiting : Waiting_Maps.Map renames
              B.Episodes (Episode_Id).Waiting;
         begin
            if Waiting.Contains (Target) then
               Waiting (Target).Union (There);
            else
               Waiting.Insert (Target, There);
            end if;
         end;
      end if;
   end Wait;

   procedure Fire (B : in out Base; E : Entries.Item) is
      Trigger : constant String := To_String (E.Trigger_Id);
   begin
      if Is_Known (B, E.Trigger_Id, E.Target) then
         if not B.Counts.Contains (Trigger) then
            B.Counts.Insert (Trigger, (others => 0));
         end if;
         B.Counts (Trigger).Fired := B.Counts (Trigger).Fired + 1;
         if E.Episode /= "" then
            B.Episodes (To_String (E.Episode)).Firings.Append
              (Firing'(E.Trigger_Id, E.Target));
         end if;
      end if;
      if E.Episode /= "" then
         B.Episodes (To_String (E.Episode)).Shown.Include
           (To_String (E.Target));
         Wait (B, To_String (E.Episode), To_String (E.Target), E.There);
      end if;
   end Fire;

   --  The episode used Target: every trigger that showed it there has
   --  helped, once for each time it did.
   procedure Credit (B : in out Base; Episode_Id : String; Target : String) is
   begin
      if not B.Episodes.Contains (Episode_Id) then
         return;
      end if;
      declare
         Firings : Firing_Vectors.Vector renames
           B.Episodes (Episode_Id).Firings;
      begin
         for I in reverse 1 .. Firings.Last_Index loop
            if Firings (I).Target = Target then
               declare
                  Trigger : constant String :=
                    To_String (Firings (I).Trigger_Id);
               begin
                  if B.Counts.Contains (Trigger) then
                     B.Counts (Trigger).Helped :=
                       B.Counts (Trigger).Helped + 1;
                  end if;
               end;
               Firings.Delete (I);
            end if;
         end loop;
      end;
   end Credit;

   --  Counts E as an act when its target is an experience.
   procedure Add_Act (B : in out Base; E : Entries.Item) is
      Target  : constant String := To_String (E.Target);
      Episode : constant String := To_String (E.Episode);
   begin
      if Episode /= "" and then Head (E.Target, 2) = "e-" then
         if not B.Acts.Contains (Target) then
            B.Acts.Insert (Target, Experiences.Act_Vectors.Empty_Vector);
         end if;
         B.Acts (Target).Append
           (Experiences.Act'
              (Episode =>
                 To_Unbounded_String
                   (Fragments.Episode_Source
                      (To_String (E.Origin), Episode)),
               At_Time => E.At_Time));
      end if;
   end Add_Act;

   --  The episode of E used the fragment Id.
   procedure Add_User (B : in out Base; Id : String; E : Entries.Item) is
      Users : Core.Text_Lists.Set renames B.Pasts (Id).Users;
   begin
      if E.Episode /= "" and then Natural (Users.Length) < Most_Users then
         Users.Include
           (Fragments.Episode_Source
              (To_String (E.Origin), To_String (E.Episode)));
      end if;
   end Add_User;

   --  The episode searched for Query and found the fragment Id. It has read
   --  it now, but that is not yet acting on it.
   procedure Find
     (B : in out Base; Episode_Id, Id : String; Query : Unbounded_String)
   is
      Words : Core.Text_Lists.Set;
   begin
      if B.Episodes.Contains (Episode_Id) and then B.Fragments.Contains (Id)
      then
         for Word of Cues.Words_Of (To_String (Query)) loop
            Words.Include (To_String (Word));
         end loop;
         Wait (B, Episode_Id, Id, Words);
         B.Episodes (Episode_Id).Shown.Include (Id);
      end if;
   end Find;

   --  Counts the episode of E as one that opened the item at its target.
   procedure Add_Opener (B : in out Base; E : Entries.Item) is
      Target : constant String := To_String (E.Target);
   begin
      if E.Found_By /= "" or else E.Episode = "" or else Target = ""
        or else To_String (Head (E.Target, 2)) in "f-" | "e-"
        or else
          (B.Taken.Contains (Target) and then B.Taken (Target).Id /= "")
      then
         return;
      end if;
      if not B.Openers.Contains (Target) then
         B.Openers.Insert (Target, Core.Text_Lists.Sets.Empty_Set);
      end if;
      if Natural (B.Openers (Target).Length) < Openings_To_Take_In then
         B.Openers (Target).Include
           (Fragments.Episode_Source
              (To_String (E.Origin), To_String (E.Episode)));
      end if;
   end Add_Opener;

   procedure Use_Target
     (B        : in out Base;
      E        : Entries.Item;
      Ordinal  : Natural;
      Settings : Brain_Settings)
   is
      Episode_Id : constant String := To_String (E.Episode);
      Target     : constant String := To_String (E.Target);
      From_It    : Core.Text_Lists.Set;
   begin
      Credit (B, Episode_Id, Target);
      if B.Fragments.Contains (Target) then
         From_It.Include (Target);
      elsif Target /= "" then
         for F of B.Fragments loop
            if F.Source = Target then
               From_It.Include (To_String (F.Id));
               Credit (B, Episode_Id, To_String (F.Id));
            end if;
         end loop;
      end if;
      if E.Found_By /= "" then
         Find (B, Episode_Id, Target, E.Found_By);
      elsif B.Episodes.Contains (Episode_Id) then
         for Id of From_It loop
            B.Episodes (Episode_Id).Waiting.Exclude (Id);
         end loop;
      end if;
      for Id of From_It loop
         --  Making room for one can have pushed out the next.
         if B.Fragments.Contains (Id) then
            Add_User (B, Id, E);
            if not B.Pins.Contains (Id) then
               Lists.Used (B.List, Id, Episode_Id);
               Fit (B, Ordinal, Settings);
            end if;
         end if;
      end loop;
   end Use_Target;

   ---------------------------------------------------------------------------
   --  The rest
   ---------------------------------------------------------------------------

   procedure Rename (B : in out Base; Old_Locator, New_Locator : String) is
      From : constant Unbounded_String := To_Unbounded_String (Old_Locator);
      Into : constant Unbounded_String := To_Unbounded_String (New_Locator);
   begin
      for F of B.Fragments loop
         if F.Source = From then
            F.Source := Into;
         end if;
      end loop;
      for L of B.Left loop
         if L.Locator = From then
            L.Locator := Into;
         end if;
      end loop;
      for P of B.Pointers loop
         for Locator of P.Items loop
            if Locator = From then
               Locator := Into;
            end if;
         end loop;
      end loop;
      if B.Items.Contains (Old_Locator) then
         declare
            It : Source.Item := B.Items (Old_Locator);
         begin
            It.Locator := Into;
            B.Items.Delete (Old_Locator);
            B.Items.Include (New_Locator, It);
         end;
      end if;
      if B.Openers.Contains (Old_Locator) then
         declare
            Episodes : constant Core.Text_Lists.Set :=
              B.Openers (Old_Locator);
         begin
            B.Openers.Delete (Old_Locator);
            B.Openers.Include (New_Locator, Episodes);
         end;
      end if;
      if B.Taken.Contains (Old_Locator) then
         declare
            I : constant Intake := B.Taken (Old_Locator);
         begin
            B.Taken.Delete (Old_Locator);
            B.Taken.Include (New_Locator, I);
         end;
      end if;
   end Rename;

   procedure Oppose (B : in out Base; Target, Other : Unbounded_String) is
   begin
      if Target /= Other
        and then B.Fragments.Contains (To_String (Target))
        and then B.Fragments.Contains (To_String (Other))
        and then not B.Open.Contains (Contradiction'(Target, Other))
        and then not B.Open.Contains (Contradiction'(Other, Target))
      then
         B.Open.Append (Contradiction'(Target, Other));
      end if;
   end Oppose;

   --  From brings up To.
   procedure Link (B : in out Base; From, To : String) is
   begin
      if From /= To
        and then B.Fragments.Contains (From)
        and then B.Fragments.Contains (To)
        and then not B.Pins.Contains (From)
        and then not B.Pins.Contains (To)
      then
         if not B.Links.Contains (To) then
            B.Links.Insert (To, Core.Text_Lists.Sets.Empty_Set);
         end if;
         B.Links (To).Include (From);
      end if;
   end Link;

   procedure Miss (B : in out Base; Query : Unbounded_String) is
      Before : constant Natural := B.Gaps.Find_Index (Query);
   begin
      if Query = "" then
         return;
      end if;
      if Before > 0 then
         B.Gaps.Delete (Before);
      end if;
      B.Gaps.Prepend (Query);
      if Natural (B.Gaps.Length) > Max_Gaps then
         B.Gaps.Delete_Last;
      end if;
   end Miss;

   ---------------------------------------------------------------------------
   --  Two fragments become one
   ---------------------------------------------------------------------------

   function May_Join (B : Base; Target, Other : String) return Boolean is
      Left  : constant Unbounded_String := To_Unbounded_String (Target);
      Right : constant Unbounded_String := To_Unbounded_String (Other);
   begin
      if Target = Other
        or else not B.Fragments.Contains (Target)
        or else not B.Fragments.Contains (Other)
        or else B.Pins.Contains (Target)
        or else B.Pins.Contains (Other)
        or else B.Open.Contains (Contradiction'(Left, Right))
        or else B.Open.Contains (Contradiction'(Right, Left))
      then
         return False;
      end if;
      declare
         T : Fragments.Fragment renames B.Fragments (Target);
         O : Fragments.Fragment renames B.Fragments (Other);
      begin
         return
           (T.Version = "" or else O.Version = ""
            or else T.Version = O.Version)
           and then
             (T.Topic = O.Topic
              or else not (T.Is_Private or else O.Is_Private));
      end;
   end May_Join;

   --  Trigger ids: what each became.
   package Id_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Unbounded_String);

   --  Adds the triggers of Other to F, each with the id it has there. New_Ids
   --  gets these by their old ones.
   procedure Add_Triggers
     (F       : in out Fragments.Fragment;
      Other   : Fragments.Fragment;
      New_Ids : out Id_Maps.Map) is
   begin
      New_Ids.Clear;
      for Old of Other.Triggers loop
         declare
            T     : Fragments.Trigger := Old;
            Known : Boolean := False;
         begin
            T.Id :=
              To_Unbounded_String (Fragments.Id_For (Old, To_String (F.Id)));
            New_Ids.Include (To_String (Old.Id), T.Id);
            for Own of F.Triggers loop
               if Own.Id = T.Id then
                  Own.Any := Own.Any or else T.Any;
                  Known := True;
               end if;
            end loop;
            if not Known then
               F.Triggers.Append (T);
            end if;
         end;
      end loop;
   end Add_Triggers;

   --  The past of a fragment that Kept and Gone became. Kept is that of the
   --  one whose source stays, and Gone_Source is the source of the other one.
   function Joined_Past
     (Kept, Gone : Past; Gone_Source : Unbounded_String) return Past
   is
      Result : Past := (Made => Kept.Made, others => <>);
   begin
      for User of Core.Text_Lists.Set'(Kept.Users.Union (Gone.Users)) loop
         if Gone_Source /= User
           and then Natural (Result.Users.Length) < Most_Users
         then
            Result.Users.Include (User);
         end if;
      end loop;
      return Result;
   end Joined_Past;

   --  Puts Target in the place of the fragment Other in S.
   procedure Replace
     (S             : in out Episode;
      Other, Target : String;
      New_Ids       : Id_Maps.Map)
   is
      procedure Replace (Ids : in out Core.Text_Lists.Set) is
      begin
         if Ids.Contains (Other) then
            Ids.Exclude (Other);
            Ids.Include (Target);
         end if;
      end Replace;
   begin
      Replace (S.Shown);
      Replace (S.Stopped);
      if S.Waiting.Contains (Other) then
         if S.Waiting.Contains (Target) then
            S.Waiting (Target).Union (S.Waiting.Element (Other));
         else
            S.Waiting.Insert (Target, S.Waiting.Element (Other));
         end if;
         S.Waiting.Delete (Other);
      end if;
      for F of S.Firings loop
         if F.Target = Other then
            F.Target := To_Unbounded_String (Target);
            if New_Ids.Contains (To_String (F.Trigger_Id)) then
               F.Trigger_Id := New_Ids (To_String (F.Trigger_Id));
            end if;
         end if;
      end loop;
   end Replace;

   --  The fragment Other goes into the fragment Target.
   procedure Join (B : in out Base; Target, Other : String) is

      function Is_From_Item (F : Fragments.Fragment) return Boolean is
        (F.Source /= ""
         and then not Fragments.Is_Episode (To_String (F.Source)));

      --  Counts what the trigger Old did for New_One.
      procedure Move_Count (Old : String; New_One : String) is
         Moved : Count;
      begin
         if B.Counts.Contains (Old) then
            Moved := B.Counts (Old);
            B.Counts.Delete (Old);
            if B.Counts.Contains (New_One) then
               Moved.Fired := Moved.Fired + B.Counts (New_One).Fired;
               Moved.Helped := Moved.Helped + B.Counts (New_One).Helped;
            end if;
            B.Counts.Include (New_One, Moved);
         end if;
      end Move_Count;
   begin
      if not May_Join (B, Target, Other) then
         return;
      end if;
      declare
         F       : Fragments.Fragment := B.Fragments (Target);
         Gone    : constant Fragments.Fragment := B.Fragments (Other);
         History : Past := B.Pasts (Target);
         Open    : constant Contradiction_Vectors.Vector := B.Open;
         New_Ids : Id_Maps.Map;
      begin
         --  The day of a test goes with the version that was tested.
         if F.Version = ""
           and then (Gone.Version /= "" or else F.Tested = "")
         then
            F.Version := Gone.Version;
            F.Tested  := Gone.Tested;
         end if;
         if F.Topic /= Gone.Topic then
            F.Topic := To_Unbounded_String (General);
         end if;
         F.Is_Private := F.Is_Private or else Gone.Is_Private;
         F.Foreign := F.Foreign and then Gone.Foreign;
         F.Guess := F.Guess and then Gone.Guess;
         if Is_From_Item (Gone) and then not Is_From_Item (F) then
            History := Joined_Past (B.Pasts (Other), History, F.Source);
            F.Source := Gone.Source;
            F.Title  := Gone.Title;
         else
            History := Joined_Past (History, B.Pasts (Other), Gone.Source);
         end if;
         Add_Triggers (F, Gone, New_Ids);

         for C in New_Ids.Iterate loop
            Move_Count (Id_Maps.Key (C), To_String (New_Ids (C)));
         end loop;
         for S of B.Episodes loop
            Replace (S, Other, Target, New_Ids);
         end loop;
         for C of Open loop
            if C.Target = Other then
               Oppose (B, F.Id, C.Other);
            elsif C.Other = Other then
               Oppose (B, C.Target, F.Id);
            end if;
         end loop;
         if B.Links.Contains (Other) then
            for Third of Core.Text_Lists.Set'(B.Links (Other)) loop
               Link (B, From => Third, To => Target);
            end loop;
         end if;
         for Third of Brought_Up_By (B, Other) loop
            Link (B, From => Target, To => Third);
         end loop;
         --  A later change of the item must not overwrite what the other one
         --  said.
         Forget_Intake (B, F.Id);
         Forget_Intake (B, Gone.Id);

         Lists.Join (B.List, Id => Other, Into => Target);
         Take_Out (B, Other);
         B.Fragments (Target) := F;
         B.Pasts (Target) := History;
         Hold (B, Layers.Facts, F);
      end;
   end Join;

   ---------------------------------------------------------------------------
   --  Ids and entries
   ---------------------------------------------------------------------------

   function Id_For (B : Base; F : Fragments.Fragment) return String is
      LF   : constant Character := Character'Val (10);
      Salt : Unbounded_String;
   begin
      loop
         declare
            Id : constant String :=
              "f-"
              & Fragments.Short_Hash
                  ((if F.Is_Private then To_String (F.Topic) else "") & LF
                   & To_String (F.Text) & To_String (Salt));
         begin
            if not B.Fragments.Contains (Id)
              or else B.Fragments (Id).Text = F.Text
            then
               return Id;
            end if;
         end;
         Append (Salt, LF);
      end loop;
   end Id_For;

   procedure Apply
     (B        : in out Base;
      E        : Entries.Item;
      Ordinal  : Natural;
      Settings : Adapters.Brain_Settings.Settings)
   is
      use all type Entries.Entry_Kind;

      Episode_Id : constant String := To_String (E.Episode);

      --  A function, because not every kind has a target.
      function Target return String is (To_String (E.Target));
   begin
      if E.Kind in Episode_Began | Fired | Stopped and then Episode_Id /= ""
      then
         See (B, Episode_Id, Ordinal);
      end if;

      case E.Kind is
         when Episode_Began =>
            if Episode_Id /= "" then
               if E.Trace /= "" then
                  B.Episodes (Episode_Id).Trace := E.Trace;
               end if;
               if E.Cleared then
                  B.Episodes (Episode_Id).Shown.Clear;
                  B.Episodes (Episode_Id).Waiting.Clear;
               end if;
            end if;

         when Fired =>
            Fire (B, E);

         when Stopped =>
            --  The reason for the stop was the text of the fragment, so it
            --  was shown too.
            if Episode_Id /= "" then
               B.Episodes (Episode_Id).Stopped.Include (Target);
               B.Episodes (Episode_Id).Shown.Include (Target);
               Wait (B, Episode_Id, Target, E.There);
            end if;

         when Used =>
            Add_Act (B, E);
            Add_Opener (B, E);
            Use_Target (B, E, Ordinal, Settings);

         --  Only the runs in the background read these, and nothing here the
         --  last one.
         when Searched | Asked | Condensed | Compared | Remembered
            | Stand_Read | Stand_Written =>
            null;

         --  The intentions come from their own file.
         when Intention_Made | Intention_Done | Intention_Dropped
            | Intention_Missed =>
            null;

         when Gap =>
            Miss (B, E.Query);

         when Note_Changed =>
            if E.Other /= "" then
               Rename (B, Target, To_String (E.Other));
            elsif E.At_Time /= "" and then B.Items.Contains (Target) then
               --  It counts before the next nap, which reads the real time.
               B.Items (Target).Changed := E.At_Time;
            end if;

         when Fragment_Made =>
            --  What somebody else says now must not change with the item.
            Forget_Intake (B, E.Made.Id, Kept => E.Made.Source);
            Make (B, E, Ordinal, Settings);

         when Taken_In =>
            Take_In (B, E, Ordinal, Settings);

         when Trigger_Set =>
            Set_Trigger (B, Target, E.New_Trigger);

         when Trigger_Dropped =>
            Drop_Trigger (B, Target, E.Trigger_Id);

         when Pinned =>
            if B.Fragments.Contains (Target) then
               Lists.Remove (B.List, Target);
               Unlink (B, Target);
               B.Pins.Include (Target, E.Severity);
            end if;

         when Unpinned =>
            if B.Pins.Contains (Target) then
               B.Pins.Delete (Target);
               Enlist (B, Target, E, Ordinal, Settings);
            end if;

         when Retired =>
            Retire (B, Target, E.At_Time);

         when Forgotten =>
            Forget (B, Target, To_String (E.Other), E.At_Time);

         when Entries.Contradiction =>
            Oppose (B, E.Target, E.Other);

         when Joined =>
            Join (B, Target, To_String (E.Other));

         when Linked =>
            Link (B, From => Target, To => To_String (E.Other));

         when Unlinked =>
            Unlink (B, From => Target, To => To_String (E.Other));

         when Replayed =>
            if B.Episodes.Contains (Episode_Id) then
               B.Episodes (Episode_Id).Replayed := E.Count;
            end if;

         when Slept =>
            --  The date is the first ten characters of the time.
            B.Last_Sleep.Include
              (To_String (E.Origin), Head (E.At_Time, 10));
      end case;
      B.Ordinal := Ordinal;
   end Apply;

end Synapse.Brain.Base;
