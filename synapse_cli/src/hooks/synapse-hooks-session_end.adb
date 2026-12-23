with Synapse.Hooks.Brain_Support;
with Synapse.Hooks.Common;

package body Synapse.Hooks.Session_End is

   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind) is
      Payload : constant Common.Payload := Common.Read (Env);
   begin
      if Brain_Support.Session_Of (Env, Payload, Harness).Found then
         Brain_Support.Start_Nap (Env);
      end if;
   exception
      when others =>
         null;
   end Run;

end Synapse.Hooks.Session_End;
