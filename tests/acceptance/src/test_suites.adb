with Acceptance.Cli_Usage_Tests;
with Acceptance.Callers_Tests;
with Acceptance.Lint_Tests;
with Acceptance.Diagrams_Reference_Tests;
with Acceptance.Cli_Reference_Tests;
with Acceptance.Legacy_Commands_Tests;
with Acceptance.Tags_Lock_Tests;
with Acceptance.Index_Namespace_Tests;
with Acceptance.Index_Refresh_Tests;
with Acceptance.Git_Store_Tests;
with Acceptance.Agent_Pipeline_Tests;
with Acceptance.Prompt_Context_Tests;
with Acceptance.Brain_Tests;

package body Test_Suites is

   Callers        : aliased Acceptance.Callers_Tests.Test_Case;
   GitStore       : aliased Acceptance.Git_Store_Tests.Test_Case;
   IndexNs        : aliased Acceptance.Index_Namespace_Tests.Test_Case;
   IndexRefresh   : aliased Acceptance.Index_Refresh_Tests.Test_Case;
   TagsLock       : aliased Acceptance.Tags_Lock_Tests.Test_Case;
   Legacy         : aliased Acceptance.Legacy_Commands_Tests.Test_Case;
   CliRef         : aliased Acceptance.Cli_Reference_Tests.Test_Case;
   DiagramsRef    : aliased Acceptance.Diagrams_Reference_Tests.Test_Case;
   Lint           : aliased Acceptance.Lint_Tests.Test_Case;
   Cli_Usage      : aliased Acceptance.Cli_Usage_Tests.Test_Case;
   Agent_Pipeline : aliased Acceptance.Agent_Pipeline_Tests.Test_Case;
   Prompt_Context : aliased Acceptance.Prompt_Context_Tests.Test_Case;
   Brain          : aliased Acceptance.Brain_Tests.Test_Case;

   function Suite return AUnit.Test_Suites.Access_Test_Suite is
      Result : constant AUnit.Test_Suites.Access_Test_Suite :=
        new AUnit.Test_Suites.Test_Suite;
   begin
      Result.Add_Test (Cli_Usage'Access);
      Result.Add_Test (Agent_Pipeline'Access);
      Result.Add_Test (Prompt_Context'Access);
      Result.Add_Test (Brain'Access);
      Result.Add_Test (Callers'Access);
      Result.Add_Test (Lint'Access);
      Result.Add_Test (DiagramsRef'Access);
      Result.Add_Test (CliRef'Access);
      Result.Add_Test (Legacy'Access);
      Result.Add_Test (TagsLock'Access);
      Result.Add_Test (IndexRefresh'Access);
      Result.Add_Test (IndexNs'Access);
      Result.Add_Test (GitStore'Access);
      return Result;
   end Suite;

end Test_Suites;
