with Ada.Directories;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Code_Index_Store;
with Synapse.Adapters.Git_Identity;
with Synapse.Adapters.System_Spawner;
with Synapse.Core.Identity;
with Synapse.Hooks.Common;

package body Synapse.Hooks.Prompt_Context is

   use Ada.Strings.Unbounded;

   package Store renames Synapse.Adapters.Code_Index_Store;

   --  The `synapse` beside this program, else the one on `PATH`.
   function Synapse_Program (Env : Environment) return String is
      Argv0 : constant String := To_String (Env.Argv0);
   begin
      for I in reverse Argv0'Range loop
         if Argv0 (I) = '/' then
            declare
               Beside : constant String :=
                 (if I = Argv0'First then "" else Argv0 (Argv0'First .. I - 1))
                 & "/synapse";
            begin
               if Ada.Directories.Exists (Beside) then
                  return Beside;
               end if;
            end;
            exit;
         end if;
      end loop;
      return "synapse";
   end Synapse_Program;

   function Needs_Refresh (Env : Environment; Cwd : String) return Boolean is
      Found : constant Common.Maybe_Namespace :=
        Common.Resolve_Namespace (Env, Cwd);
   begin
      if not Found.Found then
         return False;
      end if;
      declare
         Ns   : constant Common.Namespace  := Found.Value;
         Work : constant Common.Maybe_Text :=
           Common.Work_Dir (Env, To_String (Ns.Key));
      begin
         if not Work.Found then
            return False;
         end if;
         if not Ada.Directories.Exists (Store.Path (To_String (Work.Value)))
         then
            return True;
         end if;
         declare
            Head  : constant String :=
              Adapters.Git_Identity.Head_Commit (To_String (Ns.Repo_Root));
            Stamp : constant Store.Stamp :=
              Store.Read_Stamp (To_String (Work.Value));
         begin
            --  The stamp is a few bytes; the index itself is read only when
            --  an older version wrote it without one.
            --  The index names its branch as HEAD does (`feature/x`), the
            --  namespace as a directory (`feature-x`).
            if Stamp.Found then
               return
                 Core.Identity.Sanitize_Branch (To_String (Stamp.Branch))
                   /= To_String (Ns.Branch)
                 or else (Head'Length > 0
                          and then To_String (Stamp.Head) /= Head);
            end if;
            declare
               Read : constant Store.Read_Outcome :=
                 Store.Read (To_String (Work.Value));
            begin
               --  An index that cannot be read is one the refresh rewrites.
               if not Read.Index.Found then
                  return True;
               end if;
               return
                 Core.Identity.Sanitize_Branch
                   (To_String (Read.Index.Value.Branch))
                   /= To_String (Ns.Branch)
                 or else (Head'Length > 0
                          and then To_String (Read.Index.Value.Head) /= Head);
            end;
         end;
      end;
   exception
      when others =>
         return False;
   end Needs_Refresh;

   procedure Run (Env : Environment) is
   begin
      if Env.Vars.Get ("SYNAPSE_DISABLE_PROMPT_INJECTION").Found then
         return;
      end if;
      declare
         Payload : constant Common.Payload    := Common.Read (Env);
         Cwd     : constant Common.Maybe_Text := Common.Str (Payload, "cwd");
      begin
         if Needs_Refresh
             (Env, (if Cwd.Found then To_String (Cwd.Value) else "."))
         then
            declare
               Started : Boolean;
            begin
               Adapters.System_Spawner.Spawn_Detached
                 (Synapse_Program (Env), "index", "refresh", Started);
            end;
         end if;
      end;
   exception
      when others =>
         null;
   end Run;

end Synapse.Hooks.Prompt_Context;
