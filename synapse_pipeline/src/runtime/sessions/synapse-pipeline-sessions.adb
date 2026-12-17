package body Synapse.Pipeline.Sessions is

   function Request_For
     (Item           : Resolved.Step;
      Run            : States.State;
      Settings       : Configs.Config;
      Attempt        : Positive := 1;
      Declared_Input : Synapse.Core.JSON.Value :=
        Synapse.Core.JSON.Null_Value;
      Refused        : Synapse.Core.Text_Lists.Vector :=
        Synapse.Core.Text_Lists.Vectors.Empty_Vector) return Session_Request
   is
     (Step            => Item,
      Initial_Input   => Run.Initial_Input,
      Previous_Output => Run.Previous_Output,
      Settings        => Settings,
      Pipeline        => Run.Pipeline,
      Declared_Input  => Declared_Input,
      Refused         => Refused,
      Timeout_Seconds =>
        (if Item.Timeout_Seconds > 0 then Item.Timeout_Seconds
         else Settings.Default_Timeout_Seconds),
      Idle_Seconds    =>
        (if Item.Idle_Seconds > 0 then Item.Idle_Seconds
         else Settings.Default_Idle_Seconds),
      Command_Seconds =>
        (if Item.Command_Seconds > 0 then Item.Command_Seconds
         else Settings.Default_Command_Seconds),
      Attempt         => Attempt,
      Visit           => Run.Steps_Run + 1,
      Execution_Id    => <>,
      Instructions    => <>,
      Last_Result     => <>,
      Child           => <>,
      Caught          => Run.Caught,
      Earlier         => <>,
      After_Quota     => <>);

   function Success
     (Item       : Envelopes.Envelope;
      Used       : Usage_Report := (others => <>);
      Transcript : Synapse.Core.Optional_Text.Option :=
        Synapse.Core.Optional_Text.None) return Session_Result
   is
     (Succeeded  => True, Usage => Used, Transcript => Transcript,
      Result     => Item);

   function Failed
     (Item       : Failures.Failure;
      Used       : Usage_Report := (others => <>);
      Transcript : Synapse.Core.Optional_Text.Option :=
        Synapse.Core.Optional_Text.None) return Session_Result
   is
     (Succeeded  => False, Usage => Used, Transcript => Transcript,
      Failure    => Item);

end Synapse.Pipeline.Sessions;
