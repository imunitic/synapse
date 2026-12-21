package body Synapse.Core.JSON.Builders with
  SPARK_Mode => Off
is

   function To_Array (Items : Value_Lists.Vector) return Value is
      Result : Value_Array (1 .. Natural (Items.Length));
   begin
      for I in Result'Range loop
         Result (I) := Items (I);
      end loop;
      return Make_Array (Result);
   end To_Array;

   function To_Object (Members : Member_Lists.Vector) return Value is
      Result : Member_Array (1 .. Natural (Members.Length));
   begin
      for I in Result'Range loop
         Result (I) := Members (I);
      end loop;
      return Make_Object (Result);
   end To_Object;

   procedure Add
     (Members : in out Member_Lists.Vector; Key : String; Item : Value) is
   begin
      Members.Append
        (Member'
           (Key  => Ada.Strings.Unbounded.To_Unbounded_String (Key),
            Item => Item));
   end Add;

end Synapse.Core.JSON.Builders;
