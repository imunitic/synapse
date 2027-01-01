with Synapse.Core.JSON;
with Synapse.Pipeline.Activity_Readers;
with Synapse.Pipeline.Open_Calls;

--  Claude's calls: a `tool_use` block opens one and the `tool_result` with
--  its id closes it. `task_started` and `task_notification` do the same for a
--  task, since a command in the background has its result at once and runs
--  on. The lines of a subagent are read as any other. The heartbeat printed
--  while a command runs is no sign of work.
package Synapse.Harness.Claude.Activity_Readers is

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

end Synapse.Harness.Claude.Activity_Readers;
