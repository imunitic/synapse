with Ada.Strings.Unbounded;

with Synapse.Brain.Agents.Situations;
with Synapse.Brain.Entries;
with Synapse.Brain.Lookups;
with Synapse.Brain.Store;
with Synapse.Hooks.Brain_Support;
with Synapse.Hooks.Common;

package body Synapse.Hooks.Before_Command is

   use Ada.Strings.Unbounded;

   package Entries renames Synapse.Brain.Entries;
   package Lookups renames Synapse.Brain.Lookups;

   use type Synapse.Brain.Store.State;

   LF : constant Character := Character'Val (10);

   --  Stops Command when a pinned fragment is about it.
   procedure Check
     (Env : Environment; S : Brain_Support.Session; Command : String)
   is
      Opened : constant Synapse.Brain.Store.Opened := Brain_Support.Open (S);
      Pinned : Lookups.Maybe_Fragment;
      Items  : Entries.Entry_Vectors.Vector;
   begin
      if Opened.State /= Synapse.Brain.Store.Ready then
         return;
      end if;
      Pinned :=
        Lookups.Stopping
          (Opened.Base,
           (Text    => To_Unbounded_String (Command),
            Topic   => S.Topic,
            Session => S.Id,
            Origin  => Synapse.Brain.Agents.Origin_Of (S.Harness),
            State   =>
              Synapse.Brain.Agents.Situations.Of_Command
                (Command, Failed => False)));
      if not Pinned.Found then
         return;
      end if;
      declare
         Reason : constant String :=
           Synapse.Brain.Agents.Stop_Heading & LF
           & Lookups.Line_Of (Opened.Base, Pinned.Value, S.Topic) & LF
           & "Send the same command again to run it.";
      begin
         Items.Append
           (Entries.Item'
              (Kind   => Entries.Stopped,
               Target => Pinned.Value.Id,
               others => <>));
         --  A stop that is not in the record would come again each time, and
         --  the command could never run.
         if Brain_Support.Add (Env, S, Items) then
            Common.Emit_Denial (Env, Reason);
         end if;
      end;
   end Check;

   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind) is
      Payload : constant Common.Payload := Common.Read (Env);
      Command : constant String :=
        To_String (Common.Shell_Result (Payload).Command);
      Found   : constant Brain_Support.Maybe_Session :=
        Brain_Support.Session_Of (Env, Payload, Harness);
   begin
      if Found.Found and then Found.Value.Settings.Stop and then Command /= ""
      then
         Check (Env, Found.Value, Command);
      end if;
   exception
      when others =>
         null;
   end Run;

end Synapse.Hooks.Before_Command;
