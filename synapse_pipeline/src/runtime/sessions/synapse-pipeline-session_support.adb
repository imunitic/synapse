with Ada.Calendar;
with Ada.Streams;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;

with Synapse.Pipeline.Entropy;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Step_Data;

package body Synapse.Pipeline.Session_Support is

   use Ada.Strings.Unbounded;
   use type Ada.Streams.Stream_Element;

   LF : constant Character := Character'Val (10);

   function Failed_Session
     (Request : Sessions.Session_Request;
      Kind    : Failures.Failure_Kind;
      Message : String;
      Used    : Sessions.Usage_Report := (others => <>))
      return Sessions.Session_Result is
     (Sessions.Failed
        (Failures.Failure'
           (Kind    => Kind,
            Step    => Request.Step.Name,
            Message => To_Unbounded_String (Message),
            Reset   => Synapse.Core.Optional_Text.None),
         Used));

   function With_Transcript
     (Item       : Sessions.Session_Result;
      Transcript : Synapse.Core.Optional_Text.Option)
      return Sessions.Session_Result
   is
      Result : Sessions.Session_Result := Item;
   begin
      Result.Transcript := Transcript;
      return Result;
   end With_Transcript;

   function Transcript_Name
     (Request : Sessions.Session_Request) return String is
     (Ada.Strings.Fixed.Trim
        (Natural'Image (Request.Visit), Ada.Strings.Left) & "-"
      & To_String (Request.Step.Name) & "-"
      & Ada.Strings.Fixed.Trim
          (Natural'Image (Request.Attempt), Ada.Strings.Left)
      & ".jsonl");

   function Begin_Transcript
     (Registry : in out Registry_Store.Store'Class;
      Request  : Sessions.Session_Request) return String
   is
      Id   : constant String := To_String (Request.Execution_Id);
      Name : constant String := Transcript_Name (Request);
   begin
      if Id = "" or else not Registry.Write_Transcript (Id, Name, "") then
         return "";
      end if;
      return Registry.Transcript_Path (Id, Name);
   end Begin_Transcript;

   function Keep_Transcript
     (Registry : in out Registry_Store.Store'Class;
      Request  : Sessions.Session_Request;
      Output   : String) return Synapse.Core.Optional_Text.Option
   is
      Id   : constant String := To_String (Request.Execution_Id);
      Name : constant String := Transcript_Name (Request);
   begin
      if Id = ""
        or else not Registry.Write_Transcript (Id, Name, Output)
      then
         return Synapse.Core.Optional_Text.None;
      end if;
      return Synapse.Core.Optional_Text.Of_Value
        (To_Unbounded_String (Registry.Transcript_Path (Id, Name)));
   end Keep_Transcript;

   function Unfenced (Text : String) return String is
      Whole : constant String :=
        Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both);
   begin
      if Whole'Length < 6
        or else Whole (Whole'First .. Whole'First + 2) /= "```"
      then
         return Whole;
      end if;
      declare
         Line_End : Natural := 0;
      begin
         for I in Whole'Range loop
            if Whole (I) = LF then
               Line_End := I;
               exit;
            end if;
         end loop;
         if Line_End = 0 or else Whole (Whole'Last - 2 .. Whole'Last) /= "```"
         then
            return Whole;
         end if;
         return Ada.Strings.Fixed.Trim
           (Whole (Line_End + 1 .. Whole'Last - 3), Ada.Strings.Both);
      end;
   end Unfenced;

   --  The start of Text, short enough to say to a person.
   function Brief (Text : String) return String is
      Shown : constant String :=
        Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both);
   begin
      if Shown'Length > 400 then
         return Shown (Shown'First .. Shown'First + 399) & "...";
      end if;
      return Shown;
   end Brief;

   --  Whether Text is meant as a result, sound or not: the first thing in it
   --  is `{`.
   function Is_Attempt (Text : String) return Boolean is
      Blanks : constant Ada.Strings.Maps.Character_Set :=
        Ada.Strings.Maps.To_Set
          (' ' & Character'Val (9) & Character'Val (10) & Character'Val (13));
      First  : constant Natural :=
        Ada.Strings.Fixed.Index (Text, Blanks, Test => Ada.Strings.Outside);
   begin
      return First > 0 and then Text (First) = '{';
   end Is_Attempt;

   function Result_Of
     (Request : Sessions.Session_Request;
      Text    : String) return Checked_Result
   is
      Final   : constant String := Unfenced (Text);
      Checked : constant Envelopes.Envelope_Results.Result :=
        Envelopes.Parse (Final);
      Problems : constant Synapse.Core.Text_Lists.Vector :=
        (if Envelopes.Envelope_Results.Is_Success (Checked)
         then Step_Data.Result_Problems
                (Request.Step,
                 Envelopes.To_JSON
                   (Envelopes.Envelope_Results.Value (Checked)))
         else Synapse.Core.Text_Lists.Vectors.To_Vector
                (Envelopes.Envelope_Results.Error (Checked), 1));
   begin
      if Problems.Is_Empty then
         return (Valid  => True,
                 Result => Envelopes.Envelope_Results.Value (Checked));
      end if;
      --  A refusal is given whole, so that no problem is cut off.
      return (Valid    => False,
              Problems => Problems,
              Reason   => To_Unbounded_String
                (if Is_Attempt (Final)
                 then "the result was refused: "
                      & Step_Data.In_One_Line (Problems)
                 else Brief (Text)));
   end Result_Of;

   Hex : constant String := "0123456789abcdef";

   function New_Id return String is
      Bytes  : Ada.Streams.Stream_Element_Array (1 .. 16);
      Ok     : Boolean;
      Result : String (1 .. 36);
      Next   : Positive := 1;
   begin
      Entropy.Fill (Bytes, Ok);
      if not Ok then
         Bytes := [others => 0];
      end if;
      Bytes (7) := (Bytes (7) and 16#0F#) or 16#40#;
      Bytes (9) := (Bytes (9) and 16#3F#) or 16#80#;
      for I in Bytes'Range loop
         if I in 5 | 7 | 9 | 11 then
            Result (Next) := '-';
            Next := Next + 1;
         end if;
         Result (Next) := Hex (Natural (Bytes (I)) / 16 + 1);
         Result (Next + 1) := Hex (Natural (Bytes (I)) mod 16 + 1);
         Next := Next + 2;
      end loop;
      return Result;
   end New_Id;

   function Two (Item : Natural) return String is
      Text : constant String :=
        Ada.Strings.Fixed.Trim (Natural'Image (Item), Ada.Strings.Left);
   begin
      return (if Text'Length = 1 then "0" & Text else Text);
   end Two;

   function Today return String is
      Year  : Ada.Calendar.Year_Number;
      Month : Ada.Calendar.Month_Number;
      Day   : Ada.Calendar.Day_Number;
      Left  : Ada.Calendar.Day_Duration;
   begin
      Ada.Calendar.Split (Ada.Calendar.Clock, Year, Month, Day, Left);
      return Ada.Strings.Fixed.Trim (Natural'Image (Year), Ada.Strings.Left)
        & "/" & Two (Month) & "/" & Two (Day);
   end Today;

   function Prompt_Of
     (Request   : Sessions.Session_Request;
      Answering : Prompts.Answer_Mode) return String
   is
      Step : Resolved.Step renames Request.Step;

      function Text_Of (Item : Resolved.Instruction) return String is
        (if Item.Present then To_String (Item.Text) else "");
   begin
      return Prompts.Build
        (Role            => Text_Of (Step.Role),
         Assignment      => Text_Of (Step.Assignment),
         Pipeline        => To_String (Request.Pipeline),
         Step            => To_String (Step.Name),
         Initial_Input   => Request.Initial_Input,
         Previous_Output => Request.Previous_Output,
         Outcomes        => Step.Outcomes,
         Answering       => Answering,
         Declared_Input  => Request.Declared_Input,
         Data            => Step.Data,
         Refused         => Request.Refused,
         Instructions    =>
           (if Request.Instructions.Found
            then To_String (Request.Instructions.Value) else ""),
         Last_Result     => Request.Last_Result,
         Child           => Request.Child,
         Caught          => Request.Caught,
         Earlier         => Request.Earlier,
         Execution_Id    => To_String (Request.Execution_Id));
   end Prompt_Of;

   procedure Add_Settings
     (Into     : in out Synapse.Core.Text_Lists.Vector;
      Settings : Configs.Config) is
   begin
      for Item in Settings.Environment.Iterate loop
         Into.Append
           (To_Unbounded_String
              (Configs.Environment_Maps.Key (Item) & "="
               & Configs.Environment_Maps.Element (Item)));
      end loop;
      Into.Append (To_Unbounded_String (No_Brain));
   end Add_Settings;

end Synapse.Pipeline.Session_Support;
