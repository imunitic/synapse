with Ada.Strings.Unbounded;

package body Synapse.Pipeline.Fake_Children is

   use Ada.Strings.Unbounded;

   overriding
   function Run_Child
     (R : in out Fake_Children; Request : Child_Runs.Child_Request)
      return Child_Runs.Child_Result
   is
      Taken : constant Natural := Natural (R.Requests.Length);
   begin
      R.Requests.Append (Request);
      if R.Results.Is_Empty then
         return
           (Ending       => Child_Runs.Child_Failed,
            Pipeline     => Request.Pipeline,
            Execution_Id => Null_Unbounded_String,
            Failure      =>
              (Message =>
                 To_Unbounded_String ("the fake has no child to run"),
               others  => <>));
      end if;
      return R.Results (Natural'Min (Taken + 1, Natural (R.Results.Length)));
   end Run_Child;

end Synapse.Pipeline.Fake_Children;
