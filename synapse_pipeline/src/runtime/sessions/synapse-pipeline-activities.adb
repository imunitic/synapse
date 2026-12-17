with Ada.Strings.Fixed;

with Synapse.Core.JSON;
with Synapse.Pipeline.Json_Lines;
with Synapse.Pipeline.Last_Actions;

package body Synapse.Pipeline.Activities is

   use Ada.Strings.Unbounded;

   package JSON renames Synapse.Core.JSON;
   use type JSON.Kind;

   function Text_Member (Item : JSON.Value; Key : String) return String
   renames Json_Lines.Text_Member;

   function Object_Member (Item : JSON.Value; Key : String) return JSON.Value
   renames Json_Lines.Object_Member;

   --  The place of the open call Id, or No_Index.
   function Place (T : Tracker; Id : String) return Call_Vectors.Extended_Index
   is
   begin
      for I in T.Open.First_Index .. T.Open.Last_Index loop
         if T.Open (I).Id = Id then
            return I;
         end if;
      end loop;
      return Call_Vectors.No_Index;
   end Place;

   procedure Begin_Call (T : in out Tracker; Id, Text : String) is
   begin
      if Id /= "" and then Place (T, Id) = Call_Vectors.No_Index then
         T.Begun := T.Begun + 1;
         T.Open.Append
           (Call'(Id     => To_Unbounded_String (Id),
                  Text   => To_Unbounded_String (Text),
                  Number => T.Begun));
      end if;
   end Begin_Call;

   procedure End_Call (T : in out Tracker; Id : String) is
      Index : constant Call_Vectors.Extended_Index := Place (T, Id);
   begin
      if Index /= Call_Vectors.No_Index then
         T.Open.Delete (Index);
      end if;
   end End_Call;

   --  A task Claude started. It has the text of the call that started it,
   --  which is still open then, or else its own description.
   procedure Begin_Task (T : in out Tracker; Event : JSON.Value) is
      Caller : constant Call_Vectors.Extended_Index :=
        Place (T, Text_Member (Event, "tool_use_id"));
      Text   : constant String :=
        (if Caller /= Call_Vectors.No_Index
         then To_String (T.Open.Element (Caller).Text)
         else Last_Actions.Short_Line (Text_Member (Event, "description")));
   begin
      Begin_Call (T, Text_Member (Event, "task_id"), Text);
   end Begin_Task;

   procedure Read_Claude (T : in out Tracker; Event : JSON.Value) is
      Subtype_Name : constant String := Text_Member (Event, "subtype");
      Content      : constant JSON.Value :=
        Object_Member (Object_Member (Event, "message"), "content");
   begin
      if Text_Member (Event, "type") = "system" then
         if Subtype_Name = "task_started" then
            Begin_Task (T, Event);
         elsif Subtype_Name = "task_notification" then
            End_Call (T, Text_Member (Event, "task_id"));
         end if;
      elsif JSON.Kind_Of (Content) = JSON.JSON_Array then
         for I in 1 .. JSON.Length (Content) loop
            declare
               Block : constant JSON.Value := JSON.Element (Content, I);
               Kind  : constant String := Text_Member (Block, "type");
            begin
               if Kind = "tool_use" then
                  Begin_Call
                    (T,
                     Text_Member (Block, "id"),
                     Last_Actions.Of_Call (T.Harness, Block));
               elsif Kind = "tool_result" then
                  End_Call (T, Text_Member (Block, "tool_use_id"));
               end if;
            end;
         end loop;
      end if;
   end Read_Claude;

   procedure Read_Codex (T : in out Tracker; Event : JSON.Value) is
      Kind : constant String := Text_Member (Event, "type");
      Item : constant JSON.Value := Object_Member (Event, "item");
      What : constant String := Text_Member (Item, "type");
      Text : constant String := Last_Actions.Of_Call (T.Harness, Item);
   begin
      if Kind = "item.completed" then
         End_Call (T, Text_Member (Item, "id"));

      --  These are no calls. The plan, `todo_list`, is begun once and
      --  completed only when the turn ends.
      elsif Kind = "item.started"
        and then What not in "todo_list" | "agent_message" | "reasoning"
      then
         Begin_Call
           (T, Text_Member (Item, "id"), (if Text /= "" then Text else What));
      end if;
   end Read_Codex;

   function Is_Heartbeat (Event : JSON.Value) return Boolean is
      Beat : constant JSON.Value := Object_Member (Event, "heartbeat");
   begin
      return
        Text_Member (Event, "type") = "tool_progress"
        and then JSON.Kind_Of (Beat) = JSON.JSON_Boolean
        and then JSON.As_Boolean (Beat);
   end Is_Heartbeat;

   --  Reads one whole line.
   procedure Take_Line (T : in out Tracker; Line : String) is
      Counts : Boolean :=
        (for some C of Line => C not in ' ' | ASCII.HT | ASCII.CR);

      procedure Read (Event : JSON.Value) is
      begin
         case T.Harness is
            when Harnesses.Claude   =>
               Counts := not Is_Heartbeat (Event);
               Read_Claude (T, Event);

            when Harnesses.Codex    =>
               Read_Codex (T, Event);

            when Harnesses.Opencode =>
               null;
         end case;
      end Read;
   begin
      Json_Lines.For_Each_Line (Line, Read'Access);
      if Counts then
         T.Count := T.Count + 1;
      end if;
   end Take_Line;

   procedure Take (T : in out Tracker; Output : String) is
      Start : Positive := Output'First;
   begin
      loop
         declare
            Stop : constant Natural :=
              (if Start > Output'Last
               then 0
               else
                 Ada.Strings.Fixed.Index
                   (Output (Start .. Output'Last), "" & ASCII.LF));
         begin
            exit when Stop = 0;
            Append (T.Rest, Output (Start .. Stop - 1));
            declare
               Line : constant String := To_String (T.Rest);
            begin
               T.Rest := Null_Unbounded_String;
               Take_Line (T, Line);
            end;
            Start := Stop + 1;
         end;
      end loop;
      Append (T.Rest, Output (Start .. Output'Last));
   end Take;

   function Lines (T : Tracker) return Natural
   is (T.Count);

   function Open_Call (T : Tracker) return Synapse.Core.Optional_Text.Option
   is (if T.Open.Is_Empty
       then Synapse.Core.Optional_Text.None
       else Synapse.Core.Optional_Text.Of_Value (T.Open.First_Element.Text));

   function Calls (T : Tracker) return Natural
   is (T.Begun);

   function Open_Number (T : Tracker) return Natural
   is (if T.Open.Is_Empty then 0 else T.Open.First_Element.Number);

end Synapse.Pipeline.Activities;
