with AUnit.Assertions;

package body Synapse.Brain.Memory_Source.Tests is

   use AUnit.Assertions;
   use type Ada.Containers.Count_Type;
   use type Port.Item;
   use type Port.Name_Vectors.Vector;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function U (Text : String) return Unbounded_String
   renames To_Unbounded_String;

   Monday    : constant String := "2026-01-05T10:00:00+01:00";
   Tuesday   : constant String := "2026-01-06T10:00:00+01:00";
   Wednesday : constant String := "2026-01-07T10:00:00+01:00";

   function Item_At
     (Locator, Title, Changed : String) return Port.Item is
     (Id      => U ("id-" & Locator),
      Title   => U (Title),
      Link    => U ("link-" & Locator),
      Topic   => U (General),
      Locator => U (Locator),
      Changed => U (Changed));

   --  The locators of Items in their order, each followed by a space.
   function Locators (Items : Port.Item_Vectors.Vector) return String is
      Result : Unbounded_String;
   begin
      for It of Items loop
         Append (Result, It.Locator & " ");
      end loop;
      return To_String (Result);
   end Locators;

   procedure Changed_Since_Gives_The_Later_Items
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S : Memory_Source;
   begin
      S.Put (Item_At ("a", "A", Monday));
      S.Put (Item_At ("b", "B", Tuesday));
      S.Put (Item_At ("c", "C", Wednesday));
      Assert (Locators (S.Changed_Since ("").Changed) = "a b c ", "all");
      Assert
        (Locators (S.Changed_Since (Tuesday).Changed) = "b c ",
         "the time itself counts");
      Assert
        (S.Changed_Since (Wednesday).Present.Length = 3,
         "every item is present, changed or not");

      S.Put (Item_At ("a", "A", Wednesday));
      Assert
        (Locators (S.Changed_Since (Wednesday).Changed) = "a c ",
         "an item put again has its new time");
   end Changed_Since_Gives_The_Later_Items;

   procedure A_Removed_Item_Is_Not_Present (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : Memory_Source;
   begin
      S.Put (Item_At ("a", "A", Monday), "text");
      S.Put (Item_At ("b", "B", Monday));
      S.Remove ("a");
      S.Remove ("never there");
      Assert (not S.Changed_Since ("").Present.Contains ("a"), "a is gone");
      Assert (S.Changed_Since ("").Present.Contains ("b"), "b is there");
      Assert (not S.Read ("a").Found, "read");
      Assert (not S.Describe ("a").Found, "describe");
      Assert (S.Names ("a").Is_Empty, "names");
   end A_Removed_Item_Is_Not_Present;

   procedure Read_And_Describe_Give_The_Item (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S  : Memory_Source;
      It : constant Port.Item := Item_At ("a", "A", Monday);
   begin
      S.Put (It, "its text");
      Assert (S.Read ("a").Value = "its text", "read");
      Assert (S.Describe ("a").Value = It, "describe");
   end Read_And_Describe_Give_The_Item;

   procedure Opening_Gives_The_First_Sentences
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S : Memory_Source;
   begin
      S.Put (Item_At ("a", "A", Monday), "One. Two. And more");
      Assert (S.Opening ("a", 600).Value = "One. Two.", "whole sentences");
      Assert (S.Opening ("a", 5).Value = "One.", "at most the limit");
      Assert (not S.Opening ("a", 3).Found, "none is that short");
      Assert (not S.Opening ("b", 600).Found, "no item");
   end Opening_Gives_The_First_Sentences;

   procedure Search_Gives_The_Best_First (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : Memory_Source;
   begin
      S.Put (Item_At ("a", "Tokens", Monday), "one token");
      S.Put (Item_At ("b", "Login", Monday), "a Token, a token, a TOKEN");
      S.Put (Item_At ("c", "Lists", Monday), "nothing of it");
      S.Put (Item_At ("d", "Token", Monday), "hurl prints a token");
      Assert (Locators (S.Search ("token", 10)) = "b a d ", "by occurrences");
      Assert (Locators (S.Search ("token", 2)) = "b a ", "at most the limit");
      Assert
        (Locators (S.Search ("  hurl   login ", 10)) = "b d ",
         "any word of the query");
      Assert (S.Search ("absent", 10).Is_Empty, "no match");
      Assert (S.Search ("", 10).Is_Empty, "no query");
   end Search_Gives_The_Best_First;

   procedure Names_Are_Those_Given (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S     : Memory_Source;
      Given : Port.Name_Vectors.Vector;
   begin
      Given.Append (Port.Name'(Port.Exact, U ("AB-12")));
      Given.Append (Port.Name'(Port.Descriptive, U ("A title")));
      S.Put (Item_At ("a", "A title", Monday), Names => Given);
      S.Put (Item_At ("b", "B", Monday));
      Assert (S.Names ("a") = Given, "in their order");
      Assert (S.Names ("b").Is_Empty, "none given");
   end Names_Are_Those_Given;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Memory_Source");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Changed_Since_Gives_The_Later_Items'Access,
         "Changed_Since gives the later items");
      Register_Routine
        (T, A_Removed_Item_Is_Not_Present'Access,
         "A removed item is not present");
      Register_Routine
        (T, Read_And_Describe_Give_The_Item'Access,
         "Read and Describe give the item");
      Register_Routine
        (T, Opening_Gives_The_First_Sentences'Access,
         "Opening gives the first sentences");
      Register_Routine
        (T, Search_Gives_The_Best_First'Access,
         "Search gives the best first");
      Register_Routine
        (T, Names_Are_Those_Given'Access, "Names are those given");
   end Register_Tests;

end Synapse.Brain.Memory_Source.Tests;
