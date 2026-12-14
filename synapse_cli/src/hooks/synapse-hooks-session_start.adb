with Ada.Directories;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Code_Index_Store;
with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.System_Spawner;
with Synapse.Core.Code_Index;
with Synapse.Core.Command_Map;
with Synapse.Core.Text_Lists;
with Synapse.Hooks.Stop_Nudge;
with Synapse.Ports.Process_Runner;
with Synapse.Ports.Variables;

package body Synapse.Hooks.Session_Start is

   use Ada.Strings.Unbounded;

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

   New_Instructions : aliased constant String := "synapse-instructions.md";
   Old_Instructions : aliased constant String := "synapse-claude.md";

   --  The file of standing instructions, by the name it has now first.
   Instruction_Files : constant array (1 .. 2) of Name_Access :=
     [New_Instructions'Access, Old_Instructions'Access];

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

   --  The `synapse` beside this program, else the one on `PATH`: a hook
   --  installed with its own binaries runs the `synapse` it shipped with.
   function Synapse_Program (Env : Environment) return String is
      Bin_Dir : constant Common.Maybe_Text := Dirname (To_String (Env.Argv0));
   begin
      if Bin_Dir.Found then
         declare
            Beside : constant String := To_String (Bin_Dir.Value) & "/synapse";
         begin
            if Ada.Directories.Exists (Beside) then
               return Beside;
            end if;
         end;
      end if;
      return "synapse";
   end Synapse_Program;

   Building_Text : constant String :=
     "The code index for this checkout is being built; synapse index map " &
     "shows it when it is done.";

   --  The code part: this checkout's cluster map and the question-to-command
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
            Program  : constant String := Synapse_Program (Env);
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
                      (Core.Code_Index.Render_Map
                         (Read.Index.Value,
                          Core.Code_Index.Injected_Map_Limit) & LF) &
                    Core.Command_Map.Render);
            end;
         end;
      end;
   end Code_Part;

   function Build (Env : Environment; Cwd : String) return Common.Maybe_Text is
      Vault_Dir : constant Common.Maybe_Text := Common.Vault (Env);
      Vault     : constant String            :=
        (if Vault_Dir.Found then To_String (Vault_Dir.Value) else "");

      Instructions, Vault_Warning, Base, Code_Text : Unbounded_String;
   begin
      --  Synapse's own standing instructions, independent of the vault and
      --  the same for every harness. A package from before the rename ships
      --  them as `synapse-claude.md`, read when the new name is not there.
      for Name of Instruction_Files loop
         declare
            Where   : constant Common.Maybe_Text :=
              Shipped_Path (Env, Name.all);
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

      if Vault /= "" then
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

   procedure Run (Env : Environment) is
      Payload : constant Common.Payload    := Common.Read (Env);
      Cwd     : constant Common.Maybe_Text := Common.Str (Payload, "cwd");
   begin
      --  Detached, so this never waits on the network; `vault-pull` itself
      --  does nothing without a vault, a git backend or a remote.
      Stop_Nudge.Spawn_Pull (Env);
      declare
         Text : constant Common.Maybe_Text :=
           Build (Env, (if Cwd.Found then To_String (Cwd.Value) else "."));
      begin
         if Text.Found then
            Common.Emit_Context (Env, "SessionStart", To_String (Text.Value));
         end if;
      end;
   end Run;

end Synapse.Hooks.Session_Start;
