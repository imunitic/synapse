with Ada.Strings.Unbounded;

with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Json_Lines;
with Synapse.Pipeline.Last_Actions;

package body Synapse.Harness.Claude.Activity_Readers is

   package JSON renames Synapse.Core.JSON;

   use type JSON.Kind;

   function Text_Member (Item : JSON.Value; Key : String) return String
   renames Synapse.Pipeline.Json_Lines.Text_Member;

   function Object_Member (Item : JSON.Value; Key : String) return JSON.Value
   renames Synapse.Pipeline.Json_Lines.Object_Member;

   use Ada.Strings.Unbounded;

   --  The action of Block, a block of one of Claude's messages.
   function Claude_Call (Block : JSON.Value) return String is
      Name  : constant String := Text_Member (Block, "name");
      Input : constant JSON.Value := Object_Member (Block, "input");
   begin
      if Text_Member (Block, "type") /= "tool_use" or else Name = "" then
         return "";
      end if;
      return
        Synapse.Pipeline.Activity_Readers.Tool_Action
          (Name    => Name,
           Command => Text_Member (Input, "command"),
           Path    => Text_Member (Input, "file_path"),
           Runs    => Name = "Bash",
           Edits   => Name in "Edit" | "Write",
           Reads   => Name = "Read");
   end Claude_Call;

   --  A task Claude started. It has the text of the call that started it,
   --  which is still open then, or else its own description.
   procedure Begin_Task
     (Calls : in out Synapse.Pipeline.Open_Calls.List; Event : JSON.Value)
   is
      Caller : constant Synapse.Core.Optional_Text.Option :=
        Calls.Text_Of (Text_Member (Event, "tool_use_id"));
   begin
      Calls.Begin_Call
        (Text_Member (Event, "task_id"),
         (if Caller.Found then To_String (Caller.Value)
          else Synapse.Pipeline.Last_Actions.Short_Line
                 (Text_Member (Event, "description"))));
   end Begin_Task;

   overriding function Shows_Calls (Item : Reader) return Boolean is
      pragma Unreferenced (Item);
   begin
      return True;
   end Shows_Calls;

   overriding function Is_Output
     (Item : Reader; Event : Synapse.Core.JSON.Value) return Boolean
   is
      pragma Unreferenced (Item);
      Beat : constant JSON.Value := Object_Member (Event, "heartbeat");
   begin
      return
        not (Text_Member (Event, "type") = "tool_progress"
             and then JSON.Kind_Of (Beat) = JSON.JSON_Boolean
             and then JSON.As_Boolean (Beat));
   end Is_Output;

   overriding procedure Follow
     (Item  : Reader;
      Calls : in out Synapse.Pipeline.Open_Calls.List;
      Event : Synapse.Core.JSON.Value)
   is
      Subtype_Name : constant String := Text_Member (Event, "subtype");
      Content      : constant JSON.Value :=
        Object_Member (Object_Member (Event, "message"), "content");
   begin
      if Text_Member (Event, "type") = "system" then
         if Subtype_Name = "task_started" then
            Begin_Task (Calls, Event);
         elsif Subtype_Name = "task_notification" then
            Calls.End_Call (Text_Member (Event, "task_id"));
         end if;
      elsif JSON.Kind_Of (Content) = JSON.JSON_Array then
         for I in 1 .. JSON.Length (Content) loop
            declare
               Block : constant JSON.Value := JSON.Element (Content, I);
               Kind  : constant String := Text_Member (Block, "type");
            begin
               if Kind = "tool_use" then
                  Calls.Begin_Call
                    (Text_Member (Block, "id"),
                     Synapse.Pipeline.Last_Actions.Short_Line
                       (Item.Action (Block)));
               elsif Kind = "tool_result" then
                  Calls.End_Call (Text_Member (Block, "tool_use_id"));
               end if;
            end;
         end loop;
      end if;
   end Follow;

   overriding procedure For_Each_Call
     (Item  : Reader;
      Event : Synapse.Core.JSON.Value;
      Note  : not null access procedure (Call : Synapse.Core.JSON.Value))
   is
      pragma Unreferenced (Item);
      Content : constant JSON.Value :=
        Object_Member (Object_Member (Event, "message"), "content");
   begin
      if Text_Member (Event, "type") = "assistant"
        and then JSON.Kind_Of (Content) = JSON.JSON_Array
      then
         for I in 1 .. JSON.Length (Content) loop
            Note (JSON.Element (Content, I));
         end loop;
      end if;
   end For_Each_Call;

   overriding function Action
     (Item : Reader; Call : Synapse.Core.JSON.Value) return String
   is
      pragma Unreferenced (Item);
   begin
      return Claude_Call (Call);
   end Action;

end Synapse.Harness.Claude.Activity_Readers;
