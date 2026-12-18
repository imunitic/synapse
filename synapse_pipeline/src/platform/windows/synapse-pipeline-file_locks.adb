with System;

with Synapse.Pipeline.Win32;

package body Synapse.Pipeline.File_Locks is

   use type System.Address;
   use type Win32.DWORD;

   --  Opens the file at Path with a handle that no other program inherits,
   --  since it has no security attributes.
   function Open
     (Path : String; Rights, Share, Creation : Win32.DWORD)
      return Win32.HANDLE
   is
     (Win32.Create_File
        (Win32.Wide (Path), Rights, Share, System.Null_Address, Creation,
         Win32.File_Attribute_Normal, System.Null_Address));

   procedure Close (File : Win32.HANDLE) is
      Closed : constant Win32.BOOL := Win32.Close_Handle (File);
      pragma Unreferenced (Closed);
   begin
      null;
   end Close;

   --  A file opened with share mode 0 cannot be opened by anyone else.
   procedure Take (Path : String; Item : out Lock; Result : out Take_Result)
   is
      File : constant Win32.HANDLE :=
        Open
          (Path, Win32.Generic_Read or Win32.Generic_Write, 0,
           Win32.Open_Always);
   begin
      if File /= Win32.Invalid_Handle then
         Item :=
           (Taken  => True,
            Handle => System.Storage_Elements.To_Integer (File));
         Result := Locked;
         return;
      end if;
      Result :=
        (if Win32.Get_Last_Error = Win32.Error_Sharing_Violation then In_Use
         else Failed);
      Item := No_Lock;
   end Take;

   procedure Let_Go (Item : in out Lock) is
   begin
      if Item.Taken then
         Close (System.Storage_Elements.To_Address (Item.Handle));
         Item := No_Lock;
      end if;
   end Let_Go;

   function State_Of (Path : String) return Lock_State is
      File : constant Win32.HANDLE :=
        Open
          (Path, Win32.Generic_Read,
           Win32.File_Share_Read or Win32.File_Share_Write,
           Win32.Open_Existing);
   begin
      if File /= Win32.Invalid_Handle then
         Close (File);
         return Free;
      end if;
      return
        (if Win32.Get_Last_Error = Win32.Error_Sharing_Violation then Locked
         else Unknown);
   end State_Of;

end Synapse.Pipeline.File_Locks;
