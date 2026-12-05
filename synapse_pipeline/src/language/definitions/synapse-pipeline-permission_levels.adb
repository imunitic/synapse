with Ada.Strings.Unbounded;

package body Synapse.Pipeline.Permission_Levels is

   function Find (Name : String) return Level_Options.Option is
   begin
      for Item in Level loop
         if Name = Name_Of (Item) then
            return Level_Options.Of_Value (Item);
         end if;
      end loop;
      return Level_Options.None;
   end Find;

   function Of_Permissions
     (Permissions : Synapse.Core.Optional_Text.Option)
      return Level_Options.Option is
   begin
      if not Permissions.Found then
         return Level_Options.None;
      end if;
      return Find (Ada.Strings.Unbounded.To_String (Permissions.Value));
   end Of_Permissions;

   function Names return String is
     (Name_Of (Read_Only) & ", " & Name_Of (Workspace_Write) & ", "
      & Name_Of (Full_Access));

end Synapse.Pipeline.Permission_Levels;
