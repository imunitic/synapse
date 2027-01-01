with Ada.Directories;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Code_Index_Store;
with Synapse.Adapters.Git_Identity;
with Synapse.Adapters.System_Spawner;
with Synapse.Brain.Store;
with Synapse.Core.Identity;
with Synapse.Hooks.Brain_Support;
with Synapse.Hooks.Common;

package body Synapse.Hooks.Prompt_Context is

   use Ada.Strings.Unbounded;

   package Store renames Synapse.Adapters.Code_Index_Store;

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
            --  The stamp is a few bytes; the index itself is never read.
            --  A missing stamp, or one an older version wrote, is one the
            --  refresh rewrites, with the checkout's root.
            --  The index names its branch as HEAD does (`feature/x`), the
            --  namespace as a directory (`feature-x`).
            if not Stamp.Found then
               return True;
            end if;
            return
              Core.Identity.Sanitize_Branch (To_String (Stamp.Branch))
                /= To_String (Ns.Branch)
              or else (Head'Length > 0
                       and then To_String (Stamp.Head) /= Head);
         end;
      end;
   exception
      when others =>
         return False;
   end Needs_Refresh;

   procedure Tell_What_Fits
     (Env     : Environment;
      Payload : in out Common.Payload;
      Harness : Synapse.Brain.Agents.Harness_Kind)
   is
      Prompt : constant Unbounded_String := Common.Event (Payload).Prompt;
      Found  : constant Brain_Support.Maybe_Session :=
        Brain_Support.Session_Of (Env, Common.Event (Payload), Harness);
   begin
      if not Found.Found then
         return;
      end if;
      declare
         Known : constant Synapse.Brain.Store.Opened :=
           Brain_Support.Open (Found.Value);
      begin
         if Length (Prompt) > 0 then
            Common.Emit_Context
              (Env,
               Payload,
               "UserPromptSubmit",
               Brain_Support.Look_Up
                 (Env,
                  Found.Value,
                  Known,
                  To_String (Prompt),
                  Synapse.Brain.Neither));
         end if;
         Brain_Support.Nap_If_Due (Env, Found.Value, Known);
      end;
   end Tell_What_Fits;

   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind) is
   begin
      if Env.Vars.Get ("SYNAPSE_DISABLE_PROMPT_INJECTION").Found then
         return;
      end if;
      declare
         Payload : Common.Payload            := Common.Read (Env, Harness);
         Cwd     : constant Unbounded_String :=
           Common.Event (Payload).Directory;
      begin
         if Needs_Refresh
             (Env, (if Length (Cwd) > 0 then To_String (Cwd) else "."))
         then
            declare
               Started : Boolean;
            begin
               Adapters.System_Spawner.Spawn_Detached
                 (Common.Synapse_Program (Env), "index", "refresh", Started);
            end;
         end if;
         Tell_What_Fits (Env, Payload, Harness);
      end;
   exception
      when others =>
         null;
   end Run;

end Synapse.Hooks.Prompt_Context;
