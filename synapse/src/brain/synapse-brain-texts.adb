package body Synapse.Brain.Texts is

   function Shortened (Text : String; Most : Positive) return String is
      Last : Natural;
   begin
      if Text'Length <= Most then
         return Text;
      end if;
      Last := Text'First + Most - 1;
      while Last >= Text'First
        and then Character'Pos (Text (Last + 1)) in 16#80# .. 16#BF#
      loop
         Last := Last - 1;
      end loop;
      return Text (Text'First .. Last);
   end Shortened;

end Synapse.Brain.Texts;
