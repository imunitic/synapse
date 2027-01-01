with Ada.Directories;

package body Synapse.Adapters.Link_File is

   procedure Link (Target, Name : String) is
   begin
      Ada.Directories.Copy_File (Target, Name);
   end Link;

end Synapse.Adapters.Link_File;
