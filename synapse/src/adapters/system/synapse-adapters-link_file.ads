--  Giving a file a second name that follows it. Implemented per operating
--  system.

package Synapse.Adapters.Link_File is

   --  Makes Name stand for the file at Target: a symbolic link, and on
   --  Windows, where a link takes privileges, a copy. Nothing may be at Name.
   --  Raises Ada.IO_Exceptions.Use_Error when it cannot be made.
   procedure Link (Target, Name : String);

end Synapse.Adapters.Link_File;
