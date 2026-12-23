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

   --  Takes the fragment Id out, but not the counts of its triggers.
   procedure Take_Out (B : in out Base; Id : String) is
   begin
      Lists.Remove (B.List, Id);
      Close (B, Id);
      B.Pins.Exclude (Id);
      B.Fragments.Delete (Id);
   end Take_Out;

   --  The fragment Id was pushed out of its list. Its triggers stay behind
   --  when there is something they can point to.
   procedure Push_Out (B : in out Base; Id : String) is
      F      : constant Fragments.Fragment := B.Fragments (Id);
      Points : constant Boolean :=
        F.Source /= ""
        and then not Fragments.Is_Session (To_String (F.Source));
   begin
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
      Lists.Add (B.List, Id, To_String (E.Session));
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
            end if;
         end;
      end if;
      for T of F.Triggers loop
         Remove_Leftover (B, T.Id);
      end loop;
      B.Fragments.Include (Id, F);
      Hold (B, Layers.Facts, F);
      if not B.Pins.Contains (Id) then
         Enlist (B, Id, E, Ordinal, Settings);
      end if;
   end Make;

   procedure Retire (B : in out Base; Id : String) is
   begin
      if B.Fragments.Contains (Id) then
         for T of B.Fragments.Element (Id).Triggers loop
            B.Counts.Exclude (To_String (T.Id));
         end loop;
         Take_Out (B, Id);
      end if;
   end Retire;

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
   --  Sessions
   ---------------------------------------------------------------------------

   --  The session Id is at work. The one that has been quiet the longest goes
   --  when there are too many.
   procedure See (B : in out Base; Id : String; Ordinal : Natural) is
      Unknown : Session;
      Quiet   : Session_Maps.Cursor;
   begin
      if not B.Sessions.Contains (Id) then
         B.Sessions.Insert (Id, Unknown);
      end if;
      B.Sessions (Id).Last := Ordinal;
      if Natural (B.Sessions.Length) > Max_Sessions then
         Quiet := B.Sessions.First;
         for C in B.Sessions.Iterate loop
            if B.Sessions (C).Last < B.Sessions (Quiet).Last then
               Quiet := C;
            end if;
         end loop;
         B.Sessions.Delete (Quiet);
      end if;
   end See;

   --  Whether the trigger still belongs to Target, or is left over.
   function Is_Known
     (B : Base; Trigger_Id, Target : Unbounded_String) return Boolean is
     ((B.Fragments.Contains (To_String (Target))
       and then Has_Trigger (B.Fragments (To_String (Target)), Trigger_Id))
      or else (for some L of B.Left => L.Trigger.Id = Trigger_Id));

   procedure Fire (B : in out Base; E : Entries.Item) is
      Trigger : constant String := To_String (E.Trigger_Id);
   begin
      if Is_Known (B, E.Trigger_Id, E.Target) then
         if not B.Counts.Contains (Trigger) then
            B.Counts.Insert (Trigger, (others => 0));
         end if;
         B.Counts (Trigger).Fired := B.Counts (Trigger).Fired + 1;
         if E.Session /= "" then
            B.Sessions (To_String (E.Session)).Firings.Append
              (Firing'(E.Trigger_Id, E.Target));
         end if;
      end if;
      if E.Session /= "" then
         B.Sessions (To_String (E.Session)).Shown.Include
           (To_String (E.Target));
      end if;
   end Fire;

   --  The session used Target: every trigger that showed it there has
   --  helped, once for each time it did.
   procedure Credit (B : in out Base; Session_Id : String; Target : String) is
   begin
      if not B.Sessions.Contains (Session_Id) then
         return;
      end if;
      declare
         Firings : Firing_Vectors.Vector renames
           B.Sessions (Session_Id).Firings;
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
      Session : constant String := To_String (E.Session);
   begin
      if Session /= "" and then Head (E.Target, 2) = "e-" then
         if not B.Acts.Contains (Target) then
            B.Acts.Insert (Target, Experiences.Act_Vectors.Empty_Vector);
         end if;
         B.Acts (Target).Append
           (Experiences.Act'
              (Session =>
                 To_Unbounded_String
                   (Fragments.Session_Source
                      (To_String (E.Origin), Session)),
               At_Time => E.At_Time));
      end if;
   end Add_Act;

   procedure Use_Target
     (B        : in out Base;
      E        : Entries.Item;
      Ordinal  : Natural;
      Settings : Brain_Settings)
   is
      Session_Id : constant String := To_String (E.Session);
      Target     : constant String := To_String (E.Target);
      From_It    : Core.Text_Lists.Set;
   begin
      Credit (B, Session_Id, Target);
      if B.Fragments.Contains (Target) then
         From_It.Include (Target);
      elsif Target /= "" then
         for F of B.Fragments loop
            if F.Source = Target then
               From_It.Include (To_String (F.Id));
               Credit (B, Session_Id, To_String (F.Id));
            end if;
         end loop;
      end if;
      for Id of From_It loop
         --  Making room for one can have pushed out the next.
         if B.Fragments.Contains (Id) and then not B.Pins.Contains (Id) then
            Lists.Used (B.List, Id, Session_Id);
            Fit (B, Ordinal, Settings);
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

      Session_Id : constant String := To_String (E.Session);

      --  A function, because not every kind has a target.
      function Target return String is (To_String (E.Target));
   begin
      if E.Kind in Session_Started | Fired | Stopped and then Session_Id /= ""
      then
         See (B, Session_Id, Ordinal);
      end if;

      case E.Kind is
         when Session_Started =>
            if Session_Id /= "" then
               if E.Transcript /= "" then
                  B.Sessions (Session_Id).Transcript := E.Transcript;
               end if;
               if E.Cleared then
                  B.Sessions (Session_Id).Shown.Clear;
               end if;
            end if;

         when Fired =>
            Fire (B, E);

         when Stopped =>
            --  The reason for the stop was the text of the fragment, so it
            --  was shown too.
            if Session_Id /= "" then
               B.Sessions (Session_Id).Stopped.Include (Target);
               B.Sessions (Session_Id).Shown.Include (Target);
            end if;

         when Used =>
            Add_Act (B, E);
            Use_Target (B, E, Ordinal, Settings);

         --  Only the sleep run reads the last four.
         when Searched | Asked | Condensed | Compared | Remembered =>
            null;

         when Gap =>
            Miss (B, E.Query);

         when Note_Changed =>
            if E.Other /= "" then
               Rename (B, Target, To_String (E.Other));
            end if;

         when Fragment_Made =>
            Make (B, E, Ordinal, Settings);

         when Trigger_Set =>
            Set_Trigger (B, Target, E.New_Trigger);

         when Trigger_Dropped =>
            Drop_Trigger (B, Target, E.Trigger_Id);

         when Pinned =>
            if B.Fragments.Contains (Target) then
               Lists.Remove (B.List, Target);
               B.Pins.Include (Target);
            end if;

         when Unpinned =>
            if B.Pins.Contains (Target) then
               B.Pins.Delete (Target);
               Enlist (B, Target, E, Ordinal, Settings);
            end if;

         when Retired =>
            Retire (B, Target);

         when Entries.Contradiction =>
            Oppose (B, E.Target, E.Other);

         when Replayed =>
            if B.Sessions.Contains (Session_Id) then
               B.Sessions (Session_Id).Replayed := E.Count;
            end if;

         when Slept =>
            --  The date is the first ten characters of the time.
            B.Last_Sleep.Include
              (To_String (E.Origin), Head (E.At_Time, 10));
      end case;
      B.Ordinal := Ordinal;
   end Apply;

end Synapse.Brain.Base;
