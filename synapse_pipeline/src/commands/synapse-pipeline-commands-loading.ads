with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Selections;

--  Finding a pipeline for a command that does not run it: the definitions are
--  loaded from the search directories, the pipeline is validated and then
--  resolved. A definition that does not load is a warning on standard error,
--  and every problem with the pipeline is an error on standard error.

package Synapse.Pipeline.Commands.Loading is

   --  The values of `--harness`, `--model` and `--effort`, as given.
   type Selection_Flags is record
      Harness : Synapse.Core.Optional_Text.Option;
      Model   : Synapse.Core.Optional_Text.Option;
      Effort  : Synapse.Core.Optional_Text.Option;
   end record;

   --  What Take_Flag made of an argument.
   type Flag_Status is (Not_A_Flag, Taken, Refused);

   --  When Args (I) is one of the three flags, its value is Args (I + 1),
   --  which is stored in Flags and I moves on to it: Taken. A flag given
   --  twice or without a value is Refused. Anything else is Not_A_Flag.
   function Take_Flag
     (Args  : Lists.Vector;
      I     : in out Positive;
      Flags : in out Selection_Flags) return Flag_Status;

   --  The selection the flags make. Ok is False once the refusal has been
   --  reported as an error.
   function Selection_Of
     (Env   : Environment;
      Flags : Selection_Flags;
      Ok    : out Boolean) return Selections.Selection;

   --  Ok is False once an error has been reported. Otherwise Item is the
   --  resolved pipeline and File the file it was written in. A chosen
   --  Selection replaces the harness, model and effort of every step. With
   --  Advise, what is worth saying about a pipeline that can run is a
   --  warning on standard error too.
   procedure Load
     (Env       : Environment;
      Name      : String;
      Ok        : out Boolean;
      Item      : out Resolved.Pipeline;
      File      : out Ada.Strings.Unbounded.Unbounded_String;
      Advise    : Boolean := False;
      Selection : Selections.Selection := Selections.No_Selection);

   --  The value of an `--input` option: the JSON in the file at Path, or on
   --  standard input for `-`. Ok is False once an error has been reported.
   procedure Read_Input
     (Env   : Environment;
      Path  : String;
      Input : out Synapse.Core.JSON.Value;
      Ok    : out Boolean);

end Synapse.Pipeline.Commands.Loading;
