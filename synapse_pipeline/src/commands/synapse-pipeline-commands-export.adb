with Ada.Strings.Unbounded;

with Synapse_Config;

with Synapse.Pipeline.Commands.Loading;
with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Definitions;
with Synapse.Pipeline.Exports;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Search_Paths;

package body Synapse.Pipeline.Commands.Export is

   use Ada.Strings.Unbounded;

   LF : constant Character := Character'Val (10);

   Usage : constant String :=
     Commands.Usage.Synopsis (Commands.Usage.Export_Help);

   --  Writes the export of the pipeline called Name, which passed validation,
   --  to the file at Path with To_File, or else to standard output.
   function Write_Export
     (Env     : Environment;
      Name    : String;
      To_File : Boolean;
      Path    : String) return Exit_Code
   is
      Made : constant Exports.Export_Results.Result :=
        Exports.Collect
          (Env.Files.all,
           Definitions.Load
             (Env.Files.all, Search_Paths.Definition_Roots (Env.Vars.all))
             .Definitions,
           Name, "synapse-pipeline " & Synapse_Config.Crate_Version);
      Done : Boolean;
   begin
      if not Exports.Export_Results.Is_Success (Made) then
         Complain
           (Env,
            "error: " & To_String (Exports.Export_Results.Error (Made)) & LF);
         return 1;
      end if;
      declare
         Text : constant String :=
           Exports.To_Text (Exports.Export_Results.Value (Made));
      begin
         if not To_File then
            Say (Env, Text);
            return 0;
         end if;
         Env.Files.Write (Path, Text, Done);
         if not Done then
            Complain (Env, "error: cannot write " & Path & LF);
            return 1;
         end if;
         return 0;
      end;
   end Write_Export;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Name     : Unbounded_String;
      Named    : Boolean := False;
      Out_Path : Unbounded_String;
      To_File  : Boolean := False;
      I        : Positive := Args.First_Index;
   begin
      while I <= Args.Last_Index loop
         declare
            Arg : constant String := To_String (Args (I));
         begin
            if Arg = "--out" then
               if To_File or else I = Args.Last_Index then
                  return Usage_Error (Env, Usage);
               end if;
               I := I + 1;
               Out_Path := Args (I);
               To_File := True;
            elsif Named
              or else (Arg'Length > 0 and then Arg (Arg'First) = '-')
            then
               return Usage_Error (Env, Usage);
            else
               Name := Args (I);
               Named := True;
            end if;
         end;
         I := I + 1;
      end loop;
      if not Named then
         return Usage_Error (Env, Usage);
      end if;
      declare
         Ok   : Boolean;
         Item : Resolved.Pipeline;
         File : Unbounded_String;
      begin
         Loading.Load (Env, To_String (Name), Ok, Item, File);
         if not Ok then
            return 1;
         end if;
      end;
      return
        Write_Export (Env, To_String (Name), To_File, To_String (Out_Path));
   end Run;

end Synapse.Pipeline.Commands.Export;
