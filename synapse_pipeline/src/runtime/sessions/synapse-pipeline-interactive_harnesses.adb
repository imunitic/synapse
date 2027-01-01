with Synapse.Harness.Pipeline_Registry;

package body Synapse.Pipeline.Interactive_Harnesses is

   use Ada.Strings.Unbounded;

   function For_Harness
     (Kind : Harnesses.Harness_Kind)
      return access constant Interactive'Class is
     (Synapse.Harness.Pipeline_Registry.Interactive_For (Kind));

   function Implemented return Support is
     ([for Kind in Harnesses.Harness_Kind => For_Harness (Kind) /= null]);

   function Problems
     (Item : Resolved.Pipeline; Can : Support := Implemented)
      return Synapse.Core.Text_Lists.Vector
   is
      Result : Synapse.Core.Text_Lists.Vector;
   begin
      for Step of Item.Steps loop
         if not Can (Step.Harness) then
            Result.Append
              (To_Unbounded_String
                 ("step " & To_String (Step.Name) & " runs on "
                  & Harnesses.Name_Of (Step.Harness)
                  & ", which cannot run a step interactively"));
         end if;
      end loop;
      return Result;
   end Problems;

end Synapse.Pipeline.Interactive_Harnesses;
