with Ada.Strings.Unbounded;

with AUnit.Assertions;

package body Synapse.Core.Text_Buffers.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   Seen : Unbounded_String;

   procedure Keep (Text : String) is
   begin
      Seen := To_Unbounded_String (Text);
   end Keep;

   procedure An_Empty_Buffer_Reads_As_Nothing (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Buffer;
   begin
      Read (B, Keep'Access);
      Assert (Length (B) = 0 and then Seen = "", "nothing held");
   end An_Empty_Buffer_Reads_As_Nothing;

   procedure Appends_Survive_Growing (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B        : Buffer;
      Expected : Unbounded_String;
      Piece    : constant String (1 .. 100_000) := [others => 'x'];
   begin
      --  Past the first block of a mebibyte, so the buffer grows twice.
      for K in 1 .. 30 loop
         Append (B, Piece (1 .. 99_999) & Character'Val (48 + K mod 10));
         Append (Expected, Piece (1 .. 99_999) & Character'Val (48 + K mod 10));
      end loop;
      Append (B, "");
      Read (B, Keep'Access);
      Assert (Length (B) = 3_000_000, "every byte counted");
      Assert (Seen = Expected, "the bytes in order");
   end Appends_Survive_Growing;

   procedure Clear_Empties_And_Allows_Reuse (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      B : Buffer;
   begin
      Append (B, "first");
      Clear (B);
      Assert (Length (B) = 0, "empty after clear");
      Append (B, "second");
      Read (B, Keep'Access);
      Assert (Seen = "second", "used again");
   end Clear_Empties_And_Allows_Reuse;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Text_Buffers");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, An_Empty_Buffer_Reads_As_Nothing'Access,
         "An empty buffer reads as nothing");
      Register_Routine
        (T, Appends_Survive_Growing'Access, "Appends survive growing");
      Register_Routine
        (T, Clear_Empties_And_Allows_Reuse'Access,
         "Clear empties and allows reuse");
   end Register_Tests;

end Synapse.Core.Text_Buffers.Tests;
