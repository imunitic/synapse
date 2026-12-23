with Ada.Characters.Latin_1;
with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Strings.Unbounded;

with Synapse.Brain.Cues;
with Synapse.Brain.Fragments;
with Synapse.Core.Note_Text;

package body Synapse.Brain.Naps is

   use Ada.Strings.Unbounded;
   use type Source.Name_Kind;

   --  Words of four and more letters that say nothing in a title, whatever
   --  the number of notes. Shorter ones never count.
   Common_Text : constant String :=
     "about above across after again against almost alone along "
     & "already also although always among another anything around away "
     & "back because been before behind being below best better between "
     & "beyond both cannot come comes could does done down during each "
     & "either else enough even every everything from further gets give "
     & "given gives goes going have having here himself however inside "
     & "instead into itself just keep keeps kept know known last least "
     & "less like made make makes making many maybe might more most "
     & "much must need needs never next nothing often once only onto "
     & "other others otherwise over part rather really same seen "
     & "several shall should show since some something still such take "
     & "taken takes than that their them then there these they thing "
     & "things this those though through together under until upon used "
     & "uses using very want well were what when where whether which "
     & "while will with within without would your";

   --  The fewest characters of a rare word.
   Shortest : constant := 4;

   --  Every pair of so many words makes six pairs.
   Most_Paired : constant := 4;

   package Pointer_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps
       (String, Base.Pointer, "=" => Base."=");

   package Name_Maps is new
     Ada.Containers.Indefinite_Ordered_Maps
       (String, Source.Name_Vectors.Vector, "=" => Source.Name_Vectors."=");

   ---------------------------------------------------------------------------
   --  Words
   ---------------------------------------------------------------------------

   function Set_Of (Words : Core.Text_Lists.Vector) return Core.Text_Lists.Set
   is
      Result : Core.Text_Lists.Set;
   begin
      for Word of Words loop
         Result.Include (To_String (Word));
      end loop;
      return Result;
   end Set_Of;

   function Common_Words return Core.Text_Lists.Set is
     (Set_Of (Cues.Words_Of (Common_Text)));

   --  The characters of a UTF-8 text: every byte that continues none.
   function Characters (Text : String) return Natural is
      Result : Natural := 0;
   begin
      for C of Text loop
         if Character'Pos (C) not in 16#80# .. 16#BF# then
            Result := Result + 1;
         end if;
      end loop;
      return Result;
   end Characters;

   --  Whether at most one item in a hundred holds Word, or at most three
   --  when there are fewer than 300.
   function Is_Rare
     (B : Base.Base; Word : String; Stopwords : Core.Text_Lists.Set)
      return Boolean is
     (Characters (Word) >= Shortest
      and then not Stopwords.Contains (Word)
      and then
        (not B.Document_Counts.Contains (Word)
         or else
           B.Document_Counts (Word) <= Natural'Max (3, B.Documents / 100)));

   --  Counts how many items hold each word that a title has. The words of an
   --  item are those of its text and its titles.
   procedure Count_Words
     (B     : in out Base.Base;
      From  : in out Source.Source'Class;
      Names : Name_Maps.Map)
   is
      procedure Add_Titles
        (Of_Item : Source.Name_Vectors.Vector;
         Words   : in out Core.Text_Lists.Set) is
      begin
         for N of Of_Item loop
            if N.Kind = Source.Descriptive then
               Words.Union (Set_Of (Cues.Words_Of (To_String (N.Text))));
            end if;
         end loop;
      end Add_Titles;

      In_Titles : Core.Text_Lists.Set;
   begin
      for Of_Item of Names loop
         Add_Titles (Of_Item, In_Titles);
      end loop;
      for Word of In_Titles loop
         B.Document_Counts.Insert (Word, 0);
      end loop;
      for C in Names.Iterate loop
         declare
            Text  : constant Source.Maybe_Text :=
              From.Read (Name_Maps.Key (C));
            Words : Core.Text_Lists.Set;
         begin
            if Text.Found then
               Words := Set_Of (Cues.Words_Of (To_String (Text.Value)));
            end if;
            Add_Titles (Name_Maps.Element (C), Words);
            for Word of Words loop
               if B.Document_Counts.Contains (Word) then
                  B.Document_Counts (Word) := B.Document_Counts (Word) + 1;
               end if;
            end loop;
            B.Documents := B.Documents + 1;
         end;
      end loop;
   end Count_Words;

   ---------------------------------------------------------------------------
   --  Pointers
   ---------------------------------------------------------------------------

   --  The same for terms that a lookup cannot tell apart.
   function Key_Of (Terms : Core.Text_Lists.Vector) return String is
      Parts  : Core.Text_Lists.Set;
      Result : Unbounded_String;
   begin
      for Term of Terms loop
         declare
            Part : Unbounded_String;
         begin
            for Word of Cues.Words_Of (To_String (Term)) loop
               Append (Part, Word & " ");
            end loop;
            Parts.Include (To_String (Part));
         end;
      end loop;
      for Part of Parts loop
         Append (Result, Part & Ada.Characters.Latin_1.LF);
      end loop;
      return To_String (Result);
   end Key_Of;

   --  Adds a name of the item at Locator, to the pointer with the same terms
   --  when there is one. One spelling of an exact name has to win: the first
   --  in the alphabet, so that the order of the items does not matter.
   procedure Point
     (Pointers : in out Pointer_Maps.Map;
      Terms    : Core.Text_Lists.Vector;
      Exact    : Boolean;
      Locator  : String)
   is
      Key  : constant String := Key_Of (Terms);
      None : Base.Pointer;
   begin
      if not Pointers.Contains (Key) then
         Pointers.Insert (Key, None);
      end if;
      declare
         P : Base.Pointer renames Pointers (Key);
      begin
         if P.Terms.Is_Empty
           or else (Exact and then not P.Exact)
           or else
             (Exact = P.Exact
              and then Terms.First_Element < P.Terms.First_Element)
         then
            P.Terms := Terms;
         end if;
         P.Exact := P.Exact or else Exact;
         if not P.Items.Contains (To_Unbounded_String (Locator)) then
            P.Items.Append (To_Unbounded_String (Locator));
         end if;
      end;
   end Point;

   procedure Point_By_Title
     (Pointers  : in out Pointer_Maps.Map;
      B         : Base.Base;
      Title     : String;
      Locator   : String;
      Stopwords : Core.Text_Lists.Set)
   is
      Rare : Core.Text_Lists.Vector;
   begin
      for Word of Cues.Words_Of (Title) loop
         if Is_Rare (B, To_String (Word), Stopwords)
           and then not Rare.Contains (Word)
         then
            Rare.Append (Word);
         end if;
      end loop;
      for I in 1 .. Rare.Last_Index loop
         if Cues.Is_Marked (To_String (Rare (I))) then
            Point
              (Pointers, Core.Text_Lists.Vectors.To_Vector (Rare (I), 1),
               False, Locator);
         end if;
         for J in I + 1 .. Natural'Min (Rare.Last_Index, Most_Paired) loop
            declare
               Pair : Core.Text_Lists.Vector;
            begin
               --  In one order, so that two titles with the same words give
               --  the same terms.
               if Rare (I) < Rare (J) then
                  Pair.Append (Rare (I));
                  Pair.Append (Rare (J));
               else
                  Pair.Append (Rare (J));
                  Pair.Append (Rare (I));
               end if;
               Point (Pointers, Pair, False, Locator);
            end;
         end loop;
      end loop;
   end Point_By_Title;

   --  Puts the most recently changed item of each pointer first.
   procedure Sort_Items (P : in out Base.Pointer; Items : Base.Item_Maps.Map)
   is
      function Seconds (Locator : Unbounded_String) return Long_Long_Integer
      is
         Valid  : Boolean;
         Result : Long_Long_Integer;
      begin
         Core.Note_Text.Parse_Instant_Seconds
           (To_String (Items (To_String (Locator)).Changed), Valid, Result);
         return (if Valid then Result else Long_Long_Integer'First);
      end Seconds;

      function Before (Left, Right : Unbounded_String) return Boolean is
         Left_Time  : constant Long_Long_Integer := Seconds (Left);
         Right_Time : constant Long_Long_Integer := Seconds (Right);
      begin
         return
           Left_Time > Right_Time
           or else (Left_Time = Right_Time and then Left < Right);
      end Before;

      package Sorting is new
        Core.Text_Lists.Vectors.Generic_Sorting (Before);
   begin
      Sorting.Sort (P.Items);
   end Sort_Items;

   --  Names the items of Stale anew; Names holds the names of those that are
   --  still there. A pointer that has one of them is built again from all its
   --  items, because the name it stands for may have been that of Stale.
   procedure Update_Pointers
     (B         : in out Base.Base;
      From      : in out Source.Source'Class;
      Stale     : Core.Text_Lists.Set;
      Names     : in out Name_Maps.Map;
      Stopwords : Core.Text_Lists.Set)
   is
      Pointers : Pointer_Maps.Map;
   begin
      for P of B.Pointers loop
         if (for some L of P.Items => Stale.Contains (To_String (L))) then
            for L of P.Items loop
               declare
                  Locator : constant String := To_String (L);
               begin
                  if not Stale.Contains (Locator)
                    and then not Names.Contains (Locator)
                  then
                     Names.Insert (Locator, From.Names (Locator));
                  end if;
               end;
            end loop;
         else
            Pointers.Insert (Key_Of (P.Terms), P);
         end if;
      end loop;

      for C in Names.Iterate loop
         for N of Name_Maps.Element (C) loop
            if N.Kind = Source.Descriptive then
               Point_By_Title
                 (Pointers, B, To_String (N.Text), Name_Maps.Key (C),
                  Stopwords);
            elsif not Cues.Words_Of (To_String (N.Text)).Is_Empty then
               Point
                 (Pointers, Core.Text_Lists.Vectors.To_Vector (N.Text, 1),
                  True, Name_Maps.Key (C));
            end if;
         end loop;
      end loop;

      B.Pointers.Clear;
      for P of Pointers loop
         Sort_Items (P, B.Items);
         P.Project :=
           (if P.Exact then To_Unbounded_String (General)
            else B.Items (To_String (P.Items.First_Element)).Project);
         B.Pointers.Append (P);
      end loop;
   end Update_Pointers;

   ---------------------------------------------------------------------------
   --  The nap
   ---------------------------------------------------------------------------

   --  Takes out what points to an item that is not in Present.
   procedure Forget_Gone (B : in out Base.Base; Present : Core.Text_Lists.Set)
   is
   begin
      for F of B.Fragments loop
         if not Fragments.Is_Session (To_String (F.Source))
           and then not Present.Contains (To_String (F.Source))
         then
            F.Source := Null_Unbounded_String;
         end if;
      end loop;
      for I in reverse 1 .. B.Left.Last_Index loop
         if not Present.Contains (To_String (B.Left (I).Locator)) then
            B.Counts.Exclude (To_String (B.Left (I).Trigger.Id));
            B.Left.Delete (I);
         end if;
      end loop;
   end Forget_Gone;

   function Napped
     (Old         : Base.Base;
      New_Entries : Entries.Entry_Vectors.Vector;
      Next        : Natural;
      From        : in out Source.Source'Class;
      Now         : String;
      Rebuild     : Boolean;
      Stopwords   : Core.Text_Lists.Set;
      Settings    : Adapters.Brain_Settings.Settings) return Base.Base
   is
      use type Entries.Entry_Kind;

      Empty : Base.Base;
      B     : Base.Base := (if Rebuild then Empty else Old);
      First : constant Boolean := B.Built = "";
      News  : Source.Changes;

      --  The items to name anew, and those of them that are still there.
      Stale : Core.Text_Lists.Set;
      Names : Name_Maps.Map;
   begin
      for E of New_Entries loop
         Base.Apply (B, E, B.Ordinal + 1, Settings);
      end loop;

      News := From.Changed_Since (To_String (B.Built));
      for It of News.Changed loop
         Stale.Include (To_String (It.Locator));
      end loop;
      --  A note that was moved can keep its time, so it does not count as
      --  changed. What it is called may come from its path.
      for Locator of News.Present loop
         if not B.Items.Contains (Locator) then
            Stale.Include (Locator);
         end if;
      end loop;
      for E of New_Entries loop
         if E.Kind = Entries.Note_Changed and then E.Other /= "" then
            Stale.Include (To_String (E.Other));
         end if;
      end loop;
      for C in B.Items.Iterate loop
         if not News.Present.Contains (Base.Item_Maps.Key (C)) then
            Stale.Include (Base.Item_Maps.Key (C));
         end if;
      end loop;

      for Locator of Stale loop
         declare
            It : constant Source.Maybe_Item :=
              (if News.Present.Contains (Locator)
               then From.Describe (Locator)
               else (Found => False));
         begin
            if It.Found then
               B.Items.Include (Locator, It.Value);
               Names.Insert (Locator, From.Names (Locator));
            else
               B.Items.Exclude (Locator);
               News.Present.Exclude (Locator);
            end if;
         end;
      end loop;

      Forget_Gone (B, News.Present);
      if First then
         Count_Words (B, From, Names);
      end if;
      Update_Pointers
        (B, From, Stale, Names,
         Stopwords.Union (Common_Words));
      B.Offset := Next;
      B.Built := To_Unbounded_String (Now);
      Base.Compile (B);
      return B;
   end Napped;

end Synapse.Brain.Naps;
