package body Synapse.Brain.Lists is

   --  The index of Id in Part, or 0.
   function Index_Of (Part : Member_Vectors.Vector; Id : String) return Natural
   is
   begin
      for I in Part.First_Index .. Part.Last_Index loop
         if Part (I).Id = Id then
            return I;
         end if;
      end loop;
      return 0;
   end Index_Of;

   procedure Add (L : in out List; Id, Episode : String) is
   begin
      if Position (L, Id) = 0 then
         L.Rear.Prepend
           (Member'(To_Unbounded_String (Id), To_Unbounded_String (Episode)));
      end if;
   end Add;

   procedure Used (L : in out List; Id, Episode : String) is
      In_Front : constant Natural := Index_Of (L.Front, Id);
      In_Rear  : constant Natural := Index_Of (L.Rear, Id);
      Moved    : Member;
   begin
      if In_Front > 0 then
         Moved := L.Front (In_Front);
         L.Front.Delete (In_Front);
         L.Front.Prepend (Moved);
      elsif In_Rear > 0 then
         Moved := L.Rear (In_Rear);
         L.Rear.Delete (In_Rear);
         if Moved.Episode = Episode then
            L.Rear.Prepend (Moved);
         else
            L.Front.Prepend (Moved);
         end if;
      end if;
   end Used;

   procedure Remove (L : in out List; Id : String) is
      In_Front : constant Natural := Index_Of (L.Front, Id);
      In_Rear  : constant Natural := Index_Of (L.Rear, Id);
   begin
      if In_Front > 0 then
         L.Front.Delete (In_Front);
      elsif In_Rear > 0 then
         L.Rear.Delete (In_Rear);
      end if;
   end Remove;

   procedure Join (L : in out List; Id, Into : String) is
      Place : constant Natural := Position (L, Id);
      Own   : constant Natural := Position (L, Into);

      --  Puts Moved where Id stands in Part, if it does.
      procedure Replace (Part : in out Member_Vectors.Vector; Moved : Member)
      is
         Found : constant Natural := Index_Of (Part, Id);
      begin
         if Found > 0 then
            Part.Replace_Element (Found, Moved);
         end if;
      end Replace;

      Moved : Member;
   begin
      if Place = 0 or else Own = 0 or else Place = Own then
         return;
      elsif Own < Place then
         Remove (L, Id);
      else
         Moved :=
           (if Index_Of (L.Front, Into) > 0
            then L.Front (Index_Of (L.Front, Into))
            else L.Rear (Index_Of (L.Rear, Into)));
         Remove (L, Into);
         Replace (L.Front, Moved);
         Replace (L.Rear, Moved);
      end if;
   end Join;

   function Evict
     (L : in out List; Size : Positive; How : Eviction; Seed : Natural)
      return String
   is
      use all type Eviction;

      Gone : Positive;
   begin
      while Natural (L.Front.Length) > Size / 2 loop
         L.Rear.Prepend (L.Front.Last_Element);
         L.Front.Delete_Last;
      end loop;
      if Natural (L.Front.Length) + Natural (L.Rear.Length) <= Size then
         return "";
      end if;

      --  The front part is no longer than Size, so the rear part is not empty.
      Gone :=
        (case How is
            when Oldest => L.Rear.Last_Index,
            when Random =>
              L.Rear.First_Index + Seed mod Natural (L.Rear.Length));
      return Id : constant String := To_String (L.Rear (Gone).Id) do
         L.Rear.Delete (Gone);
      end return;
   end Evict;

   function Position (L : List; Id : String) return Natural is
      In_Front : constant Natural := Index_Of (L.Front, Id);
      In_Rear  : constant Natural := Index_Of (L.Rear, Id);
   begin
      return
        (if In_Front > 0 then In_Front
         elsif In_Rear > 0 then Natural (L.Front.Length) + In_Rear
         else 0);
   end Position;

   function Places (L : List) return Place_Vectors.Vector is
   begin
      return Result : Place_Vectors.Vector do
         for M of L.Front loop
            Result.Append (Place'(M.Id, M.Episode, In_Front => True));
         end loop;
         for M of L.Rear loop
            Result.Append (Place'(M.Id, M.Episode, In_Front => False));
         end loop;
      end return;
   end Places;

   function From_Places (Items : Place_Vectors.Vector) return List is
   begin
      return L : List do
         for P of Items loop
            if P.In_Front then
               L.Front.Append (Member'(P.Id, P.Episode));
            else
               L.Rear.Append (Member'(P.Id, P.Episode));
            end if;
         end loop;
      end return;
   end From_Places;

end Synapse.Brain.Lists;
