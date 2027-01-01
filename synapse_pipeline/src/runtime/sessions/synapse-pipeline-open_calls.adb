package body Synapse.Pipeline.Open_Calls is

   use Ada.Strings.Unbounded;

   --  The place of the open call Id, or No_Index.
   function Place (Calls : List; Id : String)
      return Call_Vectors.Extended_Index is
   begin
      for I in Calls.Open.First_Index .. Calls.Open.Last_Index loop
         if Calls.Open (I).Id = Id then
            return I;
         end if;
      end loop;
      return Call_Vectors.No_Index;
   end Place;

   procedure Begin_Call (Calls : in out List; Id, Text : String) is
   begin
      if Id /= "" and then Place (Calls, Id) = Call_Vectors.No_Index then
         Calls.Count := Calls.Count + 1;
         Calls.Open.Append
           (Call'(Id     => To_Unbounded_String (Id),
                  Text   => To_Unbounded_String (Text),
                  Number => Calls.Count));
      end if;
   end Begin_Call;

   procedure End_Call (Calls : in out List; Id : String) is
      Index : constant Call_Vectors.Extended_Index := Place (Calls, Id);
   begin
      if Index /= Call_Vectors.No_Index then
         Calls.Open.Delete (Index);
      end if;
   end End_Call;

   function Text_Of
     (Calls : List; Id : String) return Synapse.Core.Optional_Text.Option
   is
      Index : constant Call_Vectors.Extended_Index := Place (Calls, Id);
   begin
      return
        (if Index = Call_Vectors.No_Index then Synapse.Core.Optional_Text.None
         else Synapse.Core.Optional_Text.Of_Value
                (Calls.Open.Element (Index).Text));
   end Text_Of;

   function Oldest (Calls : List) return Synapse.Core.Optional_Text.Option
   is (if Calls.Open.Is_Empty
       then Synapse.Core.Optional_Text.None
       else Synapse.Core.Optional_Text.Of_Value
              (Calls.Open.First_Element.Text));

   function Begun (Calls : List) return Natural
   is (Calls.Count);

   function Oldest_Number (Calls : List) return Natural
   is (if Calls.Open.Is_Empty then 0 else Calls.Open.First_Element.Number);

end Synapse.Pipeline.Open_Calls;
