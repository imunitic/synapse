with Ada.IO_Exceptions;

with Interfaces.C;

package body Synapse.Adapters.Link_File is

   use type Interfaces.C.int;

   function C_Symlink
     (Target, Name : Interfaces.C.char_array) return Interfaces.C.int
   with Import, Convention => C, External_Name => "symlink";

   procedure Link (Target, Name : String) is
   begin
      if C_Symlink (Interfaces.C.To_C (Target), Interfaces.C.To_C (Name)) /= 0
      then
         raise Ada.IO_Exceptions.Use_Error with "cannot link " & Name;
      end if;
   end Link;

end Synapse.Adapters.Link_File;
