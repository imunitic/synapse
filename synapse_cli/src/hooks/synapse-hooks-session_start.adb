with Ada.Directories;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Brain_Settings;
with Synapse.Adapters.Code_Index_Store;
with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.System_Spawner;
with Synapse.Brain.Base;
with Synapse.Brain.Entries;
with Synapse.Brain.Intentions;
with Synapse.Brain.Lookups;
with Synapse.Brain.Personalities;
with Synapse.Brain.Store;
with Synapse.Core.Code_Index;
with Synapse.Core.Command_Map;
with Synapse.Core.Text_Lists;
with Synapse.Hooks.Brain_Support;
with Synapse.Hooks.Stop_Nudge;
with Synapse.Ports.Process_Runner;
with Synapse.Ports.Variables;

package body Synapse.Hooks.Session_Start is

   use Ada.Strings.Unbounded;

   use type Synapse.Adapters.Brain_Settings.Sleep_Kind;
   use type Synapse.Brain.Store.State;

   package Entries renames Synapse.Brain.Entries;
   package Runner renames Synapse.Ports.Process_Runner;
   package Store renames Synapse.Adapters.Code_Index_Store;

   LF    : constant Character := Character'Val (10);
   Label : constant String    := "Synapse Vault index";

   --  U+2014, spelled in UTF-8 bytes.
   Dash : constant String :=
     Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#94#);

   Largest : constant := 64 * 1_024 * 1_024;

   function Read_Or_None
     (Path : String; Limit : Natural) return Common.Maybe_Text
   is
   begin
      if not Ada.Directories.Exists (Path) then
         return (Found => False);
      end if;
      return
        (Found => True,
         Value =>
           To_Unbounded_String (Adapters.File_Bytes.Read (Path, Limit)));
   exception
      when others =>
         return (Found => False);
   end Read_Or_None;

   --  The directory part of Path, or none when it has none.
   function Dirname (Path : String) return Common.Maybe_Text is
   begin
      for I in reverse Path'Range loop
         if Path (I) = '/' then
            return
              (Found => True,
               Value =>
                 To_Unbounded_String
                   (if I = Path'First then "/"
                    else Path (Path'First .. I - 1)));
         end if;
      end loop;
      return (Found => False);
   end Dirname;

   --  `Name` in the plugin root, else the content root, else next to this
   --  program's own directory: `CLAUDE_PLUGIN_ROOT` is exported to a hook
   --  process however it was launched, `SYNAPSE_CONTENT_ROOT` is what an npm
   --  install sets since npm never sets the former, and the invoked path is
   --  all a setup that sets neither has.
   type Name_Access is access constant String;

   Brain_Instructions : aliased constant String :=
     "synapse-instructions-brain.md";

   New_Instructions : aliased constant String := "synapse-instructions.md";
   Old_Instructions : aliased constant String := "synapse-claude.md";

   --  The file of standing instructions: the one for a brain, which only a
   --  session with one gets, then the name it has now, then the old one.
   Instruction_Files : constant array (1 .. 3) of Name_Access :=
     [Brain_Instructions'Access, New_Instructions'Access,
      Old_Instructions'Access];

   function Shipped_Path
     (Env : Environment; Name : String) return Common.Maybe_Text
   is
      Plugin  : constant Ports.Variables.Maybe_Value :=
        Env.Vars.Get ("CLAUDE_PLUGIN_ROOT");
      Content : constant Ports.Variables.Maybe_Value :=
        Env.Vars.Get ("SYNAPSE_CONTENT_ROOT");
      Bin_Dir : constant Common.Maybe_Text := Dirname (To_String (Env.Argv0));
   begin
      if Plugin.Found then
         return (Found => True, Value => Plugin.Value & "/" & Name);
      elsif Content.Found then
         return (Found => True, Value => Content.Value & "/" & Name);
      elsif Bin_Dir.Found then
         return (Found => True, Value => Bin_Dir.Value & "/../" & Name);
      end if;
      return (Found => False);
   end Shipped_Path;

   Building_Text : constant String :=
     "The code index for this checkout is being built; synapse index map " &
     "shows it when it is done.";

   --  The code part: this checkout's area map and the question-to-command
   --  map. An index that exists is refreshed first and waited for, since its
   --  deterministic layer takes seconds; the first one of a checkout is built
   --  detached, so a large repository's first tagging never holds up the
   --  session. None outside a repository, on a detached head and without a
   --  work directory.
   function Code_Part
     (Env : Environment; Cwd : String) return Common.Maybe_Text
   is
      Found_Ns : constant Common.Maybe_Namespace :=
        Common.Resolve_Namespace (Env, Cwd);
   begin
      if not Found_Ns.Found then
         return (Found => False);
      end if;
      declare
         Ns   : constant Common.Namespace  := Found_Ns.Value;
         Work : constant Common.Maybe_Text :=
           Common.Work_Dir (Env, To_String (Ns.Key));
      begin
         if not Work.Found then
            return (Found => False);
         end if;
         declare
            Work_Dir : constant String := To_String (Work.Value);
            Program  : constant String := Common.Synapse_Program (Env);
            Args     : Core.Text_Lists.Vector;
         begin
            if Ada.Directories.Exists (Store.Path (Work_Dir)) then
               declare
                  Options : Runner.Options;
               begin
                  Options.Cwd := Ns.Repo_Root;
                  Args.Append (To_Unbounded_String ("index"));
                  Args.Append (To_Unbounded_String ("refresh"));
                  declare
                     Done : constant Runner.Result :=
                       Env.Runner.Run (Program, Args, Options);
                     pragma Unreferenced (Done);
                  begin
                     null;
                  end;
               exception
                  --  A refresh that could not run leaves the index there is.
                  when others =>
                     null;
               end;
            else
               declare
                  Started : Boolean;
               begin
                  Adapters.System_Spawner.Spawn_Detached
                    (Program, "index", "refresh", Started);
               end;
               return
                 (Found => True,
                  Value =>
                    To_Unbounded_String (Building_Text & LF & LF) &
                    Core.Command_Map.Render);
            end if;
            declare
               Read : constant Store.Read_Outcome := Store.Read (Work_Dir);
            begin
               if not Read.Index.Found then
                  return
                    (Found => True,
                     Value =>
                       To_Unbounded_String
                         ("The code index for this checkout cannot be read (" &
                          To_String (Read.Why) &
                          "); synapse index refresh rewrites it." & LF & LF) &
                       Core.Command_Map.Render);
               end if;
               return
                 (Found => True,
                  Value =>
                    To_Unbounded_String
                      (Core.Code_Index.Render_Area_Map (Read.Index.Value)
                       & LF) &
                    Core.Command_Map.Render);
            end;
         end;
      end;
   end Code_Part;

   function Build
     (Env       : Environment;
      Cwd       : String;
      Brain     : Common.Maybe_Text := (Found => False);
      Character : Common.Maybe_Text := (Found => False))
      return Common.Maybe_Text
   is
      Vault_Dir : constant Common.Maybe_Text := Common.Vault (Env);
      Vault     : constant String            :=
        (if Vault_Dir.Found then To_String (Vault_Dir.Value) else "");

      Instructions, Vault_Warning, Base, Code_Text : Unbounded_String;
   begin
      --  Synapse's own standing instructions, independent of the vault and
      --  the same for every harness. A package from before the rename ships
      --  them as `synapse-claude.md`, read when the new name is not there.
      for I in (if Brain.Found then 1 else 2) .. Instruction_Files'Last loop
         declare
            Where   : constant Common.Maybe_Text :=
              Shipped_Path (Env, Instruction_Files (I).all);
            Content : constant Common.Maybe_Text :=
              (if Where.Found then
                 Read_Or_None (To_String (Where.Value), 1_024 * 1_024)
               else (Found => False));
         begin
            if Content.Found then
               Instructions := Content.Value;
               exit;
            end if;
         end;
      end loop;

      --  The one precondition every other section here depends on, said and
      --  not implied by silence: nothing at install time prints anything.
      if Vault = "" then
         Vault_Warning :=
           To_Unbounded_String
             ("Synapse Vault isn't configured, or its directory isn't " &
              "reachable -- vault-note features are " &
              "unavailable until synapse.conf's SYNAPSE_VAULT_DIR points at " &
              "a real directory. Create or edit synapse.conf at " &
              "$XDG_CONFIG_HOME/synapse/synapse.conf (or " &
              "~/.config/synapse/synapse.conf if that variable isn't set), " &
              "or ~/.claude/synapse.conf.");
      end if;

      if Brain.Found then
         Base := Brain.Value;
      elsif Vault /= "" then
         declare
            Index_Path : constant String            := Vault & "/Index.md";
            Content    : constant Common.Maybe_Text :=
              Read_Or_None (Index_Path, Largest);
         begin
            if Content.Found then
               Base :=
                 To_Unbounded_String
                   (Label & " (" & Index_Path & ") " & Dash &
                    " read before creating or " &
                    "linking any note; prefer linking to an existing note " &
                    "over duplicating content, and fall back to linking " &
                    "this index if nothing more specific applies:" & LF & LF) &
                 Content.Value;
            else
               --  The vault is known to be a directory, so a failure here is
               --  a missing index and not an unreachable vault. Offered and
               --  not seeded: that is the agent's call to make.
               declare
                  Template : constant Common.Maybe_Text :=
                    Shipped_Path (Env, "Index.md.template");
               begin
                  Base :=
                    To_Unbounded_String
                      ("No Index.md found at " & Index_Path & " -- the " &
                       "configured Synapse Vault has no index yet. Offer to " &
                       "seed it from the shipped default (" &
                       (if Template.Found then To_String (Template.Value)
                        else "this plugin's own Index.md.template") &
                       ") before creating or linking any note.");
               end;
            end if;
         end;
      end if;

      declare
         Code : constant Common.Maybe_Text := Code_Part (Env, Cwd);
      begin
         if Code.Found then
            Code_Text := Code.Value;
         end if;
      end;

      declare
         Text  : Unbounded_String;
         Wrote : Boolean := False;

         procedure Add (Part : Unbounded_String) is
         begin
            if Length (Part) > 0 then
               if Wrote then
                  Append (Text, "" & LF & LF);
               end if;
               Append (Text, Part);
               Wrote := True;
            end if;
         end Add;
      begin
         if Character.Found then
            Add (Character.Value);
         end if;
         Add (Instructions);
         Add (Vault_Warning);
         Add (Base);
         Add (Code_Text);
         return
           (if Wrote then (Found => True, Value => Text)
            else (Found => False));
      end;
   exception
      when others =>
         return (Found => False);
   end Build;

   --  What the brain says at the start of the session, how to search the
   --  rest, and the name of the session, because the person may ask to keep
   --  something before the stop hook has given it.
   function Brain_Part
     (S      : Brain_Support.Session;
      B      : Synapse.Brain.Base.Base;
      Today  : String;
      Missed : Synapse.Brain.Intentions.Intention_Vectors.Vector)
      return String
   is
      Lines : constant String :=
        Synapse.Brain.Lookups.At_Start (B, S.Topic, Today, Missed);
   begin
      return
        (if Lines = "" then ""
         else Synapse.Brain.Lookups.Heading & Lines & LF & LF) &
        "There is a brain: `synapse brain ask ""<text>""` searches it and " &
        "the vault. What it knows comes up by itself." &
        --  An intention can be kept with experiences off too.
        (if S.Id /= "" then
           " This is session `" & Brain_Support.Name_Of (S) &
           "`; `synapse brain remember` takes it."
         else "");
   end Brain_Part;

   --  The personality as a session gets it, or none without one.
   function Character_Part
     (S : Brain_Support.Session) return Common.Maybe_Text
   is
      P    : constant Synapse.Brain.Personalities.Personality :=
        Brain_Support.Personality_Of (S);
      Text : Unbounded_String :=
        To_Unbounded_String (Synapse.Brain.Agents.Personality_Heading);
   begin
      if P.Traits.Is_Empty then
         return (Found => False);
      end if;
      for T of P.Traits loop
         Append (Text, LF & Brain_Support.Trait_Line (T));
      end loop;
      return (Found => True, Value => Text);
   exception
      when others =>
         return (Found => False);
   end Character_Part;

   --  Puts the start of S into the record.
   function Record_Start
     (Env     : Environment;
      S       : Brain_Support.Session;
      Payload : Common.Payload) return Boolean
   is
      Source     : constant Common.Maybe_Text :=
        Common.Str (Payload, "source");
      Transcript : constant Common.Maybe_Text :=
        Common.Str (Payload, "transcript_path");
   begin
      return
        Brain_Support.Add
          (Env, S,
           Entries.Entry_Vectors.To_Vector
             (Entries.Item'
                (Kind       => Entries.Episode_Began,
                 Cleared    =>
                   Source.Found
                   and then To_String (Source.Value) in "clear" | "compact",
                 Trace      =>
                   (if Transcript.Found then Transcript.Value
                    else Null_Unbounded_String),
                 others     => <>),
              1));
   end Record_Start;

   --  Starts the deep sleep when it is switched on and this harness has not
   --  had one today. It begins with the light one. Otherwise starts the light
   --  one when there was none today. A base that cannot be read does not tell,
   --  so then the session after the next nap starts it.
   procedure Sleep_If_Due
     (Env    : Environment;
      S      : Brain_Support.Session;
      Opened : Synapse.Brain.Store.Opened)
   is
      --  The date is the first ten characters of the time.
      Today   : constant Unbounded_String :=
        Head (To_Unbounded_String (Env.Clock.Timestamp), 10);
      Origin  : constant String := Synapse.Brain.Agents.Image (S.Harness);
      Args    : Core.Text_Lists.Vector;
      Ignored : Boolean;

      --  By is "" for the light sleep.
      function Slept_Today (By : String) return Boolean is
        (Opened.Base.Last_Sleep.Contains (By)
         and then Opened.Base.Last_Sleep (By) = Today);
   begin
      if Opened.State = Synapse.Brain.Store.Unreadable then
         return;
      end if;
      Args.Append (To_Unbounded_String ("brain"));
      Args.Append (To_Unbounded_String ("sleep"));
      if S.Settings.Sleep = Adapters.Brain_Settings.Deep
        and then not Slept_Today (Origin)
      then
         Args.Append (To_Unbounded_String ("--harness"));
         Args.Append (To_Unbounded_String (Origin));
      elsif S.Settings.Sleep = Adapters.Brain_Settings.Off
        or else Opened.State /= Synapse.Brain.Store.Ready
        or else Slept_Today ("")
      then
         return;
      end if;
      Adapters.System_Spawner.Spawn_Detached
        (Common.Synapse_Program (Env), Args, Ignored);
   end Sleep_If_Due;

   --  What the brain says to S, which is in the record as shown when this
   --  returns. The missed intentions of its topic are deleted.
   function Spoken
     (Env : Environment;
      S   : Brain_Support.Session;
      B   : Synapse.Brain.Base.Base) return String
   is
      Now    : constant String := Env.Clock.Timestamp;
      --  The date is the first ten characters of the time.
      Today  : constant String :=
        To_String (Head (To_Unbounded_String (Now), 10));
      Missed : Synapse.Brain.Intentions.Intention_Vectors.Vector;
      Shown  : Entries.Entry_Vectors.Vector;
   begin
      Synapse.Brain.Store.Take_Missed
        (To_String (S.Root), To_String (S.Topic), Today, Now, Missed);
      for I of Synapse.Brain.Lookups.Due_At_Start (B, S.Topic, Today) loop
         declare
            Fired : Entries.Item (Entries.Fired);
         begin
            Fired.Target := I.What.Id;
            Shown.Append (Fired);
         end;
      end loop;
      --  It is said at every start, recorded or not.
      if not Shown.Is_Empty then
         declare
            Ignored : constant Boolean := Brain_Support.Add (Env, S, Shown);
         begin
            null;
         end;
      end if;
      return Brain_Part (S, B, Today, Missed);
   end Spoken;

   --  Tells the brain that S begins, and returns what it has to say; none
   --  when it knows nothing yet or cannot be read.
   function Begin_Session
     (Env     : Environment;
      S       : Brain_Support.Session;
      Payload : Common.Payload) return Common.Maybe_Text
   is
      --  Read before the start is recorded: the entry alone would make a
      --  brain.
      Opened   : constant Synapse.Brain.Store.Opened := Brain_Support.Open (S);
      Recorded : constant Boolean := Record_Start (Env, S, Payload);
   begin
      if Recorded
        or else Opened.State /= Synapse.Brain.Store.Ready
        or else Opened.Base.Built = ""
        or else Opened.Next /= Opened.Base.Offset
      then
         Brain_Support.Start_Nap (Env);
      end if;
      Sleep_If_Due (Env, S, Opened);
      if Opened.State /= Synapse.Brain.Store.Ready then
         return (Found => False);
      end if;
      return
        (Found => True,
         Value => To_Unbounded_String (Spoken (Env, S, Opened.Base)));
   exception
      when others =>
         return (Found => False);
   end Begin_Session;

   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind) is
      Payload : constant Common.Payload              := Common.Read (Env);
      Cwd     : constant Common.Maybe_Text           :=
        Common.Str (Payload, "cwd");
      Session : constant Brain_Support.Maybe_Session :=
        Brain_Support.Session_Of (Env, Payload, Harness);
   begin
      --  Detached, so this never waits on the network; `vault-pull` itself
      --  does nothing without a vault, a git backend or a remote.
      Stop_Nudge.Spawn_Pull (Env);
      declare
         Brain : constant Common.Maybe_Text :=
           (if Session.Found then Begin_Session (Env, Session.Value, Payload)
            else (Found => False));
         Text  : constant Common.Maybe_Text :=
           Build
             (Env, (if Cwd.Found then To_String (Cwd.Value) else "."), Brain,
              (if Session.Found then Character_Part (Session.Value)
               else (Found => False)));
      begin
         if Text.Found then
            Common.Emit_Context (Env, "SessionStart", To_String (Text.Value));
         end if;
      end;
   end Run;

end Synapse.Hooks.Session_Start;
