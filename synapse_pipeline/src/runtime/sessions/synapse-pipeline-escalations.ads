with Ada.Strings.Unbounded;

with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Waits;

--  What a runner calls when a step asks a person. A step that answers with a
--  question, or an edge with Ask in a run without a terminal, is put to a
--  person through an escalation, which waits as long as it takes and says
--  what the person did. How the person is reached, through the run's record
--  or otherwise, is the implementation's business. A runner holds a null
--  escalation in a run where nobody answers, and then asks nobody.

package Synapse.Pipeline.Escalations is

   --  What the person did: answered the question, took the edge, attached a
   --  terminal in which the agent ended a turn, or nothing before the wait
   --  limit passed.
   type Reply_Kind is (Answered, Took, Final, Unanswered);

   type Reply (Kind : Reply_Kind := Unanswered) is record
      --  Who answered or took the edge for the person, when it was not the
      --  person themselves; only Answered and Took have it.
      By : Synapse.Core.Optional_Text.Option;
      case Kind is
         when Answered =>
            --  The person's answer.
            Text : Ada.Strings.Unbounded.Unbounded_String;
         when Final =>
            --  The last message of a turn the agent ended in a session a
            --  person attached to; the runner checks it as a result.
            Said : Ada.Strings.Unbounded.Unbounded_String;
         when Took | Unanswered =>
            null;
      end case;
   end record;

   type Escalation is limited interface;

   --  Puts Wait to a person and waits for what they do. Took only for an
   --  edge; Unanswered when the wait limit passed.
   function Ask (E : in out Escalation; Wait : Waits.Wait) return Reply
   is abstract;

   --  A Final turn was not the step's result: the run waits again, with
   --  Reason, while the person carries on in the attached terminal.
   procedure Not_A_Result (E : in out Escalation; Reason : String)
   is abstract;

   --  The attached session gave the step's result: the attach can let go.
   procedure Result_Taken (E : in out Escalation) is abstract;

end Synapse.Pipeline.Escalations;
