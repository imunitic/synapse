with Ada.Strings.Unbounded;

with Synapse.Brain.Agents.Situations;
with Synapse.Brain.Entries;
with Synapse.Brain.Lookups;
with Synapse.Brain.Store;
with Synapse.Brain.Uses;
with Synapse.Hooks.Brain_Support;
with Synapse.Hooks.Common;

package body Synapse.Hooks.Before_Command is

   use Ada.Strings.Unbounded;

   package Entries renames Synapse.Brain.Entries;
   package Lookups renames Synapse.Brain.Lookups;

   use type Synapse.Brain.Store.State;

   LF : constant Character := Character'Val (10);

   --  What to do about a command that was stopped, by the severity of the pin.
   function Next_Step (S : Synapse.Brain.Severity) return String is
     (case S is
         when Synapse.Brain.Warn =>
           "Check your command against it, then send it, changed or as it "
           & "is. Nobody has to be asked.",
         when Synapse.Brain.Ask  =>
           "This is a rule and no refusal. Ask the person whether to go on, "
           & "and send the same command again when the answer is yes. When "
           & "the person has asked for exactly this already, that is the "
           & "yes.");

   --  What to do about a command that was stopped because it is irreversible.
   Look_First : constant String :=
     "This command can't be taken back. Check what is said above first, then "
     & "send the command, changed or as it is. Only when you cannot check it, "
     & "ask the person.";

   --  Stops Command when a pinned fragment is about it, or when it is
   --  irreversible and any fragment is.
   procedure Check
     (Env : Environment; S : Brain_Support.Session; Command : String)
   is
      Opened : constant Synapse.Brain.Store.Opened := Brain_Support.Open (S);
      R      : constant Lookups.Request :=
        (Text    => To_Unbounded_String (Command),
         Topic   => S.Topic,
         Episode => S.Id,
         Origin  => Synapse.Brain.Agents.Origin_Of (S.Harness),
         State   =>
           Synapse.Brain.Agents.Situations.Of_Command
             (Command, Failed => False, Own => S.Settings.Irreversible));
      Holds : Lookups.Maybe_Fragment;
      Items  : Entries.Entry_Vectors.Vector;
   begin
      if Opened.State /= Synapse.Brain.Store.Ready then
         return;
      end if;
      Holds := Lookups.Stopping (Opened.Base, R);
      if not Holds.Found then
         return;
      end if;
      declare
         Reason : constant String :=
           Synapse.Brain.Agents.Stop_Heading & LF
           & Lookups.Line_Of (Opened.Base, Holds.Value, R) & LF
           & (if Opened.Base.Pins.Contains (To_String (Holds.Value.Id))
              then Next_Step (Opened.Base.Pins (To_String (Holds.Value.Id)))
              else Look_First);
      begin
         Items.Append
           (Entries.Item'
              (Kind   => Entries.Stopped,
               Target => Holds.Value.Id,
               There  =>
                 Synapse.Brain.Uses.Already_In (Holds.Value, Command),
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
