with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Adapters.System_Process;
with Synapse.Core.Text_Lists;
with Synapse.Ports.Process_Runner;

package body Synapse.Adapters.Child_Environment.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   Variable : constant String := "SYNAPSE_TEST_CHILD_VARIABLE";

   --  What a started shell has in the variable.
   function Seen return String is
      Runner : System_Process.System_Runner;
      Args   : constant Core.Text_Lists.Vector :=
        [To_Unbounded_String ("-c"),
         To_Unbounded_String ("printf %s ""$" & Variable & """")];
      Got    : constant Ports.Process_Runner.Result :=
        Runner.Run ("/bin/sh", Args, (others => <>));
   begin
      return To_String (Got.Output);
   end Seen;

   procedure A_Started_Program_Sees_It (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      --  Windows has no such shell.
      if not Ada.Directories.Exists ("/bin/sh") then
         return;
      end if;
      Set (Variable, "off");
      Assert (Seen = "off", "a new variable: " & Seen);
      Set (Variable, "{""a"": ""b c""}");
      Assert (Seen = "{""a"": ""b c""}", "another value: " & Seen);
      Ada.Environment_Variables.Clear (Variable);
   end A_Started_Program_Sees_It;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Adapters.Child_Environment");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Started_Program_Sees_It'Access,
         "A started program sees the variable");
   end Register_Tests;

end Synapse.Adapters.Child_Environment.Tests;
