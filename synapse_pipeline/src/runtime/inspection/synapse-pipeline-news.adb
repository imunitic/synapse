with Synapse.Pipeline.Json_Lines;

package body Synapse.Pipeline.News is

   use Ada.Strings.Unbounded;
   use Synapse.Pipeline.Json_Lines;
   use type Synapse.Core.JSON.Kind;

   LF : constant Character := Character'Val (10);

   --  The number of an event, or 0 when it has none.
   function Sequence_Of (Event : JSON.Value) return Natural is
      Given : constant JSON.Value := Object_Member (Event, "sequence");
   begin
      return
        (if JSON.Kind_Of (Given) = JSON.JSON_Integer
           and then JSON.As_Integer (Given)
                      in 1 .. Long_Long_Integer (Positive'Last)
         then Natural (JSON.As_Integer (Given)) else 0);
   end Sequence_Of;

   --  The kind and message of a failure, as its event or the run's state
   --  gives it.
   function Failure_Text (Item : JSON.Value) return String is
     (Text_Member (Item, "kind") & ": " & Text_Member (Item, "message"));

   function Next
     (Summary  : JSON.Value;
      Events   : String;
      Answered : Boolean;
      Alive    : Boolean;
      After    : Natural := 0;
      Name     : String := "") return News
   is
      --  What the run began to wait for and has not gone on from.
      type Hold is (None, Person, Pause, Reset);

      Status    : constant String := Text_Member (Summary, "status");
      State     : constant JSON.Value := Object_Member (Summary, "state");
      Attention : constant JSON.Value := Object_Member (Summary, "attention");
      Attending : constant String := Text_Member (Attention, "state");
      Terminal  : constant JSON.Value :=
        Object_Member (Summary, "interactive");

      --  The first step that finished, or pause that ended, after After.
      Past      : JSON.Value;
      Held      : Hold := None;
      Held_By   : JSON.Value;  --  The event Held began with.
      Ended     : Boolean := False;
      Last      : Natural := 0;
      Last_Step : Unbounded_String;

      procedure Read (Event : JSON.Value) is
         Kind     : constant String := Text_Member (Event, "kind");
         Sequence : constant Natural := Sequence_Of (Event);
      begin
         if Sequence = 0 then
            return;
         end if;
         Last := Sequence;
         Last_Step := To_Unbounded_String (Text_Member (Event, "step"));
         if Kind in "step.finished" | "failure.caught" | "run.resumed"
           and then Sequence > After
           and then JSON.Kind_Of (Past) = JSON.JSON_Null
         then
            Past := Event;
         end if;
         if Kind in "session.waiting" | "session.detached" | "edge.asked" then
            --  Once a terminal lets go of the session, the question is open
            --  again.
            Held := Person;
            Held_By := Event;
         elsif Kind = "run.paused" then
            Held := Pause;
            Held_By := Event;
         elsif Kind = "quota.waiting" then
            Held := Reset;
            Held_By := Event;
         elsif Kind /= "session.attached" then
            Held := None;
         end if;
         Ended := Kind in "run.completed" | "run.failed";
      end Read;

      function Report
        (Kind : News_Kind; Step, Text : String; Sequence : Natural)
         return News
      is
        (Kind        => Kind,
         Id          => To_Unbounded_String (Text_Member (Summary, "id")),
         Name        => To_Unbounded_String (Name),
         Step        => To_Unbounded_String (Step),
         Text        => To_Unbounded_String (Text),
         Sequence    => Sequence,
         In_Terminal =>
           JSON.Kind_Of (Terminal) = JSON.JSON_Boolean
           and then JSON.As_Boolean (Terminal));

      --  Whether an edge is asked about. An interactive run does not say what
      --  it waits for, but its state does.
      function Asks_For_Edge return Boolean is
        (Text_Member (Attention, "kind") = "edge"
         or else (Text_Member (Attention, "kind") = ""
                  and then Text_Member (State, "status") = "asking"));
   begin
      Json_Lines.For_Each_Line (Events, Read'Access);

      if JSON.Kind_Of (Past) /= JSON.JSON_Null then
         declare
            Detail : constant JSON.Value := Object_Member (Past, "detail");
         begin
            if Text_Member (Past, "kind") = "run.resumed" then
               return Report
                 (Resumed, Text_Member (Past, "step"), "",
                  Sequence_Of (Past));
            end if;
            return Report
              (Step_Finished, Text_Member (Past, "step"),
               (if Text_Member (Past, "kind") = "failure.caught"
                then "failure: " & Failure_Text (Detail)
                else "outcome: " & Text_Member (Detail, "outcome")),
               Sequence_Of (Past));
         end;
      end if;

      if Status in "completed" | "failed" then
         --  The summary says so before the last events are written, which may
         --  still bring a finished step.
         if Ended or else not Alive then
            if Status = "completed" then
               declare
                  Output : constant JSON.Value :=
                    Object_Member (State, "previous_output");
               begin
                  --  A completed run is at no step.
                  return Report
                    (Completed, To_String (Last_Step),
                     "outcome: " & Text_Member (Output, "outcome") & LF
                     & "summary: " & Text_Member (Output, "summary"),
                     Last);
               end;
            end if;
            return Report
              (Failed, Text_Member (Object_Member (State, "failure"), "step"),
               Failure_Text (Object_Member (State, "failure")), Last);
         end if;
      elsif Status = "running" then
         if not Alive then
            return Report
              (Interrupted, Text_Member (Summary, "current_step"), "", Last);
         elsif Held /= None and then Sequence_Of (Held_By) > After then
            if Held = Pause and then Attending = "paused" then
               return Report
                 (Paused, Text_Member (Held_By, "step"), "",
                  Sequence_Of (Held_By));
            elsif Held = Reset and then Attending = "quota" then
               return Report
                 (Quota, Text_Member (Held_By, "step"),
                  Text_Member (Attention, "until"), Sequence_Of (Held_By));
            elsif Held = Person and then Attending = "waiting"
              and then not Answered
            then
               return Report
                 ((if Asks_For_Edge then Edge
                   elsif Text_Member (Attention, "kind") = "command"
                   then Command
                   elsif Text_Member (Attention, "kind") = "steps" then Steps
                   else Question),
                  Text_Member (Held_By, "step"),
                  Text_Member (Attention, "reason"), Sequence_Of (Held_By));
            end if;
         end if;
      end if;
      return Report (Nothing, "", "", After);
   end Next;

end Synapse.Pipeline.News;
