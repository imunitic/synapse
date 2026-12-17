with System;

with Synapse.Pipeline.Win32;

package body Synapse.Pipeline.System_Process_Times is

   use type System.Address;
   use type Win32.BOOL;
   use type Win32.DWORD;
   use type Win32.C.unsigned_long_long;

   --  Item as Windows counts time: in steps of 100 nanoseconds.
   function Steps (Item : Win32.FILETIME) return Win32.C.unsigned_long_long
   is (Win32.C.unsigned_long_long (Item.High) * 2 ** 32
       + Win32.C.unsigned_long_long (Item.Low));

   function Length_Of (Count : Win32.C.unsigned_long_long) return Duration
   is (Duration (Count / 10_000_000)
       + Duration (Count mod 10_000_000) / 10_000_000);

   --  Adds the process of Found, with its times, to Every. One whose times
   --  this program may not read, or that has ended, is added without them,
   --  so that those it has started are still found.
   procedure Add
     (Found : Win32.PROCESSENTRY32W;
      Every : in out Process_Times.Process_Vectors.Vector)
   is
      Item    : Process_Times.Process_Info :=
        (Pid    => Natural (Found.Process_Id),
         Parent => Natural (Found.Parent_Process_Id),
         Age    => Duration'Last,
         others => <>);
      Process : constant Win32.HANDLE :=
        Win32.Open_Process
          (Win32.Process_Query_Limited_Information, 0, Found.Process_Id);
      Created, Ended, Kernel, User, Now : aliased Win32.FILETIME;
      Ignored : Win32.BOOL;
   begin
      if Process /= System.Null_Address then
         if Win32.Get_Process_Times
              (Process, Created'Address, Ended'Address, Kernel'Address,
               User'Address)
           /= 0
         then
            Win32.Get_System_Time_As_File_Time (Now'Address);
            Item.Used := Length_Of (Steps (Kernel) + Steps (User));
            Item.Age :=
              (if Steps (Now) > Steps (Created)
               then Length_Of (Steps (Now) - Steps (Created))
               else 0.0);
         end if;
         Ignored := Win32.Close_Handle (Process);
      end if;
      Every.Append (Item);
   end Add;

   overriding
   function Below
     (R : in out System_Reader; Pid : Positive)
      return Process_Times.Process_Vectors.Vector
   is
      pragma Unreferenced (R);
      Snapshot : constant Win32.HANDLE :=
        Win32.Create_Toolhelp32_Snapshot (Win32.Th32cs_Snap_Process, 0);
      Every    : Process_Times.Process_Vectors.Vector;
      Found    : aliased Win32.PROCESSENTRY32W :=
        (Size => Win32.PROCESSENTRY32W'Size / 8, others => <>);
      More     : Win32.BOOL;
      Ignored  : Win32.BOOL;
   begin
      if Snapshot = Win32.Invalid_Handle then
         return Every;
      end if;
      More := Win32.Process32_First (Snapshot, Found'Address);
      while More /= 0 loop
         Add (Found, Every);
         More := Win32.Process32_Next (Snapshot, Found'Address);
      end loop;
      Ignored := Win32.Close_Handle (Snapshot);
      return Process_Times.Descendants (Every, Pid);
   exception
      when others =>
         return Process_Times.Process_Vectors.Empty_Vector;
   end Below;

end Synapse.Pipeline.System_Process_Times;
