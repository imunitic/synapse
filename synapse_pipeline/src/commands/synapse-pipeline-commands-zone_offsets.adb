with Ada.Calendar.Time_Zones;

package body Synapse.Pipeline.Commands.Zone_Offsets is

   use Ada.Strings.Unbounded;

   package Offset_Options renames Quota_Resets.Offset_Options;

   Zone_Directory : constant String := "/usr/share/zoneinfo/";

   --  Whether Name can be a zone's. It comes from a harness's message, so
   --  nothing else becomes a part of a path: a name has no dot in it.
   function Is_Zone_Name (Name : String) return Boolean
   is (Name /= ""
       and then Name (Name'First) /= '/'
       and then
         (for all Item of Name =>
            Item in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9'
                  | '/' | '_' | '-' | '+'));

   --  The offset `date +%z` printed, such as `+0530` and a line end.
   function Offset_In (Printed : String) return Offset_Options.Option is
      Item : constant String (1 .. Printed'Length) := Printed;
   begin
      if Item'Length < 5
        or else Item (1) not in '+' | '-'
        or else (for some I in 2 .. 5 => Item (I) not in '0' .. '9')
      then
         return Offset_Options.None;
      end if;
      declare
         use type Ada.Calendar.Time_Zones.Time_Offset;
         Minutes : constant Ada.Calendar.Time_Zones.Time_Offset :=
           Ada.Calendar.Time_Zones.Time_Offset
             (Natural'Value (Item (2 .. 3)) * 60
              + Natural'Value (Item (4 .. 5)));
      begin
         return
           Offset_Options.Of_Value
             (if Item (1) = '-' then -Minutes else Minutes);
      end;
   exception
      when Constraint_Error =>
         return Offset_Options.None;
   end Offset_In;

   overriding
   function Offset_Of
     (Z : in out System_Zones; Name : String)
      return Quota_Resets.Offset_Options.Option
   is
      Command : Session_Process.Process_Request;
   begin
      if not Is_Zone_Name (Name)
        or else not Z.Files.Is_File (Zone_Directory & Name)
      then
         return Offset_Options.None;
      end if;
      Command.Program := To_Unbounded_String ("date");
      Command.Arguments.Append (To_Unbounded_String ("+%z"));
      Command.Environment.Append (To_Unbounded_String ("TZ=" & Name));
      Command.Timeout_Seconds := 10;
      declare
         Ended : constant Session_Process.Process_Outcome :=
           Z.Sessions.Run (Command);
      begin
         if not Ended.Started
           or else Ended.Timed_Out
           or else Ended.Exit_Code /= 0
         then
            return Offset_Options.None;
         end if;
         return Offset_In (To_String (Ended.Output));
      end;
   end Offset_Of;

end Synapse.Pipeline.Commands.Zone_Offsets;
