with Interfaces.C;

with GNAT.OS_Lib;

package body Synapse.Pipeline.File_Locks is

   use type GNAT.OS_Lib.File_Descriptor;
   use type Interfaces.C.int;

   --  The same on Linux and macOS.
   LOCK_SH : constant := 1;
   LOCK_EX : constant := 2;
   LOCK_NB : constant := 4;

   function Flock
     (Descriptor, Operation : Interfaces.C.int) return Interfaces.C.int
   with Import, Convention => C, External_Name => "flock";

   --  Whether the last flock failed because someone has the lock: the errno
   --  EWOULDBLOCK, 11 on Linux and 35 on macOS. The other number is
   --  a deadlock on each of them, which flock does not report.
   function Is_Taken return Boolean is (GNAT.OS_Lib.Errno in 11 | 35);

   procedure Take (Path : String; Item : out Lock; Result : out Take_Result)
   is
      File   : GNAT.OS_Lib.File_Descriptor;
      Closes : Boolean;
   begin
      Item := No_Lock;
      Result := Failed;
      --  The file is always empty, so making it again changes nothing.
      File := GNAT.OS_Lib.Create_File (Path, GNAT.OS_Lib.Binary);
      if File = GNAT.OS_Lib.Invalid_FD then
         return;
      end if;
      GNAT.OS_Lib.Set_Close_On_Exec (File, True, Closes);
      if Closes
        and then Flock (Interfaces.C.int (File), LOCK_EX + LOCK_NB) = 0
      then
         Item :=
           (Taken  => True,
            Handle => System.Storage_Elements.Integer_Address (File));
         Result := Locked;
         return;
      end if;
      if Closes and then Is_Taken then
         Result := In_Use;
      end if;
      GNAT.OS_Lib.Close (File);
   end Take;

   procedure Let_Go (Item : in out Lock) is
   begin
      if Item.Taken then
         GNAT.OS_Lib.Close (GNAT.OS_Lib.File_Descriptor (Item.Handle));
         Item := No_Lock;
      end if;
   end Let_Go;

   --  A shared lock can be taken by any number that look at once, and only
   --  while nobody has the exclusive one.
   function State_Of (Path : String) return Lock_State is
      File   : constant GNAT.OS_Lib.File_Descriptor :=
        GNAT.OS_Lib.Open_Read (Path, GNAT.OS_Lib.Binary);
      Closes : Boolean;
   begin
      if File = GNAT.OS_Lib.Invalid_FD then
         return Unknown;
      end if;
      GNAT.OS_Lib.Set_Close_On_Exec (File, True, Closes);
      return Result : Lock_State do
         if Flock (Interfaces.C.int (File), LOCK_SH + LOCK_NB) = 0 then
            Result := Free;
         elsif Is_Taken then
            Result := Locked;
         else
            Result := Unknown;
         end if;
         GNAT.OS_Lib.Close (File);
      end return;
   end State_Of;

end Synapse.Pipeline.File_Locks;
