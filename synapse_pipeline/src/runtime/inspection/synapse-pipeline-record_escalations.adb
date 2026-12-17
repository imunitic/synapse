with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Attached_Sessions;
with Synapse.Pipeline.Inspection;
with Synapse.Pipeline.Interactive_Harnesses;

package body Synapse.Pipeline.Record_Escalations is

   use Ada.Strings.Unbounded;
   use type Escalations.Reply_Kind;
   use type Waits.Reply_Kind;
   use type Waits.Wait_Kind;

   package JSON renames Synapse.Core.JSON;

   function Member (Key : String; Item : JSON.Value) return JSON.Member is
     (Key => To_Unbounded_String (Key), Item => Item);

   function Kind_Of (Item : Waits.Wait_Kind) return Inspection.Wait_Kind is
     (case Item is
        when Waits.Question => Inspection.Question,
        when Waits.Edge     => Inspection.Edge,
        when Waits.Command  => Inspection.Command,
        when Waits.Steps    => Inspection.Steps);

   --  What `reply.json` holds now; nothing when there is none, or when it is
   --  not a reply, which is then left for the person to write again.
   type Maybe_Reply (Found : Boolean := False) is record
      case Found is
         when True  => Value : Waits.Reply;
         when False => null;
      end case;
   end record;

   function Reply_Now (E : Record_Escalation) return Maybe_Reply is
      Read : constant Registry_Store.Maybe_Content :=
        E.Store.Read_Reply (To_String (E.Id));
   begin
      if not Read.Found then
         return (Found => False);
      end if;
      declare
         Parsed : constant JSON.Parse_Result :=
           JSON.Parse (To_String (Read.Value));
      begin
         if not Parsed.Ok then
            return (Found => False);
         end if;
         declare
            Reply : constant Waits.Reply_Results.Result :=
              Waits.From_JSON (Parsed.Item);
         begin
            if not Waits.Reply_Results.Is_Success (Reply) then
               return (Found => False);
            end if;
            return (Found => True, Value => Waits.Reply_Results.Value (Reply));
         end;
      end;
   end Reply_Now;

   procedure Remove_Reply (E : in out Record_Escalation) is
      Removed : constant Boolean := E.Store.Remove_Reply (To_String (E.Id));
      pragma Unreferenced (Removed);
   begin
      null;
   end Remove_Reply;

   procedure Remove_Waiting (E : in out Record_Escalation) is
      Removed : constant Boolean := E.Store.Remove_Waiting (To_String (E.Id));
      pragma Unreferenced (Removed);
   begin
      null;
   end Remove_Waiting;

   --  The wait is over: both files go and the run works again. Said is what
   --  the reply holds, recorded with By, who gave it, when there is one.
   procedure Answered
     (E    : in out Record_Escalation;
      Said : JSON.Member;
      By   : Synapse.Core.Optional_Text.Option)
   is
      Step   : constant String := To_String (E.Current.Step);
      Detail : constant JSON.Value :=
        (if By.Found
         then JSON.Make_Object
                ([Said,
                  Member ("by", JSON.Make_String (To_String (By.Value)))])
         else JSON.Make_Object ([1 => Said]));
   begin
      Remove_Reply (E);
      Remove_Waiting (E);
      E.Recorder.Record_Event ("session.answered", Step, Detail);
      E.Recorder.Attend (Step, Inspection.Running, In_Session => False);
   end Answered;

   function Handle_Of
     (Wait : Waits.Wait) return Interactive_Harnesses.Session_Handle is
     (Id         => Wait.Session.Value,
      Directory  => Wait.Directory,
      Home       => Wait.Home,
      Day        => Wait.Day,
      Harness_Id => True);

   --  Whether the terminal that attached last is still there.
   function Holder_Alive (E : Record_Escalation) return Boolean is
     (E.Holder > 0 and then (E.Alive = null or else E.Alive (E.Holder)));

   --  Removes a reply left from an earlier wait, which would otherwise
   --  answer this one, but leaves the `{"done": true}` that a terminal still
   --  there has yet to read. A wait that is resumed keeps an answer or a take
   --  instead, which was given to it.
   procedure Clear_Old_Reply (E : in out Record_Escalation) is
      Now : constant Maybe_Reply := Reply_Now (E);
   begin
      if not (Now.Found
              and then
                (if E.Resuming
                 then Now.Value.Kind in Waits.Answer | Waits.Take
                 else Now.Value.Kind = Waits.Done and then Holder_Alive (E)))
      then
         Remove_Reply (E);
      end if;
      E.Resuming := False;
   end Clear_Old_Reply;

   --  Looks once at the session a person attached to. Let_Go is True when
   --  they have let go of it: the reply says so or is gone, or the terminal
   --  that attached is gone.
   procedure Look_At_Attached
     (E      : in out Record_Escalation;
      Seen   : out Attached_Sessions.Watched;
      Let_Go : out Boolean)
   is
      Held   : Boolean := False;
      Looked : Boolean := False;

      --  Ends the watch before its first look when the person has let go, and
      --  else after that look.
      function Stop return Boolean is
         Now : constant Maybe_Reply := Reply_Now (E);
      begin
         if Looked then
            return True;
         end if;
         Looked := True;
         Held := Now.Found
           and then Now.Value.Kind = Waits.Attached
           and then Holder_Alive (E);
         return not Held;
      end Stop;
   begin
      Seen := Attached_Sessions.Watch
        (Files        => E.Files.all,
         Process      => E.Process,
         Harness      => E.Current.Harness,
         Handle       => Handle_Of (E.Current),
         Turns_Before => E.Turns,
         Stop         => Stop'Access,
         Poll         => 0.0);
      Let_Go := not Held;
   end Look_At_Attached;

   --  Whether a reply of this kind says something about a wait of that one.
   function Fits
     (Reply : Waits.Reply_Kind; Wait : Waits.Wait_Kind) return Boolean is
     (case Reply is
        when Waits.Answer                => Wait /= Waits.Steps,
        when Waits.Take                  => Wait /= Waits.Question,
        when Waits.Attached              =>
          Wait in Waits.Question | Waits.Edge,
        when Waits.Detached | Waits.Done => False);

   overriding
   procedure Put (E : in out Record_Escalation; Wait : Waits.Wait) is
   begin
      E.Attached := False;
      E.Current := Wait;
      E.Current.Since := To_Unbounded_String (E.Clock.Timestamp);
      E.Began := Ada.Calendar.Clock;
      Clear_Old_Reply (E);
      declare
         Written : constant Boolean :=
           E.Store.Replace_Waiting
             (To_String (E.Id), JSON.To_String (Waits.To_JSON (E.Current)));
         pragma Unreferenced (Written);
      begin
         null;
      end;
      E.Recorder.Attend
        (To_String (Wait.Step), Inspection.Waiting,
         Reason => To_String (Wait.Question),
         Kind   => Kind_Of (Wait.Kind));
      if E.Told /= null then
         E.Told.Asked (E.Current, To_String (E.Id));
      end if;
   end Put;

   overriding
   function Reply_So_Far
     (E : in out Record_Escalation) return Escalations.Reply
   is
      use type Ada.Calendar.Time;
   begin
      if E.Attached then
         declare
            Seen   : Attached_Sessions.Watched;
            Let_Go : Boolean;
         begin
            Look_At_Attached (E, Seen, Let_Go);
            if Seen.Found then
               E.Turns := Seen.Turns;
               return (Kind   => Escalations.Final,
                       Said   => Seen.Final,
                       others => <>);
            elsif not Let_Go then
               return (Kind => Escalations.Not_Yet, others => <>);
            end if;
         end;
         E.Attached := False;
         E.Began := Ada.Calendar.Clock;
         Remove_Reply (E);
         E.Recorder.Record_Event
           ("session.detached", To_String (E.Current.Step), JSON.Null_Value);
         E.Recorder.Attend
           (To_String (E.Current.Step), Inspection.Waiting,
            Reason     => To_String (E.Current.Question),
            In_Session => False,
            Kind       => Kind_Of (E.Current.Kind));
      end if;

      declare
         Now : constant Maybe_Reply := Reply_Now (E);
      begin
         if not Now.Found then
            null;
         elsif not Fits (Now.Value.Kind, E.Current.Kind) then
            --  A terminal that is still there has yet to read that it is
            --  done.
            if Now.Value.Kind /= Waits.Done or else not Holder_Alive (E) then
               Remove_Reply (E);
            end if;
         elsif Now.Value.Kind = Waits.Answer then
            Answered
              (E,
               Member
                 ("answer", JSON.Make_String (To_String (Now.Value.Text))),
               Now.Value.By);
            return (Kind => Escalations.Answered,
                    By   => Now.Value.By,
                    Text => Now.Value.Text);
         elsif Now.Value.Kind = Waits.Take then
            Answered
              (E, Member ("take", JSON.Make_Boolean (True)), Now.Value.By);
            return (Kind => Escalations.Took, By => Now.Value.By);
         else
            E.Recorder.Record_Event
              ("session.attached", To_String (E.Current.Step),
               JSON.Make_Object
                 ([Member
                     ("pid",
                      JSON.Make_Integer
                        (Long_Long_Integer (Now.Value.Pid)))]));
            E.Holder := Now.Value.Pid;
            if E.Current.Session.Found then
               E.Turns := Attached_Sessions.Finished_Turns
                 (E.Files.all, E.Process, E.Current.Harness,
                  Handle_Of (E.Current));
               E.Attached := True;
               return (Kind => Escalations.Not_Yet, others => <>);
            end if;
            Remove_Reply (E);
         end if;
      end;

      if E.Wait_Limit /= Forever
        and then Ada.Calendar.Clock - E.Began >= E.Wait_Limit
      then
         Remove_Waiting (E);
         Remove_Reply (E);
         return (Kind => Escalations.Unanswered, others => <>);
      end if;
      return (Kind => Escalations.Not_Yet, others => <>);
   end Reply_So_Far;

   overriding
   procedure Withdraw (E : in out Record_Escalation) is
      Step : constant String := To_String (E.Current.Step);
   begin
      E.Attached := False;
      --  In this order, so that nobody answers a wait that is going away
      --  once its old reply is removed.
      Remove_Waiting (E);
      Remove_Reply (E);
      E.Recorder.Record_Event ("session.withdrawn", Step, JSON.Null_Value);
      E.Recorder.Attend (Step, Inspection.Running, In_Session => False);
   end Withdraw;

   overriding
   function Ask
     (E : in out Record_Escalation; Wait : Waits.Wait)
      return Escalations.Reply is
   begin
      if not E.Attached then
         E.Put (Wait);
      end if;
      loop
         declare
            Reply : constant Escalations.Reply := E.Reply_So_Far;
         begin
            if Reply.Kind /= Escalations.Not_Yet then
               return Reply;
            end if;
         end;
         delay E.Poll;
      end loop;
   end Ask;

   overriding
   procedure Not_A_Result (E : in out Record_Escalation; Reason : String) is
   begin
      E.Recorder.Attend
        (To_String (E.Current.Step), Inspection.Waiting,
         Reason => Reason,
         Kind   => Kind_Of (E.Current.Kind));
   end Not_A_Result;

   overriding
   procedure Result_Taken (E : in out Record_Escalation) is
      Written : constant Boolean :=
        E.Store.Replace_Reply
          (To_String (E.Id),
           JSON.To_String
             (Waits.To_JSON
                (Waits.Reply'(Kind => Waits.Done, others => <>))));
      pragma Unreferenced (Written);
   begin
      E.Attached := False;
      E.Turns := 0;
      Remove_Waiting (E);
      E.Recorder.Attend
        (To_String (E.Current.Step), Inspection.Running, In_Session => False);
   end Result_Taken;

end Synapse.Pipeline.Record_Escalations;
