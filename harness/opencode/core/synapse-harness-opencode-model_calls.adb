with Ada.Strings.Unbounded;

with Synapse.Brain.Json_Lines;
with Synapse.Core.Harnesses;

package body Synapse.Harness.Opencode.Model_Calls is

   use Ada.Strings.Unbounded;
   use Synapse.Brain.Json_Lines;
   use type Synapse.Brain.Json_Lines.JSON.Kind;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   function Program return Unbounded_String is
     (+Synapse.Core.Harnesses.Program_Of (Synapse.Core.Harnesses.Opencode));

   --  OpenCode has no option that takes the tools away, so every permission is
   --  denied.
   Settings : constant String := "{""permission"":{""*"":""deny""}}";

   overriding function Environment
     (Item : Caller) return Port.Variable_Vectors.Vector
   is ([(Name => +"OPENCODE_CONFIG_CONTENT", Value => +Settings)]);

   overriding function First_Command
     (Item : Caller) return Port.Maybe_Call
   is (Found => False);

   --  The prompt after `--`, so that it is never read as an option.
   overriding function Command_For
     (Item : Caller; Prompt, First_Output : String) return Port.Maybe_Call
   is
     (Found => True,
      Made  =>
        (Program   =>
           Program,
         Arguments =>
           [+"run", +"--standalone", +"--format", +"json", +"--archived",
            +"--", +Prompt],
         Input     => Null_Unbounded_String));

   overriding function First_Command_Problem
     (Item : Caller) return String
   is ("");

   --  The texts of the last message, put together.
   function Opencode_Said (Output : String) return Port.Said is
      Result  : Port.Said;
      Message : Unbounded_String;

      procedure Each (Line : JSON.Value) is
         Kind    : constant String := Text_Member (Line, "type");
         Part    : constant JSON.Value := Member (Line, "part");
         Tokens  : constant JSON.Value := Member (Part, "tokens");
         Cache   : constant JSON.Value := Member (Tokens, "cache");
         Problem : constant JSON.Value := Member (Line, "error");
      begin
         if Kind = "text" then
            if Message /= Text_Member (Part, "messageID") then
               Message := +Text_Member (Part, "messageID");
               Result.Answer := Null_Unbounded_String;
            end if;
            Append (Result.Answer, Text_Member (Part, "text"));
         elsif Kind = "step_finish"
           and then JSON.Kind_Of (Tokens) = JSON.JSON_Object
         then
            Port.Count_In (Result, Port.Number (Tokens, "input"));
            Port.Count_In (Result, Port.Number (Cache, "read"));
            Port.Count_In (Result, Port.Number (Cache, "write"));
            Port.Count_In (Result, Port.Number (Tokens, "output"));
         elsif Kind = "error" then
            Result.Failed := True;
            Result.Problem :=
              +Text_Member (Member (Problem, "data"), "message");
            if Result.Problem = "" then
               Result.Problem := +Text_Member (Problem, "message");
            end if;
            if Result.Problem = "" then
               Result.Problem := +Text_Member (Problem, "name");
            end if;
            Result.Refused :=
              Port.Number (Problem, "status") = Port.Too_Many_Requests;
         end if;
      end Each;
   begin
      For_Each_Line (Output, Each'Access);
      return Result;
   end Opencode_Said;

   overriding function Read
     (Item : Caller; Output : String) return Port.Said
   is (Opencode_Said (Output));

end Synapse.Harness.Opencode.Model_Calls;
