with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with Ada.Strings.Unbounded;

with Synapse.Brain.Agents.Transcript_Readers;
with Synapse.Brain.Json_Lines;
with Synapse.Brain.Lookups;
with Synapse.Brain.Secrets;
with Synapse.Brain.Texts;
with Synapse.Harness.Registry;

package body Synapse.Brain.Agents.Transcripts is

   use Ada.Strings.Unbounded;
   use Conversations;
   use Json_Lines;

   package Fixed renames Ada.Strings.Fixed;
   package JSON renames Synapse.Core.JSON;

   use type JSON.Kind;

   LF : constant Character := Character'Val (10);

   Blanks : constant Ada.Strings.Maps.Character_Set :=
     Ada.Strings.Maps.To_Set
       (" " & LF & Character'Val (13) & Character'Val (9));

   function Trimmed (Text : String) return String is
     (Fixed.Trim (Text, Blanks, Blanks));

   function Is_Exit_Status (Text, Before : String) return Boolean is
     (Text'Length > Before'Length
      and then Fixed.Head (Text, Before'Length) = Before
      and then
        (for all C of Text (Text'First + Before'Length .. Text'Last) =>
           C in '0' .. '9' | '-'));

   --  Text up to the first line that begins with Mark.
   function Up_To_Line (Text, Mark : String) return String is
      At_Mark : Natural := Fixed.Index (Text, Mark);
   begin
      while At_Mark > Text'First and then Text (At_Mark - 1) /= LF loop
         At_Mark := Fixed.Index (Text, Mark, At_Mark + 1);
      end loop;
      return
        (if At_Mark = 0 then Text else Text (Text'First .. At_Mark - 1));
   end Up_To_Line;

   function Without_Block (Text, Tag : String) return String is
      Opening : constant String := "<" & Tag & ">";
      Closing : constant String := "</" & Tag & ">";
      Result  : Unbounded_String;
      From    : Positive := Text'First;
      Start   : Natural;
      Stop    : Natural;
   begin
      loop
         Start :=
           (if From > Text'Last then 0
            else Fixed.Index (Text, Opening, From));
         if Start = 0 then
            Append (Result, Text (From .. Text'Last));
            exit;
         end if;
         Append (Result, Text (From .. Start - 1));
         Stop := Fixed.Index (Text, Closing, Start);
         exit when Stop = 0;
         From := Stop + Closing'Length;
      end loop;
      return To_String (Result);
   end Without_Block;

   function Without_Added (Text : String) return String is
     (Without_Block
        (Up_To_Line (Up_To_Line (Text, "[SYNAPSE-"), Lookups.Heading),
         "system-reminder"));

   procedure Add
     (Turns   : in out Turn_Vectors.Vector;
      Kind    : Turn_Kind;
      Text    : String;
      At_Time : String)
   is
      Kept : constant String :=
        Texts.Shortened
          (Secrets.Redacted (Trimmed (Text)), Longest_Turn);
   begin
      if Kept /= "" or else Kind in Result | Error then
         Turns.Append
           (Turn'
              (Kind    => Kind,
               Text    => To_Unbounded_String (Kept),
               At_Time => To_Unbounded_String (At_Time)));
      end if;
   end Add;

   procedure Add_Command
     (Turns   : in out Turn_Vectors.Vector;
      Command : String;
      Output  : String;
      Failed  : Boolean;
      At_Time : String) is
   begin
      if Trimmed (Command) = ""
        or else
          (Failed and then Fixed.Index (Output, Stop_Heading) > 0)
      then
         return;
      end if;
      Add (Turns, Conversations.Command, Command, At_Time);
      Add
        (Turns, (if Failed then Error else Result), Without_Added (Output),
         At_Time);
   end Add_Command;

   function Joined (Content : JSON.Value) return String is
      Result : Unbounded_String;
   begin
      if JSON.Kind_Of (Content) = JSON.JSON_String then
         return JSON.As_String (Content);
      end if;
      for I in 1 .. Count (Content) loop
         declare
            Part : constant String :=
              Text_Member (JSON.Element (Content, I), "text");
         begin
            if Length (Result) > 0
              and then Element (Result, Length (Result)) /= LF
            then
               Append (Result, LF);
            end if;
            Append (Result, Part);
         end;
      end loop;
      return To_String (Result);
   end Joined;

   function Read
     (Harness : Harness_Kind; Text : String) return Turn_Vectors.Vector is
     (if not Harness.Found then Turn_Vectors.Empty_Vector
      else Synapse.Harness.Registry.Reader_For (Harness.Value).Turns (Text));

end Synapse.Brain.Agents.Transcripts;
