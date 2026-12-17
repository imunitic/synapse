with Ada.Strings.Unbounded;

package body Synapse.Pipeline.Contexts is

   use Ada.Strings.Unbounded;

   protected body Execution_Context is

      procedure Start
        (Id          : String;
         Description : Synapse.Core.JSON.Value;
         Initial     : States.State;
         Parent      : Inspection.Parent_Link := (others => <>);
         First_Event : Positive := 1;
         Started     : String := "") is
      begin
         Data.Execution_Id := To_Unbounded_String (Id);
         Data.Description := Description;
         Data.Run := Initial;
         Data.Events.Clear;
         Data.Attention := (others => <>);
         Data.Parent := Parent;
         Data.Command := (others => <>);
         Data.Started := To_Unbounded_String (Started);
         Data.Ended := Null_Unbounded_String;
         Next := First_Event;
      end Start;

      procedure Publish (Item : States.State; Ended : String := "") is
      begin
         Data.Run := Item;
         Data.Ended := To_Unbounded_String (Ended);
         if States.Is_Terminal (Item) then
            Data.Attention := (others => <>);
            Data.Command := (others => <>);
         end if;
      end Publish;

      procedure Set_Attention (Item : Inspection.Attention) is
      begin
         Data.Attention := Item;
      end Set_Attention;

      procedure Set_Command (Item : Inspection.Running_Command) is
      begin
         Data.Command := Item;
      end Set_Command;

      procedure Record_Event
        (Kind, Step : String; Detail : Synapse.Core.JSON.Value) is
      begin
         Data.Events.Append
           (Inspection.Event'
              (Sequence => Next, Kind => To_Unbounded_String (Kind),
               Step => To_Unbounded_String (Step), Detail => Detail));
         Next := Next + 1;
         if Natural (Data.Events.Length) > Inspection.Max_Events then
            Data.Events.Delete_First;
         end if;
      end Record_Event;

      function Current return Inspection.Snapshot is (Data);

   end Execution_Context;

end Synapse.Pipeline.Contexts;
