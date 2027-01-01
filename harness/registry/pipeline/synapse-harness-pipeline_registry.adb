with Synapse.Harness.Claude.Activity_Readers;
with Synapse.Harness.Claude.Efforts;
with Synapse.Harness.Claude.Headless_Runners;
with Synapse.Harness.Claude.Interactive_Runners;
with Synapse.Harness.Codex.Activity_Readers;
with Synapse.Harness.Codex.Efforts;
with Synapse.Harness.Codex.Headless_Runners;
with Synapse.Harness.Codex.Interactive_Runners;
with Synapse.Harness.Opencode.Activity_Readers;
with Synapse.Harness.Opencode.Efforts;
with Synapse.Harness.Opencode.Headless_Runners;
with Synapse.Harness.Opencode.Interactive_Runners;
with Synapse.Harness.Opencode.Model_Lists;

package body Synapse.Harness.Pipeline_Registry is

   Claude_Headless   : aliased constant
     Synapse.Harness.Claude.Headless_Runners.Runner := (null record);
   Codex_Headless    : aliased constant
     Synapse.Harness.Codex.Headless_Runners.Runner := (null record);
   Opencode_Headless : aliased constant
     Synapse.Harness.Opencode.Headless_Runners.Runner := (null record);

   Claude_Interactive   : aliased constant
     Synapse.Harness.Claude.Interactive_Runners.Runner := (null record);
   Codex_Interactive    : aliased constant
     Synapse.Harness.Codex.Interactive_Runners.Runner := (null record);
   Opencode_Interactive : aliased constant
     Synapse.Harness.Opencode.Interactive_Runners.Runner := (null record);

   Claude_Activity   : aliased constant
     Synapse.Harness.Claude.Activity_Readers.Reader := (null record);
   Codex_Activity    : aliased constant
     Synapse.Harness.Codex.Activity_Readers.Reader := (null record);
   Opencode_Activity : aliased constant
     Synapse.Harness.Opencode.Activity_Readers.Reader := (null record);

   Opencode_Models : aliased constant
     Synapse.Harness.Opencode.Model_Lists.Lister := (null record);

   function Headless_For
     (Harness : Synapse.Core.Harnesses.Harness_Kind)
      return not null access constant
        Synapse.Pipeline.Harness_Commands.Headless'Class is
   begin
      case Harness is
         when Synapse.Core.Harnesses.Claude =>
            return Claude_Headless'Access;

         when Synapse.Core.Harnesses.Codex =>
            return Codex_Headless'Access;

         when Synapse.Core.Harnesses.Opencode =>
            return Opencode_Headless'Access;
      end case;
   end Headless_For;

   function Interactive_For
     (Harness : Synapse.Core.Harnesses.Harness_Kind)
      return access constant
        Synapse.Pipeline.Interactive_Harnesses.Interactive'Class is
   begin
      case Harness is
         when Synapse.Core.Harnesses.Claude =>
            return Claude_Interactive'Access;

         when Synapse.Core.Harnesses.Codex =>
            return Codex_Interactive'Access;

         when Synapse.Core.Harnesses.Opencode =>
            return Opencode_Interactive'Access;
      end case;
   end Interactive_For;

   function Efforts_For
     (Harness : Synapse.Core.Harnesses.Harness_Kind)
      return Synapse.Pipeline.Efforts.Rules'Class is
   begin
      case Harness is
         when Synapse.Core.Harnesses.Claude =>
            return Synapse.Harness.Claude.Efforts.Rules'(null record);

         when Synapse.Core.Harnesses.Codex =>
            return Synapse.Harness.Codex.Efforts.Rules'(null record);

         when Synapse.Core.Harnesses.Opencode =>
            return Synapse.Harness.Opencode.Efforts.Rules'(null record);
      end case;
   end Efforts_For;

   function Activity_Reader_For
     (Harness : Synapse.Core.Harnesses.Harness_Kind)
      return not null access constant
        Synapse.Pipeline.Activity_Readers.Reader'Class is
   begin
      case Harness is
         when Synapse.Core.Harnesses.Claude =>
            return Claude_Activity'Access;

         when Synapse.Core.Harnesses.Codex =>
            return Codex_Activity'Access;

         when Synapse.Core.Harnesses.Opencode =>
            return Opencode_Activity'Access;
      end case;
   end Activity_Reader_For;

   function Model_Lister_For
     (Harness : Synapse.Core.Harnesses.Harness_Kind)
      return access constant Synapse.Pipeline.Model_Lists.Lister'Class is
   begin
      case Harness is
         when Synapse.Core.Harnesses.Claude
            | Synapse.Core.Harnesses.Codex =>
            return null;

         when Synapse.Core.Harnesses.Opencode =>
            return Opencode_Models'Access;
      end case;
   end Model_Lister_For;

end Synapse.Harness.Pipeline_Registry;
