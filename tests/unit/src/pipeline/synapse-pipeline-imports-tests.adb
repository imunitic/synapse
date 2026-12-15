with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Definitions;
with Synapse.Pipeline.Fake_Files;
with Synapse.Pipeline.Search_Paths;
with Synapse.Pipeline.Syntax;

package body Synapse.Pipeline.Imports.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   Config : constant String := "/config";

   --  A directory that SYNAPSE_PIPELINE_PATH lists.
   Listed : constant String := "/listed";

   Main_Text : constant String :=
     "Pipeline Main { A [Harness => Claude, Prompt => Task]; }";

   Task_Text : constant String := "Prompt Task [Prompt => ""Do it.""];";

   --  An export of the pipeline Main and its prompt Task.
   function Main_Export return Exports.Export is
      Result : Exports.Export;
   begin
      Result.Pipeline := To_Unbounded_String ("Main");
      Result.Definitions.Append
        (Exports.Item'(Kind => Syntax.Pipeline_Definition,
                       Name => To_Unbounded_String ("Main"),
                       Text => To_Unbounded_String (Main_Text)));
      Result.Definitions.Append
        (Exports.Item'(Kind => Syntax.Prompt_Definition,
                       Name => To_Unbounded_String ("Task"),
                       Text => To_Unbounded_String (Task_Text)));
      return Result;
   end Main_Export;

   function Plan_Of
     (F : Fake_Files.Fake_Files; Config_Directory : String := Config)
      return Plan_Results.Result
   is
      Roots : Search_Paths.Root_Vectors.Vector;
   begin
      for Path of Synapse.Core.Text_Lists.Vector'
        ([To_Unbounded_String (Config), To_Unbounded_String (Listed)])
      loop
         Roots.Append (Search_Paths.Root'(Path => Path, Required => False));
      end loop;
      return
        Make_Plan
          (F, Definitions.Load (F, Roots).Definitions, Config_Directory,
           Main_Export);
   end Plan_Of;

   --  The plan for F, which must succeed and keep the export's order.
   function Made (F : Fake_Files.Fake_Files) return Planned_Vectors.Vector is
      R : constant Plan_Results.Result := Plan_Of (F);
   begin
      Assert
        (Plan_Results.Is_Success (R),
         "there is a plan: "
         & (if Plan_Results.Is_Success (R) then ""
            else To_String (Plan_Results.Error (R))));
      return Plan : constant Planned_Vectors.Vector := Plan_Results.Value (R)
      do
         Assert (Natural (Plan.Length) = 2, "it has both definitions");
         Assert
           (To_String (Plan (1).Definition.Name) = "Main"
            and then To_String (Plan (2).Definition.Name) = "Task",
            "in the export's order");
      end return;
   end Made;

   procedure Expect
     (Item : Planned; Expected : State; File, Here : String) is
   begin
      Assert
        (Item.State = Expected,
         To_String (Item.Definition.Name) & " is " & Item.State'Image);
      Assert
        (To_String (Item.File) = File, "its file: " & To_String (Item.File));
      Assert
        (To_String (Item.Here) = Here, "its text: " & To_String (Item.Here));
   end Expect;

   --  Checks that R is a refusal whose reason holds Part.
   procedure Expect_Refusal (R : Plan_Results.Result; Part : String) is
   begin
      Assert (not Plan_Results.Is_Success (R), "there is no plan");
      Assert
        (Ada.Strings.Fixed.Index (To_String (Plan_Results.Error (R)), Part)
         > 0,
         "the reason: " & To_String (Plan_Results.Error (R)));
   end Expect_Refusal;

   procedure A_Name_Not_Here_Is_New (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      declare
         Plan : constant Planned_Vectors.Vector := Made (F);
      begin
         Expect (Plan (1), New_Here, "/config/Main.synapse", "");
         Expect (Plan (2), New_Here, "/config/Task.synapse", "");
         Assert
           (To_String (Plan (2).Definition.Text) = Task_Text,
            "it keeps the text to write");
         Assert (F.Files.Is_Empty, "nothing was written");
      end;
   end A_Name_Not_Here_Is_New;

   procedure The_Same_Text_Is_The_Same (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      F.Add_File ("/config/Main.synapse", Main_Text);
      F.Add_File ("/listed/Task.synapse", Task_Text);
      declare
         Plan : constant Planned_Vectors.Vector := Made (F);
      begin
         Expect (Plan (1), Same, "/config/Main.synapse", Main_Text);
         Expect (Plan (2), Same, "/listed/Task.synapse", Task_Text);
      end;
   end The_Same_Text_Is_The_Same;

   procedure Another_Text_Is_Different_And_Keeps_Both
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Other_Main : constant String :=
        "Pipeline Main { A [Harness => Codex, Prompt => ""x""]; }";
      Agent_Task : constant String := "Agent Task [Prompt => ""Do it.""];";
      F          : Fake_Files.Fake_Files;
   begin
      F.Add_File ("/config/Main.synapse", Other_Main);
      F.Add_File ("/listed/Task.synapse", Agent_Task);
      declare
         Plan : constant Planned_Vectors.Vector := Made (F);
      begin
         Expect (Plan (1), Different, "/config/Main.synapse", Other_Main);
         Assert
           (To_String (Plan (1).Definition.Text) = Main_Text,
            "it keeps the export's text");
         Expect (Plan (2), Different, "/listed/Task.synapse", Agent_Task);
      end;
   end Another_Text_Is_Different_And_Keeps_Both;

   procedure One_Changed_Space_Is_Different (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      F.Add_File ("/config/Main.synapse", Main_Text);
      F.Add_File ("/config/Task.synapse", Task_Text & " ");
      declare
         Plan : constant Planned_Vectors.Vector := Made (F);
      begin
         Expect (Plan (1), Same, "/config/Main.synapse", Main_Text);
         Expect (Plan (2), Different, "/config/Task.synapse",
                 Task_Text & " ");
      end;
   end One_Changed_Space_Is_Different;

   procedure A_Name_That_Failed_To_Load_Here_Stops_The_Plan
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Broken : Fake_Files.Fake_Files;
      Twice  : Fake_Files.Fake_Files;
   begin
      Broken.Add_File ("/config/Task.synapse", "Prompt Task [");
      Expect_Refusal (Plan_Of (Broken), "'Task' cannot be compared");
      Expect_Refusal (Plan_Of (Broken), "/config/Task.synapse:1:");

      Twice.Add_File ("/config/Task.synapse", Task_Text);
      Twice.Add_File ("/listed/Task.synapse", Task_Text);
      Expect_Refusal (Plan_Of (Twice), "is defined in both");
   end A_Name_That_Failed_To_Load_Here_Stops_The_Plan;

   procedure A_File_Already_At_The_Target_Stops_The_Plan
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F     : Fake_Files.Fake_Files;
      Empty : Namespaces.Namespace;
   begin
      --  As on a disk that ignores case, where `task.synapse` is also found
      --  as `Task.synapse` but loads under its own name.
      F.Add_File ("/config/Task.synapse", "Prompt task [Prompt => ""x""];");
      Expect_Refusal
        (Make_Plan (F, Empty, Config, Main_Export),
         "/config/Task.synapse exists");
   end A_File_Already_At_The_Target_Stops_The_Plan;

   procedure No_Configuration_Directory_Stops_The_Plan
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Expect_Refusal
        (Plan_Of (F, Config_Directory => ""), "no directory to import into");
   end No_Configuration_Directory_Stops_The_Plan;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Imports");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Name_Not_Here_Is_New'Access, "A name not here is new");
      Register_Routine
        (T, The_Same_Text_Is_The_Same'Access, "The same text is the same");
      Register_Routine
        (T, Another_Text_Is_Different_And_Keeps_Both'Access,
         "Another text is different and keeps both");
      Register_Routine
        (T, One_Changed_Space_Is_Different'Access,
         "One changed space is different");
      Register_Routine
        (T, A_Name_That_Failed_To_Load_Here_Stops_The_Plan'Access,
         "A name that failed to load here stops the plan");
      Register_Routine
        (T, A_File_Already_At_The_Target_Stops_The_Plan'Access,
         "A file already at the target stops the plan");
      Register_Routine
        (T, No_Configuration_Directory_Stops_The_Plan'Access,
         "No configuration directory stops the plan");
   end Register_Tests;

end Synapse.Pipeline.Imports.Tests;
