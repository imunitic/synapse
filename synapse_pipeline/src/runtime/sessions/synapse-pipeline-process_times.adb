package body Synapse.Pipeline.Process_Times is

   function Descendants
     (Every : Process_Vectors.Vector; Pid : Positive)
      return Process_Vectors.Vector
   is
      Result : Process_Vectors.Vector;

      function Is_In (Wanted : Natural) return Boolean
      is (for some Item of Result => Item.Pid = Wanted);

      --  Adds what Parent has started. A process that is there already is
      --  left out, so ids that were used again make no endless loop.
      procedure Add_Children (Parent : Natural) is
      begin
         for Item of Every loop
            if Item.Parent = Parent
              and then Item.Pid /= Pid
              and then not Is_In (Item.Pid)
            then
               Result.Append (Item);
            end if;
         end loop;
      end Add_Children;

      Next : Positive := 1;
   begin
      Add_Children (Pid);
      while Next <= Result.Last_Index loop
         declare
            Parent : constant Natural := Result (Next).Pid;
         begin
            Add_Children (Parent);
         end;
         Next := Next + 1;
      end loop;
      return Result;
   end Descendants;

end Synapse.Pipeline.Process_Times;
