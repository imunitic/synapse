with Ada.Characters.Latin_1;

with Synapse.Brain.Cues;
with Synapse.Brain.Lists;
with Synapse.Brain.Naps;
with Synapse.Brain.Source;
with Synapse.Brain.Uses;

package body Synapse.Brain.Lookups is

   use type Base.Holder_Kind;
   use type Experiences.Experience_Kind;

   LF : constant Character := Ada.Characters.Latin_1.LF;

   --  The fewest letters of a word that counts for Find without a trigger.
   Shortest : constant := 4;

   ---------------------------------------------------------------------------
   --  What a text says
   ---------------------------------------------------------------------------

   function Hear (Text : String) return Heard is
      Result : Heard;
   begin
      Result.Words := Cues.Words_Of (Text);
      for Word of Result.Words loop
         Result.Known.Include (To_String (Word));
      end loop;
      return Result;
   end Hear;

   --  The text can be long, so its words are gone through in their order only
   --  for a term of several words that are all there.
   function Says (H : Heard; Term : String) return Boolean is
      Wanted : constant Core.Text_Lists.Vector := Cues.Words_Of (Term);
   begin
      return
        not Wanted.Is_Empty
        and then
          (for all Word of Wanted => H.Known.Contains (To_String (Word)))
        and then
          (Natural (Wanted.Length) = 1 or else Cues.Occurs (Term, H.Words));
   end Says;

   function Says_All
     (H : Heard; Terms : Core.Text_Lists.Vector) return Boolean is
     (not Terms.Is_Empty
      and then (for all Term of Terms => Says (H, To_String (Term))));

   --  Whether T is for the state and the origin of R.
   function Is_For (T : Fragments.Trigger; R : Request) return Boolean is
     ((T.Any or else T.State = R.State)
      and then (T.Origin = "" or else T.Origin = R.Origin));

   function Fits
     (T : Fragments.Trigger; R : Request; H : Heard) return Boolean is
     (Is_For (T, R) and then Says_All (H, T.Terms));

   function Is_Clear (T : Fragments.Trigger) return Boolean is
      Common : constant Core.Text_Lists.Set := Naps.Common_Words;
      Words  : Core.Text_Lists.Set;
   begin
      for Term of T.Terms loop
         for Word of Cues.Words_Of (To_String (Term)) loop
            if Cues.Is_Marked (To_String (Word)) then
               return True;
            elsif not Common.Contains (To_String (Word)) then
               Words.Include (To_String (Word));
            end if;
         end loop;
      end loop;
      return Natural (Words.Length) >= 2;
   end Is_Clear;

   function Reaches
     (T          : Fragments.Trigger;
      Topic      : Unbounded_String;
      Is_Private : Boolean;
      Here       : Unbounded_String) return Boolean is
     (Is_Home (Topic, Here) or else (not Is_Private and then Is_Clear (T)));

   package Holder_Vectors is new
     Ada.Containers.Vectors (Positive, Base.Holder, "=" => Base."=");

   --  What holds a word of the text, each once, in the order of the text.
   function Touched (B : Base.Base; H : Heard) return Holder_Vectors.Vector is
      Result : Holder_Vectors.Vector;
      Seen   : Base.Holder_Sets.Set;
      Done   : Core.Text_Lists.Set;
   begin
      for Word of H.Words loop
         if not Done.Contains (To_String (Word)) then
            Done.Include (To_String (Word));
            for By of Base.Holders (B, To_String (Word)) loop
               if not Seen.Contains (By) then
                  Seen.Include (By);
                  Result.Append (By);
               end if;
            end loop;
         end if;
      end loop;
      return Result;
   end Touched;

   ---------------------------------------------------------------------------
   --  Which fragment comes first
   ---------------------------------------------------------------------------

   type Candidate is record
      Id : Unbounded_String;

      --  How well it answers a question; always 0 for a trigger.
      Score : Natural := 0;

      Is_Home : Boolean := True;

      --  When an experience was changed; the same for all facts.
      Changed : Long_Long_Integer := Experiences.No_Time;

      --  Of its strongest trigger that fired.
      Best : Base.Count;

      --  0 when it is pinned.
      Position : Natural := 0;

      --  The ids of the triggers that fired.
      Triggers : Core.Text_Lists.Vector;
   end record;

   --  Compares (Helped + 1) / (Fired + 2) in whole numbers. A trigger that
   --  never fired is in the middle.
   function Is_Stronger (Left, Right : Base.Count) return Boolean is
     ((Long_Long_Integer (Left.Helped) + 1)
      * (Long_Long_Integer (Right.Fired) + 2)
      > (Long_Long_Integer (Right.Helped) + 1)
        * (Long_Long_Integer (Left.Fired) + 2));

   function Is_Before (Left, Right : Candidate) return Boolean is
     (if Left.Score /= Right.Score then Left.Score > Right.Score
      elsif Left.Is_Home /= Right.Is_Home then Left.Is_Home
      elsif Left.Changed /= Right.Changed then Left.Changed > Right.Changed
      elsif Is_Stronger (Left.Best, Right.Best) then True
      elsif Is_Stronger (Right.Best, Left.Best) then False
      elsif Left.Position /= Right.Position
      then Left.Position < Right.Position
      else Left.Id < Right.Id);

   package Candidate_Vectors is new
     Ada.Containers.Vectors (Positive, Candidate);
   package Sorting is new Candidate_Vectors.Generic_Sorting (Is_Before);

   --  The Changed of a candidate for what the layer K has with this id.
   function Changed_Of
     (B : Base.Base; K : Layers.Layer_Kind; Id : Unbounded_String)
      return Long_Long_Integer is
     (case K is
         when Layers.Facts      => Experiences.No_Time,
         when Layers.Experience =>
           Experiences.Instant (B.Experiences (To_String (Id)).Changed),
         when Layers.Intentions =>
           Experiences.Instant (B.Intentions (To_String (Id)).Made));

   function Count_Of
     (B : Base.Base; Trigger_Id : Unbounded_String) return Base.Count is
     (if B.Counts.Contains (To_String (Trigger_Id))
      then B.Counts (To_String (Trigger_Id))
      else (others => 0));

   --  Whether the trigger T of F, which is in the layer K, can wake it for R.
   function Reaches
     (B : Base.Base;
      K : Layers.Layer_Kind;
      F : Fragments.Fragment;
      T : Fragments.Trigger;
      R : Request) return Boolean
   is
      Is_Stand : constant Boolean :=
        (case K is
            when Layers.Facts | Layers.Intentions => False,
            when Layers.Experience                =>
              B.Experiences (To_String (F.Id)).Kind = Experiences.Stand);
   begin
      return
        (if not Is_Stand then Reaches (T, F.Topic, F.Is_Private, R.Topic)
         elsif Is_Home (F.Topic, R.Topic) then False
         else
           Reaches (T, F.Topic, F.Is_Private, R.Topic)
           or else (R.Topic = General and then not F.Is_Private));
   end Reaches;

   function Was_Shown
     (B : Base.Base; R : Request; Target : Unbounded_String) return Boolean is
     (B.Episodes.Contains (To_String (R.Episode))
      and then
        B.Episodes (To_String (R.Episode)).Shown.Contains
          (To_String (Target)));

   --  Whether a fragment that brings F up was shown to the episode of R, and
   --  one telling word of a trigger of F is in the text of H.
   function Wakes_By_Link
     (B : Base.Base; F : Fragments.Fragment; R : Request; H : Heard)
      return Boolean
   is
      Id : constant String := To_String (F.Id);

      function Says_A_Word (T : Fragments.Trigger) return Boolean is
        (for some Term of T.Terms =>
           Uses.Telling_Words (To_String (Term)).Overlap (H.Known));
   begin
      return
        B.Links.Contains (Id)
        and then
          (for some Other of B.Links (Id) =>
             Was_Shown (B, R, To_Unbounded_String (Other)))
        and then May_Come_Up (F.Topic, F.Is_Private, R.Topic)
        and then
          (for some T of F.Triggers =>
             Is_For (T, R) and then Says_A_Word (T));
   end Wakes_By_Link;

   --  Gives each of Items its position in the list, or 0.
   procedure Set_Positions
     (B : Base.Base; Items : in out Candidate_Vectors.Vector) is
   begin
      if Items.Is_Empty then
         return;
      end if;
      declare
         Positions : constant Lists.Position_Maps.Map :=
           Lists.Positions (B.List);
      begin
         for C of Items loop
            if Positions.Contains (C.Id) then
               C.Position := Positions (C.Id);
            end if;
         end loop;
      end;
   end Set_Positions;

   --  What Holders has of the layer K with a trigger that fits, best first.
   --  With By_Link also the fragments that a link wakes. Such a one has the
   --  trigger "", so that no trigger counts it.
   function Woken
     (B       : Base.Base;
      K       : Layers.Layer_Kind;
      R       : Request;
      H       : Heard;
      Holders : Holder_Vectors.Vector;
      By_Link : Boolean) return Candidate_Vectors.Vector
   is
      Result : Candidate_Vectors.Vector;
   begin
      for By of Holders loop
         if By.Kind = Base.Holder_Of (K)
           and then Base.Has (B, K, To_String (By.Id))
         then
            declare
               F : constant Fragments.Fragment :=
                 Base.Get (B, K, To_String (By.Id));
               C : Candidate;
            begin
               for T of F.Triggers loop
                  if Fits (T, R, H) and then Reaches (B, K, F, T, R) then
                     if C.Triggers.Is_Empty
                       or else Is_Stronger (Count_Of (B, T.Id), C.Best)
                     then
                        C.Best := Count_Of (B, T.Id);
                     end if;
                     C.Triggers.Append (T.Id);
                  end if;
               end loop;
               if By_Link
                 and then C.Triggers.Is_Empty
                 and then Wakes_By_Link (B, F, R, H)
               then
                  C.Triggers.Append (Null_Unbounded_String);
               end if;
               if not C.Triggers.Is_Empty then
                  C.Id := F.Id;
                  C.Is_Home := Is_Home (F.Topic, R.Topic);
                  C.Changed := Changed_Of (B, K, F.Id);
                  Result.Append (C);
               end if;
            end;
         end if;
      end loop;
      Set_Positions (B, Result);
      Sorting.Sort (Result);
      return Result;
   end Woken;

   ---------------------------------------------------------------------------
   --  Lines
   ---------------------------------------------------------------------------

   function Id_And_Title (Id, Title : Unbounded_String) return String is
     (To_String (Id)
      & (if Id = "" or else Title = "" then "" else " ")
      & (if Title = "" then "" else '"' & To_String (Title) & '"'));

   function Origin
     (B : Base.Base; F : Fragments.Fragment) return String
   is
      Locator : constant String := To_String (F.Source);
   begin
      if Locator = "" then
         return "";
      elsif not B.Items.Contains (Locator) then
         return Id_And_Title (F.Source, F.Title);
      end if;
      declare
         It : constant Source.Item := B.Items (Locator);
      begin
         return
           Id_And_Title ((if It.Id = "" then F.Source else It.Id), It.Title);
      end;
   end Origin;

   --  Says what F is about when that is not at home at Here, or "".
   function About
     (F : Fragments.Fragment; Here : Unbounded_String) return String is
     (if Is_Home (F.Topic, Here) then ""
      else "About " & To_String (F.Topic) & ": ");

   --  Text with its further lines indented, so that none of them can pass for
   --  a line of the brain.
   function Indented (Text : Unbounded_String) return String is
      Result : Unbounded_String;
   begin
      for C of To_String (Text) loop
         Append (Result, C);
         if C = LF then
            Append (Result, "  ");
         end if;
      end loop;
      return To_String (Result);
   end Indented;

   function Statement
     (B : Base.Base; F : Fragments.Fragment; R : Request) return String is
     (About (F, R.Topic)
      & Certainties.Mark
          (Certainties.Of_Fragment
             (B, F, To_String (R.Text), R.Topic, R.State))
      & Indented (F.Text));

   function Line_Of
     (B : Base.Base; F : Fragments.Fragment; R : Request) return String
   is
      From : constant String := Origin (B, F);
   begin
      return
        "- " & Statement (B, F, R) & " [" & To_String (F.Id)
        & (if From = "" then "" else "; " & From) & "]";
   end Line_Of;

   function Memory_Statement
     (E     : Experiences.Experience;
      Here  : Unbounded_String;
      State : Situation := Neither) return String is
     (Certainties.Mark (Certainties.Of_Experience (E, State))
      & (if E.What.Title = "" then "" else Indented (E.What.Title) & ": ")
      --  The mark of a stand has named its topic already.
      & (if E.Kind = Experiences.Stand then "" else About (E.What, Here))
      & Indented (E.What.Text));

   function Memory_Line
     (E     : Experiences.Experience;
      Here  : Unbounded_String;
      State : Situation := Neither) return String is
     ("- " & Memory_Statement (E, Here, State) & " ["
      & To_String (E.What.Id)
      & (if E.What.Source = "" then "" else "; " & To_String (E.What.Source))
      & "]");

   --  What I says after its mark: its matter, its text and its conditions.
   function Intention_Body
     (I : Intentions.Intention; Here : Unbounded_String) return String
   is
      Conditions : constant String := Intentions.Conditions (I);
   begin
      return
        (if I.What.Title = "" then "" else Indented (I.What.Title) & ": ")
        & About (I.What, Here) & Indented (I.What.Text)
        & (if Conditions = "" then ""
           else " (" & Indented (To_Unbounded_String (Conditions)) & ")");
   end Intention_Body;

   function Intention_Statement
     (I     : Intentions.Intention;
      Here  : Unbounded_String;
      State : Situation := Neither) return String is
     (Certainties.Mark (Certainties.Of_Intention (I, State))
      & Intention_Body (I, Here));

   function Missed_Line (I : Intentions.Intention) return String is
     ("- Missed and now forgotten, an intention of "
      & To_String (Head (I.Made, 10)) & ": "
      & Intention_Body (I, I.What.Topic));

   function Intention_Line
     (I     : Intentions.Intention;
      Here  : Unbounded_String;
      State : Situation := Neither) return String is
     ("- " & Intention_Statement (I, Here, State) & " ["
      & To_String (I.What.Id)
      & (if I.What.Source = "" then "" else "; " & To_String (I.What.Source))
      & "]");

   --  A note to point to.
   type Pointed is record
      --  The words it was found by.
      Terms : Core.Text_Lists.Vector;

      --  How many notes have the name.
      Number : Natural := 0;

      --  The latest of them, or "" for none.
      Locator : Unbounded_String;

      --  "" when a name brought it up.
      Trigger_Id : Unbounded_String;
   end record;

   function Line_Of (B : Base.Base; P : Pointed) return String is
      It    : constant Source.Item := B.Items (To_String (P.Locator));
      About : Unbounded_String;
   begin
      for Term of P.Terms loop
         Append (About, (if About = "" then "" else " and ") & Term);
      end loop;
      return
        (if P.Number = 1 then "- There is a note about " & To_String (About)
           & ": "
         else
           "- There are"
           & Natural'Image (P.Number)
           & " notes about "
           & To_String (About)
           & ", the latest is ")
        & Id_And_Title (It.Id, It.Title)
        & ", synapse vault-read """
        & To_String (P.Locator)
        & '"';
   end Line_Of;

   ---------------------------------------------------------------------------
   --  The start of an episode
   ---------------------------------------------------------------------------

   function Is_Made_Later (Left, Right : Intentions.Intention) return Boolean
   is
      L : constant Long_Long_Integer := Experiences.Instant (Left.Made);
      R : constant Long_Long_Integer := Experiences.Instant (Right.Made);
   begin
      return (if L /= R then L > R else Left.What.Id < Right.What.Id);
   end Is_Made_Later;

   package Made_Sorting is new
     Intentions.Intention_Vectors.Generic_Sorting (Is_Made_Later);

   function Due_At_Start
     (B : Base.Base; Here : Unbounded_String; Today : String)
      return Intentions.Intention_Vectors.Vector
   is
      Result : Intentions.Intention_Vectors.Vector;
   begin
      if Today /= "" then
         for I of B.Intentions loop
            if I.What.Topic = Here and then Intentions.Is_Due (I, Today) then
               Result.Append (I);
            end if;
         end loop;
         Made_Sorting.Sort (Result);
      end if;
      return Result;
   end Due_At_Start;

   function At_Start
     (B      : Base.Base;
      Here   : Unbounded_String;
      Today  : String := "";
      Missed : Intentions.Intention_Vectors.Vector :=
        Intentions.Intention_Vectors.Empty_Vector) return String
   is
      --  Nothing is going on yet.
      R      : constant Request := (Topic => Here, others => <>);
      Result : Unbounded_String;

      procedure Add_Pins (Topic : Unbounded_String) is
      begin
         for C in B.Pins.Iterate loop
            declare
               Id : constant String := Base.Pin_Maps.Key (C);
            begin
               if B.Fragments.Contains (Id)
                 and then B.Fragments (Id).Topic = Topic
               then
                  Append (Result, LF & Line_Of (B, B.Fragments (Id), R));
               end if;
            end;
         end loop;
      end Add_Pins;
   begin
      for K in Layers.Layer_Kind loop
         if Layers.Described (K).Comes_Up (Layers.On_Waking) then
            case K is
               when Layers.Facts =>
                  Add_Pins (Here);
                  if Here /= General then
                     Add_Pins (To_Unbounded_String (General));
                  end if;

               when Layers.Experience =>
                  for E of B.Experiences loop
                     if E.Kind = Experiences.Stand
                       and then E.What.Topic = Here
                     then
                        Append (Result, LF & Memory_Line (E, Here));
                     end if;
                  end loop;

               when Layers.Intentions =>
                  for I of Due_At_Start (B, Here, Today) loop
                     Append (Result, LF & Intention_Line (I, Here));
                  end loop;
                  for I of Missed loop
                     Append (Result, LF & Missed_Line (I));
                  end loop;
            end case;
         end if;
      end loop;
      return To_String (Result);
   end At_Start;

   ---------------------------------------------------------------------------
   --  Lookup
   ---------------------------------------------------------------------------

   --  The note to point to, with Number 0 when there is none. Not_From holds
   --  the sources of the fragments in the answer.
   function Note_For
     (B        : Base.Base;
      R        : Request;
      H        : Heard;
      Holders  : Holder_Vectors.Vector;
      Not_From : Core.Text_Lists.Set) return Pointed
   is
      None : Pointed;

      function Is_New (Locator : Unbounded_String) return Boolean is
        (B.Items.Contains (To_String (Locator))
         and then not Not_From.Contains (To_String (Locator))
         and then not Was_Shown (B, R, Locator));

      --  What the pointer gives here; Items has the latest first.
      function By_Name (P : Base.Pointer) return Pointed is
         Result : Pointed;
      begin
         if not Says_All (H, P.Terms) then
            return None;
         end if;
         for Locator of P.Items loop
            if B.Items.Contains (To_String (Locator))
              and then
                (P.Exact
                 or else
                   Is_Home (B.Items (To_String (Locator)).Topic, R.Topic))
            then
               if Result.Number = 0 then
                  Result.Locator := Locator;
               end if;
               Result.Number := Result.Number + 1;
            end if;
         end loop;
         Result.Terms := P.Terms;
         return
           (if Result.Number > 0 and then Is_New (Result.Locator) then Result
            else None);
      end By_Name;

      function By_Leftover (Trigger_Id : Unbounded_String) return Pointed is
      begin
         for L of B.Left loop
            if L.Trigger.Id = Trigger_Id
              and then Is_Home (L.Topic, R.Topic)
              and then Is_New (L.Locator)
              and then Fits (L.Trigger, R, H)
            then
               return (L.Trigger.Terms, 1, L.Locator, Trigger_Id);
            end if;
         end loop;
         return None;
      end By_Leftover;

      type Origin_Kind is (By_Exact_Name, By_Trigger, By_Title);

      function Try (By : Base.Holder; Kind : Origin_Kind) return Pointed is
        (case By.Kind is
            when Base.Of_Fragment | Base.Of_Experience
               | Base.Of_Intention                     => None,
            when Base.Of_Leftover =>
              (if Kind = By_Trigger then By_Leftover (By.Id) else None),
            when Base.Of_Pointer  =>
              (if By.Place in 1 .. B.Pointers.Last_Index
                 and then Kind
                          = (if B.Pointers (By.Place).Exact
                             then By_Exact_Name
                             else By_Title)
               then By_Name (B.Pointers (By.Place))
               else None));
   begin
      for Kind in Origin_Kind loop
         for By of Holders loop
            declare
               Result : constant Pointed := Try (By, Kind);
            begin
               if Result.Number > 0 then
                  return Result;
               end if;
            end;
         end loop;
      end loop;
      return None;
   end Note_For;

   function Look_Up
     (B     : Base.Base;
      R     : Request;
      Shown : Positive;
      Today : String := "") return Answer
   is
      H       : constant Heard := Hear (To_String (R.Text));
      Holders : constant Holder_Vectors.Vector := Touched (B, H);
      Sources : Core.Text_Lists.Set;
      Count   : Natural := 0;
      Result  : Answer;

      procedure Add_Line (Line : String) is
      begin
         if Result.Text = "" then
            Append (Result.Text, Heading);
         end if;
         Append (Result.Text, LF & Line);
      end Add_Line;

      procedure Add_Fired
        (Target, Trigger_Id : Unbounded_String;
         There              : Core.Text_Lists.Set :=
           Core.Text_Lists.Sets.Empty_Set) is
      begin
         Result.Fired.Append
           (Entries.Item'
              (Kind       => Entries.Fired,
               At_Time    => Null_Unbounded_String,
               Origin     => R.Origin,
               Episode    => R.Episode,
               Topic      => R.Topic,
               Target     => Target,
               Trigger_Id => Trigger_Id,
               There      => There));
      end Add_Fired;

      procedure Add_Fired
        (C     : Candidate;
         There : Core.Text_Lists.Set := Core.Text_Lists.Sets.Empty_Set) is
      begin
         for Trigger_Id of C.Triggers loop
            Add_Fired (C.Id, Trigger_Id, There);
         end loop;
      end Add_Fired;

      procedure Add_Facts is
      begin
         for C of Woken (B, Layers.Facts, R, H, Holders, By_Link => True)
         loop
            exit when Count = Shown;
            if not Was_Shown (B, R, C.Id) then
               declare
                  F : constant Fragments.Fragment :=
                    B.Fragments (To_String (C.Id));
               begin
                  Add_Line (Line_Of (B, F, R));
                  Sources.Include (To_String (F.Source));
                  Add_Fired (C, Uses.Already_In (F, To_String (R.Text)));
               end;
               Count := Count + 1;
            end if;
         end loop;
      end Add_Facts;

      --  The episode that wrote an experience or an intention last has it in
      --  its context.
      Writer : constant Unbounded_String :=
        To_Unbounded_String
          (Fragments.Episode_Source
             (To_String (R.Origin), To_String (R.Episode)));

      procedure Add_Experience is
      begin
         for C of
           Woken (B, Layers.Experience, R, H, Holders, By_Link => False)
         loop
            declare
               E : constant Experiences.Experience :=
                 B.Experiences (To_String (C.Id));
            begin
               if E.What.Source /= Writer
                 and then not Was_Shown (B, R, C.Id)
               then
                  Add_Line (Memory_Line (E, R.Topic, R.State));
                  Add_Fired (C);
                  return;
               end if;
            end;
         end loop;
      end Add_Experience;

      procedure Add_Intention is
      begin
         for C of
           Woken (B, Layers.Intentions, R, H, Holders, By_Link => False)
         loop
            declare
               I : constant Intentions.Intention :=
                 B.Intentions (To_String (C.Id));
            begin
               if not Intentions.Is_Missed (I, Today)
                 and then I.What.Source /= Writer
                 and then not Was_Shown (B, R, C.Id)
               then
                  Add_Line (Intention_Line (I, R.Topic, R.State));
                  Add_Fired (C);
                  return;
               end if;
            end;
         end loop;
      end Add_Intention;
   begin
      for K in Layers.Layer_Kind loop
         if Layers.Described (K).Comes_Up (Layers.By_Cue) then
            case K is
               when Layers.Facts =>
                  Add_Facts;

               when Layers.Experience =>
                  Add_Experience;

               when Layers.Intentions =>
                  Add_Intention;
            end case;
         end if;
      end loop;

      declare
         Note : constant Pointed := Note_For (B, R, H, Holders, Sources);
      begin
         if Note.Number > 0 then
            Add_Line (Line_Of (B, Note));
            Add_Fired (Note.Locator, Note.Trigger_Id);
         end if;
      end;
      return Result;
   end Look_Up;

   function Has_Stopped
     (B : Base.Base; R : Request; Id : String) return Boolean is
     (B.Episodes.Contains (To_String (R.Episode))
      and then B.Episodes (To_String (R.Episode)).Stopped.Contains (Id));

   function Stopping (B : Base.Base; R : Request) return Maybe_Fragment is
      H : constant Heard := Hear (To_String (R.Text));
   begin
      if R.Episode = ""
        or else (B.Pins.Is_Empty and then R.State /= Before_Irreversible)
      then
         return (Found => False);
      end if;
      --  Only facts stop anything, and only by a trigger that fits in full.
      for C of
        Woken (B, Layers.Facts, R, H, Touched (B, H), By_Link => False)
      loop
         declare
            Id : constant String := To_String (C.Id);
         begin
            if not B.Fragments (Id).Foreign
              and then not Has_Stopped (B, R, Id)
              and then
                (B.Pins.Contains (Id)
                 or else
                   (R.State = Before_Irreversible
                    and then not B.Fragments (Id).Guess
                    and then not Was_Shown (B, R, C.Id)))
            then
               return (Found => True, Value => B.Fragments (Id));
            end if;
         end;
      end loop;
      return (Found => False);
   end Stopping;

   function Stopping_Intentions
     (B     : Base.Base;
      R     : Request;
      Today : String;
      Runs  : not null access function
        (Command, Named : String) return Boolean)
      return Intentions.Intention_Vectors.Vector
   is
      Result : Intentions.Intention_Vectors.Vector;
   begin
      if R.Episode = "" then
         return Result;
      end if;
      for I of Due_At_Start (B, R.Topic, Today) loop
         if I.When_Due.Command /= ""
           and then not Has_Stopped (B, R, To_String (I.What.Id))
           and then Runs
                      (To_String (R.Text), To_String (I.When_Due.Command))
         then
            Result.Append (I);
         end if;
      end loop;
      return Result;
   end Stopping_Intentions;

   ---------------------------------------------------------------------------
   --  A question
   ---------------------------------------------------------------------------

   function Find
     (B           : Base.Base;
      Query, Here : String;
      Limit       : Positive;
      K           : Layers.Layer_Kind := Layers.Facts;
      Today       : String            := "")
      return Fragment_Vectors.Vector
   is
      Asked  : constant Core.Text_Lists.Set :=
        Hear (Query).Known.Difference (Naps.Common_Words);
      Place  : constant Unbounded_String := To_Unbounded_String (Here);
      Found  : Candidate_Vectors.Vector;
      Result : Fragment_Vectors.Vector;

      --  F as an answer; its Score is 0 when it is none.
      function Rated (F : Fragments.Fragment) return Candidate is
         In_Text     : constant Core.Text_Lists.Set :=
           Hear (To_String (F.Text)).Known;
         In_Triggers : Core.Text_Lists.Set :=
           (case K is
               when Layers.Facts      => Core.Text_Lists.Sets.Empty_Set,
               when Layers.Experience | Layers.Intentions =>
                 Hear (To_String (F.Title)).Known);
         C           : Candidate;
      begin
         for T of F.Triggers loop
            for Term of T.Terms loop
               In_Triggers.Union (Hear (To_String (Term)).Known);
            end loop;
            if Is_Stronger (Count_Of (B, T.Id), C.Best) then
               C.Best := Count_Of (B, T.Id);
            end if;
         end loop;
         for Word of Asked loop
            if In_Triggers.Contains (Word) then
               C.Score := C.Score + 2;
            elsif Word'Length >= Shortest and then In_Text.Contains (Word)
            then
               C.Score := C.Score + 1;
            end if;
         end loop;
         C.Id := F.Id;
         C.Is_Home := Is_Home (F.Topic, Place);
         C.Changed := Changed_Of (B, K, F.Id);
         return C;
      end Rated;

      procedure Consider (F : Fragments.Fragment) is
      begin
         if May_Come_Up (F.Topic, F.Is_Private, Place) then
            declare
               C : constant Candidate := Rated (F);
            begin
               if C.Score > 0 then
                  Found.Append (C);
               end if;
            end;
         end if;
      end Consider;
   begin
      case K is
         when Layers.Facts =>
            for F of B.Fragments loop
               Consider (F);
            end loop;

         when Layers.Experience =>
            for E of B.Experiences loop
               Consider (E.What);
            end loop;

         when Layers.Intentions =>
            for N of B.Intentions loop
               if not Intentions.Is_Missed (N, Today) then
                  Consider (N.What);
               end if;
            end loop;
      end case;
      Set_Positions (B, Found);
      Sorting.Sort (Found);
      for C of Found loop
         exit when Natural (Result.Length) = Limit;
         Result.Append (Base.Get (B, K, To_String (C.Id)));
      end loop;
      return Result;
   end Find;

end Synapse.Brain.Lookups;
