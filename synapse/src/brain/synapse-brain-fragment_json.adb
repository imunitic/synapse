with Synapse.Brain.Secrets;
with Synapse.Core.UTF8;

package body Synapse.Brain.Fragment_Json is

   package UTF8 renames Synapse.Core.UTF8;

   use type JSON.Kind;

   function Image (S : Situation) return String is
     (case S is
         when Neither         => "neither",
         when After_Error     => "after-error",
         when Before_Irreversible => "before-irreversible");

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
      Add_Text (Members, "origin", T.Origin);
      return Builders.To_Object (Members);
   end To_Value;

   function To_Value (F : Fragments.Fragment) return JSON.Value is
      Members  : Builders.Member_Lists.Vector;
      Triggers : Builders.Value_Lists.Vector;
   begin
      Add_Text (Members, "id", F.Id);
      Add_Text (Members, "text", Clean (F.Text));
      Add_Text (Members, "topic", F.Topic);
      Add_Flag (Members, "private", F.Is_Private);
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

   ---------------------------------------------------------------------------
   --  Reading
   ---------------------------------------------------------------------------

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
      Result.Origin  := Text_Of (V, "origin");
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
        (Id         => Text_Of (V, "id"),
         Text       => Text_Of (V, "text"),
         Topic      => Text_Of (V, "topic"),
         Is_Private => Flag_Of (V, "private"),
         Source     => Text_Of (V, "source"),
         Title      => Text_Of (V, "title"),
         Tested     => Text_Of (V, "tested"),
         Version    => Text_Of (V, "version"),
         Foreign    => Flag_Of (V, "foreign"),
         Guess      => Flag_Of (V, "guess"),
         others     => <>);
   begin
      for I in 1 .. JSON.Length (Triggers) loop
         Result.Triggers.Append (To_Trigger (JSON.Element (Triggers, I)));
      end loop;
      return Result;
   end To_Fragment;

end Synapse.Brain.Fragment_Json;
