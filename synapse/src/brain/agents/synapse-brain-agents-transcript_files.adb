with Ada.Strings.Unbounded;

with Synapse.Adapters.File_Bytes;
with Synapse.Core.Text_Lists;

package body Synapse.Brain.Agents.Transcript_Files is

   use Ada.Strings.Unbounded;

   package Process_Runner renames Synapse.Ports.Process_Runner;

   --  A larger transcript counts as missing.
   Largest : constant := 256 * 1_024 * 1_024;

   --  Its own server, so that none is left running, and the id after `--`,
   --  so that it is never read as an option.
   function Exported
     (Session : String; Runner : in out Process_Runner.Runner'Class)
      return Maybe_Text
   is
      Args : constant Core.Text_Lists.Vector :=
        [To_Unbounded_String ("session"),
         To_Unbounded_String ("export"),
         To_Unbounded_String ("--standalone"),
         To_Unbounded_String ("--"),
         To_Unbounded_String (Session)];
      Got  : constant Process_Runner.Result :=
        Runner.Run ("opencode", Args, (others => <>));
   begin
      return
        (if Process_Runner.Succeeded (Got)
         then Core.Optional_Text.Of_Value (Got.Output)
         else Core.Optional_Text.None);
   end Exported;

   function Text_Of
     (Started : Entries.Item;
      Runner  : in out Process_Runner.Runner'Class) return Maybe_Text is
   begin
      case Harness_Of (Started.Origin) is
         when Unknown =>
            return Core.Optional_Text.None;

         when Claude | Codex =>
            return
              Core.Optional_Text.Of_Value
                (To_Unbounded_String
                   (Adapters.File_Bytes.Read
                      (To_String (Started.Transcript), Largest)));

         when Opencode =>
            return
              (if Started.Session = "" then Core.Optional_Text.None
               else Exported (To_String (Started.Session), Runner));
      end case;
   exception
      when others =>
         return Core.Optional_Text.None;
   end Text_Of;

end Synapse.Brain.Agents.Transcript_Files;
