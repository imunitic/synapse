with Synapse.Core.JSON;
with Synapse.Pipeline.Open_Calls;

--  What the lines one harness writes, to its output and to its transcript,
--  say about the calls of the agent. Each line is one JSON object.

package Synapse.Pipeline.Activity_Readers is

   --  The JSON values lines and calls are read from.
   package JSON renames Synapse.Core.JSON;

   type Reader is interface;

   --  Whether the harness prints a call when it begins.
   function Shows_Calls (Item : Reader) return Boolean is abstract;

   --  Whether Event, a line of the output, is a sign of work.
   function Is_Output (Item : Reader; Event : JSON.Value) return Boolean
   is abstract;

   --  Opens and closes in Calls what Event, a line of the output, begins and
   --  ends.
   procedure Follow
     (Item  : Reader;
      Calls : in out Open_Calls.List;
      Event : JSON.Value) is abstract;

   --  Calls Note with each call that Event, a line of the transcript, holds.
   procedure For_Each_Call
     (Item  : Reader;
      Event : JSON.Value;
      Note  : not null access procedure (Call : JSON.Value)) is abstract;

   --  The action of one call as `Last_Actions` words it, whole; empty when
   --  Call is no action.
   function Action (Item : Reader; Call : JSON.Value) return String
   is abstract;

   --  The action of the tool Name, given the command and the file it was
   --  called with, and whether it is a tool that runs, edits or reads.
   function Tool_Action
     (Name, Command, Path : String; Runs, Edits, Reads : Boolean)
      return String;

end Synapse.Pipeline.Activity_Readers;
