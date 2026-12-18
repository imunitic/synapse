with Ada.Calendar.Formatting;
with Ada.Calendar.Time_Zones;
with Ada.Strings.Fixed;

package body Synapse.Pipeline.Timestamps is

   package Formatting renames Ada.Calendar.Formatting;
   package Zones renames Ada.Calendar.Time_Zones;

   use type Zones.Time_Offset;

   function Image (Number : Natural) return String
   is (Ada.Strings.Fixed.Trim (Natural'Image (Number), Ada.Strings.Left));

   function Two (Number : Natural) return String
   is ((if Number < 10 then "0" else "") & Image (Number));

   --  Whether Text has the form of a time; Text starts at 1. Its numbers may
   --  still be out of range.
   function Is_Formed (Text : String) return Boolean is
      Form : constant String :=
        (if Text'Length = 20
         then "dddd-dd-ddTdd:dd:ddZ"
         else "dddd-dd-ddTdd:dd:dd+dd:dd");
   begin
      return
        Text'Length = Form'Length
        and then
          (for all I in Form'Range =>
             (case Form (I) is
                when 'd'    => Text (I) in '0' .. '9',
                when '+'    => Text (I) in '+' | '-',
                when others => Text (I) = Form (I)));
   end Is_Formed;

   function Time_Of (Text : String) return Time_Options.Option is
      Item : constant String (1 .. Text'Length) := Text;

      function Number (First, Last : Positive) return Natural
      is (Natural'Value (Item (First .. Last)));
   begin
      if not Is_Formed (Item) then
         return Time_Options.None;
      end if;
      declare
         Minutes : constant Natural :=
           (if Item'Length = 20
            then 0 else Number (21, 22) * 60 + Number (24, 25));
      begin
         return
           Time_Options.Of_Value
             (Formatting.Time_Of
                (Year      => Number (1, 4),
                 Month     => Number (6, 7),
                 Day       => Number (9, 10),
                 Hour      => Number (12, 13),
                 Minute    => Number (15, 16),
                 Second    => Number (18, 19),
                 Time_Zone =>
                   (if Item (20) = '-'
                    then -Zones.Time_Offset (Minutes)
                    else Zones.Time_Offset (Minutes))));
      end;
   exception
      when Constraint_Error | Ada.Calendar.Time_Error =>
         return Time_Options.None;
   end Time_Of;

   function Image (Item : Ada.Calendar.Time) return String is
      Offset : constant Zones.Time_Offset := Zones.UTC_Time_Offset (Item);
      Local  : String := Formatting.Image (Item, Time_Zone => Offset);
   begin
      Local (Local'First + 10) := 'T';
      return
        Local
        & (if Offset = 0
           then "Z"
           else
             (if Offset < 0 then "-" else "+")
             & Two (Natural (abs Offset) / 60)
             & ":"
             & Two (Natural (abs Offset) mod 60));
   end Image;

   function Length_Of (Time : Duration) return String is
      Seconds : constant Natural :=
        (if Time < 1.0 then 0 else Natural (Time - 0.5));
   begin
      if Seconds >= 86_400 then
         return
           Image (Seconds / 86_400) & "d" & Two (Seconds mod 86_400 / 3_600)
           & "h";
      elsif Seconds >= 3_600 then
         return
           Image (Seconds / 3_600) & "h" & Two (Seconds mod 3_600 / 60) & "m";
      end if;
      return Image (Seconds / 60) & "m" & Two (Seconds mod 60) & "s";
   end Length_Of;

end Synapse.Pipeline.Timestamps;
