--  The one question to Codex: the prompt on standard input, in a read-only
--  sandbox, with its tools and MCP servers switched off.

with Synapse.Brain.Agents.Model_Callers;

package Synapse.Harness.Codex.Model_Calls is

   package Port renames Synapse.Brain.Agents.Model_Callers;

   type Caller is new Port.Caller with null record;

   overriding function Environment
     (Item : Caller) return Port.Variable_Vectors.Vector;

   overriding function First_Command (Item : Caller) return Port.Maybe_Call;

   overriding function Command_For
     (Item : Caller; Prompt, First_Output : String) return Port.Maybe_Call;

   overriding function First_Command_Problem (Item : Caller) return String;

   overriding function Read
     (Item : Caller; Output : String) return Port.Said;

end Synapse.Harness.Codex.Model_Calls;
