with Ada.Strings.Unbounded;

with Synapse.Brain.Json_Lines;
with Synapse.Core.Harnesses;

package body Synapse.Harness.Claude.Model_Calls is

   use Ada.Strings.Unbounded;
   use Synapse.Brain.Json_Lines;
   use type Synapse.Brain.Json_Lines.JSON.Kind;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   function Program return Unbounded_String is
     (+Synapse.Core.Harnesses.Program_Of (Synapse.Core.Harnesses.Claude));

   overriding function Environment
     (Item : Caller) return Port.Variable_Vectors.Vector
   is (Port.Variable_Vectors.Empty_Vector);

   overriding function First_Command
     (Item : Caller) return Port.Maybe_Call
   is (Found => False);

   overriding function Command_For
     (Item : Caller; Prompt, First_Output : String) return Port.Maybe_Call
   is
     (Found => True,
      Made  =>
        (Program   =>
           Program,
         Arguments =>
           [+"-p", +"--output-format", +"json",
            +"--no-session-persistence", +"--tools", +"",
            +"--strict-mcp-config", +"--setting-sources", +"",
            +"--disable-slash-commands"],
         Input     => +Prompt));

   overriding function First_Command_Problem
     (Item : Caller) return String
   is ("");

   --  One `result` object.
   function Claude_Said (Output : String) return Port.Said is
      Result : Port.Said;

      procedure Each (Line : JSON.Value) is
         Usage : constant JSON.Value := Member (Line, "usage");
      begin
         if Text_Member (Line, "type") /= "result" then
            return;
         end if;
         Result.Answer := +Text_Member (Line, "result");
         if JSON.Kind_Of (Usage) = JSON.JSON_Object then
            Port.Count_In
              (Result, Port.Number (Usage, "input_tokens"));
            Port.Count_In
              (Result, Port.Number (Usage, "cache_creation_input_tokens"));
            Port.Count_In
              (Result, Port.Number (Usage, "cache_read_input_tokens"));
            Port.Count_In
              (Result, Port.Number (Usage, "output_tokens"));
         end if;
         if Is_Set (Line, "is_error") then
            Result.Failed := True;
            Result.Problem :=
              (if Result.Answer /= "" then Result.Answer
               else +Text_Member (Line, "subtype"));
            Result.Refused :=
              Port.Number (Line, "api_error_status") = Port.Too_Many_Requests;
         end if;
      end Each;
   begin
      For_Each_Line (Output, Each'Access);
      return Result;
   end Claude_Said;

   overriding function Read
     (Item : Caller; Output : String) return Port.Said
   is (Claude_Said (Output));

end Synapse.Harness.Claude.Model_Calls;
