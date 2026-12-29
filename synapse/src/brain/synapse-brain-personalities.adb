with Synapse.Brain.Experiences;
with Synapse.Brain.Fragment_Json;
with Synapse.Core.JSON.Builders;

package body Synapse.Brain.Personalities is

   package JSON renames Synapse.Core.JSON;
   package Builders renames Synapse.Core.JSON.Builders;

   use type Adapters.Brain_Settings.Eviction;
   use type JSON.Kind;

   ---------------------------------------------------------------------------
   --  The line
   ---------------------------------------------------------------------------

   function Image (K : Change_Kind) return String is
     (case K is
         when Seeded  => "seeded",
         when Noticed => "noticed",
         when Entered => "entered",
         when Left    => "left",
         when Reset   => "reset");

   function To_Line (C : Change) return String is
      Members : Builders.Member_Lists.Vector;
   begin
      Builders.Add (Members, "kind", JSON.Make_String (Image (C.Kind)));
      Fragment_Json.Add_Text (Members, "at", C.At_Time);
      Fragment_Json.Add_Text (Members, "id", C.Id);
      Fragment_Json.Add_Text (Members, "text", C.Text);
      Fragment_Json.Add_Text (Members, "episode", C.Episode);
      Fragment_Json.Add_Text (Members, "shown", C.Shown);
      Fragment_Json.Add_Text (Members, "to", C.To);
      return JSON.To_String (Builders.To_Object (Members));
   end To_Line;

   function Kind_In (V : JSON.Value) return Change_Kind is
      Word : constant String :=
        JSON.As_String (Fragment_Json.Needed (V, "kind", JSON.JSON_String));
   begin
      for K in Change_Kind loop
         if Image (K) = Word then
            return K;
         end if;
      end loop;
      raise Fragment_Json.Malformed with "kind";
   end Kind_In;

   function From_Line (Line : String) return Maybe_Change is
      Parsed : constant JSON.Parse_Result := JSON.Parse (Line);
   begin
      if not Parsed.Ok or else JSON.Kind_Of (Parsed.Item) /= JSON.JSON_Object
      then
         return (Found => False);
      end if;
      return
        (Found => True,
         Value =>
           (Kind    => Kind_In (Parsed.Item),
            At_Time => Fragment_Json.Text_Of (Parsed.Item, "at"),
            Id      => Fragment_Json.Text_Of (Parsed.Item, "id"),
            Text    => Fragment_Json.Text_Of (Parsed.Item, "text"),
            Episode => Fragment_Json.Text_Of (Parsed.Item, "episode"),
            Shown   => Fragment_Json.Text_Of (Parsed.Item, "shown"),
            To      => Fragment_Json.Text_Of (Parsed.Item, "to")));
   exception
      when Fragment_Json.Malformed =>
         return (Found => False);
   end From_Line;

   ---------------------------------------------------------------------------
   --  The state
   ---------------------------------------------------------------------------

   --  The position of the trait Id in Items, or 0.
   function Position
     (Items : Trait_Vectors.Vector; Id : Unbounded_String) return Natural is
   begin
      for I in 1 .. Items.Last_Index loop
         if Items (I).Id = Id then
            return I;
         end if;
      end loop;
      return 0;
   end Position;

   --  The position, from First on, of the one that has not shown for the
   --  longest time. On a tie it is the one that came first.
   function Longest_Unseen
     (Items : Trait_Vectors.Vector; First : Positive := 1) return Positive
   is
      Result : Positive := Items.Last_Index;
   begin
      for I in reverse First .. Items.Last_Index loop
         if Experiences.Instant (Items (I).Last_Shown)
           < Experiences.Instant (Items (Result).Last_Shown)
         then
            Result := I;
         end if;
      end loop;
      return Result;
   end Longest_Unseen;

   --  Adds to T that it showed as C says.
   procedure Add_Sighting (T : in out Trait; C : Change) is
      Shown : constant Long_Long_Integer := Experiences.Instant (C.Shown);
   begin
      if not T.Episodes.Contains (C.Episode) then
         T.Episodes.Append (C.Episode);
      end if;
      if Shown /= Experiences.No_Time then
         T.Days.Include (Slice (C.Shown, 1, 10));
      end if;
      if Shown > Experiences.Instant (T.Last_Shown) then
         T.Last_Shown := C.Shown;
      end if;
   end Add_Sighting;

   --  Works C, which is neither a Seeded nor a Reset, into P.
   procedure Apply (P : in out Personality; C : Change)
   with Pre => C.Kind in Noticed | Entered | Left
   is
      In_Traits     : constant Natural := Position (P.Traits, C.Id);
      In_Candidates : constant Natural := Position (P.Candidates, C.Id);
   begin
      case C.Kind is
         when Noticed        =>
            if In_Traits > 0 then
               Add_Sighting (P.Traits (In_Traits), C);
            elsif In_Candidates > 0 then
               Add_Sighting (P.Candidates (In_Candidates), C);
            elsif C.Text /= "" then
               P.Candidates.Prepend
                 (Trait'(Id => C.Id, Text => C.Text, others => <>));
               Add_Sighting (P.Candidates (1), C);
               if P.Candidates.Last_Index > Most_Candidates then
                  P.Candidates.Delete
                    (Longest_Unseen (P.Candidates, First => 2));
               end if;
            end if;

         when Entered        =>
            if In_Candidates > 0 then
               declare
                  T : Trait := P.Candidates (In_Candidates);
               begin
                  T.Entered := C.At_Time;
                  P.Candidates.Delete (In_Candidates);
                  P.Traits.Prepend (T);
               end;
            end if;

         when Left           =>
            if In_Traits > 0 then
               P.Traits.Delete (In_Traits);
            end if;

         when Seeded | Reset =>
            null;
      end case;
   end Apply;

   --  The personality that has nothing but the seed of C, since Since.
   function Only_Seed
     (C : Change; Since : Unbounded_String) return Personality is
     (Seed       => C.Text,
      Traits     =>
        [Trait'
           (Id         => C.Id,
            Text       => C.Text,
            Is_Seed    => True,
            Last_Shown => Since,
            Entered    => Since,
            others     => <>)],
      Candidates => []);

   --  What the changes up to Last give.
   function State_After
     (Changes : Change_Vectors.Vector; Last : Natural) return Personality
   is
      --  The last change that does not build on the one before it, and the
      --  one it goes back to.
      First  : Natural := Last;
      Target : Natural;
      Result : Personality;
   begin
      while First > 0 and then Changes (First).Kind not in Seeded | Reset loop
         First := First - 1;
      end loop;
      if First = 0 then
         return Result;
      end if;

      Target := First;
      if Changes (First).Kind = Seeded or else Changes (First).To = "" then
         while Target > 0 and then Changes (Target).Kind /= Seeded loop
            Target := Target - 1;
         end loop;
         if Target > 0 then
            Result := Only_Seed (Changes (Target), Changes (First).At_Time);
         end if;
      else
         loop
            Target := Target - 1;
            exit when Target = 0
              or else Head (Changes (Target).At_Time, 10)
                      <= Changes (First).To;
         end loop;
         Result := State_After (Changes, Target);
      end if;

      if Result.Seed /= "" then
         for I in First + 1 .. Last loop
            Apply (Result, Changes (I));
         end loop;
      end if;
      return Result;
   end State_After;

   function State_Of (Changes : Change_Vectors.Vector) return Personality is
     (State_After (Changes, Changes.Last_Index));

   function Next_To_Go
     (P : Personality; How : Adapters.Brain_Settings.Eviction)
      return Unbounded_String is
     (if How = Adapters.Brain_Settings.Oldest
        and then P.Traits.Last_Index >= Most_Traits
      then P.Traits (Longest_Unseen (P.Traits)).Id
      else Null_Unbounded_String);

   ---------------------------------------------------------------------------
   --  The history
   ---------------------------------------------------------------------------

   function Closest_First
     (Candidates : Trait_Vectors.Vector) return Trait_Vectors.Vector
   is
      --  How many episodes and days T still needs.
      function Missing (T : Trait) return Natural is
        (Integer'Max (0, Episodes_To_Enter - Natural (T.Episodes.Length))
         + Integer'Max (0, Days_To_Enter - Natural (T.Days.Length)));

      function Goes_Before (Left, Right : Trait) return Boolean is
        (if Missing (Left) /= Missing (Right)
         then Missing (Left) < Missing (Right)
         else
           Experiences.Instant (Left.Last_Shown)
           > Experiences.Instant (Right.Last_Shown));

      Result : Trait_Vectors.Vector;
      Place  : Positive;
   begin
      --  Generic_Sorting does not keep the order of equal ones.
      for T of Candidates loop
         Place := Result.Last_Index + 1;
         while Place > 1 and then Goes_Before (T, Result (Place - 1)) loop
            Place := Place - 1;
         end loop;
         Result.Insert (Place, T);
      end loop;
      return Result;
   end Closest_First;

   function History_Of (Changes : Change_Vectors.Vector) return History is
      State   : Personality;
      Courses : Course_Vectors.Vector;
      Result  : History;

      --  The position of the course of Id, or 0.
      function Course_At (Id : Unbounded_String) return Natural is
      begin
         for I in 1 .. Courses.Last_Index loop
            if Courses (I).What.Id = Id then
               return I;
            end if;
         end loop;
         return 0;
      end Course_At;

      --  Brings the course of T up to T. It begins when there is none.
      procedure Keep (T : Trait) is
         Place : constant Natural := Course_At (T.Id);
      begin
         if Place = 0 then
            Courses.Append (Course'(What => T, others => <>));
         else
            Courses (Place).What := T;
         end if;
      end Keep;

      function Is_Open (C : Course) return Boolean is
        (not C.Spans.Is_Empty and then C.Spans.Last_Element.To = "");

      --  Adds that a trait showed as C says, when State took it.
      procedure Add_Showing (C : Change) is
         Known : constant Trait_Vectors.Vector :=
           Trait_Vectors."&" (State.Traits, State.Candidates);
         Place : constant Natural := Position (Known, C.Id);
      begin
         if Place > 0 then
            Keep (Known (Place));
            Courses (Course_At (C.Id)).Showings.Append
              (Showing'(Shown => C.Shown, Episode => C.Episode));
         end if;
      end Add_Showing;

      --  Ends and begins spans at At_Time, so that those that are open are
      --  those of the traits of State.
      procedure Follow_State (At_Time : Unbounded_String) is
      begin
         for T of State.Traits loop
            Keep (T);
         end loop;
         for T of State.Candidates loop
            Keep (T);
         end loop;
         for C of Courses loop
            if Position (State.Traits, C.What.Id) > 0 then
               if not Is_Open (C) then
                  C.Spans.Append (Span'(From => At_Time, others => <>));
               end if;
            elsif Is_Open (C) then
               C.Spans (C.Spans.Last_Index).To := At_Time;
            end if;
         end loop;
      end Follow_State;

      --  Moves the course of Id from Courses to where it belongs in Result.
      procedure Take (Id : Unbounded_String; Stands : Standing) is
         Place : constant Natural := Course_At (Id);
      begin
         if Place > 0 then
            Courses (Place).Stands := Stands;
            Result.Traits.Append (Courses (Place));
            Courses.Delete (Place);
         end if;
      end Take;

      --  Moves the course of the seed from Courses to Result.
      procedure Take_Seed is
         Planted : Change;
         Place   : Natural;
      begin
         for C of Changes loop
            if C.Kind = Seeded and then C.Text = State.Seed then
               Planted := C;
            end if;
         end loop;
         Place := Course_At (Planted.Id);
         Result.Seed := Courses (Place);
         Courses.Delete (Place);
         Result.Seed.What.Is_Seed := True;
         Result.Seed.What.Entered := Planted.At_Time;
         Result.Seed.Stands :=
           (if Position (State.Traits, Planted.Id) > 0 then Is_In
            elsif Position (State.Candidates, Planted.Id) > 0 then On_The_Way
            else Gone);
      end Take_Seed;

      --  Moves the courses of those that left from Courses to Result.
      procedure Take_Gone is
         First : constant Positive := Result.Traits.Last_Index + 1;
         Place : Positive;

         function Left_At (C : Course) return Long_Long_Integer is
           (Experiences.Instant (C.Spans.Last_Element.To));
      begin
         for C of Courses loop
            if not C.Spans.Is_Empty then
               Place := Result.Traits.Last_Index + 1;
               while Place > First
                 and then Left_At (C) > Left_At (Result.Traits (Place - 1))
               loop
                  Place := Place - 1;
               end loop;
               Result.Traits.Insert (Place, C);
            end if;
         end loop;
      end Take_Gone;
   begin
      for I in 1 .. Changes.Last_Index loop
         if Changes (I).Kind = Reset and then State.Seed /= "" then
            Result.Resets.Append (Changes (I));
         end if;
         if Changes (I).Kind in Seeded | Reset then
            State := State_After (Changes, I);
         elsif State.Seed /= "" then
            Apply (State, Changes (I));
         end if;
         if Changes (I).Kind = Noticed then
            Add_Showing (Changes (I));
         else
            Follow_State (Changes (I).At_Time);
         end if;
      end loop;

      if State.Seed = "" then
         return (others => <>);
      end if;
      Take_Seed;
      for T of State.Traits loop
         Take (T.Id, Is_In);
      end loop;
      for T of Closest_First (State.Candidates) loop
         Take (T.Id, On_The_Way);
      end loop;
      Take_Gone;
      return Result;
   end History_Of;

   ---------------------------------------------------------------------------
   --  Noticing
   ---------------------------------------------------------------------------

   procedure Notice
     (Changes : in out Change_Vectors.Vector;
      Seen    : Sighting_Vectors.Vector;
      Now     : String;
      How     : Adapters.Brain_Settings.Eviction;
      Added   : out Change_Vectors.Vector)
   is
      State : Personality := State_Of (Changes);

      procedure Add (C : Change) is
      begin
         Changes.Append (C);
         Added.Append (C);
         Apply (State, C);
      end Add;

      --  Lets the candidate Id in when it has shown often enough. One of a
      --  full personality goes for it.
      procedure Let_In (Id : Unbounded_String) is
         Place : constant Natural := Position (State.Candidates, Id);
      begin
         if Place = 0
           or else Natural (State.Candidates (Place).Episodes.Length)
                   < Episodes_To_Enter
           or else Natural (State.Candidates (Place).Days.Length)
                   < Days_To_Enter
         then
            return;
         end if;
         if State.Traits.Last_Index >= Most_Traits then
            declare
               --  A copy, since Add changes the list it is in.
               Goes : constant Unbounded_String :=
                 (if How = Adapters.Brain_Settings.Oldest
                  then Next_To_Go (State, How)
                  else
                    State.Traits
                      (Natural (Changes.Length) mod Most_Traits + 1)
                      .Id);
            begin
               Add
                 ((Kind    => Left,
                   At_Time => To_Unbounded_String (Now),
                   Id      => Goes,
                   others  => <>));
            end;
         end if;
         Add
           ((Kind    => Entered,
             At_Time => To_Unbounded_String (Now),
             Id      => Id,
             others  => <>));
      end Let_In;

      procedure Take (S : Sighting) is
         Id    : constant Unbounded_String :=
           (if S.Id /= "" then S.Id
            else To_Unbounded_String (Id_For (To_String (S.Text))));
         Known : constant Trait_Vectors.Vector :=
           Trait_Vectors."&" (State.Traits, State.Candidates);
         Place : constant Natural := Position (Known, Id);
      begin
         if (if S.Id /= "" then Place = 0
             else Why_No_Trait (To_String (S.Text)) /= "")
           or else
             (Place > 0 and then Known (Place).Episodes.Contains (S.Episode))
         then
            return;
         end if;
         Add
           ((Kind    => Noticed,
             At_Time => To_Unbounded_String (Now),
             Id      => Id,
             Text    => (if Place = 0 then S.Text else Null_Unbounded_String),
             Episode => S.Episode,
             Shown   => S.Shown,
             others  => <>));
         Let_In (Id);
      end Take;
   begin
      Added.Clear;
      if State.Seed /= "" then
         for S of Seen loop
            Take (S);
         end loop;
      end if;
   end Notice;

end Synapse.Brain.Personalities;
