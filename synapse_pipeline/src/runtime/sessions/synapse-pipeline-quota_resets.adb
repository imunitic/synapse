with Ada.Calendar.Formatting;
with Ada.Characters.Handling;
with Ada.Strings.Fixed;

package body Synapse.Pipeline.Quota_Resets is

   use Ada.Calendar;
   use Ada.Strings.Fixed;

   package Formatting renames Ada.Calendar.Formatting;
   package Time_Options renames Timestamps.Time_Options;

   Hour : constant Duration := 3_600.0;
   Day  : constant Duration := 24 * Hour;

   Month_Names : constant String := "janfebmaraprmayjunjulaugsepoctnovdec";

   type Time_Of_Day is record
      Hour   : Formatting.Hour_Number := 0;
      Minute : Formatting.Minute_Number := 0;
   end record;

   type Date is record
      Month : Month_Number := 1;
      Day   : Day_Number := 1;
   end record;

   package Clock_Options is new Synapse.Core.Options (Time_Of_Day);
   package Date_Options is new Synapse.Core.Options (Date);

   function Trimmed (Text : String) return String
   is (Trim (Text, Ada.Strings.Both));

   --  Whether Text is a number of one or two digits.
   function Is_Short_Number (Text : String) return Boolean
   is (Text'Length in 1 .. 2
       and then (for all Item of Text => Item in '0' .. '9'));

   --  The time of day Text says, which is in small letters: `3pm`, `3:30 pm`
   --  or `15:00`.
   function Clock_In (Text : String) return Clock_Options.Option is
      Halved : constant Boolean :=
        Text'Length > 2
        and then Text (Text'Last - 1 .. Text'Last) in "am" | "pm";
      Digits_Only : constant String :=
        (if Halved
         then Trimmed (Text (Text'First .. Text'Last - 2))
         else Text);
      Colon       : constant Natural := Index (Digits_Only, ":");
      Hour_Text   : constant String :=
        (if Colon = 0
         then Digits_Only
         else Digits_Only (Digits_Only'First .. Colon - 1));
      Minute_Text : constant String :=
        (if Colon = 0
         then "00"
         else Digits_Only (Colon + 1 .. Digits_Only'Last));
   begin
      if (Colon = 0 and then not Halved)
        or else not Is_Short_Number (Hour_Text)
        or else not Is_Short_Number (Minute_Text)
        or else Minute_Text'Length /= 2
        or else Natural'Value (Minute_Text) > 59
      then
         return Clock_Options.None;
      end if;
      declare
         Said   : constant Natural := Natural'Value (Hour_Text);
         Minute : constant Natural := Natural'Value (Minute_Text);
      begin
         if not Halved then
            return
              (if Said > 23
               then Clock_Options.None
               else Clock_Options.Of_Value ((Said, Minute)));
         elsif Said not in 1 .. 12 then
            return Clock_Options.None;
         end if;
         --  12am is midnight and 12pm is noon.
         return
           Clock_Options.Of_Value
             ((Said mod 12 + (if Text (Text'Last - 1) = 'p' then 12 else 0),
               Minute));
      end;
   end Clock_In;

   --  The date Text says, which is in small letters: `dec 20`.
   function Date_In (Text : String) return Date_Options.Option is
      Space : constant Natural := Index (Text, " ");
   begin
      if Space /= Text'First + 3 then
         return Date_Options.None;
      end if;
      declare
         Where    : constant Natural :=
           Index (Month_Names, Text (Text'First .. Space - 1));
         Day_Text : constant String := Trimmed (Text (Space .. Text'Last));
      begin
         if Where mod 3 /= 1
           or else not Is_Short_Number (Day_Text)
           or else Natural'Value (Day_Text) not in Day_Number
         then
            return Date_Options.None;
         end if;
         return
           Date_Options.Of_Value
             ((Where / 3 + 1, Natural'Value (Day_Text)));
      end;
   end Date_In;

   --  The next such time of day, in a zone that is Offset ahead of UTC.
   function Next_Clock
     (At_Clock : Time_Of_Day;
      Now      : Time;
      Offset   : Time_Zones.Time_Offset) return Time_Options.Option
   is
      Today : constant Time :=
        Formatting.Time_Of
          (Year      => Formatting.Year (Now, Offset),
           Month     => Formatting.Month (Now, Offset),
           Day       => Formatting.Day (Now, Offset),
           Hour      => At_Clock.Hour,
           Minute    => At_Clock.Minute,
           Second    => 0,
           Time_Zone => Offset);
      Next  : constant Time := (if Today > Now then Today else Today + Day);
   begin
      --  The one before it may be yesterday's, shortly after midnight.
      if Now - (Next - Day) < Hour then
         return Time_Options.None;
      end if;
      return Time_Options.Of_Value (Next);
   end Next_Clock;

   --  That time of day on the date nearest to Now, if it is still to come.
   function Next_Date
     (On       : Date;
      At_Clock : Time_Of_Day;
      Now      : Time;
      Offset   : Time_Zones.Time_Offset) return Time_Options.Option
   is
      This_Year : constant Year_Number := Formatting.Year (Now, Offset);
      Nearest   : Time_Options.Option;
   begin
      for Year in This_Year - 1 .. This_Year + 1 loop
         declare
            Moment : Time;
         begin
            Moment :=
              Formatting.Time_Of
                (Year      => Year,
                 Month     => On.Month,
                 Day       => On.Day,
                 Hour      => At_Clock.Hour,
                 Minute    => At_Clock.Minute,
                 Second    => 0,
                 Time_Zone => Offset);
            if not Nearest.Found
              or else abs (Moment - Now) < abs (Nearest.Value - Now)
            then
               Nearest := Time_Options.Of_Value (Moment);
            end if;
         exception
            when Constraint_Error | Time_Error =>
               --  That year has no such day.
               null;
         end;
      end loop;
      if Nearest.Found and then Nearest.Value <= Now then
         return Time_Options.None;
      end if;
      return Nearest;
   end Next_Date;

   function Next_Reset
     (Text  : String;
      Now   : Ada.Calendar.Time;
      Names : in out Zones'Class) return Timestamps.Time_Options.Option
   is
      Said    : constant String := Trimmed (Text);
      Bracket : constant Natural := Index (Said, "(");
      Moment  : constant String :=
        Ada.Characters.Handling.To_Lower
          (Trimmed
             (if Bracket = 0
              then Said
              else Said (Said'First .. Bracket - 1)));
      Comma   : constant Natural := Index (Moment, ",");
      At_Word : constant Natural := Index (Moment, " at ");
      --  Where the date ends and the time of day starts.
      Date_End    : constant Natural :=
        (if Comma > 0 then Comma else At_Word);
      Clock_Start : constant Positive :=
        (if Comma > 0
         then Comma + 1
         elsif At_Word > 0
         then At_Word + 4
         else Moment'First);
      At_Clock    : constant Clock_Options.Option :=
        Clock_In (Trimmed (Moment (Clock_Start .. Moment'Last)));
      Offset      : Offset_Options.Option;
   begin
      if not At_Clock.Found
        or else (Bracket > 0 and then Said (Said'Last) /= ')')
      then
         return Time_Options.None;
      end if;
      Offset :=
        (if Bracket = 0
         then Offset_Options.Of_Value (Time_Zones.UTC_Time_Offset (Now))
         else
           Names.Offset_Of (Trimmed (Said (Bracket + 1 .. Said'Last - 1))));
      if not Offset.Found then
         return Time_Options.None;
      elsif Date_End = 0 then
         return Next_Clock (At_Clock.Value, Now, Offset.Value);
      end if;
      declare
         On : constant Date_Options.Option :=
           Date_In (Trimmed (Moment (Moment'First .. Date_End - 1)));
      begin
         if not On.Found then
            return Time_Options.None;
         end if;
         return Next_Date (On.Value, At_Clock.Value, Now, Offset.Value);
      end;
   end Next_Reset;

end Synapse.Pipeline.Quota_Resets;
