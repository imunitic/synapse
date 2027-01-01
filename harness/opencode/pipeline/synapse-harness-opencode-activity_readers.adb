with Synapse.Pipeline.Json_Lines;

package body Synapse.Harness.Opencode.Activity_Readers is

   package JSON renames Synapse.Core.JSON;

   function Text_Member (Item : JSON.Value; Key : String) return String
   renames Synapse.Pipeline.Json_Lines.Text_Member;

   function Object_Member (Item : JSON.Value; Key : String) return JSON.Value
   renames Synapse.Pipeline.Json_Lines.Object_Member;

   function Either (First, Second : String) return String is
     (if First /= "" then First else Second);

   --  The action of Part, the part of one of OpenCode's `tool_use` lines.
   function Opencode_Call (Part : JSON.Value) return String is
      Name  : constant String := Text_Member (Part, "tool");
      Input : constant JSON.Value :=
        Object_Member (Object_Member (Part, "state"), "input");
   begin
      return
        Synapse.Pipeline.Activity_Readers.Tool_Action
          (Name    => Name,
           Command => Text_Member (Input, "command"),
           Path    =>
             Either
               (Text_Member (Input, "filePath"), Text_Member (Input, "path")),
           Runs    => Name in "bash" | "shell",
           Edits   => Name in "edit" | "write" | "patch",
           Reads   => Name = "read");
   end Opencode_Call;

   overriding function Shows_Calls (Item : Reader) return Boolean is
      pragma Unreferenced (Item);
   begin
      return False;
   end Shows_Calls;

   overriding function Is_Output
     (Item : Reader; Event : Synapse.Core.JSON.Value) return Boolean
   is
      pragma Unreferenced (Item, Event);
   begin
      return True;
   end Is_Output;

   overriding procedure For_Each_Call
     (Item  : Reader;
      Event : Synapse.Core.JSON.Value;
      Note  : not null access procedure (Call : Synapse.Core.JSON.Value))
   is
      pragma Unreferenced (Item);
   begin
      if Text_Member (Event, "type") = "tool_use" then
         Note (Object_Member (Event, "part"));
      end if;
   end For_Each_Call;

   overriding function Action
     (Item : Reader; Call : Synapse.Core.JSON.Value) return String
   is
      pragma Unreferenced (Item);
   begin
      return Opencode_Call (Call);
   end Action;

end Synapse.Harness.Opencode.Activity_Readers;
