with Ada.Strings.Fixed;

package body Synapse.Adapters.Hook_Payloads is

   package J renames Synapse.Core.JSON;

   use type J.Kind;

   LF : constant Character := Character'Val (10);

   function Parse (Text : String) return Payload is
   begin
      if Text'Length = 0 then
         return (others => <>);
      end if;
      declare
         Parsed : constant J.Parse_Result := J.Parse (Text);
      begin
         if not Parsed.Ok or else J.Kind_Of (Parsed.Item) /= J.JSON_Object then
            return (others => <>);
         end if;
         return (Present => True, Root => Parsed.Item);
      end;
   end Parse;

   function String_Member
     (V : J.Value; Key : String) return Unbounded_String is
   begin
      if J.Kind_Of (V) = J.JSON_Object and then J.Has_Member (V, Key) then
         declare
            Item : constant J.Value := J.Member_Value (V, Key);
         begin
            if J.Kind_Of (Item) = J.JSON_String then
               return To_Unbounded_String (J.As_String (Item));
            end if;
         end;
      end if;
      return Null_Unbounded_String;
   end String_Member;

   --  A top-level string field; "" when absent or not a string.
   function Str (P : Payload; Key : String) return Unbounded_String is
     (if P.Present then String_Member (P.Root, Key)
      else Null_Unbounded_String);

   --  A string field of an object field, `Outer.Inner`.
   function Nested
     (P : Payload; Outer, Inner : String) return Unbounded_String is
   begin
      if P.Present and then J.Has_Member (P.Root, Outer) then
         return String_Member (J.Member_Value (P.Root, Outer), Inner);
      end if;
      return Null_Unbounded_String;
   end Nested;

   --  The path on the line after Marker, made absolute against Cwd when it is
   --  not already; "" without one.
   function After_Marker
     (Text, Marker : String; Cwd : Unbounded_String) return Unbounded_String
   is
      At_Marker : constant Natural := Ada.Strings.Fixed.Index (Text, Marker);
   begin
      if At_Marker = 0 then
         return Null_Unbounded_String;
      end if;
      declare
         Start : constant Positive := At_Marker + Marker'Length;
         Stop  : Natural           := Start;
      begin
         while Stop <= Text'Last and then Text (Stop) /= LF loop
            Stop := Stop + 1;
         end loop;
         declare
            Last : Natural := Stop - 1;
         begin
            while Last >= Start and then Text (Last) in ' ' | ASCII.CR loop
               Last := Last - 1;
            end loop;
            if Last < Start then
               return Null_Unbounded_String;
            end if;
            declare
               Path : constant String := Text (Start .. Last);
            begin
               if Path (Path'First) = '/' or else Length (Cwd) = 0 then
                  return To_Unbounded_String (Path);
               end if;
               return Cwd & "/" & To_Unbounded_String (Path);
            end;
         end;
      end;
   end After_Marker;

   --  Both, each on lines of its own.
   function Joined (Output, Errors : Unbounded_String) return Unbounded_String
   is
     (if Length (Output) = 0 then Errors
      elsif Length (Errors) = 0 then Output
      elsif Element (Output, Length (Output)) = LF then Output & Errors
      else Output & LF & Errors);

   function Shared_Fields
     (P : Payload) return Synapse.Ports.Hook_Dialect.Hook_Event is
   begin
      return
        (Session         => Str (P, "session_id"),
         Directory       => Str (P, "cwd"),
         Prompt          => Str (P, "prompt"),
         Command         => Nested (P, "tool_input", "command"),
         Start_Source    => Str (P, "source"),
         Transcript_Path => Str (P, "transcript_path"),
         Event_Name      => Str (P, "hook_event_name"),
         Subagent        => Length (Str (P, "agent_id")) > 0,
         others          => <>);
   end Shared_Fields;

   function Named_File (P : Payload) return Unbounded_String is
      Direct : constant Unbounded_String :=
        Nested (P, "tool_input", "file_path");
   begin
      return
        (if Length (Direct) > 0 then Direct
         else Nested (P, "tool_response", "filePath"));
   end Named_File;

   function Patched_File (P : Payload) return Unbounded_String is
      Text   : constant String :=
        To_String (Nested (P, "tool_input", "command"));
      Cwd    : constant Unbounded_String := Str (P, "cwd");
      Update : constant Unbounded_String :=
        After_Marker (Text, "*** Update File: ", Cwd);
   begin
      return
        (if Length (Update) > 0 then Update
         else After_Marker (Text, "*** Add File: ", Cwd));
   end Patched_File;

   function Error_Text (P : Payload) return Unbounded_String is
     (Str (P, "error"));

   function Response_Text (P : Payload) return Unbounded_String is
     (Str (P, "tool_response"));

   function Response_Streams (P : Payload) return Unbounded_String is
     (Joined
        (Nested (P, "tool_response", "stdout"),
         Nested (P, "tool_response", "stderr")));

   function Json_String (Text : String) return String is
      Result : Unbounded_String := To_Unbounded_String ("""");
      Hex    : constant String  := "0123456789abcdef";
   begin
      for C of Text loop
         case C is
            when '"' =>
               Append (Result, "\""");

            when '\' =>
               Append (Result, "\\");

            when LF =>
               Append (Result, "\n");

            when ASCII.CR =>
               Append (Result, "\r");

            when ASCII.HT =>
               Append (Result, "\t");

            when others =>
               if Character'Pos (C) < 16#20# then
                  Append
                    (Result,
                     "\u00" & Hex (Hex'First + Character'Pos (C) / 16) &
                     Hex (Hex'First + Character'Pos (C) mod 16));
               else
                  Append (Result, C);
               end if;
         end case;
      end loop;
      Append (Result, '"');
      return To_String (Result);
   end Json_String;

   function Context_Output (Event_Name, Text : String) return String is
     ("{""hookSpecificOutput"":{""hookEventName"":"
      & Json_String (Event_Name) & ",""additionalContext"":"
      & Json_String (Text) & "}}" & LF);

   function Denial_Output (Reason : String) return String is
     ("{""hookSpecificOutput"":{""hookEventName"":""PreToolUse""" &
      ",""permissionDecision"":""deny"",""permissionDecisionReason"":" &
      Json_String (Reason) & "}}" & LF);

end Synapse.Adapters.Hook_Payloads;
