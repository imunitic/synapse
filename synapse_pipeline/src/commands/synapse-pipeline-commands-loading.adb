with Ada.Characters.Handling;

with Synapse.Pipeline.Definitions;
with Synapse.Pipeline.File_System;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Namespaces;
with Synapse.Pipeline.Resolution;
with Synapse.Pipeline.Search_Paths;
with Synapse.Pipeline.Source_Errors;
with Synapse.Pipeline.Validation;

package body Synapse.Pipeline.Commands.Loading is

   use Ada.Strings.Unbounded;

   LF : constant Character := Character'Val (10);

   function Take_Flag
     (Args  : Lists.Vector;
      I     : in out Positive;
      Flags : in out Selection_Flags) return Flag_Status
   is
      Arg : constant String := To_String (Args (I));
   begin
      if Arg not in "--harness" | "--model" | "--effort" then
         return Not_A_Flag;
      end if;
      declare
         Given : constant Synapse.Core.Optional_Text.Option :=
           (if Arg = "--harness" then Flags.Harness
            elsif Arg = "--model" then Flags.Model
            else Flags.Effort);
      begin
         if Given.Found or else I = Args.Last_Index then
            return Refused;
         end if;
      end;
      I := I + 1;
      declare
         Value : constant Synapse.Core.Optional_Text.Option :=
           Synapse.Core.Optional_Text.Of_Value (Args (I));
      begin
         if Arg = "--harness" then
            Flags.Harness := Value;
         elsif Arg = "--model" then
            Flags.Model := Value;
         else
            Flags.Effort := Value;
         end if;
      end;
      return Taken;
   end Take_Flag;

   --  The harness a `--harness` value names, in any case.
   function Harness_Named
     (Name : String) return Harnesses.Kind_Options.Option is
   begin
      for Kind in Harnesses.Harness_Kind loop
         if Ada.Characters.Handling.To_Lower (Name) =
            Ada.Characters.Handling.To_Lower (Harnesses.Name_Of (Kind))
         then
            return Harnesses.Kind_Options.Of_Value (Kind);
         end if;
      end loop;
      return Harnesses.Kind_Options.None;
   end Harness_Named;

   function Selection_Of
     (Env   : Environment;
      Flags : Selection_Flags;
      Ok    : out Boolean) return Selections.Selection
   is
      Harness : Harnesses.Kind_Options.Option := Harnesses.Kind_Options.None;
   begin
      Ok := False;
      if Flags.Harness.Found then
         Harness := Harness_Named (To_String (Flags.Harness.Value));
         if not Harness.Found then
            Complain
              (Env,
               "error: --harness is '" & To_String (Flags.Harness.Value)
               & "', which is not claude, codex or opencode" & LF);
            return Selections.No_Selection;
         end if;
      end if;
      declare
         Made : constant Selections.Selection_Results.Result :=
           Selections.Make (Harness, Flags.Model, Flags.Effort);
      begin
         if not Selections.Selection_Results.Is_Success (Made) then
            Complain
              (Env,
               "error: "
               & To_String (Selections.Selection_Results.Error (Made)) & LF);
            return Selections.No_Selection;
         end if;
         Ok := True;
         return Selections.Selection_Results.Value (Made);
      end;
   end Selection_Of;

   procedure Load
     (Env       : Environment;
      Name      : String;
      Ok        : out Boolean;
      Item      : out Resolved.Pipeline;
      File      : out Unbounded_String;
      Advise    : Boolean := False;
      Selection : Selections.Selection := Selections.No_Selection)
   is
      Default : constant Harnesses.Default_Results.Result :=
        Harnesses.Default (Env.Vars.all);
   begin
      Ok := False;
      if not Harnesses.Default_Results.Is_Success (Default) then
         Complain
           (Env,
            "error: " & To_String (Harnesses.Default_Results.Error (Default))
            & LF);
         return;
      end if;
      declare
         Report   : constant Definitions.Load_Report :=
           Definitions.Load
             (Env.Files.all, Search_Paths.Definition_Roots (Env.Vars.all));
         Problems : constant Definitions.Problem_Vectors.Vector :=
           Validation.Validate
             (Report.Definitions, Name,
              Harnesses.Default_Results.Value (Default), Selection);
      begin
         for P of Report.Problems loop
            Complain (Env, Definitions.Warning (P) & LF);
         end loop;
         if not Problems.Is_Empty then
            for P of Problems loop
               Complain (Env, "error: " & Source_Errors.Image (P) & LF);
            end loop;
            return;
         end if;
         if Advise then
            for P of Validation.Advise (Report.Definitions, Name) loop
               Complain (Env, Definitions.Warning (P) & LF);
            end loop;
         end if;
         declare
            Made : constant Resolution.Resolve_Results.Result :=
              Resolution.Resolve
                (Report.Definitions, Name,
                 Harnesses.Default_Results.Value (Default), Selection);
         begin
            if not Resolution.Resolve_Results.Is_Success (Made) then
               Complain
                 (Env,
                  "error: "
                  & Source_Errors.Image
                      (Resolution.Resolve_Results.Error (Made)) & LF);
               return;
            end if;
            Item := Resolution.Resolve_Results.Value (Made);
            File := Namespaces.Element (Report.Definitions, Name).Path;
            Ok := True;
         end;
      end;
   end Load;

   procedure Read_Input
     (Env   : Environment;
      Path  : String;
      Input : out Synapse.Core.JSON.Value;
      Ok    : out Boolean)
   is
      Found : constant File_System.Maybe_Content :=
        (if Path = "-"
         then (Found => True,
               Value => To_Unbounded_String (Env.Console.Read_Stdin))
         else Env.Files.Read (Path));
   begin
      Input := Synapse.Core.JSON.Null_Value;
      Ok := False;
      if not Found.Found then
         Complain (Env, "error: --input " & Path & " cannot be read" & LF);
         return;
      end if;
      declare
         Parsed : constant Synapse.Core.JSON.Parse_Result :=
           Synapse.Core.JSON.Parse (To_String (Found.Value));
      begin
         if not Parsed.Ok then
            Complain
              (Env,
               "error: --input " & Path & " is not JSON: "
               & Synapse.Core.JSON.Parse_Error_Kind'Image (Parsed.Error)
               & " at byte" & Natural'Image (Parsed.Offset) & LF);
            return;
         end if;
         Input := Parsed.Item;
         Ok := True;
      end;
   end Read_Input;

end Synapse.Pipeline.Commands.Loading;
