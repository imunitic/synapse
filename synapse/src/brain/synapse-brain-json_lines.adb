with Ada.Strings.Fixed;

package body Synapse.Brain.Json_Lines is

   LF : constant Character := Character'Val (10);

   procedure For_Each_Line
     (Text : String; Each : not null access procedure (Line : JSON.Value))
   is
      From : Positive := Text'First;
      Stop : Natural;
   begin
      while From <= Text'Last loop
         Stop := Ada.Strings.Fixed.Index (Text, [1 => LF], From);
         if Stop = 0 then
            Stop := Text'Last + 1;
         end if;
         declare
            Parsed : constant JSON.Parse_Result :=
              JSON.Parse (Text (From .. Stop - 1));
         begin
            if Parsed.Ok and then JSON.Kind_Of (Parsed.Item) = JSON.JSON_Object
            then
               Each (Parsed.Item);
            end if;
         end;
         From := Stop + 1;
      end loop;
   end For_Each_Line;

end Synapse.Brain.Json_Lines;
