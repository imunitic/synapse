package body Synapse.Pipeline.Activity_Readers is

   function Tool_Action
     (Name, Command, Path : String; Runs, Edits, Reads : Boolean)
      return String is
   begin
      if Runs and then Command /= "" then
         return "running " & Command;
      elsif Edits and then Path /= "" then
         return "editing " & Path;
      elsif Reads and then Path /= "" then
         return "reading " & Path;
      end if;
      return Name;
   end Tool_Action;

end Synapse.Pipeline.Activity_Readers;
