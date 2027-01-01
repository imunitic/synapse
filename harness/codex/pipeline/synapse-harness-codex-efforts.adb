with Ada.Strings.Unbounded;

package body Synapse.Harness.Codex.Efforts is

   overriding function Offered
     (Item : Rules) return Synapse.Core.Text_Lists.Vector
   is
      List : Synapse.Core.Text_Lists.Vector;

      procedure Offer (Name : String) is
      begin
         List.Append (Ada.Strings.Unbounded.To_Unbounded_String (Name));
      end Offer;
   begin
      Offer ("none");
      Offer ("minimal");
      Offer ("low");
      Offer ("medium");
      Offer ("high");
      Offer ("xhigh");
      Offer ("max");
      Offer ("ultra");
      Offer ("persistent");
      return List;
   end Offered;

end Synapse.Harness.Codex.Efforts;
