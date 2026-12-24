with Ada.Text_IO;

with GNAT.OS_Lib;

package body Synapse.Adapters.System_Spawner is

   use Ada.Strings.Unbounded;
   use type GNAT.OS_Lib.Process_Id;

   procedure Spawn_Detached
     (Program : String;
      Args    : Core.Text_Lists.Vector;
      Success : out Boolean)
   is
      List : GNAT.OS_Lib.Argument_List (1 .. Natural (Args.Length));
      Id   : GNAT.OS_Lib.Process_Id;
   begin
      for I in List'Range loop
         List (I) := new String'(To_String (Args (I)));
      end loop;
      Id :=
        GNAT.OS_Lib.Non_Blocking_Spawn
          (Program, List, "NUL", Err_To_Out => True);
      Success := Id /= GNAT.OS_Lib.Invalid_Pid;
      for Item of List loop
         GNAT.OS_Lib.Free (Item);
      end loop;
   end Spawn_Detached;

   procedure Spawn_Detached
     (Program, Command, Argument : String; Success : out Boolean)
   is
      Args : Core.Text_Lists.Vector;
   begin
      Args.Append (To_Unbounded_String (Command));
      if Argument /= "" then
         Args.Append (To_Unbounded_String (Argument));
      end if;
      Spawn_Detached (Program, Args, Success);
   end Spawn_Detached;

   overriding procedure Spawn_Pusher
     (S : in out System_Spawner; Vault : String)
   is
      Success : Boolean;
   begin
      Spawn_Detached
        (To_String (S.Program), "vault-git-pusher", Vault, Success);
      if not Success then
         Ada.Text_IO.Put_Line
           (Ada.Text_IO.Standard_Error,
            "synapse: could not spawn the push helper");
      end if;
   end Spawn_Pusher;

end Synapse.Adapters.System_Spawner;
