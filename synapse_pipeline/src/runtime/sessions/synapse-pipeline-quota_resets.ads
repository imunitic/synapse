with Ada.Calendar.Time_Zones;

with Synapse.Core.Options;
with Synapse.Pipeline.Timestamps;

--  When a used-up quota resets: the text a harness gives, such as `3pm
--  (Europe/Zurich)`, as a time to wait for.

package Synapse.Pipeline.Quota_Resets is

   --  An offset from UTC, or none.
   package Offset_Options is new
     Synapse.Core.Options (Ada.Calendar.Time_Zones.Time_Offset);

   --  Knows the time zones by their names. Implementations are
   --  Commands.Zone_Offsets and, for tests, a table.
   type Zones is limited interface;

   --  How many minutes the zone called Name, such as `Europe/Zurich`, is
   --  ahead of UTC now. None when there is no such zone or it cannot be
   --  told.
   function Offset_Of
     (Z : in out Zones; Name : String) return Offset_Options.Option
   is abstract;

   --  The first moment after Now that Text says. Text is a time of day, such
   --  as `3pm`, `3:30pm` or `15:00`, with a date before it or not, as in
   --  `Dec 20, 3pm` and `Dec 20 at 3pm`, and with the name of its time zone
   --  in brackets after it or not. Without a zone it is local time. Capitals
   --  do not matter.
   --
   --  None when Text is not that or its zone is not known, and when the
   --  moment has just passed: a time of day less than an hour ago is not
   --  taken as tomorrow's, because the limit has then just been tried. A date
   --  is the one nearest to Now, in this year or the one beside it, and None
   --  when that has passed.
   function Next_Reset
     (Text  : String;
      Now   : Ada.Calendar.Time;
      Names : in out Zones'Class) return Timestamps.Time_Options.Option;

end Synapse.Pipeline.Quota_Resets;
