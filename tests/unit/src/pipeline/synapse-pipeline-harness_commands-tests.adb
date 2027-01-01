with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.Harnesses;
with Synapse.Test_Commands;

package body Synapse.Pipeline.Harness_Commands.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Test_Commands;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   procedure Each_Harness_Is_Run_As_Its_Own_Program
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      for Harness in Harnesses.Harness_Kind loop
         Assert
           (To_String (Command_Of (Harness, Step_Of).Program)
            = Synapse.Core.Harnesses.Program_Of (Harness)
            and then To_String (Resume_Of (Harness, Step_Of).Program)
                     = Synapse.Core.Harnesses.Program_Of (Harness),
            Harnesses.Name_Of (Harness));
      end loop;
   end Each_Harness_Is_Run_As_Its_Own_Program;

   procedure A_Read_Only_Step_Is_Started_As_A_Workspace_Write_One
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      for Harness in Harnesses.Harness_Kind loop
         declare
            Read  : constant Command :=
              Command_Of (Harness, Step_Of (Permissions => "Read_Only"));
            Write : constant Command :=
              Command_Of (Harness, Step_Of (Permissions => "Workspace_Write"));
            Name  : constant String := Harnesses.Name_Of (Harness);
         begin
            Assert
              (Joined (Read.Arguments) = Joined (Write.Arguments),
               Name & " arguments: " & Joined (Read.Arguments));
            Assert
              (Joined (Read.Environment) = Joined (Write.Environment),
               Name & " environment: " & Joined (Read.Environment));
         end;
      end loop;
   end A_Read_Only_Step_Is_Started_As_A_Workspace_Write_One;

   --  An answer such as `--dangerously-bypass-approvals-and-sandbox` must
   --  reach the agent as text, never the harness as an option.
   procedure A_Dash_Led_Answer_Is_Never_An_Option
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Answer : constant String := "--dangerously-bypass-approvals-and-sandbox";
   begin
      for Harness in Harnesses.Harness_Kind loop
         declare
            Made : constant Command :=
              Resume_Of (Harness, Step_Of, Answer => Answer);
            Args : constant String := Joined (Made.Arguments);
         begin
            Assert
              (To_String (Made.Standard_Input) = Answer
               or else Has (Args, "-- " & Answer & " "),
               Harnesses.Name_Of (Harness)
               & ": the answer is on stdin or after --: " & Args);
            Assert
              (not Has (Args, " " & Answer & " ")
               or else Has (Args, "-- " & Answer & " "),
               Harnesses.Name_Of (Harness)
               & ": never a bare argument: " & Args);
         end;
      end loop;
   end A_Dash_Led_Answer_Is_Never_An_Option;

   procedure Quota_Messages_Are_Told_From_Others (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert (Is_Quota_Message ("You have hit your limit"), "limit");
      Assert (Is_Quota_Message ("USAGE LIMIT reached"), "any case");
      Assert (Is_Quota_Message ("Too Many Requests"), "too many requests");
      Assert (Is_Quota_Message ("insufficient_quota"), "quota");
      Assert (Is_Quota_Message ("rate_limit_exceeded"), "rate limit");
      Assert (not Is_Quota_Message ("the test suite failed"), "not a quota");
      Assert (not Is_Quota_Message (""), "nothing is not a quota");
   end Quota_Messages_Are_Told_From_Others;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Harness_Commands");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Each_Harness_Is_Run_As_Its_Own_Program'Access,
         "each harness is run as its own program");
      Register_Routine
        (T, A_Read_Only_Step_Is_Started_As_A_Workspace_Write_One'Access,
         "A read-only step is started as a workspace-write one");
      Register_Routine
        (T, A_Dash_Led_Answer_Is_Never_An_Option'Access,
         "a dash-led answer is never an option");
      Register_Routine
        (T, Quota_Messages_Are_Told_From_Others'Access,
         "Quota messages are told from others");
   end Register_Tests;

end Synapse.Pipeline.Harness_Commands.Tests;
