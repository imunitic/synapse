with Synapse.Brain.Cues;
with Synapse.Brain.Fragment_Json;
with Synapse.Core.JSON.Builders;
with Synapse.Core.Note_Text;

package body Synapse.Brain.Experiences is

   package JSON renames Synapse.Core.JSON;
   package Builders renames Synapse.Core.JSON.Builders;

   use type Core.Text_Lists.Vector;
   use type JSON.Kind;

   LF : constant Character := Character'Val (10);

   Seconds_Of_A_Day : constant := 86_400;

   --  This many days on which it was written, or uses by other episodes, make
   --  an experience a candidate.
   Days_For_A_Mark : constant := 3;
   Acts_For_A_Mark : constant := 2;

   ---------------------------------------------------------------------------
   --  The line
   ---------------------------------------------------------------------------

   function To_Line (E : Experience) return String is
      Members : Builders.Member_Lists.Vector;
      Days    : Builders.Value_Lists.Vector;
   begin
      Builders.Add (Members, "kind", JSON.Make_String (Image (E.Kind)));
      Fragment_Json.Add_Text (Members, "first_episode", E.First_Episode);
      Fragment_Json.Add_Text (Members, "made", E.Made);
      Fragment_Json.Add_Text (Members, "changed", E.Changed);
      for Day of E.Days loop
         Days.Append (JSON.Make_String (Day));
      end loop;
      Builders.Add (Members, "days", Builders.To_Array (Days));
      Fragment_Json.Add_Text (Members, "marked", E.Marked);
      Fragment_Json.Add_Text (Members, "decided", E.Decided);
      Builders.Add (Members, "fragment", Fragment_Json.To_Value (E.What));
      return JSON.To_String (Builders.To_Object (Members));
   end To_Line;

   function Kind_In (V : JSON.Value) return Experience_Kind is
      Word : constant String :=
        JSON.As_String (Fragment_Json.Needed (V, "kind", JSON.JSON_String));
   begin
      for K in Experience_Kind loop
         if Image (K) = Word then
            return K;
         end if;
      end loop;
      raise Fragment_Json.Malformed with "kind";
   end Kind_In;

   function Days_In (V : JSON.Value) return Core.Text_Lists.Set is
      Days   : constant JSON.Value :=
        Fragment_Json.Needed (V, "days", JSON.JSON_Array);
      Result : Core.Text_Lists.Set;
   begin
      if not JSON.Is_String_List (Days) then
         raise Fragment_Json.Malformed with "days";
      end if;
      for I in 1 .. JSON.Length (Days) loop
         Result.Include (JSON.As_String (JSON.Element (Days, I)));
      end loop;
      return Result;
   end Days_In;

   function From_Line (Line : String) return Maybe_Experience is
      Parsed : constant JSON.Parse_Result := JSON.Parse (Line);
   begin
      if not Parsed.Ok or else JSON.Kind_Of (Parsed.Item) /= JSON.JSON_Object
      then
         return (Found => False);
      end if;
      return
        (Found => True,
         Value =>
           (Kind          => Kind_In (Parsed.Item),
            What          =>
              Fragment_Json.To_Fragment
                (Fragment_Json.Needed
                   (Parsed.Item, "fragment", JSON.JSON_Object)),
            First_Episode =>
              Fragment_Json.Text_Of (Parsed.Item, "first_episode"),
            Made          => Fragment_Json.Text_Of (Parsed.Item, "made"),
            Changed       => Fragment_Json.Text_Of (Parsed.Item, "changed"),
            Days          => Days_In (Parsed.Item),
            Marked        => Fragment_Json.Text_Of (Parsed.Item, "marked"),
            Decided       => Fragment_Json.Text_Of (Parsed.Item, "decided")));
   exception
      when Fragment_Json.Malformed =>
         return (Found => False);
   end From_Line;

   ---------------------------------------------------------------------------
   --  Times
   ---------------------------------------------------------------------------

   function Instant (Text : Unbounded_String) return Long_Long_Integer is
      Valid   : Boolean;
      Seconds : Long_Long_Integer;
   begin
      Core.Note_Text.Parse_Instant_Seconds (To_String (Text), Valid, Seconds);
      return (if Valid then Seconds else No_Time);
   end Instant;

   --  Whether more than Days have gone from Since to Now. True for a Since
   --  that is no time.
   function Is_Over
     (Since : Unbounded_String; Now : Long_Long_Integer; Days : Positive)
      return Boolean is
     (Instant (Since) < Now - Long_Long_Integer (Days) * Seconds_Of_A_Day);

   ---------------------------------------------------------------------------
   --  Remembering
   ---------------------------------------------------------------------------

   --  The position of the experience that E would replace, or 0.
   function Position_Of_Same
     (Items : Experience_Vectors.Vector; E : Experience) return Natural
   is
      Matter : constant Core.Text_Lists.Vector :=
        Cues.Words_Of (To_String (E.What.Title));
   begin
      for I in 1 .. Items.Last_Index loop
         if Items (I).What.Topic = E.What.Topic
           and then (Items (I).Kind = Stand) = (E.Kind = Stand)
           and then
             (E.Kind = Stand
              or else Cues.Words_Of (To_String (Items (I).What.Title))
                      = Matter)
         then
            return I;
         end if;
      end loop;
      return 0;
   end Position_Of_Same;

   --  Why the episode of E cannot write it because of what it has written, or
   --  "" when it can. The one at Same does not count, since E replaces it.
   function Why_Too_Many
     (Items : Experience_Vectors.Vector;
      E     : Experience;
      Same  : Natural;
      Limit : Positive) return String
   is
      Matters : Unbounded_String;
      Little  : Unbounded_String;
      Count   : Natural := 0;
   begin
      for I in 1 .. Items.Last_Index loop
         if I /= Same
           and then Items (I).Kind /= Stand
           and then Items (I).What.Source = E.What.Source
         then
            Count := Count + 1;
            Append
              (Matters,
               (if Count = 1 then "" else "; ") & Items (I).What.Title);
            if Items (I).Kind = Small then
               Little := Items (I).What.Title;
            end if;
         end if;
      end loop;
      return
        (if Count >= Limit
         then
           "there are" & Integer'Image (Count)
           & " from this episode already, so another one can only replace one"
           & " of them, by writing on the same matter: " & To_String (Matters)
         elsif E.Kind = Small and then Little /= ""
         then
           "there is a small thing from this episode already, so another"
           & " one can only replace it, by writing on the same matter: "
           & To_String (Little)
         else "");
   end Why_Too_Many;

   --  Deletes the oldest until at most Limit are left, stands not counted.
   --  The ones with a mark go last.
   procedure Make_Room
     (Items : in out Experience_Vectors.Vector; Limit : Positive)
   is
      function Goes_Before (Left, Right : Experience) return Boolean is
        (if (Left.Marked = "") /= (Right.Marked = "") then Left.Marked = ""
         else Instant (Left.Changed) < Instant (Right.Changed));

      Count : Natural;
      First : Natural;
   begin
      loop
         Count := 0;
         First := 0;
         for I in 1 .. Items.Last_Index loop
            if Items (I).Kind /= Stand then
               Count := Count + 1;
               if First = 0 or else Goes_Before (Items (I), Items (First)) then
                  First := I;
               end if;
            end if;
         end loop;
         exit when Count <= Limit;
         Items.Delete (First);
      end loop;
   end Make_Room;

   procedure Remember
     (Items    : in out Experience_Vectors.Vector;
      New_One  : Experience;
      Replaces : String;
      Settings : Adapters.Brain_Settings.Settings;
      Id, Why  : out Unbounded_String)
   is
      Same : constant Natural := Position_Of_Same (Items, New_One);

      --  A new id for New_One. The one it replaces is part of it, so two
      --  stands written in the same second have different ones.
      function Fresh_Id return Unbounded_String is
        (To_Unbounded_String
           ("e-"
            & Fragments.Short_Hash
                (To_String
                   (New_One.What.Topic & LF & New_One.What.Title & LF
                    & New_One.Made & LF & Replaces))));

      procedure Add_Day (Days : in out Core.Text_Lists.Set) is
      begin
         if Instant (New_One.Changed) /= No_Time then
            Days.Include (Slice (New_One.Changed, 1, 10));
         end if;
      end Add_Day;

      Result : Experience := New_One;
   begin
      Id := Null_Unbounded_String;
      Why :=
        To_Unbounded_String
          (Fragments.Why_Not
             (To_String (New_One.What.Text), Largest_Text (New_One.Kind)));
      if Why /= "" then
         return;
      end if;

      if New_One.Kind = Stand then
         if Same > 0 and then Items (Same).What.Id /= Replaces then
            Why :=
              "the topic has a stand already, " & Items (Same).What.Id
              & ", and it is replaced only by its id: "
              & Items (Same).What.Text;
            return;
         end if;
      elsif Same > 0
        and then Instant (Items (Same).Changed) > Instant (New_One.Changed)
      then
         Add_Day (Items (Same).Days);
         Id := Items (Same).What.Id;
         return;
      else
         Why :=
           To_Unbounded_String
             (Why_Too_Many
                (Items, New_One, Same, Settings.Experience_Episode));
         if Why /= "" then
            return;
         end if;
      end if;

      if Same > 0 then
         Result.What.Is_Private :=
           New_One.What.Is_Private or else Items (Same).What.Is_Private;
         Result.Made          := Items (Same).Made;
         Result.First_Episode := Items (Same).First_Episode;
         Result.Days          := Items (Same).Days;
         Result.Marked        := Items (Same).Marked;
         Result.Decided       := Items (Same).Decided;
      else
         Result.First_Episode := New_One.What.Source;
         Result.Days.Clear;
         Result.Marked  := Null_Unbounded_String;
         Result.Decided := Null_Unbounded_String;
      end if;
      Add_Day (Result.Days);
      Result.What.Id :=
        (if Same > 0 and then New_One.Kind /= Stand then Items (Same).What.Id
         else Fresh_Id);
      if New_One.Kind = Stand and then New_One.What.Topic /= General then
         Result.What.Triggers :=
           [Fragments.Trigger'
              (Terms  => Cues.Words_Of (To_String (New_One.What.Topic)),
               others => <>)];
      end if;
      for T of Result.What.Triggers loop
         T.Id :=
           To_Unbounded_String
             (Fragments.Id_For (T, To_String (Result.What.Id)));
      end loop;

      if Same > 0 then
         Items.Replace_Element (Same, Result);
      else
         Items.Append (Result);
         Make_Room (Items, Settings.Experience_Size);
      end if;
      Id := Result.What.Id;
   end Remember;

   ---------------------------------------------------------------------------
   --  Growing old
   ---------------------------------------------------------------------------

   procedure Unmark (E : in out Experience; Now : String) is
   begin
      E.Marked := Null_Unbounded_String;
      E.Days.Clear;
      E.Decided := To_Unbounded_String (Now);
   end Unmark;

   procedure Unmark
     (Items   : in out Experience_Vectors.Vector;
      Id, Now : String;
      Found   : out Boolean) is
   begin
      Found := False;
      for E of Items loop
         if E.What.Id = Id then
            Unmark (E, Now);
            Found := True;
         end if;
      end loop;
   end Unmark;

   --  How many uses of E count: those of other episodes than its first one,
   --  since it was last decided.
   function Count_Of_Acts
     (E : Experience; Acts : Act_Maps.Map) return Natural
   is
      Id     : constant String            := To_String (E.What.Id);
      Since  : constant Long_Long_Integer := Instant (E.Decided);
      Result : Natural                    := 0;
   begin
      if Acts.Contains (Id) then
         for A of Acts (Id) loop
            if A.Episode /= E.First_Episode
              and then Instant (A.At_Time) > Since
            then
               Result := Result + 1;
            end if;
         end loop;
      end if;
      return Result;
   end Count_Of_Acts;

   function Aged
     (Items    : Experience_Vectors.Vector;
      Acts     : Act_Maps.Map;
      Now      : String;
      Settings : Adapters.Brain_Settings.Settings)
      return Experience_Vectors.Vector
   is
      Today : constant Long_Long_Integer :=
        Instant (To_Unbounded_String (Now));

      function Lifetime (K : Experience_Kind) return Positive is
        (case K is
            when Stand | Happened | Open_Point => Settings.Experience_Days,
            when Closed_Point | Small          =>
              Settings.Experience_Small_Days);

      Result : Experience_Vectors.Vector;
   begin
      if Today = No_Time then
         return Items;
      end if;
      for Item of Items loop
         declare
            E : Experience := Item;
         begin
            if E.Kind /= Stand
              and then E.Marked = ""
              and then
                (Natural (E.Days.Length) >= Days_For_A_Mark
                 or else Count_Of_Acts (E, Acts) >= Acts_For_A_Mark)
            then
               E.Marked := To_Unbounded_String (Now);
            end if;
            if E.Marked /= ""
              and then Is_Over (E.Marked, Today, Settings.Experience_Days)
            then
               Unmark (E, Now);
            end if;
            if Instant (E.Changed) /= No_Time
              and then
                (E.Marked /= ""
                 or else not Is_Over (E.Changed, Today, Lifetime (E.Kind)))
            then
               Result.Append (E);
            end if;
         end;
      end loop;
      Make_Room (Result, Settings.Experience_Size);
      return Result;
   end Aged;

end Synapse.Brain.Experiences;
