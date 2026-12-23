with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Strings.Unbounded;

with Synapse.Brain.Cues;
with Synapse.Brain.Naps;

package body Synapse.Brain.Uses is

   use Ada.Strings.Unbounded;

   --  The fewest characters of a word that is neither a name nor an option,
   --  and how many of them make a use.
   Shortest     : constant := 4;
   Fewest_Plain : constant := 2;

   package Count_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps (String, Natural);

   function Is_Option (Word : String) return Boolean is
     (Word'Length >= 4
      and then Word (Word'First .. Word'First + 1) = "--");

   --  Whether Word is enough by itself.
   function Is_Strong (Word : String) return Boolean is
     (Cues.Is_Marked (Word) or else Is_Option (Word));

   function Telling_Words
     (Text : String; Common : Core.Text_Lists.Set) return Core.Text_Lists.Set
   is
      Result : Core.Text_Lists.Set;
   begin
      for Item of Cues.Words_Of (Text) loop
         declare
            Word : constant String := To_String (Item);
         begin
            if Is_Strong (Word)
              or else
                (Naps.Characters (Word) >= Shortest
                 and then not Common.Contains (Word))
            then
               Result.Include (Word);
            end if;
         end;
      end loop;
      return Result;
   end Telling_Words;

   function Telling_Words (Text : String) return Core.Text_Lists.Set is
     (Telling_Words (Text, Naps.Common_Words));

   function Already_In
     (F : Fragments.Fragment; Text : String) return Core.Text_Lists.Set
   is
      Common : constant Core.Text_Lists.Set := Naps.Common_Words;
   begin
      return
        Telling_Words (To_String (F.Text), Common).Intersection
          (Telling_Words (Text, Common));
   end Already_In;

   function Acted_On
     (B : Base.Base; Episode, Action : String)
      return Core.Text_Lists.Vector
   is
      Common       : constant Core.Text_Lists.Set := Naps.Common_Words;
      Acting       : constant Core.Text_Lists.Set :=
        Telling_Words (Action, Common);
      Most_Holders : constant Positive :=
        Positive'Max (5, Natural (B.Fragments.Length) / 50);

      --  By fragment id, its words that are new in Action.
      Fresh : Base.Waiting_Maps.Map;

      --  How many fragments hold each word in Fresh.
      Holders : Count_Maps.Map;

      function Is_Enough (Words : Core.Text_Lists.Set) return Boolean is
         Plain : Natural := 0;
      begin
         for Word of Words loop
            if Holders (Word) <= Most_Holders then
               if Is_Strong (Word) then
                  return True;
               end if;
               Plain := Plain + 1;
            end if;
         end loop;
         return Plain >= Fewest_Plain;
      end Is_Enough;

      Result : Core.Text_Lists.Vector;
   begin
      if Acting.Is_Empty or else not B.Episodes.Contains (Episode) then
         return Result;
      end if;
      for C in B.Episodes (Episode).Waiting.Iterate loop
         declare
            Id    : constant String := Base.Waiting_Maps.Key (C);
            Words : Core.Text_Lists.Set;
         begin
            if B.Fragments.Contains (Id) then
               Words :=
                 Telling_Words (To_String (B.Fragments (Id).Text), Common)
                   .Intersection (Acting)
                   .Difference (Base.Waiting_Maps.Element (C));
            end if;
            if not Words.Is_Empty then
               Fresh.Insert (Id, Words);
               for Word of Words loop
                  Holders.Include (Word, 0);
               end loop;
            end if;
         end;
      end loop;
      if Fresh.Is_Empty then
         return Result;
      end if;
      for F of B.Fragments loop
         for Word of Telling_Words (To_String (F.Text), Common) loop
            if Holders.Contains (Word) then
               Holders (Word) := Holders (Word) + 1;
            end if;
         end loop;
      end loop;
      for C in Fresh.Iterate loop
         if Is_Enough (Fresh (C)) then
            Result.Append
              (To_Unbounded_String (Base.Waiting_Maps.Key (C)));
         end if;
      end loop;
      return Result;
   end Acted_On;

end Synapse.Brain.Uses;
