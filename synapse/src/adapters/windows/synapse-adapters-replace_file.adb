with Ada.IO_Exceptions;
with Ada.Strings.UTF_Encoding.Conversions;

with Interfaces.C;

package body Synapse.Adapters.Replace_File is

   use type Interfaces.C.int;

   --  MOVEFILE_REPLACE_EXISTING (1) and MOVEFILE_WRITE_THROUGH (8).
   Replace_And_Flush : constant Interfaces.C.unsigned_long := 16#9#;

   function MoveFileExW
     (Existing : Interfaces.C.wchar_array;
      Replaced : Interfaces.C.wchar_array;
      Flags    : Interfaces.C.unsigned_long) return Interfaces.C.int
   with Import, Convention => Stdcall, External_Name => "MoveFileExW";

   function GetLastError return Interfaces.C.unsigned_long
   with Import, Convention => Stdcall, External_Name => "GetLastError";

   --  What Windows says while another program has the target open: it is
   --  denied (5), shared with nobody (32) or locked (33). The first also
   --  means a target that may never be replaced, and then the tries only
   --  delay the error.
   function In_Use (Error : Interfaces.C.unsigned_long) return Boolean
   is (Error in 5 | 32 | 33);

   --  A reader has a file open for a moment only, so 20 tries are far more
   --  than it takes, and a target that stays in use costs a fifth of a second.
   Tries : constant := 20;
   Pause : constant Duration := 0.01;

   function Wide (Path : String) return Interfaces.C.wchar_array
   is (Interfaces.C.To_C
         (Ada.Strings.UTF_Encoding.Conversions.Convert
            (Ada.Strings.UTF_Encoding.UTF_8_String (Path))));

   procedure Replace (Source, Target : String) is
   begin
      for Try in 1 .. Tries loop
         if MoveFileExW
              (Wide (Source), Wide (Target), Replace_And_Flush) /= 0
         then
            return;
         end if;
         exit when not In_Use (GetLastError) or else Try = Tries;
         delay Pause;
      end loop;
      raise Ada.IO_Exceptions.Use_Error with "cannot replace " & Target;
   end Replace;

end Synapse.Adapters.Replace_File;
