with Ada.Strings.Unbounded;

with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Open_Calls;

--  Who is at work in a session that runs headless, read from what its
--  harness prints: whether it prints anything, and which calls of the agent
--  have begun and have no result yet. A call without a result is a command,
--  a subagent or another tool that still runs, however quiet it is. Each
--  harness has a reader of its lines (`Activity_Readers`).

package Synapse.Pipeline.Activities is

   --  What has been read of the output of one session.
   type Tracker (Harness : Harnesses.Harness_Kind) is tagged private;

   --  Reads Output, what the harness has written since the last call. It may
   --  end inside a line, which is read when its rest has come.
   procedure Take (T : in out Tracker; Output : String);

   --  How many lines that count as output there were. A blank line does not
   --  count, nor does the heartbeat Claude prints every 30 seconds while a
   --  command runs. A line that is not JSON does.
   function Lines (T : Tracker) return Natural;

   --  The oldest call that has begun and has no result, as `Last_Actions`
   --  writes it; None when there is none.
   function Open_Call (T : Tracker) return Synapse.Core.Optional_Text.Option;

   --  The calls are numbered from 1 in the order they have begun. How many
   --  there were, and the number of the one Open_Call gives, 0 when there is
   --  none.
   function Calls (T : Tracker) return Natural;
   --  The number of the call Open_Call gives, 0 when there is none.
   function Open_Number (T : Tracker) return Natural;

   --  Whether the harness prints a call when it begins.
   function Shows_Calls (Harness : Harnesses.Harness_Kind) return Boolean;

private

   type Tracker (Harness : Harnesses.Harness_Kind) is tagged record
      --  The start of a line whose end has not come yet.
      Rest       : Ada.Strings.Unbounded.Unbounded_String;
      Count      : Natural := 0;
      Calls_Seen : Open_Calls.List;
   end record;

end Synapse.Pipeline.Activities;
