with Ada.Strings.Unbounded;

with Synapse.Adapters.Brain_Settings;
with Synapse.Adapters.Projects;
with Synapse.Adapters.Work_Dirs;
with Synapse.Brain.Entries;
with Synapse.Brain.Store;

package body Synapse.Commands.Brain_Notice is

   use Ada.Strings.Unbounded;

   package Entries renames Synapse.Brain.Entries;

   procedure Note_Changed
     (Env : Environment; Path : String; Renamed_To : String := "")
   is
      Items   : Entries.Entry_Vectors.Vector;
      Ignored : Boolean;
   begin
      if Synapse.Adapters.Brain_Settings.Load (Env.Vars.all).Enabled then
         Items.Append
           (Entries.Item'
              (Kind    => Entries.Note_Changed,
               At_Time => To_Unbounded_String (Env.Clock.Timestamp),
               Topic   =>
                 To_Unbounded_String
                   (Synapse.Adapters.Projects.Project_At (Env.Vars.all, ".")),
               Target  => To_Unbounded_String (Path),
               Other   => To_Unbounded_String (Renamed_To),
               others  => <>));
         Ignored :=
           Synapse.Brain.Store.Add
             (Synapse.Adapters.Work_Dirs.Root (Env.Vars.all), Items);
      end if;
   exception
      when others =>
         null;
   end Note_Changed;

end Synapse.Commands.Brain_Notice;
