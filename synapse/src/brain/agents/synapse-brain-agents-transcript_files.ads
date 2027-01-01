with Synapse.Brain.Entries;
with Synapse.Core.Optional_Text;
with Synapse.Ports.Process_Runner;

--  Where the transcript of a session in the record comes from.

package Synapse.Brain.Agents.Transcript_Files is

   --  A transcript, or nothing.
   subtype Maybe_Text is Core.Optional_Text.Option;

   --  The transcript of the session that Started began, for
   --  Transcripts.Read, from where the reader of its harness finds it.
   --  Nothing when there is none any more, it cannot be read or the harness
   --  is Unknown. It never raises.
   function Text_Of
     (Started : Entries.Item;
      Runner  : in out Ports.Process_Runner.Runner'Class) return Maybe_Text
   with Pre => Started.Kind in Entries.Episode_Began;

   --  The transcript in the file at Path, for a reader whose harness writes
   --  one. It raises when the file cannot be read or is too large to count.
   function File_Text (Path : String) return Maybe_Text;

end Synapse.Brain.Agents.Transcript_Files;
