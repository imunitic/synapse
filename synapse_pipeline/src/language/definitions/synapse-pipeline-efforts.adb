with Ada.Characters.Handling;
with Ada.Strings.Unbounded;

with Synapse.Harness.Pipeline_Registry;

package body Synapse.Pipeline.Efforts is

   use Ada.Strings.Unbounded;

   function Lower (Value : String) return String
     renames Ada.Characters.Handling.To_Lower;

   overriding function Is_Offered
     (Item : Listed; Value : String) return Boolean is
   begin
      return
        (for some Name of Offered (Listed'Class (Item)) =>
           To_String (Name) = Lower (Value));
   end Is_Offered;

   overriding function Names (Item : Listed) return String is
      Text : Unbounded_String;
   begin
      for Name of Offered (Listed'Class (Item)) loop
         if Length (Text) > 0 then
            Append (Text, ", ");
         end if;
         Append (Text, Name);
      end loop;
      return To_String (Text);
   end Names;

   overriding function Normalized
     (Item : Listed; Value : String) return String
   is (Lower (Value));

   overriding function Model_Need (Item : Listed) return String is ("");

   function Is_Offered
     (Harness : Harnesses.Harness_Kind; Value : String) return Boolean
   is (Synapse.Harness.Pipeline_Registry.Efforts_For (Harness).Is_Offered
         (Value));

   function Names (Harness : Harnesses.Harness_Kind) return String is
     (Synapse.Harness.Pipeline_Registry.Efforts_For (Harness).Names);

   function Normalized
     (Harness : Harnesses.Harness_Kind; Value : String) return String
   is (Synapse.Harness.Pipeline_Registry.Efforts_For (Harness).Normalized
         (Value));

   function Model_Need (Harness : Harnesses.Harness_Kind) return String is
     (Synapse.Harness.Pipeline_Registry.Efforts_For (Harness).Model_Need);

end Synapse.Pipeline.Efforts;
