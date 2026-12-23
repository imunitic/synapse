with Ada.Characters.Handling;

with Synapse.Brain.Secrets;
with Synapse.Core.JSON.Builders;
with Synapse.Core.UTF8;

package body Synapse.Brain.Entries is

   package JSON renames Synapse.Core.JSON;
   package Builders renames Synapse.Core.JSON.Builders;
   package UTF8 renames Synapse.Core.UTF8;

   use type JSON.Kind;

   --  A member of a line has the wrong type or a value it cannot have.
   Malformed : exception;

   function Image (K : Entry_Kind) return String is
     (Ada.Characters.Handling.To_Lower (K'Image));

   function Image (S : Situation) return String is
     (case S is
         when Neither         => "neither",
         when After_Error     => "after-error",
         when Before_Undoable => "before-undoable");

   ---------------------------------------------------------------------------
   --  Writing
   ---------------------------------------------------------------------------

   --  S with every byte that is not part of UTF-8 replaced by U+FFFD, since
   --  JSON takes nothing else.
   function Lossy (S : String) return String is
      Result : Unbounded_String;
      Pos    : Positive := S'First;
      Value  : Natural;
      Width  : Positive;
   begin
      if UTF8.Is_Valid (S) then
         return S;
      end if;
      while Pos <= S'Last loop
         UTF8.Decode_Lenient (S, Pos, Value, Width);
         if Value >= UTF8.Invalid_Byte_Base then
            Append (Result, UTF8.Encode (16#FFFD#));
         else
            Append (Result, S (Pos .. Pos + Width - 1));
         end if;
         Pos := Pos + Width;
      end loop;
      return To_String (Result);
   end Lossy;

   function Clean (S : Unbounded_String) return Unbounded_String is
     (To_Unbounded_String (Secrets.Redacted (To_String (S))));

   function Text_Value (S : Unbounded_String) return JSON.Value is
     (JSON.Make_String (Lossy (To_String (S))));

   procedure Add_Text
     (Members : in out Builders.Member_Lists.Vector;
      Key     : String;
      Text    : Unbounded_String) is
   begin
      if Text /= "" then
         Builders.Add (Members, Key, Text_Value (Text));
      end if;
   end Add_Text;

   procedure Add_Flag
     (Members : in out Builders.Member_Lists.Vector;
      Key     : String;
      Flag    : Boolean) is
   begin
      if Flag then
         Builders.Add (Members, Key, JSON.Make_Boolean (True));
      end if;
   end Add_Flag;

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

   procedure Add_Harness
     (Members : in out Builders.Member_Lists.Vector; H : Harness_Kind) is
   begin
      if H /= Unknown then
         Builders.Add (Members, "harness", JSON.Make_String (Image (H)));
      end if;
   end Add_Harness;

   function To_Value (T : Fragments.Trigger) return JSON.Value is
      Members : Builders.Member_Lists.Vector;
      Terms   : Builders.Value_Lists.Vector;
   begin
      Add_Text (Members, "id", T.Id);
      for Term of T.Terms loop
         Terms.Append (Text_Value (Clean (Term)));
      end loop;
      Builders.Add (Members, "terms", Builders.To_Array (Terms));
      if not T.Any then
         Builders.Add (Members, "state", JSON.Make_String (Image (T.State)));
      end if;
      Add_Harness (Members, T.Harness);
      return Builders.To_Object (Members);
   end To_Value;

   function To_Value (F : Fragments.Fragment) return JSON.Value is
      Members  : Builders.Member_Lists.Vector;
      Triggers : Builders.Value_Lists.Vector;
   begin
      Add_Text (Members, "id", F.Id);
      Add_Text (Members, "text", Clean (F.Text));
      Add_Text (Members, "project", F.Project);
      Add_Text (Members, "source", F.Source);
      Add_Text (Members, "title", Clean (F.Title));
      for T of F.Triggers loop
         Triggers.Append (To_Value (T));
      end loop;
      Builders.Add (Members, "triggers", Builders.To_Array (Triggers));
      Add_Text (Members, "tested", F.Tested);
      Add_Text (Members, "version", Clean (F.Version));
      Add_Flag (Members, "foreign", F.Foreign);
      Add_Flag (Members, "guess", F.Guess);
      return Builders.To_Object (Members);
   end To_Value;

   function To_Line (E : Item) return String is
      Members : Builders.Member_Lists.Vector;
   begin
      Builders.Add (Members, "kind", JSON.Make_String (Image (E.Kind)));
      Add_Text (Members, "at", E.At_Time);
      Add_Harness (Members, E.Harness);
      Add_Text (Members, "session", E.Session);
      Add_Text (Members, "project", E.Project);
      case E.Kind is
         when Session_Started =>
            Add_Flag (Members, "cleared", E.Cleared);
            Add_Text (Members, "transcript", E.Transcript);

         when Fired | Trigger_Dropped =>
            Add_Text (Members, "target", E.Target);
            Add_Text (Members, "trigger_id", E.Trigger_Id);

         when Stopped | Used | Pinned | Unpinned | Condensed =>
            Add_Text (Members, "target", E.Target);

         when Note_Changed | Retired | Contradiction | Compared =>
            Add_Text (Members, "target", E.Target);
            Add_Text (Members, "other", E.Other);

         when Trigger_Set =>
            Add_Text (Members, "target", E.Target);
            Builders.Add (Members, "trigger", To_Value (E.New_Trigger));

         when Searched | Gap =>
            Add_Text (Members, "query", Clean (E.Query));

         when Fragment_Made =>
            Builders.Add (Members, "fragment", To_Value (E.Made));

         when Replayed =>
            Add_Count (Members, "count", E.Count);
            if not E.Corrections.Is_Empty then
               declare
                  Turns : Builders.Value_Lists.Vector;
               begin
                  for Turn of E.Corrections loop
                     Turns.Append
                       (JSON.Make_Integer (Long_Long_Integer (Turn)));
                  end loop;
                  Builders.Add
                    (Members, "corrections", Builders.To_Array (Turns));
               end;
            end if;

         when Slept =>
            Add_Text (Members, "text", Clean (E.Text));

         when Asked =>
            Add_Count (Members, "tokens", E.Tokens);
      end case;
      return JSON.To_String (Builders.To_Object (Members));
   end To_Line;

   ---------------------------------------------------------------------------
   --  Reading
   ---------------------------------------------------------------------------

   --  The member Key of the object V, which has to be of the kind Wanted.
   function Needed
     (V : JSON.Value; Key : String; Wanted : JSON.Kind) return JSON.Value is
   begin
      if not JSON.Has_Member (V, Key)
        or else JSON.Kind_Of (JSON.Member_Value (V, Key)) /= Wanted
      then
         raise Malformed with Key;
      end if;
      return JSON.Member_Value (V, Key);
   end Needed;

   function Text_Of (V : JSON.Value; Key : String) return Unbounded_String is
     (if JSON.Has_Member (V, Key)
      then
        To_Unbounded_String
          (JSON.As_String (Needed (V, Key, JSON.JSON_String)))
      else Null_Unbounded_String);

   function Flag_Of (V : JSON.Value; Key : String) return Boolean is
     (JSON.Has_Member (V, Key)
      and then JSON.As_Boolean (Needed (V, Key, JSON.JSON_Boolean)));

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
     (V : JSON.Value; Key : String) return Turn_Numbers.Vector
   is
      Result : Turn_Numbers.Vector;
   begin
      if JSON.Has_Member (V, Key) then
         declare
            Turns : constant JSON.Value := Needed (V, Key, JSON.JSON_Array);
         begin
            for I in 1 .. JSON.Length (Turns) loop
               if JSON.Kind_Of (JSON.Element (Turns, I)) /= JSON.JSON_Integer
                 or else
                   JSON.As_Integer (JSON.Element (Turns, I))
                   not in 1 .. Long_Long_Integer (Positive'Last)
               then
                  raise Malformed with Key;
               end if;
               Result.Append
                 (Positive (JSON.As_Integer (JSON.Element (Turns, I))));
            end loop;
         end;
      end if;
      return Result;
   end Turns_Of;

   function Harness_In (V : JSON.Value) return Harness_Kind is
     (Harness_Of (To_String (Text_Of (V, "harness"))));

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

   function Situation_In (V : JSON.Value) return Situation is
      Word : constant String :=
        JSON.As_String (Needed (V, "state", JSON.JSON_String));
   begin
      for S in Situation loop
         if Image (S) = Word then
            return S;
         end if;
      end loop;
      raise Malformed with "state";
   end Situation_In;

   function To_Trigger (V : JSON.Value) return Fragments.Trigger is
      Result : Fragments.Trigger;
   begin
      if JSON.Kind_Of (V) /= JSON.JSON_Object then
         raise Malformed with "trigger";
      end if;
      Result.Id      := Text_Of (V, "id");
      Result.Harness := Harness_In (V);
      if JSON.Has_Member (V, "state") then
         Result.Any   := False;
         Result.State := Situation_In (V);
      end if;
      declare
         Terms : constant JSON.Value := Needed (V, "terms", JSON.JSON_Array);
      begin
         if not JSON.Is_String_List (Terms) then
            raise Malformed with "terms";
         end if;
         for I in 1 .. JSON.Length (Terms) loop
            Result.Terms.Append
              (To_Unbounded_String (JSON.As_String (JSON.Element (Terms, I))));
         end loop;
      end;
      return Result;
   end To_Trigger;

   function To_Fragment (V : JSON.Value) return Fragments.Fragment is
      Triggers : constant JSON.Value :=
        Needed (V, "triggers", JSON.JSON_Array);
      Result   : Fragments.Fragment  :=
        (Id      => Text_Of (V, "id"),
         Text    => Text_Of (V, "text"),
         Project => Text_Of (V, "project"),
         Source  => Text_Of (V, "source"),
         Title   => Text_Of (V, "title"),
         Tested  => Text_Of (V, "tested"),
         Version => Text_Of (V, "version"),
         Foreign => Flag_Of (V, "foreign"),
         Guess   => Flag_Of (V, "guess"),
         others  => <>);
   begin
      for I in 1 .. JSON.Length (Triggers) loop
         Result.Triggers.Append (To_Trigger (JSON.Element (Triggers, I)));
      end loop;
      return Result;
   end To_Fragment;

   --  The entry in the object V. Only the members of its kind are looked at.
   function To_Item (V : JSON.Value) return Item is
      Result : Item (Kind_In (V));
   begin
      Result.At_Time := Text_Of (V, "at");
      Result.Harness := Harness_In (V);
      Result.Session := Text_Of (V, "session");
      Result.Project := Text_Of (V, "project");
      case Result.Kind is
         when Session_Started =>
            Result.Cleared    := Flag_Of (V, "cleared");
            Result.Transcript := Text_Of (V, "transcript");

         when Fired | Trigger_Dropped =>
            Result.Target     := Text_Of (V, "target");
            Result.Trigger_Id := Text_Of (V, "trigger_id");

         when Stopped | Used | Pinned | Unpinned | Condensed =>
            Result.Target := Text_Of (V, "target");

         when Note_Changed | Retired | Contradiction | Compared =>
            Result.Target := Text_Of (V, "target");
            Result.Other  := Text_Of (V, "other");

         when Trigger_Set =>
            Result.Target      := Text_Of (V, "target");
            Result.New_Trigger :=
              To_Trigger (Needed (V, "trigger", JSON.JSON_Object));

         when Searched | Gap =>
            Result.Query := Text_Of (V, "query");

         when Fragment_Made =>
            Result.Made :=
              To_Fragment (Needed (V, "fragment", JSON.JSON_Object));

         when Replayed =>
            Result.Count       := Count_Of (V, "count");
            Result.Corrections := Turns_Of (V, "corrections");

         when Slept =>
            Result.Text := Text_Of (V, "text");

         when Asked =>
            Result.Tokens := Count_Of (V, "tokens");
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
