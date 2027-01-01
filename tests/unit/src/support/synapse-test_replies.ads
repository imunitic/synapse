--  What the tests of a model's answers are written with.

with Synapse.Brain.Agents.Model_Callers;
with Synapse.Brain.Agents.Models;
with Synapse.Ports.Process_Runner;

package Synapse.Test_Replies is

   --  Text with every ' as ", so that JSON can be read in a test.
   function J (Text : String) return String is
     ([for C of Text => (if C = ''' then '"' else C)]);

   --  A process that ran and left this behind.
   function Ended
     (Output : String; Exit_Code : Integer := 0; Errors : String := "")
      return Synapse.Ports.Process_Runner.Result;

   --  The program, and each argument in brackets.
   function Shown
     (Made : Synapse.Brain.Agents.Model_Callers.Call) return String;

   procedure Check_Answer
     (Got    : Synapse.Brain.Agents.Models.Reply;
      Answer : String;
      Tokens : Natural;
      What   : String);

   procedure Check_Failure
     (Got     : Synapse.Brain.Agents.Models.Reply;
      Message : String;
      Quota   : Boolean;
      What    : String);

end Synapse.Test_Replies;
