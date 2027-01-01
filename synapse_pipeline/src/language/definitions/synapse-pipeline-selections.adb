with Synapse.Core.Harnesses;
with Synapse.Pipeline.Efforts;

package body Synapse.Pipeline.Selections is

   use Ada.Strings.Unbounded;

   function Refuse (Message : String) return Selection_Results.Result
   is (Selection_Results.Failure (To_Unbounded_String (Message)));

   function Make
     (Harness : Harnesses.Kind_Options.Option;
      Model   : Synapse.Core.Optional_Text.Option;
      Effort  : Synapse.Core.Optional_Text.Option)
      return Selection_Results.Result is
   begin
      if not Harness.Found then
         if Model.Found then
            return Refuse ("a model needs a harness to run it");
         elsif Effort.Found then
            return Refuse ("an effort needs a harness to run it");
         end if;
         return Selection_Results.Success (No_Selection);
      end if;

      declare
         Kind : constant Harnesses.Harness_Kind := Harness.Value;
         Name : constant String := Harnesses.Name_Of (Kind);
      begin
         if not Effort.Found then
            return Selection_Results.Success
              ((Chosen => True, Harness => Kind, Model => Model,
                Effort => Synapse.Core.Optional_Text.None));
         end if;

         declare
            Value : constant String := To_String (Effort.Value);
         begin
            if not Efforts.Is_Offered (Kind, Value) then
               return Refuse
                 ("the run asks " & Name & " for effort '" & Value & "'; "
                  & (if Efforts.Names (Kind) = ""
                     then "that is not the name of a variant"
                     else Name & " offers " & Efforts.Names (Kind)));
            end if;
            if Efforts.Model_Need (Kind) /= "" and then not Model.Found then
               return Refuse
                 ("an " & Synapse.Core.Harnesses.Label_Of (Kind)
                  & " variant needs a model; " & Efforts.Model_Need (Kind));
            end if;
            return Selection_Results.Success
              ((Chosen  => True, Harness => Kind, Model => Model,
                Effort  =>
                  Synapse.Core.Optional_Text.Of_Value
                    (To_Unbounded_String (Efforts.Normalized (Kind, Value)))));
         end;
      end;
   end Make;

end Synapse.Pipeline.Selections;
