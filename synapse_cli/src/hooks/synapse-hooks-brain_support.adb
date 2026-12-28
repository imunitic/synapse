with Synapse.Adapters.Projects;
with Synapse.Adapters.System_Spawner;
with Synapse.Adapters.Work_Dirs;
with Synapse.Brain.Base;
with Synapse.Brain.Lookups;

package body Synapse.Hooks.Brain_Support is

   use type Synapse.Brain.Agents.Harness_Kind;
   use type Synapse.Brain.Store.State;

   package Store renames Synapse.Brain.Store;

   function Session_Of
     (Env     : Environment;
      P       : Common.Payload;
      Harness : Synapse.Brain.Agents.Harness_Kind) return Maybe_Session
   is
      S : Session;
   begin
      if Harness = Synapse.Brain.Agents.Unknown
        or else Common.Str (P, "agent_id").Found
      then
         return (Found => False);
      end if;
      S.Settings := Adapters.Brain_Settings.Load (Env.Vars.all);
      S.Root := To_Unbounded_String (Adapters.Work_Dirs.Root (Env.Vars.all));
      if not S.Settings.Enabled or else S.Root = "" then
         return (Found => False);
      end if;
      declare
         Id  : constant Common.Maybe_Text := Common.Str (P, "session_id");
         Cwd : constant Common.Maybe_Text := Common.Str (P, "cwd");
      begin
         S.Harness := Harness;
         if Id.Found then
            S.Id := Id.Value;
         end if;
         S.Topic :=
           To_Unbounded_String
             (Synapse.Adapters.Projects.Project_At
                (Env.Vars.all,
                 (if Cwd.Found then To_String (Cwd.Value) else ".")));
      end;
      return (Found => True, Value => S);
   exception
      when others =>
         return (Found => False);
   end Session_Of;

   --  The date is the first ten characters of the time stamp.
   function Today (Env : Environment) return String is
     (To_String (Head (To_Unbounded_String (Env.Clock.Timestamp), 10)));

   function Open (S : Session) return Store.Opened is
     (Store.Open (To_String (S.Root), S.Settings));

   function Personality_Of
     (S : Session) return Synapse.Brain.Personalities.Personality is
   begin
      if not S.Settings.Personality then
         return (others => <>);
      end if;
      return
        Synapse.Brain.Personalities.State_Of
          (Store.Personality_Changes (To_String (S.Root)));
   exception
      when others =>
         return (others => <>);
   end Personality_Of;

   function Trait_Line
     (T       : Synapse.Brain.Personalities.Trait;
      With_Id : Boolean := False) return String
   is
      Line : Unbounded_String := To_Unbounded_String ("- ");
   begin
      if With_Id then
         Append (Line, "[" & To_String (T.Id) & "] ");
      end if;
      if T.Is_Seed then
         Append (Line, "The seed: ");
      end if;
      for C of To_String (T.Text) loop
         Append (Line, C);
         if C = ASCII.LF then
            Append (Line, "  ");
         end if;
      end loop;
      return To_String (Line);
   end Trait_Line;

   function Add
     (Env   : Environment;
      S     : Session;
      Items : Synapse.Brain.Entries.Entry_Vectors.Vector) return Boolean
   is
      Whole : Synapse.Brain.Entries.Entry_Vectors.Vector := Items;
   begin
      for E of Whole loop
         E.At_Time := To_Unbounded_String (Env.Clock.Timestamp);
         E.Origin  := Synapse.Brain.Agents.Origin_Of (S.Harness);
         E.Episode := S.Id;
         E.Topic   := S.Topic;
      end loop;
      return Store.Add (To_String (S.Root), Whole);
   exception
      when others =>
         return False;
   end Add;

   function Look_Up
     (Env     : Environment;
      S       : Session;
      Known   : Store.Opened;
      Text    : String;
      State   : Synapse.Brain.Situation;
      In_View : Synapse.Core.Text_Lists.Vector :=
        Synapse.Core.Text_Lists.Vectors.Empty_Vector) return String
   is
      function Answer_From
        (B : Synapse.Brain.Base.Base) return Synapse.Brain.Lookups.Answer
      is (Synapse.Brain.Lookups.Look_Up
            (B,
             (Text    => To_Unbounded_String (Text),
              Topic   => S.Topic,
              Episode => S.Id,
              Origin  => Synapse.Brain.Agents.Origin_Of (S.Harness),
              State   => State),
             S.Settings.Shown,
             Today => Today (Env)));

      --  Known.Base with In_View as shown.
      function With_View return Synapse.Brain.Base.Base is
         Id : constant String := To_String (S.Id);
      begin
         return B : Synapse.Brain.Base.Base := Known.Base do
            if not B.Episodes.Contains (Id) then
               B.Episodes.Insert (Id, (others => <>));
            end if;
            for Target of In_View loop
               B.Episodes (Id).Shown.Include (To_String (Target));
            end loop;
         end return;
      end With_View;

      Answer : Synapse.Brain.Lookups.Answer;
   begin
      if not S.Settings.Lookup or else Known.State /= Store.Ready then
         return "";
      end if;
      Answer :=
        (if In_View.Is_Empty then Answer_From (Known.Base)
         else Answer_From (With_View));
      if Answer.Fired.Is_Empty or else not Add (Env, S, Answer.Fired) then
         return "";
      end if;
      return To_String (Answer.Text);
   exception
      when others =>
         return "";
   end Look_Up;

   procedure Start_Nap (Env : Environment) is
      Ignored : Boolean;
   begin
      Adapters.System_Spawner.Spawn_Detached
        (Common.Synapse_Program (Env), "brain", "nap", Ignored);
   exception
      when others =>
         null;
   end Start_Nap;

   procedure Nap_If_Due
     (Env : Environment; S : Session; Known : Store.Opened) is
   begin
      if Store.Nap_Due (To_String (S.Root), Known) then
         Start_Nap (Env);
      end if;
   exception
      when others =>
         null;
   end Nap_If_Due;

   procedure Start_Stand (Env : Environment; S : Session) is
      Args    : Synapse.Core.Text_Lists.Vector;
      Ignored : Boolean;
   begin
      Args.Append (To_Unbounded_String ("brain"));
      Args.Append (To_Unbounded_String ("stand"));
      Args.Append (To_Unbounded_String ("--session"));
      Args.Append (To_Unbounded_String (Name_Of (S)));
      Adapters.System_Spawner.Spawn_Detached
        (Common.Synapse_Program (Env), Args, Ignored);
   exception
      when others =>
         null;
   end Start_Stand;

end Synapse.Hooks.Brain_Support;
