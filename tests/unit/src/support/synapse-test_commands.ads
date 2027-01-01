--  What the tests of a harness's runners are written with.

with Ada.Strings.Unbounded;

with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Fake_Process;
with Synapse.Pipeline.Harness_Commands;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Interactive_Harnesses;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.Session_Process;

package Synapse.Test_Commands is

   package Commands renames Synapse.Pipeline.Harness_Commands;
   package Harnesses renames Synapse.Pipeline.Harnesses;
   package Resolved renames Synapse.Pipeline.Resolved;

   --  Text with every ' as ", so that JSON can be read in a test.
   function J (Text : String) return String is
     ([for C of Text => (if C = ''' then '"' else C)]);

   function Has (Text, Part : String) return Boolean;

   --  Each item, followed by a space.
   function Joined (List : Synapse.Core.Text_Lists.Vector) return String;

   function Step_Of
     (Permissions : String := "";
      Model       : String := "";
      Effort      : String := "") return Resolved.Step;

   --  What an interactive runner knows of a session.
   function Session_Of
     (Directory  : String := "/work/repo";
      Id         : String := "s-1";
      Day        : String := "2026/11/15";
      Harness_Id : Boolean := False)
      return Synapse.Pipeline.Interactive_Harnesses.Session_Handle;

   Kept_As_Id : constant Commands.Session_Mode :=
     (Kept    => True,
      Session => Ada.Strings.Unbounded.To_Unbounded_String ("ID"),
      May_Ask => False);

   --  The command Harness builds for Step, which resolution would have given
   --  that harness. It fails the test when the command is not built.
   function Command_Of
     (Harness : Harnesses.Harness_Kind;
      Step    : Resolved.Step;
      Mode    : Commands.Session_Mode := Commands.Throwaway)
      return Commands.Command;

   --  The resume command Harness builds for Step.
   function Resume_Of
     (Harness : Harnesses.Harness_Kind;
      Step    : Resolved.Step;
      May_Ask : Boolean := False;
      Answer  : String := "ANSWER") return Commands.Command;

   function Arguments_Of
     (Harness : Harnesses.Harness_Kind; Step : Resolved.Step) return String is
     (Joined (Command_Of (Harness, Step).Arguments));

   --  A process that ran and left this behind.
   function Ended
     (Output : String; Code : Integer := 0; Errors : String := "")
      return Synapse.Pipeline.Session_Process.Process_Outcome
   renames Synapse.Pipeline.Fake_Process.Exited;

   --  What the runner of Harness makes of a finished process.
   function Interpret
     (Harness : Harnesses.Harness_Kind;
      Ended   : Synapse.Pipeline.Session_Process.Process_Outcome)
      return Commands.Reply;

end Synapse.Test_Commands;
