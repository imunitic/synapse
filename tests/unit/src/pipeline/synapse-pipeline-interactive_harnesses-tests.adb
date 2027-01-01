with AUnit.Assertions;

with Synapse.Core.Text_Lists;
with Synapse.Test_Commands;

package body Synapse.Pipeline.Interactive_Harnesses.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Synapse.Test_Commands;
   use type Harnesses.Harness_Kind;

   package Commands renames Harness_Commands;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function Step_On
     (Kind : Harnesses.Harness_Kind; Permissions : String)
      return Resolved.Step
   is
      Result : Resolved.Step :=
        Synapse.Test_Commands.Step_Of (Permissions => Permissions);
   begin
      Result.Harness := Kind;
      return Result;
   end Step_On;

   ---------------------------------------------------------------------------
   --  Every harness
   ---------------------------------------------------------------------------

   procedure A_Read_Only_Step_Is_Started_As_A_Workspace_Write_One
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      for Kind in Harnesses.Harness_Kind loop
         declare
            function Made (Level : String) return Commands.Command is
              (Commands.Command_Results.Value
                 (For_Harness (Kind).Build
                    (Step_On (Kind, Level), "P", Session_Of)));

            Read  : constant Commands.Command := Made ("Read_Only");
            Write : constant Commands.Command := Made ("Workspace_Write");
            Name  : constant String := Harnesses.Name_Of (Kind);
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

   procedure Every_Harness_Can_Run_Interactive (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      for Kind in Harnesses.Harness_Kind loop
         Assert
           (For_Harness (Kind) /= null,
            Harnesses.Name_Of (Kind) & " implements Interactive");
      end loop;
   end Every_Harness_Can_Run_Interactive;

   ---------------------------------------------------------------------------
   --  Whether a pipeline can be run interactively
   ---------------------------------------------------------------------------

   function Pipeline_Of
     (Left, Right : Harnesses.Harness_Kind) return Resolved.Pipeline
   is
      Result : Resolved.Pipeline;
      First  : Resolved.Step;
      Second : Resolved.Step;
   begin
      First.Name := To_Unbounded_String ("Develop");
      First.Harness := Left;
      Second.Name := To_Unbounded_String ("Review");
      Second.Harness := Right;
      Result.Steps.Append (First);
      Result.Steps.Append (Second);
      return Result;
   end Pipeline_Of;

   procedure A_Step_On_A_Harness_That_Cannot_Is_Reported
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Can      : constant Support :=
        [Harnesses.Opencode => False, others => True];
      Pipeline : constant Resolved.Pipeline :=
        Pipeline_Of (Harnesses.Claude, Harnesses.Opencode);
      Said     : constant Synapse.Core.Text_Lists.Vector :=
        Problems (Pipeline, Can);
   begin
      Assert (Natural (Said.Length) = 1, "one step");
      Assert
        (To_String (Said.First_Element) =
         "step Review runs on Opencode, which cannot run a step interactively",
         "it names the step and the harness: "
         & To_String (Said.First_Element));
      Assert
        (Natural (Problems (Pipeline_Of (Harnesses.Opencode,
                                         Harnesses.Opencode), Can).Length)
         = 2,
         "each such step is reported");
   end A_Step_On_A_Harness_That_Cannot_Is_Reported;

   procedure Nothing_Is_Reported_When_Every_Harness_Can
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert
        (Problems
           (Pipeline_Of (Harnesses.Claude, Harnesses.Codex),
            [others => True]).Is_Empty,
         "every step can");
      Assert
        (Implemented = Support'(others => True),
         "every harness there is implements it, so a real pipeline passes");
      Assert
        (Problems (Pipeline_Of (Harnesses.Codex, Harnesses.Opencode)).Is_Empty,
         "and the default is the support there is");
   end Nothing_Is_Reported_When_Every_Harness_Can;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Interactive_Harnesses");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Read_Only_Step_Is_Started_As_A_Workspace_Write_One'Access,
         "A read-only step is started as a workspace-write one");
      Register_Routine
        (T, Every_Harness_Can_Run_Interactive'Access,
         "Every harness can run interactive");
      Register_Routine
        (T, A_Step_On_A_Harness_That_Cannot_Is_Reported'Access,
         "A step on a harness that cannot is reported");
      Register_Routine
        (T, Nothing_Is_Reported_When_Every_Harness_Can'Access,
         "Nothing is reported when every harness can");
   end Register_Tests;

end Synapse.Pipeline.Interactive_Harnesses.Tests;
