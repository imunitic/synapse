with Ada.Strings.Unbounded;

with Synapse.Adapters.Brain_Settings;
with Synapse.Brain.Agents;
with Synapse.Brain.Entries;
with Synapse.Brain.Personalities;
with Synapse.Brain.Store;
with Synapse.Core.Text_Lists;
with Synapse.Hooks.Common;

--  What the hooks that use the brain share: whether a session has one, its
--  fragments, its entries in the record, the personality, the nap and the
--  run that writes where its topic stands. Nothing here raises or prints, so
--  that no hook fails because of the brain.
package Synapse.Hooks.Brain_Support is

   use Ada.Strings.Unbounded;

   --  A session the brain serves.
   type Session is record
      Settings : Adapters.Brain_Settings.Settings;

      --  The root of the work directories, never "".
      Root     : Unbounded_String;

      Harness  : Synapse.Brain.Agents.Harness_Kind :=
        Synapse.Brain.Agents.Unknown;

      --  The id the harness gave the session, "" when the payload has none.
      Id       : Unbounded_String;

      --  The project of the session's working directory.
      Topic    : Unbounded_String;
   end record;

   --  A Session, or none.
   type Maybe_Session (Found : Boolean := False) is record
      case Found is
         when True =>
            Value : Session;

         when False =>
            null;
      end case;
   end record;

   --  The session Event comes from. None when the harness is Unknown, the brain
   --  is off, there is no work directory or anything fails. None for a
   --  subagent either: a pipeline that runs inside a session runs its steps
   --  as subagents, and steps get no brain. A session is there before the
   --  brain knows anything; Open tells whether it does.
   function Session_Of
     (Env     : Environment;
      Event   : Common.Hook_Event;
      Harness : Synapse.Brain.Agents.Harness_Kind) return Maybe_Session;

   --  S as `synapse brain` takes it, as in `claude:<id>`.
   function Name_Of (S : Session) return String is
     (Synapse.Brain.Agents.Image (S.Harness) & ":" & To_String (S.Id))
   with Pre => S.Id /= "";

   --  Whether S can write experience and be asked for it.
   function Has_Experience (S : Session) return Boolean is
     (S.Settings.Experience and then S.Id /= "");

   --  Whether the brain writes the stand of the topic of S by itself.
   function Writes_Stand (S : Session) return Boolean is
     (Has_Experience (S)
      and then Adapters.Brain_Settings.Writes_Stand (S.Settings));

   --  The date of the clock of Env, as in `2026-01-31`.
   function Today (Env : Environment) return String;

   --  What the brain knows now.
   function Open (S : Session) return Synapse.Brain.Store.Opened;

   --  The personality, with an empty Seed when there is none, it is switched
   --  off or it cannot be read. It does not need a brain that knows anything.
   function Personality_Of
     (S : Session) return Synapse.Brain.Personalities.Personality;

   --  T as a line of a list, `- <text>`, with the seed named as such and its
   --  further lines indented. With_Id puts the id before the text.
   function Trait_Line
     (T       : Synapse.Brain.Personalities.Trait;
      With_Id : Boolean := False) return String;

   --  Adds Items to the record, each with the time and with the harness, id
   --  and project of S. Whether everything was written.
   function Add
     (Env   : Environment;
      S     : Session;
      Items : Synapse.Brain.Entries.Entry_Vectors.Vector) return Boolean;

   --  What the brain has to say to Text in S, or "". It is in the record as
   --  shown when this returns; "" too when it could not be written there,
   --  because the session would then be told the same again and again. "" when
   --  the lookup is switched off. Known is what Open gave for S. In_View are
   --  fragment ids and locators that the agent has just seen; they are not
   --  brought up.
   function Look_Up
     (Env     : Environment;
      S       : Session;
      Known   : Synapse.Brain.Store.Opened;
      Text    : String;
      State   : Synapse.Brain.Situation;
      In_View : Synapse.Core.Text_Lists.Vector :=
        Synapse.Core.Text_Lists.Vectors.Empty_Vector) return String;

   --  Starts `synapse brain nap` detached, whether one is due or not.
   procedure Start_Nap (Env : Environment);

   --  Starts it only when Store.Nap_Due says so of Known, which is what Open
   --  gave for S.
   procedure Nap_If_Due
     (Env : Environment; S : Session; Known : Synapse.Brain.Store.Opened);

   --  Starts `synapse brain stand --session <name of S>` detached.
   procedure Start_Stand (Env : Environment; S : Session)
   with Pre => S.Id /= "";

end Synapse.Hooks.Brain_Support;
