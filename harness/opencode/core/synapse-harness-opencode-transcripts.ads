--  OpenCode's transcript: the one JSON object `opencode session export`
--  prints.

with Synapse.Brain.Agents.Conversations;
with Synapse.Brain.Agents.Transcript_Readers;
with Synapse.Core.Optional_Text;
with Synapse.Ports.Process_Runner;

package Synapse.Harness.Opencode.Transcripts is

   package Port renames Synapse.Brain.Agents.Transcript_Readers;

   type Reader is new Port.Reader with null record;

   overriding function Turns
     (Item : Reader; Text : String)
      return Synapse.Brain.Agents.Conversations.Turn_Vectors.Vector;

   overriding function Text_Of
     (Item    : Reader;
      Session : String;
      Trace   : String;
      Runner  : in out Synapse.Ports.Process_Runner.Runner'Class)
      return Synapse.Core.Optional_Text.Option;

end Synapse.Harness.Opencode.Transcripts;
