with Ada.Strings.Fixed;

with Synapse.Pipeline.Json_Lines;
with Synapse.Pipeline.Last_Actions;

package body Synapse.Harness.Codex.Activity_Readers is

   package JSON renames Synapse.Core.JSON;

   use type JSON.Kind;

   function Text_Member (Item : JSON.Value; Key : String) return String
   renames Synapse.Pipeline.Json_Lines.Text_Member;

   function Object_Member (Item : JSON.Value; Key : String) return JSON.Value
   renames Synapse.Pipeline.Json_Lines.Object_Member;

   --  The command a shell runs, for a command Codex runs through one:
   --  `/bin/zsh -lc "ls -la"` is `ls -la`.
   function Unwrapped (Command : String) return String is
      Space : constant Natural := Ada.Strings.Fixed.Index (Command, " ");
   begin
      if Space = 0 then
         return Command;
      end if;
      declare
         Program : constant String := Command (Command'First .. Space - 1);
         Rest    : constant String := Command (Space + 1 .. Command'Last);
      begin
         if not (Ada.Strings.Fixed.Tail (Program, 2) = "sh")
           or else not (Ada.Strings.Fixed.Head (Rest, 4) = "-lc "
                        or else Ada.Strings.Fixed.Head (Rest, 3) = "-c ")
         then
            return Command;
         end if;
         declare
            Inner : constant String :=
              Rest (Ada.Strings.Fixed.Index (Rest, " ") + 1 .. Rest'Last);
         begin
            if Inner'Length > 1
              and then Inner (Inner'First) in '"' | '''
              and then Inner (Inner'Last) = Inner (Inner'First)
            then
               return Inner (Inner'First + 1 .. Inner'Last - 1);
            end if;
            return Inner;
         end;
      end;
   end Unwrapped;

   --  The action of Item, an item of Codex.
   function Codex_Call (Item : JSON.Value) return String is
      What    : constant String := Text_Member (Item, "type");
      Command : constant String := Text_Member (Item, "command");
      Changes : constant JSON.Value := Object_Member (Item, "changes");
   begin
      if What = "command_execution" and then Command /= "" then
         return "running " & Unwrapped (Command);
      elsif What = "file_change"
        and then JSON.Kind_Of (Changes) = JSON.JSON_Array
        and then JSON.Length (Changes) > 0
        and then Text_Member (JSON.Element (Changes, 1), "path") /= ""
      then
         return
           "editing " & Text_Member (JSON.Element (Changes, 1), "path");
      end if;
      return "";
   end Codex_Call;

   overriding function Shows_Calls (Item : Reader) return Boolean is
      pragma Unreferenced (Item);
   begin
      return True;
   end Shows_Calls;

   overriding function Is_Output
     (Item : Reader; Event : Synapse.Core.JSON.Value) return Boolean
   is
      pragma Unreferenced (Item, Event);
   begin
      return True;
   end Is_Output;

   overriding procedure Follow
     (Item  : Reader;
      Calls : in out Synapse.Pipeline.Open_Calls.List;
      Event : Synapse.Core.JSON.Value)
   is
      Kind  : constant String := Text_Member (Event, "type");
      Found : constant JSON.Value := Object_Member (Event, "item");
      What  : constant String := Text_Member (Found, "type");
      Text  : constant String :=
        Synapse.Pipeline.Last_Actions.Short_Line (Item.Action (Found));
   begin
      if Kind = "item.completed" then
         Calls.End_Call (Text_Member (Found, "id"));

      --  These are no calls. The plan, `todo_list`, is begun once and
      --  completed only when the turn ends.
      elsif Kind = "item.started"
        and then What not in "todo_list" | "agent_message" | "reasoning"
      then
         Calls.Begin_Call
           (Text_Member (Found, "id"), (if Text /= "" then Text else What));
      end if;
   end Follow;

   overriding procedure For_Each_Call
     (Item  : Reader;
      Event : Synapse.Core.JSON.Value;
      Note  : not null access procedure (Call : Synapse.Core.JSON.Value))
   is
      pragma Unreferenced (Item);
   begin
      if Text_Member (Event, "type") in "item.started" | "item.completed" then
         Note (Object_Member (Event, "item"));
      end if;
   end For_Each_Call;

   overriding function Action
     (Item : Reader; Call : Synapse.Core.JSON.Value) return String
   is
      pragma Unreferenced (Item);
   begin
      return Codex_Call (Call);
   end Action;

end Synapse.Harness.Codex.Activity_Readers;
