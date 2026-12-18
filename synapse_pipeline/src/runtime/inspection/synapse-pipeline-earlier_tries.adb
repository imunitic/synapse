with Synapse.Core.JSON;
with Synapse.Pipeline.Json_Lines;

package body Synapse.Pipeline.Earlier_Tries is

   use Ada.Strings.Unbounded;
   use Synapse.Pipeline.Json_Lines;
   use type Synapse.Core.JSON.Kind;

   package Optional_Text renames Synapse.Core.Optional_Text;

   --  Whether Detail, of a `session.started`, is of the visit Visit.
   function Is_Of (Detail : JSON.Value; Visit : Positive) return Boolean is
      Given : constant JSON.Value := Object_Member (Detail, "visit");
   begin
      return JSON.Kind_Of (Given) = JSON.JSON_Integer
        and then JSON.As_Integer (Given) = Long_Long_Integer (Visit);
   end Is_Of;

   function Read (Events : String; Visit : Positive) return Report is
      Result : Report;

      --  Whether the visit has had a session, and whether the last session
      --  that started is one of its own.
      Began  : Boolean := False;
      Inside : Boolean := False;

      --  The question that session waits with. The first `session.waiting`
      --  has it: a later one before the answer only says why what the agent
      --  wrote in an attached terminal is no result.
      Open   : Optional_Text.Option := Optional_Text.None;

      --  The instructions given since the run was last continued.
      Given  : Instruction_Vectors.Vector;

      --  Who gave the answer of Detail, when it was not the person.
      function Giver_Of (Detail : JSON.Value) return Optional_Text.Option is
        (if Text_Member (Detail, "by") = "" then Optional_Text.None
         else Optional_Text.Of_Value
                (To_Unbounded_String (Text_Member (Detail, "by"))));

      procedure Read_Event (Event : JSON.Value) is
         Kind   : constant String := Text_Member (Event, "kind");
         Detail : constant JSON.Value := Object_Member (Event, "detail");
      begin
         if Kind = "session.started" then
            Inside := Is_Of (Detail, Visit);
            Began := Began or else Inside;
            Open := Optional_Text.None;
         elsif Kind = "run.continued" then
            Result.Interrupted := Result.Interrupted or else Began;
            Result.Instructions.Append (Given);
            Given.Clear;
            Open := Optional_Text.None;
         elsif Kind = "session.waiting"
           and then Inside
           and then not Open.Found
           and then Text_Member (Detail, "kind") in "question" | "command"
         then
            Open := Optional_Text.Of_Value
              (To_Unbounded_String (Text_Member (Detail, "reason")));
         elsif Kind = "session.withdrawn" then
            Open := Optional_Text.None;
         elsif Kind = "session.answered" and then Open.Found then
            --  A take lets a long command go on and has no text.
            if JSON.Kind_Of (Object_Member (Detail, "answer"))
              = JSON.JSON_String
            then
               Result.Questions.Append
                 (Answered_Question'
                    (Question => Open.Value,
                     Answer   =>
                       To_Unbounded_String (Text_Member (Detail, "answer")),
                     By       => Giver_Of (Detail)));
            end if;
            Open := Optional_Text.None;
         elsif Kind = "edge.answered"
           and then Inside
           and then Text_Member (Detail, "answer") = "instructions"
         then
            Given.Append
              (Instruction'
                 (Text =>
                    To_Unbounded_String
                      (Text_Member (Detail, "instructions")),
                  By   => Giver_Of (Detail)));
         end if;
      end Read_Event;
   begin
      For_Each_Line (Events, Read_Event'Access);
      return Result;
   end Read;

end Synapse.Pipeline.Earlier_Tries;
