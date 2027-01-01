with Ada.Strings.Unbounded;
with AUnit.Assertions;

with Synapse.Brain.Agents.Models;
with Synapse.Test_Replies;

package body Synapse.Harness.Opencode.Model_Calls.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Brain.Agents.Models;
   use Synapse.Test_Replies;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   Harness : constant Asked_Harness := Synapse.Brain.Agents.Opencode;

   procedure The_Command_Line (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Item : constant Caller := (null record);
      Made : constant Port.Maybe_Call := Item.Command_For ("--help me", "");
      Set  : constant Port.Variable_Vectors.Vector := Item.Environment;
   begin
      Assert
        (Natural (Set.Length) = 1
         and then Set (1).Name = "OPENCODE_CONFIG_CONTENT"
         and then Set (1).Value = J ("{'permission':{'*':'deny'}}"),
         "every permission is denied");
      Assert (not Item.First_Command.Found, "nothing is run first");
      Assert
        (Made.Found
         and then Shown (Made.Made)
           = "opencode[run][--standalone][--format][json][--archived][--]"
             & "[--help me]"
         and then Made.Made.Input = "",
         Shown (Made.Made));
   end The_Command_Line;

   procedure An_Answer_With_Usage (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Answer
        (Reply_Of
           (Harness, 400,
            Ended
              (J ("{'type':'step_start','part':{'type':'step-start'}}" & LF
                  & "{'type':'text','part':{'messageID':'m1',"
                  & "'text':'working'}}" & LF
                  & "{'type':'step_finish','part':{'tokens':{'input':3,"
                  & "'output':4,'cache':{'read':1,'write':2}}}}" & LF
                  & "{'type':'text','part':{'messageID':'m2','text':'y'}}"
                  & LF
                  & "{'type':'text','part':{'messageID':'m2','text':'es'}}"
                  & LF
                  & "{'type':'step_finish','part':{'tokens':{'input':5,"
                  & "'output':6,'cache':{'read':0,'write':0}}}}" & LF))),
         "yes", 21, "OpenCode");
   end An_Answer_With_Usage;

   procedure A_Failure_Is_Told (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Failure
        (Reply_Of
           (Harness, 0,
            Ended (J ("{'type':'error','error':{'name':'APIError','data':"
                      & "{'message':'bad request'}}}"), 1)),
         "opencode: bad request", False, "OpenCode");
   end A_Failure_Is_Told;

   procedure A_Quota_Is_Told (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Failure
        (Reply_Of
           (Harness, 0,
            Ended
              (J ("{'type':'error','error':{'type':'provider.free-limit',"
                  & "'message':'Switch models.','status':429}}"), 1)),
         "opencode: Switch models.", True, "the status of OpenCode");
   end A_Quota_Is_Told;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Harness.Opencode.Model_Calls");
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

end Synapse.Harness.Opencode.Model_Calls.Tests;
