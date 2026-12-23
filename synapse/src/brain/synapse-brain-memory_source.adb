with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;

with Synapse.Brain.Texts;
with Synapse.Core.Text_Search;

package body Synapse.Brain.Memory_Source is

   use type Ada.Containers.Count_Type;

   --  How often the words of Query occur in Text.
   function Occurrences (Text, Query : String) return Natural is
      Blank  : constant Ada.Strings.Maps.Character_Set :=
        Ada.Strings.Maps.To_Set (" ");
      Result : Natural := 0;
      From   : Positive := Query'First;
      First  : Positive;
      Last   : Natural;
   begin
      while From <= Query'Last loop
         Ada.Strings.Fixed.Find_Token
           (Query, Blank, From, Ada.Strings.Outside, First, Last);
         exit when Last = 0;
         Result :=
           Result
           + Core.Text_Search.Count_Ignore_Case (Text, Query (First .. Last));
         From := Last + 1;
      end loop;
      return Result;
   end Occurrences;

   procedure Put
     (S     : in out Memory_Source;
      It    : Port.Item;
      Text  : String := "";
      Names : Port.Name_Vectors.Vector := Port.Name_Vectors.Empty_Vector) is
   begin
      S.Items.Include
        (To_String (It.Locator),
         (It => It, Text => To_Unbounded_String (Text), Names => Names));
   end Put;

   procedure Remove (S : in out Memory_Source; Locator : String) is
   begin
      S.Items.Exclude (Locator);
   end Remove;

   overriding
   function Changed_Since
     (S : in out Memory_Source; Since : String) return Port.Changes
   is
      Result : Port.Changes;
   begin
      for C in S.Items.Iterate loop
         Result.Present.Include (Held_Maps.Key (C));
         if Held_Maps.Element (C).It.Changed >= Since then
            Result.Changed.Append (Held_Maps.Element (C).It);
         end if;
      end loop;
      return Result;
   end Changed_Since;

   overriding
   function Read
     (S : in out Memory_Source; Locator : String) return Port.Maybe_Text is
     (if S.Items.Contains (Locator)
      then (Found => True, Value => S.Items.Element (Locator).Text)
      else (Found => False));

   overriding
   function Opening
     (S : in out Memory_Source; Locator : String; Most : Positive)
      return Port.Maybe_Text
   is
      Text  : constant Port.Maybe_Text := S.Read (Locator);
      First : constant String          :=
        (if Text.Found
         then Texts.First_Sentences (To_String (Text.Value), Most)
         else "");
   begin
      return
        (if First = "" then (Found => False)
         else (Found => True, Value => To_Unbounded_String (First)));
   end Opening;

   overriding
   function Search
     (S : in out Memory_Source; Query : String; Limit : Positive)
      return Port.Item_Vectors.Vector
   is
      type Hit is record
         It    : Port.Item;
         Score : Positive;
      end record;

      package Hit_Vectors is new Ada.Containers.Vectors (Positive, Hit);

      function Better (Left, Right : Hit) return Boolean is
        (Left.Score > Right.Score
         or else (Left.Score = Right.Score
                  and then Left.It.Locator < Right.It.Locator));

      package Sorting is new Hit_Vectors.Generic_Sorting (Better);

      Hits   : Hit_Vectors.Vector;
      Result : Port.Item_Vectors.Vector;
   begin
      for H of S.Items loop
         declare
            Score : constant Natural :=
              Occurrences
                (To_String (H.It.Title) & " " & To_String (H.Text), Query);
         begin
            if Score > 0 then
               Hits.Append (Hit'(It => H.It, Score => Score));
            end if;
         end;
      end loop;
      Sorting.Sort (Hits);
      for H of Hits loop
         exit when Result.Length = Ada.Containers.Count_Type (Limit);
         Result.Append (H.It);
      end loop;
      return Result;
   end Search;

   overriding
   function Describe
     (S : in out Memory_Source; Locator : String) return Port.Maybe_Item is
     (if S.Items.Contains (Locator)
      then (Found => True, Value => S.Items.Element (Locator).It)
      else (Found => False));

   overriding
   function Names
     (S : in out Memory_Source; Locator : String)
      return Port.Name_Vectors.Vector is
     (if S.Items.Contains (Locator)
      then S.Items.Element (Locator).Names
      else Port.Name_Vectors.Empty_Vector);

end Synapse.Brain.Memory_Source;
