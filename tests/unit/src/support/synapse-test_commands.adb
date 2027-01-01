with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Core.Optional_Text;

package body Synapse.Test_Commands is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   function Joined (List : Synapse.Core.Text_Lists.Vector) return String is
      Text : Unbounded_String;
   begin
      for Item of List loop
         Append (Text, To_String (Item) & " ");
      end loop;
      return To_String (Text);
   end Joined;

   function Step_Of
     (Permissions : String := "";
      Model       : String := "";
      Effort      : String := "") return Resolved.Step
   is
      Result : Resolved.Step;

      function Given
        (Value : String) return Synapse.Core.Optional_Text.Option
      is (if Value = "" then Synapse.Core.Optional_Text.None
          else Synapse.Core.Optional_Text.Of_Value
                 (To_Unbounded_String (Value)));
   begin
      Result.Name := To_Unbounded_String ("S");
      Result.Permissions := Given (Permissions);
      Result.Model := Given (Model);
      Result.Effort := Given (Effort);
      return Result;
   end Step_Of;

   function Session_Of
     (Directory  : String := "/work/repo";
      Id         : String := "s-1";
      Day        : String := "2026/11/15";
      Harness_Id : Boolean := False)
      return Synapse.Pipeline.Interactive_Harnesses.Session_Handle
   is (Id         => To_Unbounded_String (Id),
       Directory  => To_Unbounded_String (Directory),
       Home       => To_Unbounded_String ("/home/u"),
       Day        => To_Unbounded_String (Day),
       Harness_Id => Harness_Id);

   function Command_Of
     (Harness : Harnesses.Harness_Kind;
      Step    : Resolved.Step;
      Mode    : Commands.Session_Mode := Commands.Throwaway)
      return Commands.Command
   is
      On : Resolved.Step := Step;
   begin
      On.Harness := Harness;
      declare
         Made : constant Commands.Command_Results.Result :=
           Commands.For_Harness (Harness).Build (On, "PROMPT", Mode);
      begin
         Assert
           (Commands.Command_Results.Is_Success (Made),
            "the command is built: "
            & (if Commands.Command_Results.Is_Success (Made) then ""
               else To_String (Commands.Command_Results.Error (Made))));
         return Commands.Command_Results.Value (Made);
      end;
   end Command_Of;

   function Resume_Of
     (Harness : Harnesses.Harness_Kind;
      Step    : Resolved.Step;
      May_Ask : Boolean := False;
      Answer  : String := "ANSWER") return Commands.Command
   is
      On : Resolved.Step := Step;
   begin
      On.Harness := Harness;
      declare
         Made : constant Commands.Command_Results.Result :=
           Commands.For_Harness (Harness).Resume
             (On, "ID", Answer, May_Ask => May_Ask);
      begin
         Assert
           (Commands.Command_Results.Is_Success (Made),
            "the resume is built");
         return Commands.Command_Results.Value (Made);
      end;
   end Resume_Of;

   function Interpret
     (Harness : Harnesses.Harness_Kind;
      Ended   : Synapse.Pipeline.Session_Process.Process_Outcome)
      return Commands.Reply
   is (Commands.For_Harness (Harness).Interpret (Ended));

end Synapse.Test_Commands;
