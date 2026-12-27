with Ada.Strings.Unbounded;

with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Waits;

--  What a runner calls when a step asks a person. A step that answers with a
--  question, or an edge with Ask in a run without a terminal, is put to a
--  person through an escalation, which waits as long as it takes and says
--  what the person did. What is asked while something goes on, such as
--  whether to wait longer for a command, is put to them without waiting, and
--  withdrawn when it no longer matters. How the person is reached, through
--  the run's record or otherwise, is the implementation's business. A runner
--  holds a null escalation in a run where nobody answers, and then asks
--  nobody.

package Synapse.Pipeline.Escalations is

   --  What the person did: answered the question, said yes to what can be
   --  taken (an edge, more time for a command, more steps), attached a
   --  terminal in which the agent ended a turn, or nothing before the wait
   --  limit passed. Not_Yet while they have done none of it and may still.
   type Reply_Kind is (Answered, Took, Final, Unanswered, Not_Yet);

   --  A person's reply to what was put to them.
   type Reply (Kind : Reply_Kind := Unanswered) is record
      --  Who answered or said yes for the person, when it was not the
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
         when Took | Unanswered | Not_Yet =>
            null;
      end case;
   end record;

   --  The port through which a person is asked.
   type Escalation is limited interface;

   --  Puts Wait to a person and waits for what they do. Never Took for a
   --  question, nor Answered for steps; Unanswered when the wait limit
   --  passed. Never Not_Yet.
   function Ask (E : in out Escalation; Wait : Waits.Wait) return Reply
   is abstract;

   --  Puts Wait to a person and does not wait for them. Reply_So_Far then
   --  says what they did, until it says something else than Not_Yet or the
   --  wait is withdrawn.
   procedure Put (E : in out Escalation; Wait : Waits.Wait) is abstract;

   --  What the person has done about the wait that was put to them, as Ask
   --  says it, or Not_Yet. With anything but Not_Yet and Final the wait is
   --  over.
   function Reply_So_Far (E : in out Escalation) return Reply is abstract;

   --  What was put to the person and has no reply yet needs none any more.
   procedure Withdraw (E : in out Escalation) is abstract;

   --  A Final turn was not the step's result: the run waits again, with
   --  Reason, while the person carries on in the attached terminal.
   procedure Not_A_Result (E : in out Escalation; Reason : String)
   is abstract;

   --  The attached session gave the step's result: the attach can let go.
   procedure Result_Taken (E : in out Escalation) is abstract;

end Synapse.Pipeline.Escalations;
