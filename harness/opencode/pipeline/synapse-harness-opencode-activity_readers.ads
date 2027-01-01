with Synapse.Core.JSON;
with Synapse.Pipeline.Activity_Readers;
with Synapse.Pipeline.Open_Calls;

--  OpenCode's calls: it prints one only with its result, as a `tool_use`
--  line, so none is ever open.
package Synapse.Harness.Opencode.Activity_Readers is

   type Reader is new Synapse.Pipeline.Activity_Readers.Reader
   with null record;

   overriding function Shows_Calls (Item : Reader) return Boolean;

   overriding function Is_Output
     (Item : Reader; Event : Synapse.Core.JSON.Value) return Boolean;

   overriding procedure Follow
     (Item  : Reader;
      Calls : in out Synapse.Pipeline.Open_Calls.List;
      Event : Synapse.Core.JSON.Value) is null;

   overriding procedure For_Each_Call
     (Item  : Reader;
      Event : Synapse.Core.JSON.Value;
      Note  : not null access procedure (Call : Synapse.Core.JSON.Value));

   overriding function Action
     (Item : Reader; Call : Synapse.Core.JSON.Value) return String;

end Synapse.Harness.Opencode.Activity_Readers;
