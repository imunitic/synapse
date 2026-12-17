with Ada.Strings.Unbounded;

with Synapse.Pipeline.Commands.Clients;
with Synapse.Pipeline.Commands.Usage;

package body Synapse.Pipeline.Commands.Resume is

   use Ada.Strings.Unbounded;

   LF : constant Character := Character'Val (10);

   Usage : constant String :=
     Commands.Usage.Synopsis (Commands.Usage.Resume_Help);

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
         if not Item.Waits_For_Quota
           and then (not Item.Request.Found
                     or else not Item.Request.Value.Paused)
         then
            Complain (Env, "error: " & Id & " is not paused" & LF);
            return 1;
         end if;
         if not Clients.Ask_To_Pause (Env, Item, Paused => False) then
            Complain (Env, "error: cannot resume " & Id & LF);
            return 1;
         end if;
         Say
           (Env,
            Id
            & (if Item.Holds or else Item.Waits_For_Quota
               then " goes on with the step "
               else " no longer holds after the step ")
            & Step & LF);
         return 0;
      end;
   end Run;

end Synapse.Pipeline.Commands.Resume;
