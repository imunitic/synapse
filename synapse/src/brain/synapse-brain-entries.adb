with Ada.Characters.Handling;

with Synapse.Brain.Fragment_Json;
with Synapse.Core.JSON.Builders;

package body Synapse.Brain.Entries is

   use Synapse.Brain.Fragment_Json;

   package JSON renames Synapse.Core.JSON;
   package Builders renames Synapse.Core.JSON.Builders;

   use type JSON.Kind;

   function Image (K : Entry_Kind) return String is
     (Ada.Characters.Handling.To_Lower (K'Image));

   function Image (S : Severity) return String is
     (Ada.Characters.Handling.To_Lower (S'Image));

   ---------------------------------------------------------------------------
   --  Writing
   ---------------------------------------------------------------------------

   procedure Add_Count
     (Members : in out Builders.Member_Lists.Vector;
      Key     : String;
      Number  : Natural) is
   begin
      if Number > 0 then
         Builders.Add
           (Members, Key, JSON.Make_Integer (Long_Long_Integer (Number)));
      end if;
   end Add_Count;

   procedure Add_Words
     (Members : in out Builders.Member_Lists.Vector;
      Key     : String;
      Words   : Core.Text_Lists.Set)
   is
      Items : Builders.Value_Lists.Vector;
   begin
      if not Words.Is_Empty then
         for Word of Words loop
            Items.Append (Text_Value (To_Unbounded_String (Word)));
         end loop;
         Builders.Add (Members, Key, Builders.To_Array (Items));
      end if;
   end Add_Words;

   function To_Line (E : Item) return String is
      Members : Builders.Member_Lists.Vector;
   begin
      Builders.Add (Members, "kind", JSON.Make_String (Image (E.Kind)));
      Add_Text (Members, "at", E.At_Time);
      Add_Text (Members, "origin", E.Origin);
      Add_Text (Members, "episode", E.Episode);
      Add_Text (Members, "topic", E.Topic);
      case E.Kind is
         when Episode_Began =>
            Add_Flag (Members, "cleared", E.Cleared);
            Add_Text (Members, "trace", E.Trace);

         when Fired =>
            Add_Text (Members, "target", E.Target);
            Add_Text (Members, "trigger_id", E.Trigger_Id);
            Add_Words (Members, "there", E.There);

         when Stopped =>
            Add_Text (Members, "target", E.Target);
            Add_Words (Members, "there", E.There);

         when Trigger_Dropped =>
            Add_Text (Members, "target", E.Target);
            Add_Text (Members, "trigger_id", E.Trigger_Id);

         when Used =>
            Add_Text (Members, "target", E.Target);
            Add_Text (Members, "found_by", Clean (E.Found_By));

         when Unpinned | Condensed | Remembered | Stand_Written
            | Intention_Made | Intention_Dropped | Intention_Missed =>
            Add_Text (Members, "target", E.Target);

         when Pinned =>
            Add_Text (Members, "target", E.Target);
            if E.Severity /= Warn then
               Builders.Add
                 (Members, "severity", JSON.Make_String (Image (E.Severity)));
            end if;

         when Note_Changed | Retired | Contradiction | Joined | Linked
            | Unlinked | Compared | Forgotten | Intention_Done =>
            Add_Text (Members, "target", E.Target);
            Add_Text (Members, "other", E.Other);

         when Trigger_Set =>
            Add_Text (Members, "target", E.Target);
            Builders.Add (Members, "trigger", To_Value (E.New_Trigger));

         when Searched | Gap =>
            Add_Text (Members, "query", Clean (E.Query));

         when Fragment_Made | Taken_In =>
            Builders.Add (Members, "fragment", To_Value (E.Made));

         when Replayed =>
            Add_Count (Members, "count", E.Count);
            if not E.Corrections.Is_Empty then
               declare
                  Steps : Builders.Value_Lists.Vector;
               begin
                  for Step of E.Corrections loop
                     Steps.Append
                       (JSON.Make_Integer (Long_Long_Integer (Step)));
                  end loop;
                  Builders.Add
                    (Members, "corrections", Builders.To_Array (Steps));
               end;
            end if;

         when Stand_Read =>
            Add_Count (Members, "count", E.Count);

         when Slept =>
            Add_Text (Members, "text", Clean (E.Text));

         when Asked =>
            Add_Count (Members, "cost", E.Cost);
      end case;
      return JSON.To_String (Builders.To_Object (Members));
   end To_Line;

   ---------------------------------------------------------------------------
   --  Reading
   ---------------------------------------------------------------------------

   function Count_Of (V : JSON.Value; Key : String) return Natural is
   begin
      if not JSON.Has_Member (V, Key) then
         return 0;
      end if;
      declare
         Number : constant Long_Long_Integer :=
           JSON.As_Integer (Needed (V, Key, JSON.JSON_Integer));
      begin
         if Number not in 0 .. Long_Long_Integer (Natural'Last) then
            raise Malformed with Key;
         end if;
         return Natural (Number);
      end;
   end Count_Of;

   function Turns_Of
     (V : JSON.Value; Key : String) return Step_Numbers.Vector
   is
      Result : Step_Numbers.Vector;
   begin
      if JSON.Has_Member (V, Key) then
         declare
            Steps : constant JSON.Value := Needed (V, Key, JSON.JSON_Array);
         begin
            for I in 1 .. JSON.Length (Steps) loop
               if JSON.Kind_Of (JSON.Element (Steps, I)) /= JSON.JSON_Integer
                 or else
                   JSON.As_Integer (JSON.Element (Steps, I))
                   not in 1 .. Long_Long_Integer (Positive'Last)
               then
                  raise Malformed with Key;
               end if;
               Result.Append
                 (Positive (JSON.As_Integer (JSON.Element (Steps, I))));
            end loop;
         end;
      end if;
      return Result;
   end Turns_Of;

   function Words_Of
     (V : JSON.Value; Key : String) return Core.Text_Lists.Set
   is
      Result : Core.Text_Lists.Set;
   begin
      if JSON.Has_Member (V, Key) then
         declare
            Words : constant JSON.Value := Needed (V, Key, JSON.JSON_Array);
         begin
            if not JSON.Is_String_List (Words) then
               raise Malformed with Key;
            end if;
            for I in 1 .. JSON.Length (Words) loop
               Result.Include (JSON.As_String (JSON.Element (Words, I)));
            end loop;
         end;
      end if;
      return Result;
   end Words_Of;

   function Kind_In (V : JSON.Value) return Entry_Kind is
      Word : constant String :=
        JSON.As_String (Needed (V, "kind", JSON.JSON_String));
   begin
      for K in Entry_Kind loop
         if Image (K) = Word then
            return K;
         end if;
      end loop;
      raise Malformed with "kind";
   end Kind_In;

   function Severity_In (V : JSON.Value) return Severity is
   begin
      if not JSON.Has_Member (V, "severity") then
         return Warn;
      end if;
      declare
         Word : constant String :=
           JSON.As_String (Needed (V, "severity", JSON.JSON_String));
      begin
         for S in Severity loop
            if Image (S) = Word then
               return S;
            end if;
         end loop;
         raise Malformed with "severity";
      end;
   end Severity_In;

   --  The entry in the object V. Only the members of its kind are looked at.
   function To_Item (V : JSON.Value) return Item is
      Result : Item (Kind_In (V));
   begin
      Result.At_Time := Text_Of (V, "at");
      Result.Origin  := Text_Of (V, "origin");
      Result.Episode := Text_Of (V, "episode");
      Result.Topic   := Text_Of (V, "topic");
      case Result.Kind is
         when Episode_Began =>
            Result.Cleared    := Flag_Of (V, "cleared");
            Result.Trace := Text_Of (V, "trace");

         when Fired =>
            Result.Target     := Text_Of (V, "target");
            Result.Trigger_Id := Text_Of (V, "trigger_id");
            Result.There      := Words_Of (V, "there");

         when Stopped =>
            Result.Target := Text_Of (V, "target");
            Result.There  := Words_Of (V, "there");

         when Trigger_Dropped =>
            Result.Target     := Text_Of (V, "target");
            Result.Trigger_Id := Text_Of (V, "trigger_id");

         when Used =>
            Result.Target   := Text_Of (V, "target");
            Result.Found_By := Text_Of (V, "found_by");

         when Unpinned | Condensed | Remembered | Stand_Written
            | Intention_Made | Intention_Dropped | Intention_Missed =>
            Result.Target := Text_Of (V, "target");

         when Pinned =>
            Result.Target   := Text_Of (V, "target");
            Result.Severity := Severity_In (V);

         when Note_Changed | Retired | Contradiction | Joined | Linked
            | Unlinked | Compared | Forgotten | Intention_Done =>
            Result.Target := Text_Of (V, "target");
            Result.Other  := Text_Of (V, "other");

         when Trigger_Set =>
            Result.Target      := Text_Of (V, "target");
            Result.New_Trigger :=
              To_Trigger (Needed (V, "trigger", JSON.JSON_Object));

         when Searched | Gap =>
            Result.Query := Text_Of (V, "query");

         when Fragment_Made | Taken_In =>
            Result.Made :=
              To_Fragment (Needed (V, "fragment", JSON.JSON_Object));

         when Replayed =>
            Result.Count       := Count_Of (V, "count");
            Result.Corrections := Turns_Of (V, "corrections");

         when Stand_Read =>
            Result.Count := Count_Of (V, "count");

         when Slept =>
            Result.Text := Text_Of (V, "text");

         when Asked =>
            Result.Cost := Count_Of (V, "cost");
      end case;
      return Result;
   end To_Item;

   function From_Line (Line : String) return Maybe_Item is
      Parsed : constant JSON.Parse_Result := JSON.Parse (Line);
   begin
      if not Parsed.Ok or else JSON.Kind_Of (Parsed.Item) /= JSON.JSON_Object
      then
         return (Found => False);
      end if;
      return (Found => True, Value => To_Item (Parsed.Item));
   exception
      when Malformed =>
         return (Found => False);
   end From_Line;

end Synapse.Brain.Entries;
