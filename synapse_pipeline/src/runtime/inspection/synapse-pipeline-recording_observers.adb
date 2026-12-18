with Ada.Strings.Unbounded;

with Synapse.Pipeline.Inspection;
with Synapse.Pipeline.Timestamps;

package body Synapse.Pipeline.Recording_Observers is

   overriding
   procedure Waiting
     (O : in out Recording_Observer; Step, Reason : String) is
   begin
      O.Recorder.Attend (Step, Inspection.Waiting, Reason);
   end Waiting;

   overriding
   procedure Resumed (O : in out Recording_Observer; Step : String) is
   begin
      O.Recorder.Attend (Step, Inspection.Running);
   end Resumed;

   overriding
   procedure Call_Open
     (O : in out Recording_Observer; Call : Session_Watches.Running_Call)
   is
      use Ada.Strings.Unbounded;
   begin
      O.Recorder.Follow_Command
        ((Text           => Call.Text,
          Since          =>
            To_Unbounded_String (Timestamps.Image (Call.Since)),
          Cpu_Idle_Since =>
            (if Call.Idle_Since.Found
             then
               To_Unbounded_String (Timestamps.Image (Call.Idle_Since.Value))
             else Null_Unbounded_String)));
   end Call_Open;

   overriding
   procedure Call_Ended (O : in out Recording_Observer) is
   begin
      O.Recorder.Follow_Command ((others => <>));
   end Call_Ended;

end Synapse.Pipeline.Recording_Observers;
