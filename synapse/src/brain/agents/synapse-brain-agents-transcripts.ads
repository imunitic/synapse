with Synapse.Brain.Agents.Conversations;
with Synapse.Core.JSON;

--  Reading the transcript of a session, as each harness writes it, as the
--  same list of turns. The parsing of each is its reader's; what every
--  transcript goes through is here.

package Synapse.Brain.Agents.Transcripts is

   --  The most bytes of a turn's text.
   Longest_Turn : constant := 2_000;

   --  The turns in Text, in their order, as the reader of Harness reads
   --  them; none for Unknown.
   --
   --  A line or an item that is unknown, damaged or cut off is skipped. A
   --  command is there only with its outcome, so a longer transcript of the
   --  same session starts with the same turns. Other tools than the shell
   --  give no turn, and neither does a command that a pinned fragment
   --  stopped, since it did not run.
   --
   --  What a hook or the harness added to a text is left out, secrets are
   --  taken out, and then a long text is cut at the end of a character.
   function Read
     (Harness : Harness_Kind; Text : String)
      return Conversations.Turn_Vectors.Vector;

   ---------------------------------------------------------------------------
   --  For the readers
   ---------------------------------------------------------------------------

   --  Text without the blanks and line ends around it.
   function Trimmed (Text : String) return String;

   --  Whether Text is Before, a number, and nothing else.
   function Is_Exit_Status (Text, Before : String) return Boolean;

   --  Text without each `<Tag>...</Tag>`; one that does not end goes to the
   --  end of Text.
   function Without_Block (Text, Tag : String) return String;

   --  Text without what the hooks of Synapse and Claude Code put into it.
   --  Synapse adds its blocks at the end.
   function Without_Added (Text : String) return String;

   --  Adds a turn, its secrets taken out and cut to Longest_Turn. Only a
   --  Result may be empty: it still says that the command worked.
   procedure Add
     (Turns   : in out Conversations.Turn_Vectors.Vector;
      Kind    : Conversations.Turn_Kind;
      Text    : String;
      At_Time : String);

   --  Adds a command and what it gave, unless a pinned fragment stopped it.
   procedure Add_Command
     (Turns   : in out Conversations.Turn_Vectors.Vector;
      Command : String;
      Output  : String;
      Failed  : Boolean;
      At_Time : String);

   --  The text of Content: a string, or the texts of an array, each on a line
   --  of its own.
   function Joined (Content : Synapse.Core.JSON.Value) return String;

end Synapse.Brain.Agents.Transcripts;
