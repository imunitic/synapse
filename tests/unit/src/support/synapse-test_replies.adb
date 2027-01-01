with Ada.Strings.Unbounded;
with AUnit.Assertions;

package body Synapse.Test_Replies is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;

   function Ended
     (Output : String; Exit_Code : Integer := 0; Errors : String := "")
      return Synapse.Ports.Process_Runner.Result
   is
     (Exit_Code => Exit_Code,
      Output    => To_Unbounded_String (Output),
      Errors    => To_Unbounded_String (Errors));

   function Shown
     (Made : Synapse.Brain.Agents.Model_Callers.Call) return String
   is
      Result : Unbounded_String := Made.Program;
   begin
      for Arg of Made.Arguments loop
         Append (Result, "[" & Arg & "]");
      end loop;
      return To_String (Result);
   end Shown;

   procedure Check_Answer
     (Got    : Synapse.Brain.Agents.Models.Reply;
      Answer : String;
      Tokens : Natural;
      What   : String) is
   begin
      Assert
        (Got.Succeeded,
         What
         & (if Got.Succeeded then "" else ": " & To_String (Got.Message)));
      Assert (Got.Answer = Answer, What & ": " & To_String (Got.Answer));
      Assert (Got.Tokens = Tokens, What & ":" & Got.Tokens'Image);
   end Check_Answer;

   procedure Check_Failure
     (Got     : Synapse.Brain.Agents.Models.Reply;
      Message : String;
      Quota   : Boolean;
      What    : String) is
   begin
      Assert (not Got.Succeeded, What & " is no answer");
      Assert (Got.Message = Message, What & ": " & To_String (Got.Message));
      Assert (Got.Out_Of_Quota = Quota, What & ": the quota");
   end Check_Failure;

end Synapse.Test_Replies;
