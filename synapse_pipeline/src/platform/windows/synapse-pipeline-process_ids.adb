with System;

with Synapse.Pipeline.Win32;

package body Synapse.Pipeline.Process_Ids is

   use type Win32.DWORD;
   use type System.Address;

   function Current return Positive
   is (Positive (Win32.Get_Current_Process_Id));

   --  A process is there while waiting for it times out.
   function Is_Alive (Pid : Positive) return Boolean is
      Process : constant Win32.HANDLE :=
        Win32.Open_Process (Win32.Synchronize, 0, Win32.DWORD (Pid));
   begin
      if Process = System.Null_Address then
         return Win32.Get_Last_Error = Win32.Error_Access_Denied;
      end if;
      declare
         Waited : constant Win32.DWORD :=
           Win32.Wait_For_Single_Object (Process, 0);
         Closed : constant Win32.BOOL := Win32.Close_Handle (Process);
         pragma Unreferenced (Closed);
      begin
         return Waited = Win32.Wait_Timeout;
      end;
   end Is_Alive;

end Synapse.Pipeline.Process_Ids;
