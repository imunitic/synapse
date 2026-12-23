with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Strings.Fixed;

with Synapse.Brain.Cues;
with Synapse.Brain.Fragments;
with Synapse.Brain.Lookups;

package body Synapse.Brain.Sleep_Choices is

   --  The fewest bytes of a rare word, and how many of them make a pair.
   Shortest      : constant := 4;
   Fewest_Shared : constant := 2;

   package Id_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps
       (String, Core.Text_Lists.Vector, "=" => Core.Text_Lists.Vectors."=");
   package Count_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Positive);

   function Pairs
     (B      : Base.Base;
      Past   : Sleep_History.History;
      Fresh  : Core.Text_Lists.Set;
      Common : Core.Text_Lists.Set) return Pair_Vectors.Vector
   is
      Most_Holders : constant Positive :=
        Positive'Max (5, Natural (B.Fragments.Length) / 50);

      --  By word, the ids in ascending order.
      Holders : Id_Maps.Map;

      --  By the key of the pair.
      Shared  : Count_Maps.Map;
      Result  : Pair_Vectors.Vector;

      function Since (Id : String) return Positive is
        (if Fresh.Contains (Id) then Positive'Last
         elsif Past.Known.Contains (Id) then Past.Known (Id).Since
         else 1);

      function May_Meet (Left, Right : String) return Boolean is
         L : constant Unbounded_String := B.Fragments (Left).Project;
         R : constant Unbounded_String := B.Fragments (Right).Project;
      begin
         return Lookups.Belongs (L, R) or else Lookups.Belongs (R, L);
      end May_Meet;

      procedure Count (Left, Right : String) is
         Key : constant String := Sleep_History.Pair_Key (Left, Right);
         P   : constant Pair :=
           (To_Unbounded_String (Left), To_Unbounded_String (Right),
            Positive'Max (Since (Left), Since (Right)));
      begin
         if not Shared.Contains (Key) then
            Shared.Insert (Key, 1);
         else
            Shared (Key) := Shared (Key) + 1;
            if Shared (Key) = Fewest_Shared
              and then May_Meet (Left, Right)
              and then
                (not Past.Compared.Contains (Key)
                 or else Past.Compared (Key) < P.Since)
            then
               Result.Append (P);
            end if;
         end if;
      end Count;

      function Goes_First (Left, Right : Pair) return Boolean is
        (if Left.Since /= Right.Since then Left.Since > Right.Since
         elsif Left.Left /= Right.Left then Left.Left < Right.Left
         else Left.Right < Right.Right);

      package Sorting is new Pair_Vectors.Generic_Sorting (Goes_First);
   begin
      for F of B.Fragments loop
         if not F.Guess then
            declare
               Words : Core.Text_Lists.Set;
               None  : Core.Text_Lists.Vector;
            begin
               for Word of Cues.Words_Of (To_String (F.Text)) loop
                  if Length (Word) >= Shortest
                    and then not Common.Contains (To_String (Word))
                  then
                     Words.Include (To_String (Word));
                  end if;
               end loop;
               for Word of Words loop
                  if not Holders.Contains (Word) then
                     Holders.Insert (Word, None);
                  end if;
                  Holders (Word).Append (F.Id);
               end loop;
            end;
         end if;
      end loop;
      for Ids of Holders loop
         if Natural (Ids.Length) <= Most_Holders then
            for I in 1 .. Ids.Last_Index loop
               for J in I + 1 .. Ids.Last_Index loop
                  Count (To_String (Ids (I)), To_String (Ids (J)));
               end loop;
            end loop;
         end if;
      end loop;
      Sorting.Sort (Result);
      return Result;
   end Pairs;

   function Far_Apart
     (B : Base.Base; Seed : String) return Core.Text_Lists.Vector
   is
      LF : constant Character := Character'Val (10);

      function Folder_Of (Locator : String) return String is
        (Locator
           (Locator'First
            .. Ada.Strings.Fixed.Index
                 (Locator, "/", Ada.Strings.Backward) - 1));

      function Place_Of (Id : Unbounded_String) return String is
        (To_String (B.Fragments (To_String (Id)).Project) & LF
         & Folder_Of (To_String (B.Fragments (To_String (Id)).Source)));

      --  The first fragment of each note, by a hash of the note and Seed.
      Shuffled : Id_Maps.Map;
      Seen     : Core.Text_Lists.Set;
      Result   : Core.Text_Lists.Vector;
   begin
      for F of B.Fragments loop
         declare
            Source : constant String := To_String (F.Source);
         begin
            if not F.Guess and then B.Items.Contains (Source)
              and then not Seen.Contains (Source)
            then
               Seen.Include (Source);
               Shuffled.Include
                 (Fragments.Short_Hash (Seed & LF & Source) & Source,
                  [F.Id]);
            end if;
         end;
      end loop;
      for Ids of Shuffled loop
         if Natural (Result.Length) < 2
           or else Place_Of (Result (1)) /= Place_Of (Result (2))
           or else Place_Of (Result (1)) /= Place_Of (Ids (1))
         then
            Result.Append (Ids (1));
         end if;
         if Natural (Result.Length) = 3 then
            return Result;
         end if;
      end loop;
      return Core.Text_Lists.Vectors.Empty_Vector;
   end Far_Apart;

end Synapse.Brain.Sleep_Choices;
