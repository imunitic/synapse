with Ada.Exceptions;

with Synapse.Core.JSON_Logic;

package body Synapse.Pipeline.Inspection is

   use Ada.Strings.Unbounded;
   use type JSON.Kind;

   package Logic renames Synapse.Core.JSON_Logic;

   function Member (Key : String; Item : JSON.Value) return JSON.Member is
     (Key => To_Unbounded_String (Key), Item => Item);

   function Event_JSON (Item : Event) return JSON.Value is
     (JSON.Make_Object
        ([Member
            ("sequence",
             JSON.Make_Integer (Long_Long_Integer (Item.Sequence))),
         Member ("kind", JSON.Make_String (To_String (Item.Kind))),
         Member ("step", JSON.Make_String (To_String (Item.Step))),
         Member ("detail", Item.Detail)]));

   --  The events after the one numbered After, as a list.
   function Events_JSON (Seen : Snapshot; After : Natural) return JSON.Value is
      Kept : Event_Vectors.Vector;
   begin
      for E of Seen.Events loop
         if E.Sequence > After then
            Kept.Append (E);
         end if;
      end loop;
      declare
         Items : JSON.Value_Array (1 .. Natural (Kept.Length));
      begin
         for I in Items'Range loop
            Items (I) := Event_JSON (Kept (I));
         end loop;
         return JSON.Make_Array (Items);
      end;
   end Events_JSON;

   function Attention_JSON (Item : Attention) return JSON.Value is
      use type JSON.Member_Array;
      Base : constant JSON.Member_Array :=
        [Member
           ("state",
            JSON.Make_String
              (case Item.State is
                 when Waiting          => "waiting",
                 when Paused           => "paused",
                 when Quota            => "quota",
                 when Absent | Running => "running")),
         Member
           ("reason",
            (if Item.State in Waiting | Quota
             then JSON.Make_String (To_String (Item.Reason))
             else JSON.Null_Value)),
         Member ("since", JSON.Make_String (To_String (Item.Since)))];
   begin
      if Item.State = Absent then
         return JSON.Null_Value;
      elsif Item.State = Waiting and then Item.Kind /= None then
         return JSON.Make_Object
           (Base
            & JSON.Member_Array'[Member
                 ("kind", JSON.Make_String (Name_Of (Item.Kind)))]);
      elsif Item.State = Quota then
         return JSON.Make_Object
           (Base
            & JSON.Member_Array'[Member
                 ("until", JSON.Make_String (To_String (Item.Until_Time)))]);
      else
         return JSON.Make_Object (Base);
      end if;
   end Attention_JSON;

   function Has_Parent (Item : Parent_Link) return Boolean is
     (Length (Item.Execution) > 0);

   function Parent_JSON (Item : Parent_Link) return JSON.Value is
     (if not Has_Parent (Item) then JSON.Null_Value
      else JSON.Make_Object
        ([Member ("execution", JSON.Make_String (To_String (Item.Execution))),
          Member ("step", JSON.Make_String (To_String (Item.Step))),
          Member
            ("visit", JSON.Make_Integer (Long_Long_Integer (Item.Visit)))]));

   function Is_Running (Item : Running_Command) return Boolean is
     (Length (Item.Text) > 0);

   function Command_JSON (Item : Running_Command) return JSON.Value is
     (if not Is_Running (Item) then JSON.Null_Value
      else JSON.Make_Object
        ([Member ("text", JSON.Make_String (To_String (Item.Text))),
          Member ("since", JSON.Make_String (To_String (Item.Since))),
          Member
            ("cpu_idle_since",
             (if Length (Item.Cpu_Idle_Since) = 0 then JSON.Null_Value
              else JSON.Make_String (To_String (Item.Cpu_Idle_Since))))]));

   function Info (Seen : Snapshot) return JSON.Value is
      use type JSON.Member_Array;
      Document : constant JSON.Value := States.To_JSON (Seen.Run);
      Brief    : constant JSON.Member_Array :=
        [Member
           ("execution_id", JSON.Make_String (To_String (Seen.Execution_Id))),
         Member ("pipeline", JSON.Member_Value (Document, "pipeline")),
         Member
           ("status",
            JSON.Make_String (States.Reported_Status (Seen.Run))),
         Member
           ("current_step", JSON.Member_Value (Document, "current_step")),
         Member ("steps_run", JSON.Member_Value (Document, "steps_run")),
         Member ("failure", JSON.Member_Value (Document, "failure")),
         Member ("parent", Parent_JSON (Seen.Parent))];
      Attending : constant JSON.Member_Array :=
        (if Seen.Attention.State = Absent
         then JSON.Member_Array'(1 .. 0 => <>)
         else [Member ("attention", Attention_JSON (Seen.Attention))]);
      Command   : constant JSON.Member_Array :=
        (if not Is_Running (Seen.Command)
         then JSON.Member_Array'(1 .. 0 => <>)
         else [Member ("command", Command_JSON (Seen.Command))]);

      --  The time At_Time under Key, or nothing when there is none.
      function Time_Member
        (Key : String; At_Time : Unbounded_String) return JSON.Member_Array
      is
        (if Length (At_Time) = 0
         then JSON.Member_Array'(1 .. 0 => <>)
         else [Member (Key, JSON.Make_String (To_String (At_Time)))]);
   begin
      return JSON.Make_Object
        (JSON.Member_Array'
           (Brief & Time_Member ("started", Seen.Started)
            & Time_Member ("ended", Seen.Ended) & Attending & Command));
   end Info;

   --  What a query is evaluated over.
   function Projection (Seen : Snapshot) return JSON.Value is
      Brief  : constant JSON.Value := Info (Seen);
      Fields : JSON.Member_Array (1 .. JSON.Length (Brief) + 3);
      Last   : Natural := 0;
   begin
      --  `pipeline` in a query is the description; the name is its `name`.
      for I in 1 .. JSON.Length (Brief) loop
         if JSON.Member_Key (Brief, I) /= "pipeline" then
            Last := Last + 1;
            Fields (Last) :=
              Member (JSON.Member_Key (Brief, I), JSON.Member_At (Brief, I));
         end if;
      end loop;
      Fields (Last + 1) := Member ("pipeline", Seen.Description);
      Last := Last + 1;
      Fields (Last + 1) := Member ("state", States.To_JSON (Seen.Run));
      Fields (Last + 2) := Member ("events", Events_JSON (Seen, 0));
      return JSON.Make_Object (Fields (1 .. Last + 2));
   end Projection;

   function Refusal (Why : String) return String is
     (JSON.To_String
        (JSON.Make_Object
           ([Member ("ok", JSON.Make_Boolean (False)),
             Member ("error", JSON.Make_String (Why))])));

   function Answer (Result : JSON.Value) return String is
      Text : constant String :=
        JSON.To_String
          (JSON.Make_Object
             ([Member ("ok", JSON.Make_Boolean (True)),
               Member ("result", Result)]));
   begin
      if Text'Length > Max_Response_Bytes then
         return Refusal
           ("the answer is larger than" & Natural'Image (Max_Response_Bytes)
            & " bytes");
      end if;
      return Text;
   end Answer;

   function Respond (Seen : Snapshot; Request : String) return String is
   begin
      if Request'Length > Max_Request_Bytes then
         return Refusal
           ("the request is larger than" & Natural'Image (Max_Request_Bytes)
            & " bytes");
      end if;
      declare
         Parsed : constant JSON.Parse_Result := JSON.Parse (Request);
      begin
         if not Parsed.Ok then
            return Refusal ("the request is not JSON");
         elsif JSON.Kind_Of (Parsed.Item) /= JSON.JSON_Object then
            return Refusal ("the request is not an object");
         elsif not JSON.Has_Member (Parsed.Item, "command")
           or else JSON.Kind_Of (JSON.Member_Value (Parsed.Item, "command")) /=
                   JSON.JSON_String
         then
            return Refusal ("the request has no command");
         end if;
         declare
            Command : constant String :=
              JSON.As_String (JSON.Member_Value (Parsed.Item, "command"));
         begin
            if Command = "info" then
               return Answer (Info (Seen));
            elsif Command = "state" then
               return Answer (States.To_JSON (Seen.Run));
            elsif Command = "pipeline" then
               return Answer (Seen.Description);
            elsif Command = "events" then
               declare
                  After : Natural := 0;
               begin
                  if JSON.Has_Member (Parsed.Item, "after") then
                     declare
                        Given : constant JSON.Value :=
                          JSON.Member_Value (Parsed.Item, "after");
                     begin
                        if JSON.Kind_Of (Given) /= JSON.JSON_Integer
                          or else JSON.As_Integer (Given) not in 0 .. 2**30
                        then
                           return Refusal
                             ("'after' is a whole number, 0 or more");
                        end if;
                        After := Natural (JSON.As_Integer (Given));
                     end;
                  end if;
                  return Answer (Events_JSON (Seen, After));
               end;
            elsif Command = "query" then
               if not JSON.Has_Member (Parsed.Item, "expression") then
                  return Refusal ("a query has an 'expression'");
               end if;
               return Answer
                 (Logic.Evaluate
                    (JSON.Member_Value (Parsed.Item, "expression"),
                     (Data => Projection (Seen), others => <>)));
            end if;
            return Refusal
              ("'" & Command & "' is not a command; the commands are info, "
               & "state, pipeline, events and query");
         end;
      end;
   exception
      when E : Logic.Unknown_Operator =>
         return Refusal
           ("the expression names an operator that does not exist: "
            & Ada.Exceptions.Exception_Message (E));
      when Logic.Invalid_Arguments =>
         return Refusal ("the expression gives an operator too few arguments");
      when E : Logic.Pattern_Too_Complex =>
         return Refusal
           ("the expression has a pattern that is too complex: "
            & Ada.Exceptions.Exception_Message (E));
      when others =>
         return Refusal ("the request could not be answered");
   end Respond;

end Synapse.Pipeline.Inspection;
