with Ada.Strings.Unbounded;

with Synapse.Brain.Agents.Situations;
with Synapse.Brain.Entries;
with Synapse.Brain.Intentions;
with Synapse.Brain.Lookups;
with Synapse.Brain.Store;
with Synapse.Brain.Uses;
with Synapse.Core.Text_Lists;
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

   --  What to do about a command that only intentions stopped.
   Do_It : constant String :=
     "This is to be done at this command, and no refusal. Do what still "
     & "applies, then send the command, changed or as it is.";

   --  Stops Command when a pinned fragment is about it, when it is
   --  irreversible and any fragment is, or when a due intention names it. All
   --  that holds it is in one reason, so that it runs when it is sent again.
   procedure Check
     (Env     : Environment;
      Payload : in out Common.Payload;
      S       : Brain_Support.Session;
      Command : String)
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
      Due   : Synapse.Brain.Intentions.Intention_Vectors.Vector;
      Lines : Unbounded_String;
      Items : Entries.Entry_Vectors.Vector;

      procedure Record_Stop
        (Target : Unbounded_String;
         There  : Synapse.Core.Text_Lists.Set :=
           Synapse.Core.Text_Lists.Sets.Empty_Set) is
      begin
         Items.Append
           (Entries.Item'
              (Kind   => Entries.Stopped,
               Target => Target,
               There  => There,
               others => <>));
      end Record_Stop;
   begin
      if Opened.State /= Synapse.Brain.Store.Ready then
         return;
      end if;
      Holds := Lookups.Stopping (Opened.Base, R);
      Due :=
        Lookups.Stopping_Intentions
          (Opened.Base, R, Brain_Support.Today (Env),
           Synapse.Brain.Agents.Situations.Runs'Access);
      if Holds.Found then
         Append (Lines, LF & Lookups.Line_Of (Opened.Base, Holds.Value, R));
         Record_Stop
           (Holds.Value.Id,
            Synapse.Brain.Uses.Already_In (Holds.Value, Command));
      end if;
      for I of Due loop
         Append (Lines, LF & Lookups.Intention_Line (I, R.Topic, R.State));
         Record_Stop (I.What.Id);
      end loop;
      --  A stop that is not in the record would come again each time, and
      --  the command could never run.
      if Items.Is_Empty or else not Brain_Support.Add (Env, S, Items) then
         return;
      end if;
      Common.Emit_Denial
        (Env,
         Payload,
         Synapse.Brain.Agents.Stop_Heading & To_String (Lines) & LF
         & (if not Holds.Found then Do_It
            elsif Opened.Base.Pins.Contains (To_String (Holds.Value.Id))
            then Next_Step (Opened.Base.Pins (To_String (Holds.Value.Id)))
            else Look_First));
   end Check;

   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind) is
      Payload : Common.Payload  := Common.Read (Env, Harness);
      Command : constant String :=
        To_String (Common.Event (Payload).Command);
      Found   : constant Brain_Support.Maybe_Session :=
        Brain_Support.Session_Of (Env, Common.Event (Payload), Harness);
   begin
      if Found.Found and then Found.Value.Settings.Stop and then Command /= ""
      then
         Check (Env, Payload, Found.Value, Command);
      end if;
   exception
      when others =>
         null;
   end Run;

end Synapse.Hooks.Before_Command;
