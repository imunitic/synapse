with Ada.Containers;
with Ada.Strings.Unbounded;
with AUnit.Assertions;

with Synapse.Brain.Fragments;
with Synapse.Brain.Memory_Source;

package body Synapse.Brain.Naps.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use type Ada.Containers.Count_Type;
   use type Base.Base;
   use all type Entries.Entry_Kind;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   Monday    : constant String := "2026-01-05T10:00:00Z";
   Tuesday   : constant String := "2026-01-06T10:00:00Z";
   Wednesday : constant String := "2026-01-07T10:00:00Z";
   Thursday  : constant String := "2026-01-08T10:00:00Z";

   No_Entries : Entries.Entry_Vectors.Vector renames
     Entries.Entry_Vectors.Empty_Vector;

   --  Puts an item with the title, and with the exact name Id unless it is
   --  "", into the source.
   procedure Put
     (S       : in out Memory_Source.Memory_Source;
      Locator : String;
      Title   : String;
      Id      : String := "";
      Changed : String := Monday;
      Project : String := "";
      Text    : String := "")
   is
      Names : Source.Name_Vectors.Vector;
   begin
      if Id /= "" then
         Names.Append (Source.Name'(Source.Exact, +Id));
      end if;
      Names.Append (Source.Name'(Source.Descriptive, +Title));
      S.Put
        ((Id      => +Id,
          Title   => +Title,
          Link    => +("link-" & Locator),
          Project => +Project,
          Locator => +Locator,
          Changed => +Changed),
         Text, Names);
   end Put;

   function Nap
     (Old     : Base.Base;
      From    : in out Memory_Source.Memory_Source;
      Now     : String;
      Items   : Entries.Entry_Vectors.Vector := No_Entries;
      Next    : Natural := 0;
      Rebuild : Boolean := False) return Base.Base
   is
      Stopwords : Core.Text_Lists.Set;
   begin
      Stopwords.Include ("notiz");
      return
        Napped
          (Old, Items, Next, From, Now, Rebuild, Stopwords,
           (Size => 2, others => <>));
   end Nap;

   --  The first base of the source.
   function First_Nap
     (From : in out Memory_Source.Memory_Source;
      Now  : String := Tuesday) return Base.Base
   is
      Empty : Base.Base;
   begin
      return Nap (Empty, From, Now);
   end First_Nap;

   --  The items of the pointer with the terms, which are separated by "+",
   --  each followed by a space; "" when there is no such pointer.
   function Items_Of (B : Base.Base; Terms : String) return String is
      Result : Unbounded_String;
   begin
      for P of B.Pointers loop
         declare
            Joined : Unbounded_String;
         begin
            for Term of P.Terms loop
               Append (Joined, (if Joined = "" then "" else "+") & Term);
            end loop;
            if Joined = Terms then
               for Locator of P.Items loop
                  Append (Result, Locator & " ");
               end loop;
            end if;
         end;
      end loop;
      return To_String (Result);
   end Items_Of;

   function A_Fragment (Name, From : String) return Entries.Item is
      T : Fragments.Trigger;
      F : Fragments.Fragment;
   begin
      T.Id := +("t-" & Name);
      T.Terms.Append (+Name);
      F.Id := +("f-" & Name);
      F.Text := +("text of " & Name);
      F.Source := +From;
      F.Title := +"Title";
      F.Triggers.Append (T);
      return
        (Kind => Fragment_Made, Session => +"s1", Made => F, others => <>);
   end A_Fragment;

   procedure New_And_Changed_Items (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : Memory_Source.Memory_Source;
      B : Base.Base;
   begin
      Put (S, "a", "Gradle cache", "wd-1");
      B := First_Nap (S);
      Assert (Items_Of (B, "wd-1") = "a ", "the first nap");
      Assert (B.Built = Tuesday, "built");

      Put (S, "b", "Helm chart", "wd-2", Changed => Wednesday);
      B := Nap (B, S, Wednesday, Next => 70);
      Assert (B.Items.Contains ("b"), "a new item");
      Assert (Items_Of (B, "wd-2") = "b ", "its id");
      Assert (Items_Of (B, "chart+helm") = "b ", "its title");
      Assert (Items_Of (B, "wd-1") = "a ", "the other stays");
      Assert (B.Offset = 70, "offset");
      Assert (not Base.Holders (B, "helm").Is_Empty, "compiled");

      Put (S, "b", "Podman image", "wd-2", Changed => Thursday);
      B := Nap (B, S, Thursday);
      Assert (Items_Of (B, "chart+helm") = "", "the old title");
      Assert (Items_Of (B, "image+podman") = "b ", "the new title");
      Assert (B.Items ("b").Title = "Podman image", "described anew");
      Assert (Base.Holders (B, "helm").Is_Empty, "the old word");
   end New_And_Changed_Items;

   procedure A_Renamed_Item (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S     : Memory_Source.Memory_Source;
      B     : Base.Base;
      Items : Entries.Entry_Vectors.Vector;
   begin
      Put (S, "a", "Gradle cache", "wd-1");
      Items.Append (A_Fragment ("x", "a"));
      B := Nap (First_Nap (S), S, Tuesday, Items);

      --  The time of the item stays, as when a file is moved.
      S.Remove ("a");
      Put (S, "b", "Helm chart", "wd-1");
      Items.Clear;
      Items.Append
        (Entries.Item'
           (Kind   => Note_Changed,
            Target => +"a",
            Other  => +"b",
            others => <>));
      B := Nap (B, S, Wednesday, Items);
      Assert (B.Fragments ("f-x").Source = "b", "the fragment");
      Assert (not B.Items.Contains ("a"), "the old item");
      Assert (B.Items ("b").Title = "Helm chart", "described anew");
      Assert (Items_Of (B, "wd-1") = "b ", "its id");
      Assert (Items_Of (B, "chart+helm") = "b ", "named anew");
      Assert (Items_Of (B, "cache+gradle") = "", "the old title");

      --  The same without an entry that tells of it.
      S.Remove ("b");
      Put (S, "c", "Podman image", "wd-1");
      B := Nap (B, S, Thursday);
      Assert (Items_Of (B, "wd-1") = "c ", "moved by somebody else");
      Assert (B.Fragments ("f-x").Source = "", "nobody said where to");
   end A_Renamed_Item;

   procedure A_Deleted_Item (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S     : Memory_Source.Memory_Source;
      B     : Base.Base;
      Items : Entries.Entry_Vectors.Vector;
   begin
      Put (S, "a", "Gradle cache", "wd-1");
      Put (S, "b", "Gradle cache", "wd-2");
      Items.Append (A_Fragment ("old", "a"));
      Items.Append (A_Fragment ("x", "a"));
      Items.Append (A_Fragment ("y", "session claude s1"));
      B := Nap (First_Nap (S), S, Tuesday, Items);
      Assert (B.Left.Length = 1, "one was pushed out");
      Assert (Items_Of (B, "cache+gradle") = "a b ", "both");

      S.Remove ("a");
      B := Nap (B, S, Wednesday);
      Assert (not B.Items.Contains ("a"), "the item");
      Assert (Items_Of (B, "wd-1") = "", "its id");
      Assert (Items_Of (B, "cache+gradle") = "b ", "the shared pointer");
      Assert (B.Fragments ("f-x").Text = "text of x", "the text stays");
      Assert (B.Fragments ("f-x").Source = "", "the locator goes");
      Assert
        (B.Fragments ("f-y").Source = "session claude s1", "a session stays");
      Assert (B.Left.Is_Empty, "nothing to point to");
   end A_Deleted_Item;

   procedure An_Exact_Name (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : Memory_Source.Memory_Source;
      B : Base.Base;
   begin
      Put (S, "a", "Plan", "TKT-73", Project => "wd");
      Put (S, "b", "More", "TKT-73", Changed => Tuesday, Project => "syn");
      --  A title that has the id as a word.
      Put (S, "c", "After tkt-73", Changed => Monday, Project => "syn");
      B := First_Nap (S);
      Assert (Items_Of (B, "TKT-73") = "b a c ", "the latest first");
      Assert (Items_Of (B, "tkt-73") = "", "one pointer for all three");
      for P of B.Pointers loop
         if P.Terms.First_Element = "TKT-73" then
            Assert (P.Exact, "exact");
            Assert (P.Project = General, "for every project");
         end if;
      end loop;

      --  With the exact name gone, only the title is left.
      S.Remove ("a");
      S.Remove ("b");
      B := Nap (B, S, Wednesday);
      Assert (Items_Of (B, "TKT-73") = "", "no exact name any more");
      Assert (Items_Of (B, "tkt-73") = "c ", "the word of the title");
      Assert (not B.Pointers.First_Element.Exact, "descriptive");
      Assert (B.Pointers.First_Element.Project = "syn", "its project");
   end An_Exact_Name;

   procedure Rare_Words_Of_A_Title (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : Memory_Source.Memory_Source;
      B : Base.Base;
   begin
      Put (S, "common", "What the notiz should have been about");
      Put (S, "one", "The Gradle of it");
      Put (S, "marked", "About vault-read");
      Put (S, "many", "alpha bravo charlie delta foxtrot");
      B := First_Nap (S);
      for P of B.Pointers loop
         Assert (not P.Items.Contains (+"common"), "only common words");
         Assert (not P.Items.Contains (+"one"), "one rare word");
      end loop;
      Assert (Items_Of (B, "vault-read") = "marked ", "a marked word");
      Assert (B.Pointers.Length = 7, "one, and six pairs");
      Assert (Items_Of (B, "charlie+delta") = "many ", "the last pair");
      Assert (Items_Of (B, "delta+foxtrot") = "", "no seventh");
   end Rare_Words_Of_A_Title;

   procedure Words_In_Many_Items (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      --  Whether "gradle" is rare when Holding of Total items have it, one
      --  in its title and the others in their text.
      function Is_Rare (Holding, Total : Positive) return Boolean is
         S : Memory_Source.Memory_Source;
         B : Base.Base;
      begin
         Put (S, "a", "Gradle cache", Text => "gradle and gradle");
         for I in 2 .. Total loop
            Put
              (S, "n" & I'Image, "Plan",
               Text => (if I <= Holding then "Uses Gradle." else ""));
         end loop;
         B := First_Nap (S);
         Assert (B.Documents = Total, "all are counted");
         Assert (B.Document_Counts ("gradle") = Holding, "those that hold it");
         Assert (not B.Document_Counts.Contains ("uses"), "in no title");
         return Items_Of (B, "cache+gradle") = "a ";
      end Is_Rare;
   begin
      Assert (Is_Rare (3, 10), "three of ten");
      Assert (not Is_Rare (4, 10), "four of ten");
      Assert (not Is_Rare (4, 399), "four of 399");
      Assert (Is_Rare (4, 400), "four of 400");
   end Words_In_Many_Items;

   procedure Two_Steps_And_A_Rebuild (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S          : Memory_Source.Memory_Source;
      Empty      : Base.Base;
      Head, Tail : Entries.Entry_Vectors.Vector;
      All_Of_It  : Entries.Entry_Vectors.Vector;
      B, Again   : Base.Base;
   begin
      Put (S, "a", "Gradle cache on vault-read", "wd-1");
      Put (S, "b", "Cache of Gradle", "wd-2", Project => "wd");
      Head.Append (A_Fragment ("x", "a"));
      Head.Append (A_Fragment ("y", "b"));
      Tail.Append (A_Fragment ("z", "gone"));
      Tail.Append
        (Entries.Item'
           (Kind       => Fired,
            Session    => +"s2",
            Target     => +"f-y",
            Trigger_Id => +"t-y",
            others     => <>));
      Tail.Append
        (Entries.Item'
           (Kind => Used, Session => +"s2", Target => +"f-y", others => <>));
      All_Of_It.Append (Head);
      All_Of_It.Append (Tail);

      B := Nap (Empty, S, Tuesday, Head, Next => 50);
      B := Nap (B, S, Wednesday, Tail, Next => 90);
      Assert (B.Ordinal = 5, "all entries");
      Assert (B.Left.Length = 1, "one was pushed out");
      Again := Nap (B, S, Wednesday, All_Of_It, Next => 90, Rebuild => True);
      Assert (B = Again, "the same base");
   end Two_Steps_And_A_Rebuild;

   procedure Nothing_New (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S     : Memory_Source.Memory_Source;
      Items : Entries.Entry_Vectors.Vector;
      B     : Base.Base;
      Again : Base.Base;
   begin
      --  Changed in the second of the nap, so the next one sees it again.
      Put (S, "a", "Gradle cache", "wd-1", Changed => Tuesday);
      Put (S, "b", "Cache of Gradle", "wd-1");
      Items.Append (A_Fragment ("x", "a"));
      B := Nap (First_Nap (S), S, Tuesday, Items, Next => 50);
      Again := Nap (B, S, Wednesday, Next => 50);
      Assert (Again.Built = Wednesday, "built");
      Again.Built := B.Built;
      Assert (Again = B, "nothing else");
   end Nothing_New;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Naps");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, New_And_Changed_Items'Access, "New and changed items");
      Register_Routine (T, A_Renamed_Item'Access, "A renamed item");
      Register_Routine (T, A_Deleted_Item'Access, "A deleted item");
      Register_Routine (T, An_Exact_Name'Access, "An exact name");
      Register_Routine
        (T, Rare_Words_Of_A_Title'Access, "The rare words of a title");
      Register_Routine
        (T, Words_In_Many_Items'Access, "Words that many items hold");
      Register_Routine
        (T, Two_Steps_And_A_Rebuild'Access,
         "Two steps and a rebuild give the same base");
      Register_Routine
        (T, Nothing_New'Access, "Nothing new changes only the time");
   end Register_Tests;

end Synapse.Brain.Naps.Tests;
