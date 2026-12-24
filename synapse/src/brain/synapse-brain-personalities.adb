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
                 State.Traits
                   (if How = Adapters.Brain_Settings.Oldest
                    then Longest_Unseen (State.Traits)
                    else Natural (Changes.Length) mod Most_Traits + 1)
                   .Id;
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
