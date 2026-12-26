with Synapse.Brain.Cues;
with Synapse.Brain.Experiences;
with Synapse.Brain.Fragment_Json;
with Synapse.Brain.Secrets;
with Synapse.Core.JSON.Builders;
with Synapse.Core.Text_Lists;

package body Synapse.Brain.Intentions is

   package JSON renames Synapse.Core.JSON;
   package Builders renames Synapse.Core.JSON.Builders;

   use type Synapse.Core.Text_Lists.Vector;
   use type JSON.Kind;

   LF : constant Character := Character'Val (10);

   ---------------------------------------------------------------------------
   --  The line
   ---------------------------------------------------------------------------

   function Conditions (I : Intention) return String is
      Result : Unbounded_String;

      procedure Add (Word : String; Value : Unbounded_String) is
      begin
         if Value /= "" then
            Append
              (Result,
               (if Result = "" then "" else ", ") & Word & " " & Value);
         end if;
      end Add;
   begin
      Add ("from", I.When_Due.First_Day);
      Add ("until", I.When_Due.Last_Day);
      Add ("before", I.When_Due.Command);
      return To_String (Result);
   end Conditions;

   function To_Line (I : Intention) return String is
      Members : Builders.Member_Lists.Vector;
   begin
      Fragment_Json.Add_Text (Members, "made", I.Made);
      Fragment_Json.Add_Text (Members, "first_day", I.When_Due.First_Day);
      Fragment_Json.Add_Text (Members, "last_day", I.When_Due.Last_Day);
      Fragment_Json.Add_Text
        (Members, "command",
         To_Unbounded_String
           (Secrets.Redacted (To_String (I.When_Due.Command))));
      Builders.Add (Members, "fragment", Fragment_Json.To_Value (I.What));
      return JSON.To_String (Builders.To_Object (Members));
   end To_Line;

   function From_Line (Line : String) return Maybe_Intention is
      Parsed : constant JSON.Parse_Result := JSON.Parse (Line);
   begin
      if not Parsed.Ok or else JSON.Kind_Of (Parsed.Item) /= JSON.JSON_Object
      then
         return (Found => False);
      end if;
      return
        (Found => True,
         Value =>
           (What     =>
              Fragment_Json.To_Fragment
                (Fragment_Json.Needed
                   (Parsed.Item, "fragment", JSON.JSON_Object)),
            Made     => Fragment_Json.Text_Of (Parsed.Item, "made"),
            When_Due =>
              (First_Day =>
                 Fragment_Json.Text_Of (Parsed.Item, "first_day"),
               Last_Day  => Fragment_Json.Text_Of (Parsed.Item, "last_day"),
               Command   => Fragment_Json.Text_Of (Parsed.Item, "command"))));
   exception
      when Fragment_Json.Malformed =>
         return (Found => False);
   end From_Line;

   ---------------------------------------------------------------------------
   --  Remembering
   ---------------------------------------------------------------------------

   function Is_About (I : Intention; Matter, Topic : String) return Boolean is
     (I.What.Topic = Topic
      and then
        Cues.Words_Of (To_String (I.What.Title)) = Cues.Words_Of (Matter));

   --  The position of the intention that I would replace, or 0.
   function Position_Of_Same
     (Items : Intention_Vectors.Vector; I : Intention) return Natural
   is
   begin
      for P in 1 .. Items.Last_Index loop
         if Is_About
              (Items (P), To_String (I.What.Title), To_String (I.What.Topic))
         then
            return P;
         end if;
      end loop;
      return 0;
   end Position_Of_Same;

   --  Why the topic of New_One takes no further open intention, or "" when it
   --  does. The one at Same does not count, since New_One replaces it.
   function Why_Full
     (Items   : Intention_Vectors.Vector;
      New_One : Intention;
      Same    : Natural;
      Today   : String;
      Limit   : Positive) return String
   is
      Matters : Unbounded_String;
      Count   : Natural := 0;
   begin
      if Same > 0 and then not Is_Missed (Items (Same), Today) then
         return "";
      end if;
      for P in 1 .. Items.Last_Index loop
         if P /= Same
           and then Items (P).What.Topic = New_One.What.Topic
           and then not Is_Missed (Items (P), Today)
         then
            Count := Count + 1;
            Append
              (Matters,
               (if Count = 1 then "" else "; ") & Items (P).What.Title);
         end if;
      end loop;
      return
        (if Count < Limit then ""
         else
           "there are" & Integer'Image (Count) & " open intentions "
           & (if New_One.What.Topic = General then "without a topic"
              else "about " & To_String (New_One.What.Topic))
           & " already, so close or drop one of them first: "
           & To_String (Matters));
   end Why_Full;

   procedure Remember
     (Items    : in out Intention_Vectors.Vector;
      New_One  : Intention;
      Settings : Adapters.Brain_Settings.Settings;
      Id, Why  : out Unbounded_String)
   is
      Same   : constant Natural := Position_Of_Same (Items, New_One);
      Made   : constant String  := To_String (New_One.Made);
      Today  : constant String  :=
        (if Made'Length < 10 then Made
         else Made (Made'First .. Made'First + 9));
      Result : Intention        := New_One;
   begin
      Id := Null_Unbounded_String;
      Why :=
        To_Unbounded_String
          (Fragments.Why_Not (To_String (New_One.What.Text)));
      if Why /= "" then
         return;
      end if;
      if Same > 0
        and then
          Experiences.Instant (Items (Same).Made)
          > Experiences.Instant (New_One.Made)
      then
         Id := Items (Same).What.Id;
         return;
      end if;
      Why :=
        To_Unbounded_String
          (Why_Full
             (Items, New_One, Same, Today, Settings.Intention_Size));
      if Why /= "" then
         return;
      end if;

      if Same > 0 then
         Result.What.Id := Items (Same).What.Id;
         Result.What.Is_Private :=
           New_One.What.Is_Private or else Items (Same).What.Is_Private;
      else
         Result.What.Id :=
           To_Unbounded_String
             ("i-"
              & Fragments.Short_Hash
                  (To_String
                     (New_One.What.Topic & LF & New_One.What.Title & LF
                      & New_One.Made)));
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
      end if;
      Id := Result.What.Id;
   end Remember;

end Synapse.Brain.Intentions;
