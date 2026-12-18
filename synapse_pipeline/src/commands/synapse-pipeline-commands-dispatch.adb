with Ada.Strings.Unbounded;

with Synapse_Config;

with Synapse.Pipeline.Commands.Answer;
with Synapse.Pipeline.Commands.Attach;
with Synapse.Pipeline.Commands.Changes;
with Synapse.Pipeline.Commands.Check;
with Synapse.Pipeline.Commands.Cleanup;
with Synapse.Pipeline.Commands.Configure;
with Synapse.Pipeline.Commands.Definitions;
with Synapse.Pipeline.Commands.Export;
with Synapse.Pipeline.Commands.Import;
with Synapse.Pipeline.Commands.Info;
with Synapse.Pipeline.Commands.List;
with Synapse.Pipeline.Commands.Name;
with Synapse.Pipeline.Commands.Next;
with Synapse.Pipeline.Commands.Pause;
with Synapse.Pipeline.Commands.Result;
with Synapse.Pipeline.Commands.Resume;
with Synapse.Pipeline.Commands.Run;
with Synapse.Pipeline.Commands.Show;
with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Commands.Wait;

package body Synapse.Pipeline.Commands.Dispatch is

   use Ada.Strings.Unbounded;

   function Help_For (Name : String) return String is
     (if Name = "check" then Usage.Check_Help
      elsif Name = "show" then Usage.Show_Help
      elsif Name = "next" then Usage.Next_Help
      elsif Name = "result" then Usage.Result_Help
      elsif Name = "list" then Usage.List_Help
      elsif Name = "info" then Usage.Info_Help
      elsif Name = "name" then Usage.Name_Help
      elsif Name = "answer" then Usage.Answer_Help
      elsif Name = "attach" then Usage.Attach_Help
      elsif Name = "pause" then Usage.Pause_Help
      elsif Name = "resume" then Usage.Resume_Help
      elsif Name = "wait" then Usage.Wait_Help
      elsif Name = "changes" then Usage.Changes_Help
      elsif Name = "cleanup" then Usage.Cleanup_Help
      elsif Name = "configure" then Usage.Configure_Help
      elsif Name = "definitions" then Usage.Definitions_Help
      elsif Name = "export" then Usage.Export_Help
      elsif Name = "import" then Usage.Import_Help
      else Usage.Run_Help);

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
   begin
      if Args.Is_Empty then
         return Usage_Error (Env, Usage.Text);
      end if;
      declare
         Name : constant String := To_String (Args.First_Element);
      begin
         if Name in "check" | "show" | "next" | "result" | "list" | "info"
           | "run" | "cleanup" | "configure" | "definitions" | "changes"
           | "name" | "answer" | "attach" | "pause" | "resume" | "wait"
           | "export" | "import"
         then
            declare
               Rest : Lists.Vector := Args;
            begin
               Rest.Delete_First;
               if not Rest.Is_Empty
                 and then To_String (Rest.First_Element) in "--help" | "-h"
               then
                  Say (Env, Help_For (Name));
                  return 0;
               end if;
               return (if Name = "check" then Check.Run (Env, Rest)
                       elsif Name = "show"
                       then Synapse.Pipeline.Commands.Show.Run (Env, Rest)
                       elsif Name = "next"
                       then Synapse.Pipeline.Commands.Next.Run (Env, Rest)
                       elsif Name = "result"
                       then Synapse.Pipeline.Commands.Result.Run (Env, Rest)
                       elsif Name = "list"
                       then Synapse.Pipeline.Commands.List.Run (Env, Rest)
                       elsif Name = "info"
                       then Synapse.Pipeline.Commands.Info.Run (Env, Rest)
                       elsif Name = "name"
                       then Synapse.Pipeline.Commands.Name.Run (Env, Rest)
                       elsif Name = "answer"
                       then Synapse.Pipeline.Commands.Answer.Run (Env, Rest)
                       elsif Name = "attach"
                       then Synapse.Pipeline.Commands.Attach.Run (Env, Rest)
                       elsif Name = "pause"
                       then Synapse.Pipeline.Commands.Pause.Run (Env, Rest)
                       elsif Name = "resume"
                       then Synapse.Pipeline.Commands.Resume.Run (Env, Rest)
                       elsif Name = "wait"
                       then Synapse.Pipeline.Commands.Wait.Run (Env, Rest)
                       elsif Name = "changes"
                       then Synapse.Pipeline.Commands.Changes.Run (Env, Rest)
                       elsif Name = "cleanup"
                       then Synapse.Pipeline.Commands.Cleanup.Run (Env, Rest)
                       elsif Name = "configure"
                       then Synapse.Pipeline.Commands.Configure.Run (Env, Rest)
                       elsif Name = "definitions"
                       then Synapse.Pipeline.Commands.Definitions.Run
                              (Env, Rest)
                       elsif Name = "export"
                       then Synapse.Pipeline.Commands.Export.Run (Env, Rest)
                       elsif Name = "import"
                       then Synapse.Pipeline.Commands.Import.Run (Env, Rest)
                       else Synapse.Pipeline.Commands.Run.Run (Env, Rest));
            end;
         elsif Name = "--help" or else Name = "-h" or else Name = "help" then
            Say (Env, Usage.Text);
            return 0;
         elsif Name = "--version" then
            Say
              (Env,
               "synapse-pipeline " & Synapse_Config.Crate_Version
               & Usage.LF);
            return 0;
         end if;
         Complain (Env, "synapse-pipeline: unknown subcommand '" & Name &
                        "'" & Usage.LF);
         return Usage_Error (Env, Usage.Text);
      end;
   end Run;

end Synapse.Pipeline.Commands.Dispatch;
