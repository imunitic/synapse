with Synapse.Hooks.Brain_Support;
with Synapse.Hooks.Common;

package body Synapse.Hooks.Session_End is

   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind) is
      Payload : constant Common.Payload := Common.Read (Env, Harness);
      Session : constant Brain_Support.Maybe_Session :=
        Brain_Support.Session_Of (Env, Common.Event (Payload), Harness);
   begin
      if Session.Found then
         Brain_Support.Start_Nap (Env);
         if Brain_Support.Writes_Stand (Session.Value) then
            Brain_Support.Start_Stand (Env, Session.Value);
         end if;
      end if;
   exception
      when others =>
         null;
   end Run;

end Synapse.Hooks.Session_End;
