with Synapse.Pipeline.Quota_Resets;

--  The time zones this machine knows.

package Synapse.Pipeline.Commands.Zone_Offsets is

   --  The zones of this machine's zone directory, asked through `date`.
   type System_Zones
     (Files    :
        not null access Synapse.Pipeline.File_System.File_System'Class;
      Sessions :
        not null access Synapse.Pipeline.Session_Process.Process'Class)
   is limited new Quota_Resets.Zones with null record;

   --  Asks `date`, once the zone is in the system's zone directory: `date`
   --  takes a zone it does not know for UTC. None on a system without that
   --  directory, such as Windows.
   overriding
   function Offset_Of
     (Z : in out System_Zones; Name : String)
      return Quota_Resets.Offset_Options.Option;

end Synapse.Pipeline.Commands.Zone_Offsets;
