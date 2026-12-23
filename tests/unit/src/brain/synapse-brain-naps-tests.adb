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
      Topic   : String := "";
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
          Topic   => +Topic,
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
        (Kind => Fragment_Made, Episode => +"s1", Made => F, others => <>);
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
      Items.Append (A_Fragment ("y", "episode claude:s1"));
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
        (B.Fragments ("f-y").Source = "episode claude:s1", "an episode stays");
      Assert (B.Left.Is_Empty, "nothing to point to");
   end A_Deleted_Item;

   procedure An_Exact_Name (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : Memory_Source.Memory_Source;
      B : Base.Base;
   begin
      Put (S, "a", "Plan", "TKT-73", Topic   => "wd");
      Put (S, "b", "More", "TKT-73", Changed => Tuesday, Topic => "syn");
      --  A title that has the id as a word.
      Put (S, "c", "After tkt-73", Changed => Monday, Topic => "syn");
      B := First_Nap (S);
      Assert (Items_Of (B, "TKT-73") = "b a c ", "the latest first");
      Assert (Items_Of (B, "tkt-73") = "", "one pointer for all three");
      for P of B.Pointers loop
         if P.Terms.First_Element = "TKT-73" then
            Assert (P.Exact, "exact");
            Assert (P.Topic = General, "for every project");
         end if;
      end loop;

      --  With the exact name gone, only the title is left.
      S.Remove ("a");
      S.Remove ("b");
      B := Nap (B, S, Wednesday);
      Assert (Items_Of (B, "TKT-73") = "", "no exact name any more");
      Assert (Items_Of (B, "tkt-73") = "c ", "the word of the title");
      Assert (not B.Pointers.First_Element.Exact, "descriptive");
      Assert (B.Pointers.First_Element.Topic = "syn", "its project");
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
      Put (S, "b", "Cache of Gradle", "wd-2", Topic => "wd");
      Head.Append (A_Fragment ("x", "a"));
      Head.Append (A_Fragment ("y", "b"));
      Tail.Append (A_Fragment ("z", "gone"));
      Tail.Append
        (Entries.Item'
           (Kind       => Fired,
            Episode    => +"s2",
            Target     => +"f-y",
            Trigger_Id => +"t-y",
            others     => <>));
      Tail.Append
        (Entries.Item'
           (Kind => Used, Episode => +"s2", Target => +"f-y", others => <>));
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

   --  The entry that the episode opened the item, or what else was done.
   function Opened
     (Locator, Episode : String) return Entries.Item is
     ((Kind    => Used,
       Episode => +Episode,
       Target  => +Locator,
       others  => <>));

   --  A nap after Items, and then what it takes in worked into B, as the next
   --  nap does. Got is what it took in.
   procedure Take_In
     (B     : in out Base.Base;
      From  : in out Memory_Source.Memory_Source;
      Now   : String;
      Items : Entries.Entry_Vectors.Vector;
      Got   : out Entries.Entry_Vectors.Vector) is
   begin
      B := Nap (B, From, Now, Items);
      Got := Intakes (B, From, Now);
      for E of Got loop
         Base.Apply (B, E, B.Ordinal + 1, (others => <>));
      end loop;
   end Take_In;

   --  Two episodes opened the item.
   function Twice (Locator : String) return Entries.Entry_Vectors.Vector is
     ([Opened (Locator, "s1"), Opened (Locator, "s2")]);

   --  The terms of the triggers of F, each followed by a space.
   function Cues_In (F : Fragments.Fragment) return String is
      Result : Unbounded_String;
   begin
      for T of F.Triggers loop
         for Term of T.Terms loop
            Append (Result, Term & " ");
         end loop;
      end loop;
      return To_String (Result);
   end Cues_In;

   procedure Opened_In_Two_Episodes (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S   : Memory_Source.Memory_Source;
      B   : Base.Base;
      Got : Entries.Entry_Vectors.Vector;
   begin
      Put
        (S, "a", "Gradle cache", "wd-1", Topic => "wd",
         Text => "The cache is warm. It stays so.");
      Put (S, "b", "Gradle cache", "wd-2", Text => "Another one.");
      Take_In (B, S, Tuesday, [Opened ("a", "s1"), Opened ("a", "s1")], Got);
      Assert (Got.Is_Empty, "one episode");

      Take_In (B, S, Wednesday, [Opened ("a", "s2")], Got);
      Assert (Got.Length = 1, "two episodes");
      Assert
        (Got (1).Kind = Taken_In and then Got (1).At_Time = Wednesday
         and then Got (1).Origin = "" and then Got (1).Episode = ""
         and then Got (1).Topic = "wd",
         "the entry");
      declare
         F : constant Fragments.Fragment := Got (1).Made;
      begin
         Assert
           (F.Text = "The cache is warm. It stays so.", "its first sentences");
         Assert (F.Source = "a" and then F.Title = "Gradle cache", "from it");
         Assert (F.Topic = "wd" and then F.Is_Private, "only at its topic");
         Assert
           (Cues_In (F) = "wd-1 ",
            "the name of two is no cue: " & Cues_In (F));
         Assert
           (F.Triggers (1).Any
            and then
              F.Triggers (1).Id
              = Fragments.Id_For (F.Triggers (1), To_String (F.Id)),
            "its trigger");
      end;

      Take_In (B, S, Thursday, Twice ("b"), Got);
      Assert
        (Got.Length = 1 and then not Got (1).Made.Is_Private,
         "general without a topic");
      Take_In (B, S, Thursday, No_Entries, Got);
      Assert (Got.Is_Empty, "nothing twice");
   end Opened_In_Two_Episodes;

   procedure Nothing_To_Take_In (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S     : Memory_Source.Memory_Source;
      B     : Base.Base;
      Items : Entries.Entry_Vectors.Vector;
      Got   : Entries.Entry_Vectors.Vector;
   begin
      Put (S, "list", "Gradle cache", Text => "- no sentence");
      Put (S, "secret", "Helm chart", Text => "Use password=made-up here.");
      Put (S, "one", "Podman image", Text => "The same words.");
      Put (S, "two", "Docker image", Text => "The same words.");
      for Locator of
        Core.Text_Lists.Set'["gone", "list", "one", "secret", "two"]
      loop
         Items.Append (Twice (Locator));
      end loop;
      Take_In (B, S, Tuesday, Items, Got);
      Assert (Got.Length = 1, "one text gives one fragment");
      Assert (Got (1).Made.Source = "one", "of the first item");
      Take_In (B, S, Wednesday, No_Entries, Got);
      Assert (Got.Is_Empty, "there is one already");
      Assert (not B.Openers.Contains ("gone"), "an item that is not there");
   end Nothing_To_Take_In;

   procedure A_Taken_Item_Changes (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S       : Memory_Source.Memory_Source;
      B       : Base.Base;
      Learned : Fragments.Trigger;
      Id      : Unbounded_String;
      Own_Cue : Unbounded_String;
      Got     : Entries.Entry_Vectors.Vector;
   begin
      Learned.Id := +"t-learned";
      Learned.Terms.Append (+"warm");
      Put (S, "a", "Gradle cache", "wd-1", Text => "It is warm.");
      Take_In (B, S, Tuesday, Twice ("a"), Got);
      Id := Got (1).Made.Id;
      Own_Cue := Got (1).Made.Triggers.First_Element.Id;

      Put
        (S, "a", "Podman image", "wd-1", Changed => Wednesday, Topic => "wd",
         Text => "It is cold.");
      Take_In
        (B, S, Wednesday,
         [(Kind        => Trigger_Set,
           Target      => Id,
           New_Trigger => Learned,
           others      => <>),
          (Kind       => Trigger_Dropped,
           Target     => Id,
           Trigger_Id => Own_Cue,
           others     => <>)],
         Got);
      Assert (Got.Length = 1 and then Got (1).Made.Id = Id, "the same one");
      declare
         F : Fragments.Fragment renames B.Fragments (To_String (Id));
      begin
         Assert (F.Text = "It is cold.", "its new text");
         Assert (F.Title = "Podman image", "its new title");
         Assert (F.Topic = "wd" and then F.Is_Private, "its new topic");
         Assert
           ((for some C of F.Triggers => C.Id = "t-learned"),
            "a learned cue stays");
         Assert
           ((for all C of F.Triggers => C.Id /= Own_Cue),
            "a dropped one stays away");
         Assert
           ((for all C of F.Triggers => not C.Terms.Contains (+"podman")),
            "a new title gives no new cue");
      end;

      Put (S, "a", "Podman image", "wd-1", Changed => Thursday, Text => "Hm");
      Take_In
        (B, S, Thursday,
         [(Kind => Pinned, Target => Id, others => <>)], Got);
      Assert (Got.Is_Empty, "a pinned one stays as it is");
      Take_In
        (B, S, Thursday,
         [(Kind => Unpinned, Target => Id, others => <>)], Got);
      Assert
        (Got.Length = 1 and then Got (1).Kind = Retired
         and then Got (1).Target = Id and then Got (1).Other = "",
         "no sentence any more");
      Assert (not B.Fragments.Contains (To_String (Id)), "it is gone");
   end A_Taken_Item_Changes;

   procedure Retired_Until_It_Changes (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S     : Memory_Source.Memory_Source;
      B     : Base.Base;
      Items : Entries.Entry_Vectors.Vector;
      Got   : Entries.Entry_Vectors.Vector;
   begin
      Put (S, "a", "Gradle cache", Text => "It is warm.");
      Take_In (B, S, Tuesday, Twice ("a"), Got);
      Items.Append
        (Entries.Item'
           (Kind    => Retired,
            At_Time => +Wednesday,
            Target  => Got (1).Made.Id,
            others  => <>));
      Items.Append (Twice ("a"));
      Take_In (B, S, Wednesday, Items, Got);
      Assert (Got.Is_Empty, "it was not true");

      Put
        (S, "a", "Gradle cache", Changed => Thursday, Text => "It is cold.");
      Take_In (B, S, Thursday, No_Entries, Got);
      Assert
        (Got.Length = 1 and then Got (1).Made.Text = "It is cold.",
         "it says something else now");
   end Retired_Until_It_Changes;

   procedure A_Taken_Item_Is_Deleted (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S   : Memory_Source.Memory_Source;
      B   : Base.Base;
      Got : Entries.Entry_Vectors.Vector;
   begin
      Put (S, "a", "Gradle cache", Text => "It is warm.");
      Put (S, "b", "Helm chart", Text => "It is small.");
      Take_In
        (B, S, Tuesday,
         [Opened ("a", "s1"), Opened ("a", "s2"), Opened ("b", "s1")], Got);
      Assert
        (B.Taken.Contains ("a") and then B.Openers.Contains ("b"), "before");
      S.Remove ("a");
      S.Remove ("b");
      Take_In (B, S, Wednesday, No_Entries, Got);
      Assert (Got.Is_Empty, "nothing to say");
      Assert (B.Taken.Is_Empty and then B.Openers.Is_Empty, "both are gone");
      Assert
        (B.Fragments.First_Element.Text = "It is warm.", "the text stays");
   end A_Taken_Item_Is_Deleted;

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
      Register_Routine
        (T, Opened_In_Two_Episodes'Access,
         "An item that two episodes opened is taken in");
      Register_Routine
        (T, Nothing_To_Take_In'Access, "Items that give nothing");
      Register_Routine
        (T, A_Taken_Item_Changes'Access, "An item that was taken in changes");
      Register_Routine
        (T, Retired_Until_It_Changes'Access,
         "One that was retired is not made again until its item changes");
      Register_Routine
        (T, A_Taken_Item_Is_Deleted'Access,
         "An item that was taken in is deleted");
   end Register_Tests;

end Synapse.Brain.Naps.Tests;
