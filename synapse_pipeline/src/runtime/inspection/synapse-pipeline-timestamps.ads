with Ada.Calendar;

with Synapse.Core.Options;

--  The times a run's record holds, such as `2026-12-17T13:50:00+01:00`, as
--  times to reckon with, and lengths of time as a person reads them.

package Synapse.Pipeline.Timestamps is

   --  A time, or none.
   package Time_Options is new Synapse.Core.Options (Ada.Calendar.Time);

   --  The time Text says: a date, a `T`, a time of day in whole seconds and
   --  the offset from UTC, or `Z`. None when it is not that.
   function Time_Of (Text : String) return Time_Options.Option;

   --  Item in the same form, in the machine's time zone.
   function Image (Item : Ada.Calendar.Time) return String;

   --  `0m03s`, `12m30s`, `2h00m` or `2d03h`. A length below 0 is 0.
   function Length_Of (Time : Duration) return String;

end Synapse.Pipeline.Timestamps;
