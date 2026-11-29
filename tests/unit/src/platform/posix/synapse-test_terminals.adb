with Interfaces.C.Strings;

with GNAT.OS_Lib;

package body Synapse.Test_Terminals is

   package C renames Interfaces.C;
   use type C.int;
   use type C.Strings.chars_ptr;

   type Pipe_Ends is array (0 .. 1) of C.int with Convention => C;

   function Pipe (Ends : access Pipe_Ends) return C.int;
   pragma Import (C, Pipe, "pipe");

   function Open_Master (Flags : C.int) return C.int;
   pragma Import (C, Open_Master, "posix_openpt");

   function Grant (Master : C.int) return C.int;
   pragma Import (C, Grant, "grantpt");

   function Unlock (Master : C.int) return C.int;
   pragma Import (C, Unlock, "unlockpt");

   function Slave_Name (Master : C.int) return C.Strings.chars_ptr;
   pragma Import (C, Slave_Name, "ptsname");

   --  O_RDWR, the same number on Linux and macOS.
   Read_And_Write : constant C.int := 2;

   function Available return Boolean is (True);

   procedure Open_Pipe (Reader, Writer : out Integer) is
      Ends : aliased Pipe_Ends;
   begin
      if Pipe (Ends'Access) /= 0 then
         raise Program_Error with "no pipe";
      end if;
      Reader := Integer (Ends (0));
      Writer := Integer (Ends (1));
   end Open_Pipe;

   procedure Open_Terminal
     (Master, Slave : out Integer;
      Path          : out Ada.Strings.Unbounded.Unbounded_String)
   is
      Made : constant C.int := Open_Master (Read_And_Write);
   begin
      if Made < 0 or else Grant (Made) /= 0 or else Unlock (Made) /= 0 then
         raise Program_Error with "no pseudo-terminal";
      end if;
      declare
         Name : constant C.Strings.chars_ptr := Slave_Name (Made);
      begin
         if Name = C.Strings.Null_Ptr then
            raise Program_Error with "the pseudo-terminal has no name";
         end if;
         Path := Ada.Strings.Unbounded.To_Unbounded_String
           (C.Strings.Value (Name));
      end;
      Master := Integer (Made);
      Slave :=
        Integer
          (GNAT.OS_Lib.Open_Read_Write
             (Ada.Strings.Unbounded.To_String (Path), GNAT.OS_Lib.Binary));
      if Slave < 0 then
         raise Program_Error with "the pseudo-terminal cannot be opened";
      end if;
   end Open_Terminal;

end Synapse.Test_Terminals;
