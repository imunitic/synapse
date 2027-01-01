with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

package body Synapse.Pipeline.Selections.Tests is

   use AUnit.Assertions;
   use type Harnesses.Harness_Kind;
   use Ada.Strings.Unbounded;
   use Synapse.Pipeline.Harnesses;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function Text (Value : String) return Synapse.Core.Optional_Text.Option
   is (Synapse.Core.Optional_Text.Of_Value (To_Unbounded_String (Value)));

   function Of_Harness (Kind : Harness_Kind) return Kind_Options.Option
   is (Kind_Options.Of_Value (Kind));

   function Contains (Haystack, Needle : String) return Boolean
   is (Ada.Strings.Fixed.Index (Haystack, Needle) > 0);

   function Refusal (R : Selection_Results.Result) return String
   is (if Selection_Results.Is_Success (R) then "(accepted)"
       else To_String (Selection_Results.Error (R)));

   procedure No_Choice_Is_Nothing (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R : constant Selection_Results.Result :=
        Make
          (Kind_Options.None, Synapse.Core.Optional_Text.None,
           Synapse.Core.Optional_Text.None);
   begin
      Assert (Selection_Results.Is_Success (R), Refusal (R));
      Assert (not Selection_Results.Value (R).Chosen, "nothing is chosen");
   end No_Choice_Is_Nothing;

   procedure A_Harness_Alone_Is_Accepted (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R : constant Selection_Results.Result :=
        Make
          (Of_Harness (Codex), Synapse.Core.Optional_Text.None,
           Synapse.Core.Optional_Text.None);
   begin
      Assert (Selection_Results.Is_Success (R), Refusal (R));
      declare
         S : constant Selection := Selection_Results.Value (R);
      begin
         Assert (S.Chosen and then S.Harness = Codex, "Codex is chosen");
         Assert (not S.Model.Found, "no model");
         Assert (not S.Effort.Found, "no effort");
      end;
   end A_Harness_Alone_Is_Accepted;

   procedure A_Harness_With_A_Model_Is_Accepted (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      R : constant Selection_Results.Result :=
        Make
          (Of_Harness (Claude), Text ("sonnet"),
           Synapse.Core.Optional_Text.None);
   begin
      Assert (Selection_Results.Is_Success (R), Refusal (R));
      declare
         S : constant Selection := Selection_Results.Value (R);
      begin
         Assert
           (S.Model.Found and then To_String (S.Model.Value) = "sonnet",
            "the model is kept");
         Assert (not S.Effort.Found, "no effort");
      end;
   end A_Harness_With_A_Model_Is_Accepted;

   procedure A_Harness_With_Both_Is_Accepted (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R : constant Selection_Results.Result :=
        Make (Of_Harness (Codex), Text ("m"), Text ("high"));
   begin
      Assert (Selection_Results.Is_Success (R), Refusal (R));
      declare
         S : constant Selection := Selection_Results.Value (R);
      begin
         Assert
           (S.Model.Found and then To_String (S.Model.Value) = "m",
            "the model is kept");
         Assert
           (S.Effort.Found and then To_String (S.Effort.Value) = "high",
            "the effort is kept");
      end;
   end A_Harness_With_Both_Is_Accepted;

   procedure A_Model_Alone_Is_Refused (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R : constant Selection_Results.Result :=
        Make (Kind_Options.None, Text ("m"), Synapse.Core.Optional_Text.None);
   begin
      Assert (not Selection_Results.Is_Success (R), "a model alone");
      Assert (Contains (Refusal (R), "harness"), Refusal (R));
      Assert (Contains (Refusal (R), "model"), Refusal (R));
   end A_Model_Alone_Is_Refused;

   procedure An_Effort_Alone_Is_Refused (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R : constant Selection_Results.Result :=
        Make
          (Kind_Options.None, Synapse.Core.Optional_Text.None, Text ("high"));
   begin
      Assert (not Selection_Results.Is_Success (R), "an effort alone");
      Assert (Contains (Refusal (R), "harness"), Refusal (R));
      Assert (Contains (Refusal (R), "effort"), Refusal (R));
   end An_Effort_Alone_Is_Refused;

   procedure An_Effort_The_Harness_Does_Not_Offer_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      R : constant Selection_Results.Result :=
        Make (Of_Harness (Claude), Text ("m"), Text ("minimal"));
   begin
      Assert (not Selection_Results.Is_Success (R), "minimal on Claude");
      Assert (Contains (Refusal (R), "Claude"), Refusal (R));
      Assert (Contains (Refusal (R), "'minimal'"), Refusal (R));
      Assert
        (Contains (Refusal (R), "low, medium, high, xhigh, max"),
         Refusal (R));
   end An_Effort_The_Harness_Does_Not_Offer_Is_Refused;

   procedure A_Malformed_OpenCode_Variant_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      R : constant Selection_Results.Result :=
        Make (Of_Harness (Opencode), Text ("m"), Text ("-high"));
   begin
      Assert (not Selection_Results.Is_Success (R), "a leading dash");
      Assert (Contains (Refusal (R), "variant"), Refusal (R));
   end A_Malformed_OpenCode_Variant_Is_Refused;

   procedure An_OpenCode_Effort_Without_A_Model_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      R : constant Selection_Results.Result :=
        Make
          (Of_Harness (Opencode), Synapse.Core.Optional_Text.None,
           Text ("high"));
   begin
      Assert (not Selection_Results.Is_Success (R), "no model");
      Assert (Contains (Refusal (R), "model"), Refusal (R));
   end An_OpenCode_Effort_Without_A_Model_Is_Refused;

   procedure An_Effort_Is_Normalized_For_Claude_Only
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Claude_Made   : constant Selection_Results.Result :=
        Make (Of_Harness (Claude), Text ("m"), Text ("High"));
      Opencode_Made : constant Selection_Results.Result :=
        Make (Of_Harness (Opencode), Text ("m"), Text ("Thinking"));
   begin
      Assert (Selection_Results.Is_Success (Claude_Made), "Claude");
      Assert
        (To_String (Selection_Results.Value (Claude_Made).Effort.Value)
         = "high",
         "lowered for Claude");
      Assert (Selection_Results.Is_Success (Opencode_Made), "OpenCode");
      Assert
        (To_String (Selection_Results.Value (Opencode_Made).Effort.Value)
         = "Thinking",
         "kept as written for OpenCode");
   end An_Effort_Is_Normalized_For_Claude_Only;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Selections");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, No_Choice_Is_Nothing'Access, "no choice is nothing");
      Register_Routine
        (T, A_Harness_Alone_Is_Accepted'Access, "a harness alone is accepted");
      Register_Routine
        (T, A_Harness_With_A_Model_Is_Accepted'Access,
         "a harness with a model is accepted");
      Register_Routine
        (T, A_Harness_With_Both_Is_Accepted'Access,
         "a harness with a model and an effort is accepted");
      Register_Routine
        (T, A_Model_Alone_Is_Refused'Access,
         "a model alone is refused, naming the missing harness");
      Register_Routine
        (T, An_Effort_Alone_Is_Refused'Access,
         "an effort alone is refused, naming the missing harness");
      Register_Routine
        (T, An_Effort_The_Harness_Does_Not_Offer_Is_Refused'Access,
         "an effort the harness does not offer is refused");
      Register_Routine
        (T, A_Malformed_OpenCode_Variant_Is_Refused'Access,
         "a malformed OpenCode variant is refused");
      Register_Routine
        (T, An_OpenCode_Effort_Without_A_Model_Is_Refused'Access,
         "an OpenCode effort without a model is refused");
      Register_Routine
        (T, An_Effort_Is_Normalized_For_Claude_Only'Access,
         "an effort is normalized for Claude and kept for OpenCode");
   end Register_Tests;

end Synapse.Pipeline.Selections.Tests;
