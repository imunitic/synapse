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
     "       synapse index map [--clusters] [--json]" &
     " [--namespace <repo>@<branch>]" & LF &
     "       synapse index show <area|cluster> [--cluster] [--json]" &
     " [--namespace <repo>@<branch>]" & LF & LF &
     "  refresh      brings this checkout's code index up to date" & LF &
     "  lookup       the key and name of the cluster holding a path, then" &
     LF &
     "               the key and name of each area holding it, from the" &
     LF &
     "               top level down, tab-separated" & LF &
     "  map          the area map: one line per top-level area, at most 30" &
     LF &
     "  show         what an area holds: its line, then one line per" & LF &
     "               sub-area, or per cluster when it has none; or what a" &
     LF &
     "               cluster holds: its words, entry" &
     LF &
     "               symbols, the clusters it uses, what to read first" & LF &
     "               and its files. A cluster is its key, a file in it," &
     LF &
     "               or its name or folder when only one cluster has it;" &
     LF &
     "               an area is its key, or its name or folder when only" &
     LF &
     "               one area has it. An area wins over a cluster" & LF &
     "  --clusters   map only -- the cluster map instead of the area map" &
     LF &
     "  --cluster    show only -- the cluster, even when an area has the" &
     " name" & LF &
     "  --json       map and show only -- the same as compact JSON" & LF &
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

   --  `<key>TAB<name>` of an area, the name from its folder when it has
   --  none, as the area map names it.
   function Area_Columns
     (Index : Core.Code_Index.Index; A : Core.Code_Index.Area) return String
   is (To_String (A.Key) & HT &
       (if Length (A.Name) > 0 then To_String (A.Name)
        else Core.Code_Index.Folder_Name
            (To_String (A.Folder), Index.Boilerplate)));

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Positional, Namespace         : Unbounded_String;
      Has_Positional, Has_Namespace : Boolean  := False;
      Clusters, Cluster_Only, As_JSON : Boolean := False;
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
               elsif Arg = "--clusters" and then Form = "map" then
                  Clusters := True;
               elsif Arg = "--cluster" and then Form = "show" then
                  Cluster_Only := True;
               elsif Arg = "--json" and then Form in "map" | "show" then
                  As_JSON := True;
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
               declare
                  Index : constant Core.Code_Index.Index := Read.Index.Value;
               begin
                  if As_JSON then
                     Say
                       (Env,
                        (if Clusters then
                           Core.Code_Index.Cluster_Map_JSON (Index)
                         else Core.Code_Index.Map_JSON (Index)) & LF);
                  elsif Clusters then
                     Say (Env, Core.Code_Index.Render_Map (Index) & LF);
                  else
                     Say (Env, Core.Code_Index.Render_Area_Map (Index) & LF);
                  end if;
                  return 0;
               end;
            end if;
            if Form = "show" then
               declare
                  Index : constant Core.Code_Index.Index := Read.Index.Value;
                  Name  : constant String := To_String (Positional);
                  --  An area wins over a cluster of the same name: it is the
                  --  way down, and the cluster is one of its parts.
                  At_A  : constant Natural :=
                    (if Cluster_Only then 0
                     else Core.Code_Index.Find_Area (Index, Name));
                  At_C  : constant Natural :=
                    (if At_A > 0 then 0
                     else Core.Code_Index.Find (Index, Name));
               begin
                  if At_C > 0 then
                     Say
                       (Env,
                        (if As_JSON then
                           Core.Code_Index.Show_JSON
                             (Index, Index.Clusters (At_C)) & LF
                         else Core.Code_Index.Show (Index.Clusters (At_C))));
                  elsif At_A > 0 then
                     Say
                       (Env,
                        (if As_JSON then
                           Core.Code_Index.Show_Area_JSON
                             (Index, Index.Areas (At_A)) & LF
                         else Core.Code_Index.Show_Area
                             (Index, Index.Areas (At_A))));
                  else
                     Complain
                       (Env,
                        Prog & ": no single " &
                        (if Cluster_Only then "" else "area or ") &
                        "cluster is " &
                        Name & "; synapse index map lists them" & LF);
                     return 1;
                  end if;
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
                  Chain : constant Core.Code_Index.Position_Lists.Vector :=
                    Core.Code_Index.Area_Chain (Index, To_String (C.Key));
                  Line  : Unbounded_String :=
                    To_Unbounded_String (To_String (C.Key) & HT & Name);
               begin
                  if Chain.Is_Empty then
                     Append (Line, HT & "" & HT);
                  end if;
                  for At_A of Chain loop
                     Append
                       (Line, HT & Area_Columns (Index, Index.Areas (At_A)));
                  end loop;
                  Say (Env, To_String (Line) & LF);
                  return 0;
               end;
            end;
         end;
      end;
   end Run;

end Synapse.Commands.Index;
