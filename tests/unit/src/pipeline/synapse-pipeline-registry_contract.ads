with Synapse.Pipeline.Registry_Store;

--  What every registry store must do, checked by calling it. The ids used are
--  Prefix & "-a" and Prefix & "-b", so a store that already holds other
--  executions is left as it was.

package Synapse.Pipeline.Registry_Contract is

   procedure Check
     (S      : in out Registry_Store.Store'Class;
      Prefix : String);

   --  What a store must do about who holds an execution. Other_Holds makes
   --  another program hold the execution Id of the same records, and
   --  Other_Lets_Go makes it let go of it.
   procedure Check_Holding
     (S             : in out Registry_Store.Store'Class;
      Id            : String;
      Other_Holds   : not null access procedure;
      Other_Lets_Go : not null access procedure);

end Synapse.Pipeline.Registry_Contract;
