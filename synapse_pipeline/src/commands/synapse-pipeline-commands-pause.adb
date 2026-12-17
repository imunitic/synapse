with Ada.Strings.Unbounded;

with Synapse.Pipeline.Commands.Clients;
with Synapse.Pipeline.Commands.Usage;

package body Synapse.Pipeline.Commands.Pause is

   use Ada.Strings.Unbounded;

   LF : constant Character := Character'Val (10);

   Usage : constant String :=
     Commands.Usage.Synopsis (Commands.Usage.Pause_Help);

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Item : Clients.Going_Run;
      Code : Exit_Code;
   begin
      Clients.Find_Going_Run (Env, Args, Usage, Item, Code);
      if Code /= 0 then
         return Code;
      end if;
      declare
         Id   : constant String := To_String (Item.Id);
         Step : constant String := To_String (Item.Step);
      begin
         if Item.Request.Found and then Item.Request.Value.Paused then
            Complain
              (Env,
               "error: " & Id
               & (if Item.Holds or else Item.Waits_For_Quota
                  then " is already paused"
                  else " already holds after the step " & Step) & LF);
            return 1;
         end if;
         if not Clients.Ask_To_Pause (Env, Item, Paused => True) then
            Complain (Env, "error: cannot pause " & Id & LF);
            return 1;
         end if;
         --  A run that was resumed and has not read it yet still holds, and
         --  its current step is the one that comes next.
         Say
           (Env,
            Id & " holds "
            & (if Item.Holds then "before"
               elsif Item.Waits_For_Quota then "in"
               else "after")
            & " the step " & Step & LF);
         return 0;
      end;
   end Run;

end Synapse.Pipeline.Commands.Pause;
