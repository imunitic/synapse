with Synapse.Brain.Agents.Conversations;
with Synapse.Core.Optional_Text;
with Synapse.Ports.Process_Runner;

--  What reads the transcripts of one harness.

package Synapse.Brain.Agents.Transcript_Readers is

   type Reader is interface;

   --  The turns in Text, a transcript as the harness writes it.
   function Turns
     (Item : Reader; Text : String)
      return Conversations.Turn_Vectors.Vector is abstract;

   --  The transcript of the session with the id Session, whose record names
   --  Trace; nothing when there is none. It may raise when the transcript
   --  cannot be read.
   function Text_Of
     (Item    : Reader;
      Session : String;
      Trace   : String;
      Runner  : in out Synapse.Ports.Process_Runner.Runner'Class)
      return Core.Optional_Text.Option is abstract;

end Synapse.Brain.Agents.Transcript_Readers;
