with Ada.Strings.Unbounded;

with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Agents.Transcript_Readers;
with Synapse.Harness.Registry;

package body Synapse.Brain.Agents.Transcript_Files is

   use Ada.Strings.Unbounded;

   --  A larger transcript counts as missing.
   Largest : constant := 256 * 1_024 * 1_024;

   function File_Text (Path : String) return Maybe_Text is
     (Core.Optional_Text.Of_Value
        (To_Unbounded_String (Adapters.File_Bytes.Read (Path, Largest))));

   function Text_Of
     (Started : Entries.Item;
      Runner  : in out Ports.Process_Runner.Runner'Class) return Maybe_Text is
   begin
      declare
         Harness : constant Harness_Kind := Harness_Of (Started.Origin);
      begin
         return
           (if not Harness.Found then Core.Optional_Text.None
            else
              Synapse.Harness.Registry.Reader_For (Harness.Value).Text_Of
                (To_String (Started.Episode), To_String (Started.Trace),
                 Runner));
      end;
   exception
      when others =>
         return Core.Optional_Text.None;
   end Text_Of;

end Synapse.Brain.Agents.Transcript_Files;
