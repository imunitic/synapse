with Ada.Characters.Handling;

package body Synapse.Brain.Topics is

   use Ada.Characters.Handling;

   --  The fewest characters of a name that Is_Similar compares.
   Shortest : constant := 4;

   function Is_Similar (Left, Right : String) return Boolean is
      L : constant String := To_Lower (Left);
      R : constant String := To_Lower (Right);

      --  How many characters are the same at the start, and how many at the
      --  end of what is left.
      Front : Natural := 0;
      Back  : Natural := 0;
      Least : constant Natural := Natural'Min (L'Length, R'Length);
      Most  : constant Natural := Natural'Max (L'Length, R'Length);
   begin
      if Least < Shortest then
         return False;
      end if;
      while Front < Least and then L (L'First + Front) = R (R'First + Front)
      loop
         Front := Front + 1;
      end loop;
      while Back < Least - Front and then L (L'Last - Back) = R (R'Last - Back)
      loop
         Back := Back + 1;
      end loop;
      return
        Most - Front - Back <= 1
        or else
          (L'Length = R'Length and then Most - Front - Back = 2
           and then L (L'First + Front) = R (R'First + Front + 1)
           and then L (L'First + Front + 1) = R (R'First + Front));
   end Is_Similar;

end Synapse.Brain.Topics;
