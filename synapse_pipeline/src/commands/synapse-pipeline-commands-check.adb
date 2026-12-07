with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Text_Lists;
with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Inputs;
with Synapse.Pipeline.Interactive_Harnesses;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Selections;
with Synapse.Pipeline.Commands.Loading;
with Synapse.Pipeline.Commands.Usage;

package body Synapse.Pipeline.Commands.Check is

   use Ada.Strings.Unbounded;
   use type Loading.Flag_Status;

   Usage : constant String :=
     Commands.Usage.Synopsis (Commands.Usage.Check_Help);

   --  A model or an effort as it is shown, `-` when there is none.
   function Shown (Item : Synapse.Core.Optional_Text.Option) return String is
     (if Item.Found then To_String (Item.Value) else "-");

   --  What the pipeline would run with, one step after another.
   function Describe
     (Item : Resolved.Pipeline; Pipeline_File : String) return String
   is
      LF     : constant Character := Character'Val (10);
      Result : Unbounded_String;
   begin
      Append
        (Result,
         "pipeline " & To_String (Item.Name) & "  " & Pipeline_File & LF);
      for S of Item.Steps loop
         Append
           (Result,
            "  step " & To_String (S.Name) & "  harness "
            & Harnesses.Name_Of (S.Harness) & "  model " & Shown (S.Model)
            & "  effort " & Shown (S.Effort) & LF);
         for O of S.Origins loop
            Append
              (Result,
               "    "
               & (case O.Kind is
                    when Resolved.System_Origin => "system ",
                    when Resolved.Agent_Origin  => "agent ",
                    when Resolved.Prompt_Origin => "prompt ")
               & To_String (O.Name) & "  " & To_String (O.File) & LF);
         end loop;
      end loop;
      return To_String (Result);
   end Describe;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Ok          : Boolean;
      Item        : Resolved.Pipeline;
      File        : Unbounded_String;
      Interactive : Boolean := False;
      Name        : Unbounded_String;
      Named       : Boolean := False;
      Input_Path  : Unbounded_String;
      Has_Input   : Boolean := False;
      Flags       : Loading.Selection_Flags;
      Status      : Loading.Flag_Status;
      I           : Positive := Args.First_Index;
   begin
      while I <= Args.Last_Index loop
         Status := Loading.Take_Flag (Args, I, Flags);
         if Status = Loading.Refused then
            return Usage_Error (Env, Usage);
         elsif Status = Loading.Taken then
            null;
         elsif To_String (Args (I)) = "--interactive" then
            if Interactive then
               return Usage_Error (Env, Usage);
            end if;
            Interactive := True;
         elsif To_String (Args (I)) = "--input" then
            if Has_Input or else I = Args.Last_Index then
               return Usage_Error (Env, Usage);
            end if;
            I := I + 1;
            Input_Path := Args (I);
            Has_Input := True;
         elsif not Named then
            Name := Args (I);
            Named := True;
         else
            return Usage_Error (Env, Usage);
         end if;
         I := I + 1;
      end loop;
      if not Named then
         return Usage_Error (Env, Usage);
      end if;
      declare
         Selection : constant Selections.Selection :=
           Loading.Selection_Of (Env, Flags, Ok);
      begin
         if not Ok then
            return Usage_Error (Env, Usage);
         end if;
         Loading.Load
           (Env, To_String (Name), Ok, Item, File, Advise => True,
            Selection => Selection);
      end;
      if not Ok then
         return 1;
      end if;
      if Interactive then
         declare
            Problems : constant Synapse.Core.Text_Lists.Vector :=
              Interactive_Harnesses.Problems (Item);
         begin
            for Problem of Problems loop
               Complain
                 (Env, To_String (Problem) & Character'Val (10));
            end loop;
            if not Problems.Is_Empty then
               return 1;
            end if;
         end;
      end if;
      if Has_Input then
         declare
            Input : Synapse.Core.JSON.Value;
         begin
            Loading.Read_Input (Env, To_String (Input_Path), Input, Ok);
            if not Ok then
               return 1;
            end if;
            declare
               Taken : constant Inputs.Acceptance :=
                 Inputs.Accept_Input (Item.Input, Input);
            begin
               if not Taken.Accepted then
                  for Problem of Taken.Problems loop
                     Complain
                       (Env,
                        "error: " & To_String (Problem) & Character'Val (10));
                  end loop;
                  return 2;
               end if;
            end;
         end;
      end if;
      Say (Env, Describe (Item, To_String (File)));
      return 0;
   end Run;

end Synapse.Pipeline.Commands.Check;
