with Ada.Strings.Unbounded;

with AUnit.Assertions;

package body Synapse.Brain.Lists.Tests is

   use type Ada.Containers.Count_Type;
   use AUnit.Assertions;
   use all type Eviction;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   --  The ids of one character in Ids stand in L in this order, from the
   --  front on.
   procedure Check (L : List; Ids : String; Why : String) is
   begin
      for I in Ids'Range loop
         Assert
           (Position (L, Ids (I .. I)) = I - Ids'First + 1,
            Why & ": " & Ids (I) & " is at"
            & Position (L, Ids (I .. I))'Image);
         Assert
           (Positions (L) (Ada.Strings.Unbounded.To_Unbounded_String
              (Ids (I .. I))) = I - Ids'First + 1,
            Why & ": Positions disagrees about " & Ids (I));
      end loop;
   end Check;

   --  Evict takes Id out, or nothing when it is "".
   procedure Check_Evicted
     (L    : in out List;
      Size : Positive;
      Id   : String;
      How  : Eviction := Oldest;
      Seed : Natural := 0)
   is
      Gone : constant String := Evict (L, Size, How, Seed);
   begin
      Assert (Gone = Id, "evicted """ & Gone & """, not """ & Id & """");
      Assert (Id = "" or else Position (L, Id) = 0, Id & " is still there");
   end Check_Evicted;

   --  The fragments in Ids, the last one at the head of the rear part.
   function Listed (Ids : String) return List is
   begin
      return L : List do
         for Id of Ids loop
            Add (L, [Id], "s1");
         end loop;
      end return;
   end Listed;

   procedure Added_Used_And_Removed (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      L : List;
   begin
      Assert (Position (L, "a") = 0, "an empty list");
      Used (L, "a", "s1");
      Remove (L, "a");
      Assert (Position (L, "a") = 0, "a use does not add");

      L := Listed ("abc");
      Check (L, "cba", "the newest first");
      Add (L, "a", "s2");
      Check (L, "cba", "added again");
      Used (L, "a", "s1");
      Check (L, "acb", "used in its own episode");

      Used (L, "b", "s2");
      Check (L, "bac", "used in another episode");
      Add (L, "d", "s2");
      Check (L, "bdac", "a new one stays behind the front part");
      Used (L, "a", "s1");
      Check (L, "badc", "its own episode does not bring it to the front");

      Used (L, "c", "s3");
      Check (L, "cbad", "the second one in the front part");
      Used (L, "b", "s1");
      Check (L, "bcad", "its own episode moves it inside the front part");

      Remove (L, "c");
      Remove (L, "a");
      Check (L, "bd", "one removed from each part");
      Assert (Position (L, "a") = 0 and then Position (L, "c") = 0, "gone");
   end Added_Used_And_Removed;

   procedure One_Busy_Episode (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      L : List := Listed ("abcd");
   begin
      for Id of String'("abc") loop
         Used (L, [Id], "s2");
      end loop;
      for N in 1 .. 300 loop
         declare
            Id : constant String := "new" & N'Image;
         begin
            Add (L, Id, "busy");
            Used (L, Id, "busy");
            declare
               Gone : constant String := Evict (L, 200, Oldest, N);
            begin
               Assert
                 (Gone not in "a" | "b" | "c", Gone & " was pushed out");
            end;
         end;
      end loop;
      Check (L, "cba", "the front part");
      Assert (Position (L, "d") = 0, "d was in the rear part");
      Assert (Position (L, "new 300") = 4, "the newest");
      Assert (Position (L, "new 104") = 200, "the last one left");
      Assert (Position (L, "new 103") = 0, "the last one pushed out");
   end One_Busy_Episode;

   procedure The_Rear_Part_Loses_One (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Full : List := Listed ("abcde");
      L    : List;
   begin
      Used (Full, "a", "s2");
      Check (Full, "aedcb", "before");

      L := Full;
      Check_Evicted (L, 5, "");
      Check_Evicted (L, 4, "b");
      Check_Evicted (L, 4, "");
      Check (L, "aedc", "oldest");

      L := Full;
      Check_Evicted (L, 5, "", Random, 1);
      Check_Evicted (L, 4, "e", Random, 0);
      L := Full;
      Check_Evicted (L, 4, "b", Random, 3);
      L := Full;
      Check_Evicted (L, 4, "d", Random, 4 + 1);
      Check (L, "aecb", "random");
      L := Full;
      Check_Evicted (L, 4, "b", Random, Natural'Last);

      --  Taken out one at a time, also when the list is much too long.
      L := Full;
      Check_Evicted (L, 2, "b");
      Check_Evicted (L, 2, "c");
      Check_Evicted (L, 2, "d");
      Check_Evicted (L, 2, "");
      Check (L, "ae", "a smaller size");
   end The_Rear_Part_Loses_One;

   procedure The_Front_Part_Overflows (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      L : List := Listed ("abcdef");
   begin
      for Id of String'("abcd") loop
         Used (L, [Id], "s2");
      end loop;
      Check (L, "dcbafe", "before");
      Check_Evicted (L, 6, "");
      Check (L, "dcbafe", "a is now at the head of the rear part");
      Add (L, "g", "s2");
      Check (L, "dcbgafe", "a new one comes before it");
      Check_Evicted (L, 6, "e");

      --  Several at once keep their order.
      Check_Evicted (L, 2, "f");
      Add (L, "h", "s2");
      Check (L, "dhcbga", "only one is left in the front part");

      --  Half of 1 is none: everything is in the rear part.
      L := Listed ("a");
      Used (L, "a", "s2");
      Check_Evicted (L, 1, "");
      Add (L, "b", "s2");
      Check_Evicted (L, 1, "a");
      Check (L, "b", "a size of 1");
   end The_Front_Part_Overflows;

   procedure A_Long_Break (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      L : List := Listed ("abcd");
   begin
      Used (L, "b", "s2");
      Check (L, "bdca", "before");

      --  Episodes come and go without a use: nothing moves and nothing goes,
      --  whatever the seed.
      for Seed in 1 .. 1_000 loop
         Check_Evicted (L, 4, "", Random, Seed);
         Check_Evicted (L, 4, "", Oldest, Seed);
      end loop;
      Check (L, "bdca", "after");
   end A_Long_Break;

   procedure Two_Become_One (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      --  The front part is ba, the rear part is dc.
      Full : List := Listed ("abcd");
      L    : List;
   begin
      Used (Full, "a", "s2");
      Used (Full, "b", "s2");
      Check (Full, "badc", "before");

      L := Full;
      Join (L, Id => "b", Into => "c");
      Check (L, "cad", "from the rear into the front part");
      Assert (Position (L, "b") = 0, "it is gone");
      Assert
        (Places (L) (1).In_Front and then Places (L) (2).In_Front
         and then not Places (L) (3).In_Front,
         "the parts keep their length");

      L := Full;
      Join (L, Id => "c", Into => "a");
      Check (L, "bad", "it stays when it is further ahead");
      L := Full;
      Join (L, Id => "b", Into => "a");
      Check (L, "adc", "both in the front part");
      L := Full;
      Join (L, Id => "d", Into => "c");
      Check (L, "bac", "both in the rear part");

      L := Full;
      Join (L, Id => "x", Into => "c");
      Join (L, Id => "b", Into => "x");
      Join (L, Id => "b", Into => "b");
      Assert (L = Full, "nothing to join");
   end Two_Become_One;

   procedure There_And_Back (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      L    : List := Listed ("abc");
      Back : List;
   begin
      Used (L, "a", "s2");
      Assert (Places (L).Length = 3, "three places");
      Assert
        (Places (L) (1) = (To_Unbounded_String ("a"),
                           To_Unbounded_String ("s1"), True),
         "the first one");
      Assert (not Places (L) (2).In_Front, "the second one");
      Back := From_Places (Places (L));
      Assert (Back = L, "the same list");
      Used (Back, "b", "s1");
      Check (Back, "abc", "b is still at home in s1");
   end There_And_Back;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Lists");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Two_Become_One'Access, "Two become one");
      Register_Routine
        (T, Added_Used_And_Removed'Access, "Added, used and removed");
      Register_Routine
        (T, One_Busy_Episode'Access,
         "One busy episode leaves the front part as it was");
      Register_Routine
        (T, The_Rear_Part_Loses_One'Access, "The rear part loses one");
      Register_Routine
        (T, The_Front_Part_Overflows'Access, "The front part overflows");
      Register_Routine
        (T, A_Long_Break'Access, "A long break changes nothing");
      Register_Routine (T, There_And_Back'Access, "There and back");
   end Register_Tests;

end Synapse.Brain.Lists.Tests;
