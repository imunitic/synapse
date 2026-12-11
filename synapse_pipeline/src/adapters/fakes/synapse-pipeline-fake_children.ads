with Ada.Containers.Vectors;

with Synapse.Pipeline.Child_Runs;

--  A child runner that starts nothing: it keeps every request it is given
--  and answers each with the next result it was told to give, the last one
--  again when they run out.

package Synapse.Pipeline.Fake_Children is

   package Request_Vectors is new Ada.Containers.Vectors
     (Positive, Child_Runs.Child_Request, Child_Runs."=");

   package Result_Vectors is new Ada.Containers.Vectors
     (Positive, Child_Runs.Child_Result, Child_Runs."=");

   type Fake_Children is limited new Child_Runs.Child_Runner with record
      Requests : Request_Vectors.Vector;

      --  Answered in order. With none at all, every child fails before it
      --  starts.
      Results  : Result_Vectors.Vector;
   end record;

   overriding
   function Run_Child
     (R : in out Fake_Children; Request : Child_Runs.Child_Request)
      return Child_Runs.Child_Result;

end Synapse.Pipeline.Fake_Children;
