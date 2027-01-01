package body Synapse.Brain.Agents.Model_Callers is

   use Json_Lines;
   use type Json_Lines.JSON.Kind;

   function Number
     (Item : Json_Lines.JSON.Value; Key : String) return Natural
   is
      Given : constant JSON.Value := Member (Item, Key);
   begin
      return
        (if JSON.Kind_Of (Given) /= JSON.JSON_Integer then 0
         else
           Natural
             (Long_Long_Integer'Max
                (0,
                 Long_Long_Integer'Min
                   (JSON.As_Integer (Given),
                    Long_Long_Integer (Natural'Last)))));
   end Number;

   procedure Count_In (Result : in out Said; Tokens : Natural) is
   begin
      Result.Reported := True;
      Result.Tokens :=
        (if Tokens > Natural'Last - Result.Tokens then Natural'Last
         else Result.Tokens + Tokens);
   end Count_In;

end Synapse.Brain.Agents.Model_Callers;
