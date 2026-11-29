with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Core.Text_Lists;
with Synapse.Core.UTF8;
with Synapse.Pipeline.Commands.Loading;
with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Envelopes;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Step_Data;

package body Synapse.Pipeline.Commands.Result is

   use Ada.Strings.Unbounded;
   use type Synapse.Core.JSON.Kind;

   package JSON renames Synapse.Core.JSON;
   package Optional_Text renames Synapse.Core.Optional_Text;

   LF : constant Character := Character'Val (10);

   Usage : constant String :=
     Commands.Usage.Synopsis (Commands.Usage.Result_Help);

   type Option_Name is
     (Outcome_Option, Summary_Option, Data_Option, Pipeline_Option,
      Step_Option);

   type Option_Values is array (Option_Name) of Optional_Text.Option;

   --  The one option without a value: the whole result is on standard input.
   Stdin_Flag : constant String := "--stdin";

   function Flag (Name : Option_Name) return String is
     (case Name is
        when Outcome_Option  => "--outcome",
        when Summary_Option  => "--summary",
        when Data_Option     => "--data",
        when Pipeline_Option => "--pipeline",
        when Step_Option     => "--step");

   --  The options of Args. Ok is False when Args hold anything but options
   --  with their values and Stdin_Flag, each at most once.
   procedure Read_Options
     (Args       : Lists.Vector;
      Given      : out Option_Values;
      From_Stdin : out Boolean;
      Ok         : out Boolean)
   is
      I     : Positive := Args.First_Index;
      Known : Boolean;
   begin
      Given := [others => Optional_Text.None];
      From_Stdin := False;
      Ok := False;
      while I <= Args.Last_Index loop
         Known := False;
         if To_String (Args (I)) = Stdin_Flag then
            if From_Stdin then
               return;
            end if;
            From_Stdin := True;
            Known := True;
         end if;
         for Name in Option_Name loop
            exit when Known;
            if To_String (Args (I)) = Flag (Name) then
               if I = Args.Last_Index or else Given (Name).Found then
                  return;
               end if;
               I := I + 1;
               Given (Name) := Optional_Text.Of_Value (Args (I));
               Known := True;
               exit;
            end if;
         end loop;
         if not Known then
            return;
         end if;
         I := I + 1;
      end loop;
      Ok := True;
   end Read_Options;

   --  The result the options describe. Problems gets every reason they make
   --  none; Item is complete only when it gets none.
   procedure Build
     (Env      : Environment;
      Given    : Option_Values;
      Item     : out Envelopes.Envelope;
      Problems : out Synapse.Core.Text_Lists.Vector)
   is
      procedure Refuse (What : String) is
      begin
         Problems.Append (To_Unbounded_String (What));
      end Refuse;

      Outcome : constant String := To_String (Given (Outcome_Option).Value);
      Summary : constant String := To_String (Given (Summary_Option).Value);
   begin
      Item := (Outcome => Given (Outcome_Option).Value,
               Summary => Given (Summary_Option).Value,
               Data    => <>);
      if Outcome = "" then
         Refuse ("outcome: must not be empty");
      elsif not Synapse.Core.UTF8.Is_Valid (Outcome) then
         Refuse ("outcome: not valid UTF-8");
      end if;
      if not Synapse.Core.UTF8.Is_Valid (Summary) then
         Refuse ("summary: not valid UTF-8");
      end if;
      if not Given (Data_Option).Found then
         return;
      end if;
      declare
         Value  : constant String := To_String (Given (Data_Option).Value);
         Text   : constant String :=
           (if Value = "-" then Env.Console.Read_Stdin else Value);
         Parsed : constant JSON.Parse_Result := JSON.Parse (Text);
      begin
         if not Parsed.Ok then
            Refuse
              ("data: not JSON: "
               & JSON.Parse_Error_Kind'Image (Parsed.Error) & " at byte"
               & Natural'Image (Parsed.Offset));
         elsif JSON.Kind_Of (Parsed.Item) /= JSON.JSON_Object then
            Refuse ("data: expected an object");
         else
            Item.Data := Parsed.Item;
         end if;
      end;
   end Build;

   --  The result on standard input, a JSON object as a step replies with it.
   --  Problems gets the reason it is none; Item is complete only when it gets
   --  none.
   procedure Read_Object
     (Env      : Environment;
      Item     : out Envelopes.Envelope;
      Problems : out Synapse.Core.Text_Lists.Vector)
   is
      Read : constant Envelopes.Envelope_Results.Result :=
        Envelopes.Parse (Env.Console.Read_Stdin);
   begin
      if Envelopes.Envelope_Results.Is_Success (Read) then
         Item := Envelopes.Envelope_Results.Value (Read);
      else
         Item := (others => <>);
         Problems.Append (Envelopes.Envelope_Results.Error (Read));
      end if;
   end Read_Object;

   --  Reports each of Problems as an error, and the code of a refusal.
   function Refused
     (Env : Environment; Problems : Synapse.Core.Text_Lists.Vector)
      return Exit_Code is
   begin
      for Problem of Problems loop
         Complain (Env, "error: " & To_String (Problem) & LF);
      end loop;
      return 1;
   end Refused;

   --  0 when the step Step_Name of the pipeline Name takes Item, else 1 with
   --  the reasons reported.
   function Check_Against
     (Env             : Environment;
      Name, Step_Name : String;
      Item            : Envelopes.Envelope) return Exit_Code
   is
      Ok       : Boolean;
      Pipeline : Resolved.Pipeline;
      File     : Unbounded_String;
   begin
      Loading.Load (Env, Name, Ok, Pipeline, File);
      if not Ok then
         return 1;
      end if;
      for S of Pipeline.Steps loop
         if To_String (S.Name) = Step_Name then
            declare
               Problems : constant Synapse.Core.Text_Lists.Vector :=
                 Step_Data.Result_Problems (S, Envelopes.To_JSON (Item));
            begin
               return (if Problems.Is_Empty then 0
                       else Refused (Env, Problems));
            end;
         end if;
      end loop;
      Complain
        (Env,
         "error: pipeline " & Name & " has no step " & Step_Name & LF);
      return 1;
   end Check_Against;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Given      : Option_Values;
      From_Stdin : Boolean;
      Ok         : Boolean;
      Item       : Envelopes.Envelope;
      Problems   : Synapse.Core.Text_Lists.Vector;
   begin
      Read_Options (Args, Given, From_Stdin, Ok);
      if not Ok
        or else Given (Pipeline_Option).Found /= Given (Step_Option).Found
        or else
          (if From_Stdin
           then Given (Outcome_Option).Found
                or else Given (Summary_Option).Found
                or else Given (Data_Option).Found
           else not Given (Outcome_Option).Found
                or else not Given (Summary_Option).Found)
      then
         return Usage_Error (Env, Usage);
      end if;
      if From_Stdin then
         Read_Object (Env, Item, Problems);
      else
         Build (Env, Given, Item, Problems);
      end if;
      if not Problems.Is_Empty then
         return Refused (Env, Problems);
      end if;
      if Given (Pipeline_Option).Found then
         declare
            Code : constant Exit_Code :=
              Check_Against
                (Env, To_String (Given (Pipeline_Option).Value),
                 To_String (Given (Step_Option).Value), Item);
         begin
            if Code /= 0 then
               return Code;
            end if;
         end;
      end if;
      Say (Env, Envelopes.To_Text (Item) & LF);
      return 0;
   end Run;

end Synapse.Pipeline.Commands.Result;
