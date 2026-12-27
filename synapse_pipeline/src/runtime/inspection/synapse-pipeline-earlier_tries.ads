with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Optional_Text;

--  What the next session of a step's visit has to know of the visit's earlier
--  ones, worked out from the events of the run. It reads no file: the caller
--  brings what the record holds.

package Synapse.Pipeline.Earlier_Tries is

   --  A question a session asked, or the one about a command of it that ran
   --  very long, with the answer it got.
   type Answered_Question is record
      Question : Ada.Strings.Unbounded.Unbounded_String;
      Answer   : Ada.Strings.Unbounded.Unbounded_String;

      --  Who answered, when it was not the person themselves.
      By       : Synapse.Core.Optional_Text.Option;
   end record;

   --  Answered questions, oldest first.
   package Question_Vectors is new Ada.Containers.Vectors
     (Positive, Answered_Question);

   --  Instructions for the step, given after one of its sessions had ended
   --  with a result.
   type Instruction is record
      Text : Ada.Strings.Unbounded.Unbounded_String;

      --  Who gave them, when it was not the person themselves.
      By   : Synapse.Core.Optional_Text.Option;
   end record;

   --  Instructions, oldest first.
   package Instruction_Vectors is new Ada.Containers.Vectors
     (Positive, Instruction);

   --  What is known of the earlier sessions of a visit.
   type Report is record
      --  Whether the run was continued after one of the visit's sessions
      --  began, so that its changes may be there without its result.
      Interrupted  : Boolean := False;

      --  The questions that were answered, oldest first.
      Questions    : Question_Vectors.Vector;

      --  The instructions that were given before the run was continued,
      --  oldest first. Those given since then are told by the session that
      --  goes on with them.
      Instructions : Instruction_Vectors.Vector;
   end record;

   --  What Events, the content of an `events.jsonl`, say of the sessions of
   --  the visit Visit; nothing when it had none. A question nobody answered is
   --  left out, and so are one that was withdrawn, a long command that was
   --  only given more time, and the question whether an edge may be taken,
   --  which no session asked. A line that is not a whole event is skipped.
   function Read (Events : String; Visit : Positive) return Report;

end Synapse.Pipeline.Earlier_Tries;
