package body Synapse.Pipeline.Fake_Process_Times is

   overriding
   function Below
     (R : in out Fake_Reader; Pid : Positive)
      return Process_Times.Process_Vectors.Vector is
   begin
      R.Asked := R.Asked + 1;
      R.Pid := Pid;
      if R.Samples.Is_Empty then
         return Process_Times.Process_Vectors.Empty_Vector;
      end if;
      return R.Samples (Positive'Min (R.Asked, R.Samples.Last_Index));
   end Below;

end Synapse.Pipeline.Fake_Process_Times;
