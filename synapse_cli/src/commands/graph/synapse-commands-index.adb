with Ada.Strings.Unbounded;

with Synapse.Adapters.Code_Index_Store;
with Synapse.Commands.Cli_Args;
with Synapse.Commands.Graph_Support;
with Synapse.Commands.Index_Refresh;
with Synapse.Core.Code_Index;

package body Synapse.Commands.Index is

   use Ada.Strings.Unbounded;

   package Support renames Synapse.Commands.Graph_Support;
   package Code_Index_Store renames Synapse.Adapters.Code_Index_Store;

   Prog : constant String    := "synapse-index";
   LF   : constant Character := Character'Val (10);
   HT   : constant Character := ASCII.HT;

   Usage_Text : constant String :=
     "usage: synapse index refresh" & LF &
     "       synapse index lookup <path> [--namespace <repo>@<branch>]" &
     LF &
     "       synapse index map [--namespace <repo>@<branch>]" & LF &
     "       synapse index show <cluster> [--namespace <repo>@<branch>]" &
     LF & LF &
     "  refresh      brings this checkout's code index up to date" & LF &
     "  lookup       the key and name of the cluster holding a path" & LF &
     "  map          the cluster map" & LF &
     "  show         what a cluster holds: its words, entry symbols, the" &
     LF &
     "               clusters it uses, what to read first and its files;" &
     LF &
     "               <cluster> is its key, a file in it, or its name or" &
     LF &
     "               folder when only one cluster has it" & LF &
     "  --namespace  read forms only -- another checkout's already-built " &
     "index," & LF &
     "               not the cwd's; read-only, no checkout of it needs to " &
     "exist" & LF;

   function Usage (Env : Environment) return Exit_Code is
   begin
      Complain (Env, Usage_Text);
      Cli_Args.Print_Map_For (Env, "index");
      return 2;
   end Usage;

   function No_Work_Dir (Env : Environment) return Exit_Code is
   begin
      Complain (Env, Prog & ": no work directory" & LF);
      return 1;
   end No_Work_Dir;

   No_Index_Text : constant String :=
     "No code index yet; synapse index refresh builds one." & LF;

   --  The code index of the work directory, or none after saying why.
   procedure Read_Index
     (Env  :     Environment; Work : String;
      Read : out Code_Index_Store.Read_Outcome)
   is
   begin
      Read := Code_Index_Store.Read (Work);
      if not Read.Index.Found then
         if Length (Read.Why) > 0 then
            Complain
              (Env,
               Prog & ": unreadable code index (" & To_String (Read.Why) &
               "): " & Code_Index_Store.Path (Work) & LF);
         else
            Complain (Env, No_Index_Text);
         end if;
      end if;
   end Read_Index;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Positional, Namespace         : Unbounded_String;
      Has_Positional, Has_Namespace : Boolean  := False;
      I                             : Positive := 2;
   begin
      if Args.Is_Empty then
         return Usage (Env);
      end if;
      declare
         Form : constant String := To_String (Args (1));
      begin
         --  Before anything resolves: help must work outside a repository.
         if Cli_Args.Is_Help (Form) then
            Complain (Env, Usage_Text);
            Cli_Args.Print_Map_For (Env, "index");
            return 0;
         end if;
         if Form not in "refresh" | "lookup" | "map" | "show" then
            return Usage (Env);
         end if;
         while I <= Natural (Args.Length) loop
            declare
               Arg : constant String := To_String (Args (I));
            begin
               if Arg = "--namespace" and then Form /= "refresh" then
                  if I = Natural (Args.Length) then
                     return Usage (Env);
                  end if;
                  I             := I + 1;
                  Namespace     := Args (I);
                  Has_Namespace := True;
               elsif Cli_Args.Is_Flag (Arg) then
                  return Usage (Env);
               elsif Form in "lookup" | "show" and then not Has_Positional then
                  Positional     := Args (I);
                  Has_Positional := True;
               else
                  return Usage (Env);
               end if;
            end;
            I := I + 1;
         end loop;

         if Form = "refresh" then
            return Index_Refresh.Refresh (Env);
         end if;
         if Form in "lookup" | "show" and then not Has_Positional then
            return Usage (Env);
         end if;

         declare
            Work : constant Support.Maybe_Path :=
              (if Has_Namespace then
                 Support.Work_Dir_For_Namespace
                   (Env, To_String (Namespace), Prog)
               else Support.Work_Dir (Env, Prog));
            Read : Code_Index_Store.Read_Outcome;
         begin
            if not Work.Found then
               return No_Work_Dir (Env);
            end if;
            Read_Index (Env, To_String (Work.Value), Read);
            if not Read.Index.Found then
               return 1;
            end if;
            if Form = "map" then
               Say (Env, Core.Code_Index.Render_Map (Read.Index.Value) & LF);
               return 0;
            end if;
            if Form = "show" then
               declare
                  Index : constant Core.Code_Index.Index := Read.Index.Value;
                  At_C  : constant Natural :=
                    Core.Code_Index.Find (Index, To_String (Positional));
               begin
                  if At_C = 0 then
                     Complain
                       (Env,
                        Prog & ": no single cluster is " &
                        To_String (Positional) &
                        "; synapse index map lists them" & LF);
                     return 1;
                  end if;
                  Say (Env, Core.Code_Index.Show (Index.Clusters (At_C)));
                  return 0;
               end;
            end if;
            declare
               Index : constant Core.Code_Index.Index := Read.Index.Value;
               At_C  : constant Natural :=
                 Core.Code_Index.Cluster_Of (Index, To_String (Positional));
            begin
               if At_C = 0 then
                  return 1;
               end if;
               declare
                  C    : constant Core.Code_Index.Cluster :=
                    Index.Clusters (At_C);
                  Name : constant String                  :=
                    (if Length (C.Name) > 0 then To_String (C.Name)
                     else Core.Code_Index.Folder_Name (To_String (C.Key)));
               begin
                  Say (Env, To_String (C.Key) & HT & Name & LF);
                  return 0;
               end;
            end;
         end;
      end;
   end Run;

end Synapse.Commands.Index;
