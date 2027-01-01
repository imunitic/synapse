with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

package body Synapse.Harness.Opencode.Model_Lists is

   overriding function Claims (Item : Lister; Model : String) return Boolean is
      pragma Unreferenced (Item);
   begin
      return Ada.Strings.Fixed.Index (Model, "/") > 0;
   end Claims;

   overriding function Arguments
     (Item : Lister) return Synapse.Core.Text_Lists.Vector
   is
      pragma Unreferenced (Item);
   begin
      return Result : Synapse.Core.Text_Lists.Vector do
         Result.Append (Ada.Strings.Unbounded.To_Unbounded_String ("models"));
      end return;
   end Arguments;

end Synapse.Harness.Opencode.Model_Lists;
