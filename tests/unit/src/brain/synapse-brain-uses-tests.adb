with Ada.Strings.Unbounded;
with AUnit.Assertions;

with Synapse.Adapters.Brain_Settings;
with Synapse.Brain.Entries;
with Synapse.Core.UTF8;

package body Synapse.Brain.Uses.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use all type Entries.Entry_Kind;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   procedure Next (B : in out Base.Base; E : Entries.Item) is
      Settings : constant Adapters.Brain_Settings.Settings := (others => <>);
   begin
      Base.Apply (B, E, B.Ordinal + 1, Settings);
   end Next;

   function A_Fragment (Id, Text : String) return Fragments.Fragment is
     ((Id => +Id, Text => +Text, others => <>));

   procedure Learn (B : in out Base.Base; Id, Text : String) is
   begin
      Next
        (B,
         (Kind    => Fragment_Made,
          Episode => +"s0",
          Made    => A_Fragment (Id, Text),
          others  => <>));
   end Learn;

   --  Shows the fragment Id to the episode because of the text Before.
   procedure Show
     (B       : in out Base.Base;
      Id      : String;
      Before  : String := "";
      Episode : String := "s1") is
   begin
      Next
        (B,
         (Kind    => Fired,
          Episode => +Episode,
          Target  => +Id,
          There   =>
            (if B.Fragments.Contains (Id)
             then Already_In (B.Fragments (Id), Before)
             else Core.Text_Lists.Sets.Empty_Set),
          others  => <>));
   end Show;

   --  A base with one fragment f-a, which was shown to s1.
   function Shown (Text : String; Before : String := "") return Base.Base is
   begin
      return B : Base.Base do
         Learn (B, "f-a", Text);
         Show (B, "f-a", Before);
      end return;
   end Shown;

   --  The ids that Action acts on, each followed by a space.
   function Used_By
     (B : Base.Base; Action : String; Episode : String := "s1") return String
   is
      Result : Unbounded_String;
   begin
      for Id of Acted_On (B, Episode, Action) loop
         Append (Result, Id & " ");
      end loop;
      return To_String (Result);
   end Used_By;

   procedure Words_That_Tell (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      E_Acute : constant String := Core.UTF8.Encode (16#00E9#);
   begin
      Assert
        (Core.Text_Lists.Sets."="
           (Telling_Words
              ("Then run git Push --force -f --x --yy with a.b on x1, not "
               & "from main"),
            ["push", "--force", "--yy", "a.b", "x1", "main"]),
         "names, options and longer words that are not common");
      Assert
        (Telling_Words ("t" & E_Acute & "s").Is_Empty,
         "three characters in four bytes");
      Assert (Telling_Words ("").Is_Empty, "no text");
      Assert
        (Core.Text_Lists.Sets."="
           (Already_In
              (A_Fragment ("f-a", "Deploy with --atomic"),
               "deploy the chart --atomic"),
            ["--atomic", "deploy"]),
         "what stands in the text already");
   end Words_That_Tell;

   procedure One_Name_Or_Option (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : constant Base.Base :=
        Shown ("Change base.gpr first, and give --force.");
   begin
      Assert (Used_By (B, "vi base.gpr") = "f-a ", "a file name");
      Assert (Used_By (B, "rm --force x") = "f-a ", "an option");
      Assert (Used_By (B, "vi other.gpr") = "", "another file name");
      Assert (Used_By (B, "") = "", "nothing was done");
   end One_Name_Or_Option;

   procedure Two_Plain_Words (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : constant Base.Base :=
        Shown ("Always fetch the branch before the merge, then again.");
   begin
      Assert (Used_By (B, "git fetch") = "", "one is not enough");
      Assert (Used_By (B, "fetch fetch") = "", "nor is it twice");
      Assert (Used_By (B, "git fetch branch") = "f-a ", "two are");
      Assert
        (Used_By (B, "fetch always before then again") = "",
         "common words do not count");
   end Two_Plain_Words;

   procedure Words_That_Were_There (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base :=
        Shown ("Fetch the branch with --prune.", "fetch --prune");
   begin
      Assert (Used_By (B, "fetch --prune") = "", "the same text again");
      Assert (Used_By (B, "fetch branch --prune") = "", "one new word");
      Learn (B, "f-b", "Give --depth to clone.");
      Show (B, "f-b", "clone");
      Assert (Used_By (B, "clone --depth 1") = "f-b ", "a new option");
   end Words_That_Were_There;

   procedure Words_In_Many_Fragments (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base := Shown ("Give --force to the tool.");
   begin
      for N in 2 .. 5 loop
         Learn (B, "f-" & N'Image, "Text" & N'Image & " with --force");
      end loop;
      Assert (Used_By (B, "x --force") = "f-a ", "in five");
      Learn (B, "f-6", "One more with --force");
      Assert (Used_By (B, "x --force") = "", "in six");
   end Words_In_Many_Fragments;

   procedure After_A_Use_Or_A_Clear (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Text : constant String := "Give --force to the tool.";
      B    : Base.Base := Shown (Text);
   begin
      Next
        (B,
         (Kind    => Used,
          Episode => +"s1",
          Target  => +"f-a",
          others  => <>));
      Assert (Used_By (B, "x --force") = "", "it was used already");

      B := Shown (Text);
      Next
        (B,
         (Kind    => Episode_Began,
          Episode => +"s1",
          Cleared => True,
          others  => <>));
      Assert (Used_By (B, "x --force") = "", "it is no longer in view");
   end After_A_Use_Or_A_Clear;

   procedure Another_Episode (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base := Shown ("Give --force to the tool.");
   begin
      Next (B, (Kind => Episode_Began, Episode => +"s2", others => <>));
      Assert (Used_By (B, "x --force", "s2") = "", "it was not shown there");
      Assert (Used_By (B, "x --force", "s3") = "", "an unknown one");
      Assert (Used_By (B, "x --force", "") = "", "none");
   end Another_Episode;

   procedure Found_By_A_Search (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base;
   begin
      Learn (B, "f-a", "Push the branch with --atomic.");
      Next (B, (Kind => Episode_Began, Episode => +"s1", others => <>));
      Assert (Used_By (B, "x --atomic") = "", "nothing was shown yet");
      Next
        (B,
         (Kind     => Used,
          Episode  => +"s1",
          Target   => +"f-a",
          Found_By => +"how to push a branch",
          others   => <>));
      Assert (Used_By (B, "git push branch") = "", "the words of the search");
      Assert (Used_By (B, "git push --atomic") = "f-a ", "another word");
   end Found_By_A_Search;

   procedure Never_Used (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Base.Base := Shown ("Give --force to the tool.");
   begin
      Show (B, "e-a");
      Assert (Used_By (B, "x e-a") = "", "an experience");
      Next (B, (Kind => Retired, Target => +"f-a", others => <>));
      Assert (Used_By (B, "x --force") = "", "a retired fragment");
   end Never_Used;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Uses");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Words_That_Tell'Access, "Words that tell");
      Register_Routine
        (T, One_Name_Or_Option'Access, "One name or option is enough");
      Register_Routine (T, Two_Plain_Words'Access, "Two plain words are");
      Register_Routine
        (T, Words_That_Were_There'Access,
         "Words that were there do not count");
      Register_Routine
        (T, Words_In_Many_Fragments'Access,
         "Words in many fragments do not count");
      Register_Routine
        (T, After_A_Use_Or_A_Clear'Access, "After a use or a clear");
      Register_Routine (T, Another_Episode'Access, "Another episode");
      Register_Routine (T, Found_By_A_Search'Access, "Found by a search");
      Register_Routine
        (T, Never_Used'Access, "An experience and a retired fragment");
   end Register_Tests;

end Synapse.Brain.Uses.Tests;
