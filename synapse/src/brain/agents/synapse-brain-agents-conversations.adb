with Synapse.Brain.Experiences;

package body Synapse.Brain.Agents.Conversations is

   function Time_Of (T : Turn) return Unbounded_String is
      Seconds : constant Unbounded_String := Head (T.At_Time, 19) & "Z";
   begin
      return
        (if Experiences.Instant (Seconds) = Experiences.No_Time
         then Null_Unbounded_String
         else Seconds);
   end Time_Of;

   function Goes_On_After
     (Turns : Turn_Vectors.Vector; Count : Natural) return Boolean is
     (for some I in Count + 1 .. Turns.Last_Index =>
        Turns (I).Kind in Person | Command);

end Synapse.Brain.Agents.Conversations;
