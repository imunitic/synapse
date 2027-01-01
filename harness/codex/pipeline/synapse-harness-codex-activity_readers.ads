with Synapse.Core.JSON;
with Synapse.Pipeline.Activity_Readers;
with Synapse.Pipeline.Open_Calls;

--  Codex's calls: `item.started` opens one and `item.completed` closes it.
--  The actions are its `command_execution` and `file_change` items.
package Synapse.Harness.Codex.Activity_Readers is

   type Reader is new Synapse.Pipeline.Activity_Readers.Reader
   with null record;

   overriding function Shows_Calls (Item : Reader) return Boolean;

   overriding function Is_Output
     (Item : Reader; Event : Synapse.Core.JSON.Value) return Boolean;

   overriding procedure Follow
     (Item  : Reader;
      Calls : in out Synapse.Pipeline.Open_Calls.List;
      Event : Synapse.Core.JSON.Value);

   overriding procedure For_Each_Call
     (Item  : Reader;
      Event : Synapse.Core.JSON.Value;
      Note  : not null access procedure (Call : Synapse.Core.JSON.Value));

   overriding function Action
     (Item : Reader; Call : Synapse.Core.JSON.Value) return String;

end Synapse.Harness.Codex.Activity_Readers;
