with AUnit.Assertions;

with Synapse.Core.UTF8;

package body Synapse.Brain.Sameness.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   procedure Check_Key (Text, Expected, What : String) is
      --  A slice that does not begin at 1.
      Longer : constant String := "xx" & Text;
      Actual : constant String :=
        Key_Of (Longer (Longer'First + 2 .. Longer'Last));
   begin
      Assert (Actual = Expected, What & ": " & Actual);
   end Check_Key;

   procedure Check_Same (Left, Right : String) is
   begin
      Assert
        (Key_Of (Left) = Key_Of (Right),
         "the same: " & Left & " / " & Right);
   end Check_Same;

   procedure Check_Apart (Left, Right : String) is
   begin
      Assert
        (Key_Of (Left) /= Key_Of (Right),
         "not the same: " & Left & " / " & Right);
   end Check_Apart;

   procedure What_Does_Not_Count (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Key
        ("The lock is taken before a write.", "lock taken before write",
         "filler words and the dot");
      Check_Same ("Lock the file", "please LOCK this File");
      Check_Same
        ("Run `just build` (first), then ""test"".",
         "run just build first then test");
      Check_Same ("Lock it." & LF & LF & "  Then write", "lock it then write");
      Check_Same ("Is it done?!", "it done");
      --  A small and a capital c with a caron.
      Check_Same
        ("Re" & Core.UTF8.Encode (16#010D#),
         "Re" & Core.UTF8.Encode (16#010C#));
   end What_Does_Not_Count;

   procedure The_Order_Counts (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Apart ("lock before you write", "write before you lock");
      Check_Apart ("lock it", "lock it and write");
      Check_Apart ("work space", "workspace");
   end The_Order_Counts;

   procedure Any_Other_Word_Counts (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Apart ("do not lock it", "do lock it");
      Check_Apart ("only lock it", "lock it");
      Check_Apart ("it was locked", "it is locked");
      Check_Apart ("wait 5 seconds", "wait 6 seconds");
      Check_Apart ("needs 1.2.3", "needs 1.2.4");
   end Any_Other_Word_Counts;

   procedure Signs_Of_A_Command_Count (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Apart ("run it with -D", "run it with -d");
      Check_Apart ("run it with `-D`.", "run it with `-d`.");
      Check_Apart ("a < b", "a > b");
      Check_Apart ("make && test", "make || test");
      Check_Apart ("make && test", "make test");
      Check_Apart ("read .env", "read env");
      Check_Apart ("remove *", "remove");
      Check_Apart ("open -", "open");
      Check_Apart ("if ! grep -q x", "if grep -q x");
      Check_Apart ("git add .", "git add");
      Check_Apart ("cd ..", "cd");
      Check_Apart ("set it to `""""`", "set it to");
   end Signs_Of_A_Command_Count;

   procedure Nothing_But_Filler_Words (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Key ("", "", "nothing");
      Check_Key (" " & LF, "", "white space");
      Check_Key ("This is the (very) ""a"".", "", "filler words");
      Check_Key ("This is !", "!", "a sign that stands alone");
   end Nothing_But_Filler_Words;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Sameness");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, What_Does_Not_Count'Access,
         "Filler words, case and punctuation do not count");
      Register_Routine (T, The_Order_Counts'Access, "The order counts");
      Register_Routine
        (T, Any_Other_Word_Counts'Access, "Any other word counts");
      Register_Routine
        (T, Signs_Of_A_Command_Count'Access, "Signs of a command count");
      Register_Routine
        (T, Nothing_But_Filler_Words'Access, "Nothing but filler words");
   end Register_Tests;

end Synapse.Brain.Sameness.Tests;
