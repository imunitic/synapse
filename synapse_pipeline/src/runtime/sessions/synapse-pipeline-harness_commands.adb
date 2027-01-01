with Ada.Characters.Handling;
with Ada.Strings.Fixed;

with Synapse.Core.Optional_Text;
with Synapse.Harness.Pipeline_Registry;
with Synapse.Pipeline.Json_Lines;

package body Synapse.Pipeline.Harness_Commands is

   use Ada.Strings.Unbounded;
   use type Failures.Failure_Kind;
   use type Synapse.Core.JSON.Kind;

   package JSON renames Synapse.Core.JSON;

   LF : constant Character := Character'Val (10);

   ---------------------------------------------------------------------------
   --  Small helpers
   ---------------------------------------------------------------------------

   function Lower (Text : String) return String
   renames Ada.Characters.Handling.To_Lower;

   function Contains (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   --  Text without the white space round it.
   function Stripped (Text : String) return String is
      First : Positive := Text'First;
      Last  : Natural := Text'Last;

      function Blank (C : Character) return Boolean is
        (C in ' ' | LF | Character'Val (13) | Character'Val (9));
   begin
      while First <= Last and then Blank (Text (First)) loop
         First := First + 1;
      end loop;
      while Last >= First and then Blank (Text (Last)) loop
         Last := Last - 1;
      end loop;
      return Text (First .. Last);
   end Stripped;

   function Is_Quota_Message (Text : String) return Boolean is
      Seen : constant String := Lower (Text);
   begin
      return Contains (Seen, "usage limit")
        or else Contains (Seen, "hit your limit")
        or else Contains (Seen, "rate limit")
        or else Contains (Seen, "rate_limit")
        or else Contains (Seen, "limit reached")
        or else Contains (Seen, "quota")
        or else Contains (Seen, "too many requests");
   end Is_Quota_Message;

   --  What a message says about when a quota resets: the words after
   --  `resets`, up to the end of the line.
   function Reset_Of
     (Text : String) return Synapse.Core.Optional_Text.Option
   is
      Key   : constant String := "resets ";
      Seen  : constant String := Lower (Text);
      Where : constant Natural := Ada.Strings.Fixed.Index (Seen, Key);
   begin
      if Where = 0 then
         return Synapse.Core.Optional_Text.None;
      end if;
      declare
         First : constant Positive := Where + Key'Length;
         Last  : Natural := Text'Last;
      begin
         for I in First .. Text'Last loop
            if Text (I) in LF | '"' then
               Last := I - 1;
               exit;
            end if;
         end loop;
         declare
            Said : constant String := Stripped (Text (First .. Last));
         begin
            if Said = "" then
               return Synapse.Core.Optional_Text.None;
            end if;
            return Synapse.Core.Optional_Text.Of_Value
              (To_Unbounded_String (Said));
         end;
      end;
   end Reset_Of;

   --  The start of Text, short enough to put in a message.
   function Brief (Text : String) return String is
      Shown : constant String := Stripped (Text);
   begin
      if Shown'Length > 400 then
         return Shown (Shown'First .. Shown'First + 399) & "...";
      end if;
      return Shown;
   end Brief;

   function Failed_With
     (Message : String; Quota_Status : Boolean := False) return Reply
   is
      Result : Reply (False);
   begin
      if Quota_Status or else Is_Quota_Message (Message) then
         Result.Failure.Kind := Failures.Quota_Exhausted;
         Result.Failure.Reset := Reset_Of (Message);
      else
         Result.Failure.Kind := Failures.Execution_Error;
      end if;
      Result.Failure.Message := To_Unbounded_String (Brief (Message));
      return Result;
   end Failed_With;

   --  A process that ended without a usable answer, said by how it ended.
   function Ended_Badly
     (Name : String; Ended : Session_Process.Process_Outcome) return Reply
   is
      Errors : constant String := To_String (Ended.Errors);
   begin
      if Ended.Exit_Code /= 0 then
         return Failed_With
           (Name & " exited with code" & Integer'Image (Ended.Exit_Code)
            & (if Brief (Errors) = "" then "" else ": " & Brief (Errors))
            & (if Is_Quota_Message (Errors) then " " & Errors else ""));
      end if;
      return Failed_With
        (Name & " finished without an answer"
         & (if Brief (Errors) = "" then "" else ": " & Brief (Errors)));
   end Ended_Badly;

   function Text_Member (Item : JSON.Value; Key : String) return String
   renames Json_Lines.Text_Member;

   function Count_Member (Item : JSON.Value; Key : String) return Natural is
   begin
      if JSON.Kind_Of (Item) = JSON.JSON_Object
        and then JSON.Has_Member (Item, Key)
        and then JSON.Kind_Of (JSON.Member_Value (Item, Key)) =
                 JSON.JSON_Integer
      then
         declare
            Given : constant Long_Long_Integer :=
              JSON.As_Integer (JSON.Member_Value (Item, Key));
         begin
            if Given < 0 then
               return 0;
            elsif Given > Long_Long_Integer (Natural'Last) then
               return Natural'Last;
            end if;
            return Natural (Given);
         end;
      end if;
      return 0;
   end Count_Member;

   function Sum (A, B : Natural) return Natural is
     (if A > Natural'Last - B then Natural'Last else A + B);

   procedure For_Each_Line
     (Text : String; Each : not null access procedure (Item : JSON.Value))
   renames Json_Lines.For_Each_Line;

   procedure Add (Into : in out Synapse.Core.Text_Lists.Vector; Item : String)
   is
   begin
      Into.Append (To_Unbounded_String (Item));
   end Add;

   function Level_Of
     (Item : Resolved.Step) return Permission_Levels.Level
   is
      Named : constant Permission_Levels.Level_Options.Option :=
        Permission_Levels.Of_Permissions (Item.Permissions);
   begin
      return
        (if Named.Found then Named.Value else Permission_Levels.Default);
   end Level_Of;

   function First_Member (Output, Kind, Key : String) return String is
      Found : Unbounded_String;

      procedure Read (Event : JSON.Value) is
      begin
         if Length (Found) = 0
           and then (Kind = "" or else Text_Member (Event, "type") = Kind)
         then
            Found := To_Unbounded_String (Text_Member (Event, Key));
         end if;
      end Read;
   begin
      For_Each_Line (Output, Read'Access);
      return To_String (Found);
   end First_Member;

   function With_Session (Said : Reply; Session : String) return Reply is
      Result : Reply := Said;
   begin
      Result.Session := To_Unbounded_String (Session);
      return Result;
   end With_Session;

   function For_Harness
     (Kind : Harnesses.Harness_Kind) return not null access constant
     Headless'Class is
     (Synapse.Harness.Pipeline_Registry.Headless_For (Kind));

end Synapse.Pipeline.Harness_Commands;
