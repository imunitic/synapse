with Ada.Containers.Vectors;

--  Builds a JSON array or object one item at a time: collect the elements or
--  members in a list, then make the value from the list. The lists are here
--  and not in Synapse.Core.JSON because a list of Values can only be declared
--  once Value is fully defined, which is after that package's spec.

package Synapse.Core.JSON.Builders with
  SPARK_Mode => Off
is

   --  The elements of an array being built.
   package Value_Lists is new Ada.Containers.Vectors (Positive, Value);

   --  The members of an object being built.
   package Member_Lists is new Ada.Containers.Vectors (Positive, Member);

   --  The array of Items, in their order.
   function To_Array (Items : Value_Lists.Vector) return Value;

   --  The object of Members, in their order.
   function To_Object (Members : Member_Lists.Vector) return Value;

   --  Appends the member `Key: Item` to Members.
   procedure Add
     (Members : in out Member_Lists.Vector; Key : String; Item : Value);

end Synapse.Core.JSON.Builders;
