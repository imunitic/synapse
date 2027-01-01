with Ada.Strings.Unbounded;
with AUnit.Assertions;

with Synapse.Brain.Agents.Models;
with Synapse.Test_Replies;

package body Synapse.Harness.Claude.Model_Calls.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Brain.Agents.Models;
   use Synapse.Test_Replies;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   Harness : constant Asked_Harness := Synapse.Brain.Agents.Claude;

   procedure The_Command_Line (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Item : constant Caller := (null record);
      Made : constant Port.Maybe_Call := Item.Command_For ("--help me", "");
   begin
      Assert (Item.Environment.Is_Empty, "no settings");
      Assert (not Item.First_Command.Found, "nothing is run first");
      Assert
        (Made.Found
         and then Shown (Made.Made)
           = "claude[-p][--output-format][json][--no-session-persistence]"
             & "[--tools][][--strict-mcp-config][--setting-sources][]"
             & "[--disable-slash-commands]"
         and then Made.Made.Input = "--help me",
         Shown (Made.Made));
   end The_Command_Line;

   procedure An_Answer_With_Usage (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Answer
        (Reply_Of
           (Harness, 400,
            Ended
              (J ("{'type':'result','subtype':'success','is_error':false,"
                  & "'api_error_status':null,'result':'yes','usage':{"
                  & "'input_tokens':2,'cache_creation_input_tokens':2782,"
                  & "'cache_read_input_tokens':649,'output_tokens':4}}"))),
         "yes", 3_437, "Claude Code");
   end An_Answer_With_Usage;

   procedure A_Failure_Is_Told (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Failure
        (Reply_Of
           (Harness, 0,
            Ended (J ("{'type':'result','is_error':true,'result':'',"
                      & "'subtype':'error_during_execution'}"))),
         "claude: error_during_execution", False, "Claude Code");
   end A_Failure_Is_Told;

   procedure A_Quota_Is_Told (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Failure
        (Reply_Of
           (Harness, 0,
            Ended (J ("{'type':'result','is_error':true,"
                      & "'api_error_status':429,'result':'Try later'}"), 1)),
         "claude: Try later", True, "the status of Claude Code");
   end A_Quota_Is_Told;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Claude.Model_Calls");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, The_Command_Line'Access,
         "the command of one question");
      Register_Routine
        (T, An_Answer_With_Usage'Access,
         "the answer, with its usage");
      Register_Routine
        (T, A_Failure_Is_Told'Access,
         "a reported failure is no answer");
      Register_Routine
        (T, A_Quota_Is_Told'Access,
         "a quota is told from other failures");
   end Register_Tests;

end Synapse.Harness.Claude.Model_Calls.Tests;
