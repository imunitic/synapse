with Ada.Strings.Unbounded;

package body Synapse.Harness.Claude.Efforts is

   overriding function Offered
     (Item : Rules) return Synapse.Core.Text_Lists.Vector
   is
      List : Synapse.Core.Text_Lists.Vector;

      procedure Offer (Name : String) is
      begin
         List.Append (Ada.Strings.Unbounded.To_Unbounded_String (Name));
      end Offer;
   begin
      Offer ("low");
      Offer ("medium");
      Offer ("high");
      Offer ("xhigh");
      Offer ("max");
      return List;
   end Offered;

end Synapse.Harness.Claude.Efforts;
