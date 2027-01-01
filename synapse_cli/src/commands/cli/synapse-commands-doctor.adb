with Ada.Calendar;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Conf_Files;
with Synapse.Adapters.Git_Identity;
with Synapse.Adapters.Code_Index_Store;
with Synapse.Adapters.Tree_Sitter.Preparation;
with Synapse.Commands.Cli_Args;
with Synapse.Commands.Graph_Support;
with Synapse.Commands.Path_Programs;
with Synapse.Core.Code_Index;
with Synapse.Core.Decimal_Image;
with Synapse.Core.Doctor;
with Synapse.Core.Harnesses;
with Synapse.Core.Identity;
with Synapse.Harness.Registry;
with Synapse.Ports.Process_Runner;
with Synapse.Ports.Variables;

package body Synapse.Commands.Doctor is

   package Harnesses renames Synapse.Core.Harnesses;

   use Ada.Strings.Unbounded;

   package Report renames Synapse.Core.Doctor;
   package Support renames Synapse.Commands.Graph_Support;
   package Runner renames Synapse.Ports.Process_Runner;
   package Image renames Synapse.Core.Decimal_Image;

   use type Report.Status;
   use type Ada.Calendar.Time;
   use type Ada.Directories.File_Kind;

   Prog : constant String    := "synapse-doctor";
   LF   : constant Character := Character'Val (10);

   Usage_Text : constant String :=
     "usage: synapse doctor [--repo <dir>] [--install] [--format text|json]" &
     LF & LF &
     "  --repo    the checkout to examine. Default: the one containing $PWD." &
     LF &
     "  --install only what the install needs: the programs, the harnesses," &
     LF &
     "            the configuration and the vault; nothing of a checkout." &
     LF &
     "  --format  text (the default), or json: format synapse-doctor/v1," &
     LF &
     "            each check with its key, name, status, detail and value." &
     LF & LF &
     "Looks for claude, codex, opencode and synapse-pipeline on PATH. The" &
     LF & "exit code is 1 when anything failed, in either format." & LF;

   type Checks is record
      Items : Report.Check_Vectors.Vector;
   end record;

   procedure Add
     (Into   : in out Checks; Name : String; State : Report.Status;
      Detail :        String; Value : String := "")
   is
   begin
      Into.Items.Append
        (Report.Check'
           (Name   => To_Unbounded_String (Name), State => State,
            Detail => To_Unbounded_String (Detail),
            Value  => To_Unbounded_String (Value)));
   end Add;

   function Exists (Path : String) return Boolean is
     (Ada.Directories.Exists (Path));

   function Trimmed (Text : String) return String is
      First : Natural := Text'First;
      Last  : Natural := Text'Last;
   begin
      while First <= Last and then Text (First) in ' ' | ASCII.HT | ASCII.CR
      loop
         First := First + 1;
      end loop;
      while Last >= First and then Text (Last) in ' ' | ASCII.HT | ASCII.CR
      loop
         Last := Last - 1;
      end loop;
      return Text (First .. Last);
   end Trimmed;

   ---------------------------------------------------------------------------
   --  git: every subcommand that starts it treats a failure as nothing found
   --  and not as the tool being missing.
   ---------------------------------------------------------------------------

   procedure Dependencies (Env : Environment; Into : in out Checks) is
      Args : Lists.Vector;
   begin
      Args.Append (To_Unbounded_String ("--version"));
      declare
         Done  : constant Runner.Result :=
           Env.Runner.Run ("git", Args, Runner.Options'(others => <>));
         Text  : constant String        := To_String (Done.Output);
         Break : constant Natural       :=
           Ada.Strings.Unbounded.Index (Done.Output, "" & LF);
      begin
         if not Runner.Succeeded (Done) then
            Add (Into, "git", Report.Fail, "not on PATH");
         else
            Add
              (Into, "git", Report.Ok,
               Trimmed
                 (if Break = 0 then Text else Text (Text'First .. Break - 1)));
         end if;
      end;
   exception
      when others =>
         Add (Into, "git", Report.Fail, "not on PATH");
   end Dependencies;

   ---------------------------------------------------------------------------
   --  The configuration and the vault directory.
   ---------------------------------------------------------------------------

   procedure Vault_Checks
     (Env   : Environment; Into : in out Checks; Vault : out Unbounded_String;
      Found : out Boolean)
   is
      Config : Support.Maybe_Path :=
        Adapters.Conf_Files.Resolve_Conf_Path
          (Env.Vars.all, Adapters.Conf_Files.Primary_Name);
   begin
      Found := False;
      if not Config.Found then
         Config :=
           Adapters.Conf_Files.Resolve_Conf_Path
             (Env.Vars.all, Adapters.Conf_Files.Legacy_Name);
      end if;
      if Config.Found then
         Add
           (Into, "config", Report.Ok, To_String (Config.Value),
            To_String (Config.Value));
      elsif Env.Vars.Get ("SYNAPSE_VAULT_DIR").Found then
         Add
           (Into, "config", Report.Warn,
            "no synapse.conf; using $SYNAPSE_VAULT_DIR");
      else
         Add
           (Into, "config", Report.Fail,
            "no synapse.conf found -- `synapse configure <harness>` makes " &
            "one from its template, or create one at " &
            "$XDG_CONFIG_HOME/synapse/synapse.conf (or " &
            "~/.config/synapse/synapse.conf), or ~/.claude/synapse.conf");
      end if;

      declare
         Dir : constant Support.Maybe_Path :=
           Adapters.Conf_Files.Vault_Dir (Env.Vars.all);
      begin
         if not Dir.Found then
            Add
              (Into, "vault", Report.Fail,
               "SYNAPSE_VAULT_DIR is not set anywhere -- `synapse config " &
               "set SYNAPSE_VAULT_DIR <folder>` chooses the vault");
            return;
         end if;
         declare
            Path : constant String := To_String (Dir.Value);
         begin
            if not Exists (Path) then
               Add (Into, "vault", Report.Fail, Path & " does not exist");
            elsif Ada.Directories.Kind (Path) /= Ada.Directories.Directory then
               Add (Into, "vault", Report.Fail, Path & " is not a directory");
            else
               Add (Into, "vault", Report.Ok, Path, Path);
               if Exists (Path & "/Index.md") then
                  Add
                    (Into, "vault index", Report.Ok, "Index.md",
                     Path & "/Index.md");
               else
                  Add
                    (Into, "vault index", Report.Warn,
                     "no Index.md -- the vault is not seeded yet; the " &
                     "session hook offers to seed it from the shipped " &
                     "template");
               end if;
               Vault := Dir.Value;
               Found := True;
            end if;
         end;
      end;
   end Vault_Checks;

   ---------------------------------------------------------------------------
   --  The namespace this checkout resolves to.
   ---------------------------------------------------------------------------

   procedure Identity_Checks
     (Into     : in out Checks; Repo : String;
      Resolved :    out Core.Identity.Resolved; Found : out Boolean)
   is
   begin
      Found := False;
      begin
         Resolved := Adapters.Git_Identity.Resolve (Repo);
      exception
         when Core.Identity.Not_A_Git_Repo =>
            Add
              (Into, "repository", Report.Warn,
               "not inside a git repo -- nothing to graph here");
            return;

         when Core.Identity.Detached_Head =>
            Add
              (Into, "repository", Report.Warn,
               "detached HEAD -- a namespace is keyed by branch, so there " &
               "is none");
            return;

         when others =>
            Add (Into, "repository", Report.Fail, "could not resolve");
            return;
      end;
      Found := True;
      Add
        (Into, "repository", Report.Ok, To_String (Resolved.Where.Repo_Root));
      --  A worktree is where the two-hop lookup can go wrong, and seeing the
      --  git directory is how someone would notice it had.
      if Resolved.Where.Git_Dir /= Resolved.Where.Common_Dir then
         Add
           (Into, "worktree", Report.Ok,
            To_String (Resolved.Where.Git_Dir) & " (shared: " &
            To_String (Resolved.Where.Common_Dir) & ")");
      end if;
      Add (Into, "remote", Report.Ok, To_String (Resolved.Remote));
      Add (Into, "namespace", Report.Ok, To_String (Resolved.Key));
   end Identity_Checks;

   ---------------------------------------------------------------------------
   --  Whether the checkout has a code index and it agrees about which
   --  repository and branch it describes.
   ---------------------------------------------------------------------------

   procedure Code_Index_Checks
     (Env      : Environment; Into : in out Checks;
      Resolved : Core.Identity.Resolved)
   is
      Found : constant Support.Maybe_Path :=
        Support.Work_Dir (Env, Prog, To_String (Resolved.Where.Repo_Root));
   begin
      if not Found.Found then
         return;
      end if;
      declare
         Work : constant String := To_String (Found.Value);
         Read : constant Adapters.Code_Index_Store.Read_Outcome :=
           Adapters.Code_Index_Store.Read (Work);
      begin
         if not Read.Index.Found then
            if Length (Read.Why) > 0 then
               Add
                 (Into, "graph", Report.Fail,
                  "unreadable code index (" & To_String (Read.Why) &
                  ") -- synapse index refresh rewrites it");
            else
               Add
                 (Into, "graph", Report.Warn,
                  "no code index yet -- synapse index refresh builds one");
            end if;
            return;
         end if;
         declare
            Index           : constant Core.Code_Index.Index :=
              Read.Index.Value;
            Recorded_Remote : constant String := To_String (Index.Remote);
            Recorded_Branch : constant String := To_String (Index.Branch);
         begin
            if Recorded_Remote = "" then
               Add
                 (Into, "graph", Report.Fail,
                  "the code index has no remote -- synapse index refresh " &
                  "records it");
            elsif Recorded_Remote /= To_String (Resolved.Remote) then
               Add
                 (Into, "graph", Report.Fail,
                  "remote mismatch: the code index says " & Recorded_Remote &
                  " -- run synapse index refresh if the remote changed");
            elsif Recorded_Branch /= To_String (Resolved.Branch) then
               Add
                 (Into, "graph", Report.Fail,
                  "branch mismatch: the code index says " & Recorded_Branch &
                  ", this is " & To_String (Resolved.Branch) &
                  " -- the directory was renamed by hand");
            else
               Add
                 (Into, "graph", Report.Ok,
                  Adapters.Code_Index_Store.Path (Work) & " (" &
                  Image.Image (Natural (Index.Clusters.Length)) &
                  " clusters)");
            end if;
         end;
      end;
   end Code_Index_Checks;

   ---------------------------------------------------------------------------
   --  The derived files: what `index refresh` and `callers` each need and
   --  say nothing about.
   ---------------------------------------------------------------------------

   function State_Of (Present : Boolean) return Report.Status is
     (if Present then Report.Ok else Report.Warn);

   procedure Work_Dir_Checks
     (Env      : Environment; Into : in out Checks;
      Resolved : Core.Identity.Resolved)
   is
      Found : constant Support.Maybe_Path :=
        Support.Work_Dir (Env, Prog, To_String (Resolved.Where.Repo_Root));
   begin
      if not Found.Found then
         return;
      end if;
      declare
         Work : constant String := To_String (Found.Value);
      begin
         Add (Into, "work dir", State_Of (Exists (Work)), Work);

         declare
            Cache : constant String := Work & "/_tags_cache.bin";
            Refs  : constant String := Work & "/_refs.tsv";
         begin
            Add
              (Into, "tags cache", State_Of (Exists (Cache)),
               (if Exists (Cache) then Cache
                else "absent -- synapse index refresh fills it"));
            Add
              (Into, "code cache", State_Of (Exists (Refs)),
               (if Exists (Refs) then Refs
                else "absent -- `callers` exits 1 until `build-refs` runs"));
         end;
      end;
   end Work_Dir_Checks;

   ---------------------------------------------------------------------------
   --  Grammar clone locks left behind. One nobody holds costs every later run
   --  its whole wait and then skips that extension, which shows only as
   --  tagging that stopped covering one language. A lock younger than the
   --  staleness window is the one that is not yet self-healing.
   ---------------------------------------------------------------------------

   procedure Grammar_Lock_Checks (Env : Environment; Into : in out Checks) is
      Named : constant Support.Maybe_Path          :=
        Adapters.Conf_Files.Resolve (Env.Vars.all, "SYNAPSE_GRAMMARS_DIR");
      Home  : constant Ports.Variables.Maybe_Value := Env.Vars.Get ("HOME");
   begin
      declare
         Repos                       : constant String            :=
           (if Named.Found then To_String (Named.Value) & "/repos"
            elsif Home.Found then
              To_String (Home.Value) & "/.cache/synapse/grammars/repos"
            else "");
         Search                      : Ada.Directories.Search_Type;
         Item                        : Ada.Directories.Directory_Entry_Type;
         Held, Abandoned             : Natural                    := 0;
         First_Held, First_Abandoned : Unbounded_String;
         Now : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      begin
         if Repos = "" or else not Exists (Repos) then
            return;
         end if;
         Ada.Directories.Start_Search
           (Search, Repos, "*.lock", [others => True]);
         while Ada.Directories.More_Entries (Search) loop
            Ada.Directories.Get_Next_Entry (Search, Item);
            declare
               Path : constant String :=
                 Repos & "/" & Ada.Directories.Simple_Name (Item);
            begin
               if Now - Ada.Directories.Modification_Time (Path) >
                 Adapters.Tree_Sitter.Preparation.Lock_Stale_After
               then
                  Abandoned := Abandoned + 1;
                  if Length (First_Abandoned) = 0 then
                     First_Abandoned := To_Unbounded_String (Path);
                  end if;
               else
                  Held := Held + 1;
                  if Length (First_Held) = 0 then
                     First_Held := To_Unbounded_String (Path);
                  end if;
               end if;
            exception
               when others =>
                  null;
            end;
         end loop;
         Ada.Directories.End_Search (Search);

         if Held = 0 and then Abandoned = 0 then
            return;
         end if;
         if Held > 0 then
            Add
              (Into, "grammar locks", Report.Warn,
               Image.Image (Held) & " held (" & To_String (First_Held) & ")" &
               (if Abandoned > 0 then ", plus abandoned ones" else "") &
               " -- another synapse is cloning, or one was killed just now; " &
               "delete it if nothing is running");
         else
            Add
              (Into, "grammar locks", Report.Ok,
               Image.Image (Abandoned) & " abandoned (" &
               To_String (First_Abandoned) &
               ") -- older than the staleness window, so the next run takes " &
               "it over");
         end if;
      end;
   exception
      when others =>
         null;
   end Grammar_Lock_Checks;

   ---------------------------------------------------------------------------
   --  The programs: synapse-pipeline and the harnesses.
   ---------------------------------------------------------------------------

   --  Text without the escape sequences a program colours it with.
   function Plain (Text : String) return String is
      Result : String (1 .. Text'Length);
      Last   : Natural := 0;
      I      : Natural := Text'First;
   begin
      while I <= Text'Last loop
         if Text (I) = ASCII.ESC and then I < Text'Last
           and then Text (I + 1) = '['
         then
            I := I + 2;
            while I <= Text'Last
              and then Text (I) not in 'A' .. 'Z' | 'a' .. 'z'
            loop
               I := I + 1;
            end loop;
         else
            Last := Last + 1;
            Result (Last) := Text (I);
         end if;
         I := I + 1;
      end loop;
      return Result (1 .. Last);
   end Plain;

   --  The version `Path --version` says: the first word of its first line
   --  that is a number, with a leading `v` taken off. The whole line when no
   --  word is. Empty when the program cannot be run, fails, or says nothing.
   function Version_Of (Env : Environment; Path : String) return String is
      Args : Lists.Vector;
   begin
      Args.Append (To_Unbounded_String ("--version"));
      declare
         Done  : constant Runner.Result :=
           Env.Runner.Run (Path, Args, Runner.Options'(others => <>));
         Text  : constant String        := Plain (To_String (Done.Output));
         Break : constant Natural       :=
           Ada.Strings.Fixed.Index (Text, "" & LF);
         Line  : constant String        :=
           Trimmed
             (if Break = 0 then Text else Text (Text'First .. Break - 1));
         First : Natural                := Line'First;
      begin
         if not Runner.Succeeded (Done) then
            return "";
         end if;
         for I in Line'First .. Line'Last + 1 loop
            if I > Line'Last or else Line (I) = ' ' then
               if I > First then
                  declare
                     Word  : constant String := Line (First .. I - 1);
                     Start : constant Positive :=
                       (if Word'Length > 1
                          and then Word (Word'First) in 'v' | 'V'
                        then Word'First + 1
                        else Word'First);
                  begin
                     if Word (Start) in '0' .. '9' then
                        return Word (Start .. Word'Last);
                     end if;
                  end;
               end if;
               First := I + 1;
            end if;
         end loop;
         return Line;
      end;
   exception
      when others =>
         return "";
   end Version_Of;

   --  Says that a file a harness reads is there and could not be read.
   procedure Complain_Unreadable (Env : Environment; Path : Unbounded_String)
   is
   begin
      if Length (Path) > 0 then
         Complain (Env, Prog & ": could not read " & To_String (Path) & LF);
      end if;
   end Complain_Unreadable;

   --  Whether Synapse is installed in a harness.
   function Synapse_Installed
     (Env : Environment; Harness : Harnesses.Harness_Kind) return Boolean
   is
      Home       : constant Ports.Variables.Maybe_Value :=
        Env.Vars.Get ("HOME");
      Installed  : Boolean;
      Unreadable : Unbounded_String;
   begin
      if not Home.Found then
         return False;
      end if;
      Synapse.Harness.Registry.Installer_For (Harness).Inspect
        (To_String (Home.Value), Installed, Unreadable);
      Complain_Unreadable (Env, Unreadable);
      return Installed;
   end Synapse_Installed;

   --  synapse-pipeline, which runs pipelines.
   procedure Pipeline_Check (Env : Environment; Into : in out Checks) is
      Path : constant String := Path_Programs.Locate (Env, "synapse-pipeline");
   begin
      if Path = "" then
         Add
           (Into, "pipeline", Report.Warn,
            "synapse-pipeline is not on PATH -- pipelines cannot run; " &
            "`npm install -g @imunitic/synapse-pipeline` installs it");
      else
         declare
            Version : constant String := Version_Of (Env, Path);
         begin
            Add
              (Into, "pipeline", Report.Ok,
               (if Version = "" then "installed" else Version), Path);
         end;
      end if;
   end Pipeline_Check;

   --  Which of the harnesses are installed, with their versions and whether
   --  Synapse is in them. A harness that is missing is only said so, unless
   --  none is there, which is a failure.
   procedure Harness_Checks (Env : Environment; Into : in out Checks) is
      Path      : array (Harnesses.Harness_Kind) of Unbounded_String;
      Version   : array (Harnesses.Harness_Kind) of Unbounded_String;
      Found_Any : Boolean := False;
      Wired_Any : Boolean := False;
      First     : Harnesses.Kind_Options.Option;
   begin
      for I in Harnesses.Harness_Kind loop
         Path (I) :=
           To_Unbounded_String
             (Path_Programs.Locate (Env, Harnesses.Program_Of (I)));
         if Length (Path (I)) > 0 then
            Found_Any := True;
            if not First.Found then
               First := Harnesses.Kind_Options.Of_Value (I);
            end if;
            Version (I) :=
              To_Unbounded_String (Version_Of (Env, To_String (Path (I))));
         end if;
      end loop;
      for I in Harnesses.Harness_Kind loop
         declare
            Name  : constant String := Harnesses.Program_Of (I);
            Shown : constant String :=
              (if Length (Version (I)) > 0 then To_String (Version (I))
               else "installed");
         begin
            if Length (Path (I)) = 0 then
               Add
                 (Into, Name,
                  (if Found_Any then Report.Ok else Report.Warn),
                  "not installed");
            elsif Synapse_Installed (Env, I) then
               Wired_Any := True;
               Add
                 (Into, Name, Report.Ok, Shown & ", Synapse installed",
                  To_String (Path (I)));
            else
               Add
                 (Into, Name, Report.Warn,
                  Shown & ", Synapse is not installed in it -- run " &
                  "`synapse configure " & Name & "`",
                  To_String (Path (I)));
            end if;
         end;
      end loop;
      if not Found_Any then
         Add
           (Into, "harness", Report.Fail,
            "none of claude, codex or opencode is installed -- Synapse " &
            "needs one, and nothing will work without it");
      elsif not Wired_Any then
         --  One harness without Synapse is only said on its own line; in none
         --  of them it does nothing.
         Add
           (Into, "hooks", Report.Fail,
            "Synapse is installed in none of the harnesses found -- run " &
            "`synapse configure " & Harnesses.Program_Of (First.Value)
            & "`");
      end if;
   end Harness_Checks;

   --  What each harness says of a hook setup that is half there.
   procedure Hook_Checks (Env : Environment; Into : in out Checks) is
      Home : constant Ports.Variables.Maybe_Value := Env.Vars.Get ("HOME");
   begin
      if not Home.Found then
         return;
      end if;
      for Harness in Harnesses.Harness_Kind loop
         declare
            Unreadable : Unbounded_String;
         begin
            Synapse.Harness.Registry.Installer_For (Harness).Check_Hooks
              (To_String (Home.Value), Into.Items, Unreadable);
            Complain_Unreadable (Env, Unreadable);
         end;
      end loop;
   end Hook_Checks;

   function Diagnose
     (Env     : Environment; Repo : String; As_Json : Boolean := False;
      Install : Boolean := False) return Exit_Code
   is
      Into                : Checks;
      Vault               : Unbounded_String;
      Have_Vault, Have_Id : Boolean;
      Resolved            : Core.Identity.Resolved;
   begin
      Dependencies (Env, Into);
      Pipeline_Check (Env, Into);
      Harness_Checks (Env, Into);
      Vault_Checks (Env, Into, Vault, Have_Vault);
      Have_Id := False;
      if not Install then
         Identity_Checks (Into, Repo, Resolved, Have_Id);
      end if;
      if Have_Id then
         Code_Index_Checks (Env, Into, Resolved);
         Work_Dir_Checks (Env, Into, Resolved);
      end if;
      Grammar_Lock_Checks (Env, Into);
      Hook_Checks (Env, Into);
      Say
        (Env,
         (if As_Json then Report.Json (Into.Items) & LF
          else Report.Report (Into.Items)));
      return Report.Exit_Code (Into.Items);
   end Diagnose;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Repo    : Unbounded_String := To_Unbounded_String (".");
      As_Json : Boolean          := False;
      Install : Boolean          := False;
      I       : Positive         := 1;
   begin
      while I <= Natural (Args.Length) loop
         declare
            Arg   : constant String := To_String (Args (I));
            Value : Unbounded_String;
            Found : Boolean;
         begin
            if Cli_Args.Is_Help (Arg) then
               Complain (Env, Usage_Text);
               return 0;
            elsif Arg = "--repo" then
               Cli_Args.Take_Value (Args, I, Value, Found);
               if not Found then
                  return Usage_Error (Env, Usage_Text);
               end if;
               Repo := Value;
            elsif Arg = "--install" then
               Install := True;
            elsif Arg = "--format" then
               Cli_Args.Take_Value (Args, I, Value, Found);
               if not Found or else To_String (Value) not in "text" | "json"
               then
                  return Usage_Error (Env, Usage_Text);
               end if;
               As_Json := To_String (Value) = "json";
            else
               return Usage_Error (Env, Usage_Text);
            end if;
         end;
         I := I + 1;
      end loop;
      return Diagnose (Env, To_String (Repo), As_Json, Install);
   end Run;

end Synapse.Commands.Doctor;
