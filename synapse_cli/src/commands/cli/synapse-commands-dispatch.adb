with Ada.Strings.Unbounded;

with Synapse_Config;

with Synapse.Commands.Brief;
with Synapse.Commands.Comments_Check;
with Synapse.Commands.Comments_Sweep;
with Synapse.Commands.Config;
with Synapse.Commands.Configure;
with Synapse.Commands.Doctor;
with Synapse.Commands.Projects;
with Synapse.Commands.Push_Nodes;
with Synapse.Commands.Query;
with Synapse.Commands.Status;
with Synapse.Commands.Work_Dir;
with Synapse.Commands.Write_Node;
with Synapse.Commands.Graph_Clean;
with Synapse.Commands.Graph_Wipe;
with Synapse.Commands.Cli_Args;
with Synapse.Commands.Build_Lists;
with Synapse.Commands.Declared;
with Synapse.Commands.Enumerate;
with Synapse.Commands.Frontmatter;
with Synapse.Commands.Gate;
with Synapse.Commands.Index;
with Synapse.Commands.Link_Graph;
with Synapse.Commands.Project_Index;
with Synapse.Commands.Rank;
with Synapse.Commands.Refs;
with Synapse.Commands.Tags;
with Synapse.Commands.Tags_Cache;
with Synapse.Commands.Vault_Check;
with Synapse.Commands.Vault_Links;
with Synapse.Commands.Vault_Read;
with Synapse.Commands.Vault_Search;
with Synapse.Commands.Vault_Write;
with Synapse.Commands.Vocab;
with Synapse.Commands.Namespace;
with Synapse.Commands.Now;
with Synapse.Commands.Show_Context;
with Synapse.Commands.Usage;

package body Synapse.Commands.Dispatch is

   use Ada.Strings.Unbounded;

   type Name_Access is access constant String;

   type Entry_Type is record
      Name : Name_Access;
      Run  : Run_Access;
   end record;

   Namespace_Name           : aliased constant String := "namespace";
   Now_Name                 : aliased constant String := "now";
   Context_Name             : aliased constant String := "context";
   Vault_Read_Name          : aliased constant String := "vault-read";
   Vault_List_Name          : aliased constant String := "vault-list";
   Vault_Check_Name         : aliased constant String := "vault-check";
   Vault_Search_Name        : aliased constant String := "vault-search";
   Vault_Search_Text_Name   : aliased constant String := "vault-search-text";
   Vault_Doc_Map_Name       : aliased constant String := "vault-doc-map";
   Vault_Backlinks_Name     : aliased constant String := "vault-backlinks";
   Vault_Links_Name         : aliased constant String := "vault-links";
   Vault_Unresolved_Name    : aliased constant String := "vault-unresolved";
   Vault_Orphans_Name       : aliased constant String := "vault-orphans";
   Vault_Deadends_Name      : aliased constant String := "vault-deadends";
   Vault_Ambiguous_Name     : aliased constant String := "vault-ambiguous";
   Vault_Write_Name         : aliased constant String := "vault-write";
   Vault_Patch_Name         : aliased constant String := "vault-patch";
   Vault_Edit_Name          : aliased constant String := "vault-edit";
   Vault_Rename_Name        : aliased constant String := "vault-rename";
   Vault_Delete_Name        : aliased constant String := "vault-delete";
   Vault_Git_Pusher_Name    : aliased constant String := "vault-git-pusher";
   Enumerate_Name           : aliased constant String := "enumerate";
   Build_Lists_Name         : aliased constant String := "build-lists";
   Index_Name               : aliased constant String := "index";
   Build_Index_Name         : aliased constant String := "build-index";
   Tags_Name                : aliased constant String := "tags";
   Tags_Cache_Name          : aliased constant String := "tags-cache";
   Build_Refs_Name          : aliased constant String := "build-refs";
   Callers_Name             : aliased constant String := "callers";
   Build_Deps_Name          : aliased constant String := "build-deps";
   Build_Namespaces_Name    : aliased constant String := "build-namespaces";
   Build_Project_Index_Name : aliased constant String := "build-project-index";
   Vocab_Name : aliased constant String := "vocab";
   Rank_Name : aliased constant String := "rank";
   Gate_Name : aliased constant String := "gate";
   Link_Graph_Name : aliased constant String := "link-graph";
   Brief_Name : aliased constant String := "brief";
   Comments_Check_Name : aliased constant String := "comments-check";
   Comments_Sweep_Name : aliased constant String := "comments-sweep";
   Doctor_Name : aliased constant String := "doctor";
   Write_Node_Name : aliased constant String := "write-node";
   Push_Nodes_Name : aliased constant String := "push-nodes";
   Query_Name : aliased constant String := "query";
   Graph_Clean_Name : aliased constant String := "graph-clean";
   Graph_Wipe_Name : aliased constant String := "graph-wipe";
   Frontmatter_Name         : aliased constant String := "frontmatter";
   Config_Name              : aliased constant String := "config";
   Configure_Name           : aliased constant String := "configure";
   Status_Name              : aliased constant String := "status";
   Work_Dir_Name            : aliased constant String := "work-dir";
   Projects_Name            : aliased constant String := "projects";

   Table : constant array (Positive range <>) of Entry_Type :=
     [(Namespace_Name'Access, Namespace.Run'Access),
     (Now_Name'Access, Now.Run'Access),
     (Context_Name'Access, Show_Context.Run'Access),
     (Vault_Read_Name'Access, Vault_Read.Run_Read'Access),
     (Vault_List_Name'Access, Vault_Read.Run_List'Access),
     (Vault_Check_Name'Access, Vault_Check.Run'Access),
     (Vault_Search_Name'Access, Vault_Search.Run_Search'Access),
     (Vault_Search_Text_Name'Access, Vault_Search.Run_Search_Text'Access),
     (Vault_Doc_Map_Name'Access, Vault_Read.Run_Doc_Map'Access),
     (Vault_Backlinks_Name'Access, Vault_Links.Run_Backlinks'Access),
     (Vault_Links_Name'Access, Vault_Links.Run_Links'Access),
     (Vault_Unresolved_Name'Access, Vault_Links.Run_Unresolved'Access),
     (Vault_Orphans_Name'Access, Vault_Links.Run_Orphans'Access),
     (Vault_Deadends_Name'Access, Vault_Links.Run_Deadends'Access),
     (Vault_Ambiguous_Name'Access, Vault_Links.Run_Ambiguous'Access),
     (Frontmatter_Name'Access, Frontmatter.Run'Access),
     (Config_Name'Access, Config.Run'Access),
     (Configure_Name'Access, Configure.Run'Access),
     (Status_Name'Access, Status.Run'Access),
     (Work_Dir_Name'Access, Work_Dir.Run'Access),
     (Projects_Name'Access, Projects.Run'Access),
     (Vault_Write_Name'Access, Vault_Write.Run_Write'Access),
     (Vault_Patch_Name'Access, Vault_Write.Run_Patch'Access),
     (Vault_Edit_Name'Access, Vault_Write.Run_Edit'Access),
     (Vault_Rename_Name'Access, Vault_Write.Run_Rename'Access),
     (Vault_Delete_Name'Access, Vault_Write.Run_Delete'Access),
     (Vault_Git_Pusher_Name'Access, Vault_Write.Run_Git_Pusher'Access),
     (Enumerate_Name'Access, Enumerate.Run'Access),
     (Build_Lists_Name'Access, Build_Lists.Run'Access),
     (Index_Name'Access, Index.Run'Access),
     (Tags_Name'Access, Tags.Run'Access),
     (Tags_Cache_Name'Access, Tags_Cache.Run'Access),
     (Build_Refs_Name'Access, Refs.Run_Build'Access),
     (Callers_Name'Access, Refs.Run_Callers'Access),
     (Build_Deps_Name'Access, Declared.Run_Deps'Access),
     (Build_Namespaces_Name'Access, Declared.Run_Namespaces'Access),
     (Build_Project_Index_Name'Access, Project_Index.Run'Access),
     (Vocab_Name'Access, Vocab.Run'Access),
     (Rank_Name'Access, Rank.Run'Access),
     (Gate_Name'Access, Gate.Run'Access),
     (Link_Graph_Name'Access, Link_Graph.Run'Access),
     (Brief_Name'Access, Brief.Run'Access),
     (Comments_Check_Name'Access, Comments_Check.Run'Access),
     (Comments_Sweep_Name'Access, Comments_Sweep.Run'Access),
     (Doctor_Name'Access, Doctor.Run'Access),
     (Write_Node_Name'Access, Write_Node.Run'Access),
     (Push_Nodes_Name'Access, Push_Nodes.Run'Access),
     (Query_Name'Access, Query.Run'Access),
     (Graph_Clean_Name'Access, Graph_Clean.Run'Access),
     (Graph_Wipe_Name'Access, Graph_Wipe.Run'Access),
     (Build_Index_Name'Access, Index.Run_Build_Index'Access)];

   function Find (Name : String) return Run_Access is
   begin
      for Item of Table loop
         if Item.Name.all = Name then
            return Item.Run;
         end if;
      end loop;
      return null;
   end Find;

   function Count return Natural is (Table'Length);

   function Name_Of (Index : Positive) return String is
     (Table (Table'First + Index - 1).Name.all);

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
   begin
      if Args.Is_Empty then
         Complain (Env, Usage.Text);
         return 2;
      end if;
      declare
         Sub  : constant String := To_String (Args (1));
         Rest : Lists.Vector    := Args;
      begin
         if Cli_Args.Is_Help (Sub) then
            Complain (Env, Usage.Text);
            return 0;
         elsif Sub = "--version" then
            Say (Env, "synapse " & Synapse_Config.Crate_Version & ASCII.LF);
            return 0;
         end if;
         declare
            Command : constant Run_Access := Find (Sub);
         begin
            if Command = null then
               Complain
                 (Env,
                  "synapse: unknown subcommand '" & Sub & "'" & ASCII.LF &
                  Usage.Text);
               return 2;
            end if;
            Rest.Delete_First;
            return Command (Env, Rest);
         end;
      end;
   end Run;

end Synapse.Commands.Dispatch;
