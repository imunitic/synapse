with Ada.Strings.Unbounded;

with Synapse.Adapters.Brain_Settings;
with Synapse.Brain.Agents.Models;
with Synapse.Brain.Source;
with Synapse.Core.Text_Lists;
with Synapse.Ports.Clock;
with Synapse.Ports.Process_Runner;

--  The sleep run: with the help of a model it finds in the transcripts of
--  sessions what was missing, takes fragments from notes, tests the triggers
--  against older sessions, looks for contradictions and for patterns.
--
--  It writes entries to the record and a report, never to the source.
--  What the budget of the day does not reach stays for the next run.

package Synapse.Brain.Agents.Sleeps is

   --  Who is asked.
   type Model is limited interface;

   --  Asks M one question and gives its reply.
   function Ask
     (M : in out Model; Prompt : String) return Models.Reply is abstract;

   --  How a sleep run ended.
   type State is
     (
      --  It went to its end, or as far as the budget or a quota allowed.
      Done,

      --  Another sleep run is at work, so this one did nothing.
      Held,

      --  It could not begin, no question got an answer, or the record could
      --  not be written.
      Failed);

   --  What a sleep run came to.
   type Outcome is record
      State  : Sleeps.State := Failed;

      --  What its questions used.
      Tokens : Natural := 0;

      --  What went wrong last, or "". Also when it is Done.
      Problem : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  One run with the model of Harness. It works on the record as it is at
   --  the start:
   --
   --  1. Replay: the sessions of Harness of the last 30 days that have turns
   --     nobody replayed yet, the newest first. Sessions of another harness
   --     are never in a prompt, since their conversations belong to another
   --     provider. A session that wrote no experience gets some from its
   --     replay, with its own day, and the stand of its topic when nobody
   --     changed that later and no run in the background (Stand_Runs) brought
   --     it up to the end of the session. The stand and the experiences a
   --     session was shown can come from any harness. When there is a
   --     personality, the replay also notices which traits of the agent
   --     showed, and they are worked into it.
   --  2. Condense: the notes that were used, the last used first, and then
   --     those that changed since the record began. A note is condensed again
   --     when it changed, or when it is used and its fragments are gone.
   --  3. Test the triggers that are new since the last run over the newest
   --     100 sessions that left something. The triggers of pinned fragments
   --     are left alone. Those that never help are dropped by the light sleep.
   --  4. Compare: at most 20 pairs of fragments about the same subject. When
   --     two contradict each other and both were tested with the same
   --     version, the one tested later wins. Otherwise a person decides, and
   --     also when the other is pinned or only the winner is from text that
   --     others wrote.
   --  5. Look for experiences of a topic that say the same in other words.
   --     When they are of three days together, the last changed one becomes a
   --     candidate for a fact. Those of all harnesses are in the question. It
   --     is only asked when there is a new one since the last run.
   --  6. Dream: whether three distant notes share a pattern. It becomes a
   --     guess, which goes with the third run after it unless it was used or
   --     pinned.
   --
   --  At the end a nap builds the base again, and Store.Report_Path gets the
   --  report. Runs of one day share a file, the first one on top. Root is
   --  that of Store, From is open, and Stopwords are those of Naps. It never
   --  raises.
   function Run
     (Root      : String;
      Harness   : Models.Asked_Harness;
      From      : in out Source.Source'Class;
      Asked     : in out Model'Class;
      Runner    : in out Ports.Process_Runner.Runner'Class;
      Clock     : Ports.Clock.Clock'Class;
      Stopwords : Core.Text_Lists.Set;
      Settings  : Adapters.Brain_Settings.Settings) return Outcome;

end Synapse.Brain.Agents.Sleeps;
