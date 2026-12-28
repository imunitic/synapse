with Ada.Text_IO;

with GNAT.OS_Lib;

package body Synapse.Adapters.System_Spawner is

   use Ada.Strings.Unbounded;
   use type GNAT.OS_Lib.String_Access;

   --  The shell starts the program in the background and exits at once, so
   --  waiting for the shell is not waiting for the program.
   Script : constant String := """$0"" ""$@"" </dev/null >/dev/null 2>&1 &";

   procedure Spawn_Detached
     (Program : String;
      Args    : Core.Text_Lists.Vector;
      Success : out Boolean)
   is
      Shell : GNAT.OS_Lib.String_Access :=
        GNAT.OS_Lib.Locate_Exec_On_Path ("sh");
      List  : GNAT.OS_Lib.Argument_List (1 .. 3 + Natural (Args.Length));
   begin
      List (1) := new String'("-c");
      List (2) := new String'(Script);
      List (3) := new String'(Program);
      for I in 1 .. Natural (Args.Length) loop
         List (3 + I) := new String'(To_String (Args (I)));
      end loop;
      Success := False;
      if Shell /= null then
         GNAT.OS_Lib.Spawn (Shell.all, List, Success);
      end if;
      for Item of List loop
         GNAT.OS_Lib.Free (Item);
      end loop;
      GNAT.OS_Lib.Free (Shell);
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
