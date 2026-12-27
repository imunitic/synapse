with Ada.Strings.Unbounded;

with Synapse.Core.Optional_Text;
with Synapse.Core.Results;
with Synapse.Pipeline.Harnesses;

--  The harness, model and effort the person starting a run chose for it: no
--  choice, or a harness with an optional model and an optional effort. A
--  chosen selection replaces the harness, model and effort of every step.
--
--  A model or an effort needs the harness it is for. The effort is checked
--  against that harness as a step's effort is, and an OpenCode effort is a
--  variant of a model, so it needs one.

package Synapse.Pipeline.Selections is

   --  What a run was started with in place of each step's harness, model and
   --  effort.
   type Selection (Chosen : Boolean := False) is record
      case Chosen is
         when True =>
            Harness : Harnesses.Harness_Kind;
            Model   : Synapse.Core.Optional_Text.Option;
            Effort  : Synapse.Core.Optional_Text.Option;

         when False =>
            null;
      end case;
   end record;

   No_Selection : constant Selection := (Chosen => False);

   --  A selection, or why the choices are refused.
   package Selection_Results is new Synapse.Core.Results
     (Selection, Ada.Strings.Unbounded.Unbounded_String);

   --  The selection of the choices given, or why they are refused. The
   --  effort is kept as Efforts.Normalized gives it.
   function Make
     (Harness : Harnesses.Kind_Options.Option;
      Model   : Synapse.Core.Optional_Text.Option;
      Effort  : Synapse.Core.Optional_Text.Option)
      return Selection_Results.Result;

end Synapse.Pipeline.Selections;
