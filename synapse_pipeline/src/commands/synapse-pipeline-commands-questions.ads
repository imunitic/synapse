with Synapse.Core.Optional_Text;
with Synapse.Pipeline.States;

--  Putting the question of a run that is asking to the person at its
--  terminal.

package Synapse.Pipeline.Commands.Questions is

   use type States.Run_Status;

   --  The question Run asks, as the person is given it: the step, the edge,
   --  which extension this would be (for a question about an edge with Ask:
   --  that the step ended and would take it), and the outcome, summary and
   --  data of the step's result. It ends where the answer is typed. A
   --  control character of the result other than a line feed or a tab is a
   --  `?` in it, so the result cannot drive the terminal it is shown on.
   function Text (Run : States.State) return String
   with Pre => Run.Status = States.Asking;

   --  Asks Question until it is answered, and says whether the answer is yes:
   --  `y` or `yes`. An empty line, `n`, `no` and the end of the input are no.
   --  Case and blanks around the word do not matter, and anything else asks
   --  again. Each time the terminal is readied for an answer, Question is
   --  written to standard error and one line is read from the terminal, with
   --  no time limit.
   function Ask (Env : Environment; Question : String) return Boolean;

   --  Asks Question once and gives the person's instructions, or nothing
   --  when they pressed Enter on an empty line or the input ended: then the
   --  edge is taken. The terminal is readied for an answer, Question is
   --  written to standard error and one line is read, with no time limit.
   --  The instructions are the line with blanks trimmed at both ends; a line
   --  of blanks only is nothing.
   function Read_Instructions
     (Env : Environment; Question : String)
      return Synapse.Core.Optional_Text.Option;

end Synapse.Pipeline.Commands.Questions;
