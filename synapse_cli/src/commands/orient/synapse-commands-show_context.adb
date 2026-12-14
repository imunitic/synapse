with Ada.Strings.Unbounded;

with Synapse.Adapters.Code_Index_Store;
with Synapse.Commands.Cli_Args;
with Synapse.Commands.Graph_Support;
with Synapse.Core.Command_Map;

package body Synapse.Commands.Show_Context is

   use Ada.Strings.Unbounded;

   package Store renames Synapse.Adapters.Code_Index_Store;

   LF : constant Character := Character'Val (10);

   Prog : constant String := "synapse-context";

   Usage_Text : constant String :=
     "usage: synapse context" & LF & LF &
     "  Prints this checkout's code index map and the question-to-command " &
     "map" & LF & "  the SessionStart hook injects." & LF;

   No_Index_Text : constant String :=
     "No code index yet; synapse index refresh builds one." & LF;

   function Text (Index : Core.Code_Index.Index) return String is
     (Core.Code_Index.Render_Map (Index, Core.Code_Index.Injected_Map_Limit)
      & LF & Core.Command_Map.Render);

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
   begin
      if not Args.Is_Empty then
         Complain (Env, Usage_Text);
         return (if Cli_Args.Is_Help (To_String (Args (1))) then 0 else 2);
      end if;
      declare
         Work : constant Graph_Support.Maybe_Path :=
           Graph_Support.Work_Dir (Env, Prog);
      begin
         if not Work.Found then
            return 1;
         end if;
         declare
            Read : constant Store.Read_Outcome :=
              Store.Read (To_String (Work.Value));
         begin
            if not Read.Index.Found then
               if Length (Read.Why) > 0 then
                  Complain
                    (Env,
                     Prog & ": unreadable code index (" & To_String (Read.Why)
                     & "): " & Store.Path (To_String (Work.Value)) & LF);
               else
                  Complain (Env, No_Index_Text);
               end if;
               return 1;
            end if;
            Say (Env, Text (Read.Index.Value));
            return 0;
         end;
      end;
   end Run;

end Synapse.Commands.Show_Context;
