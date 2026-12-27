with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Brain.Agents.Conversations;
with Synapse.Brain.Entries;
with Synapse.Brain.Experiences;
with Synapse.Brain.Fragments;
with Synapse.Brain.Personalities;
with Synapse.Core.Text_Lists;

--  What the sleep run asks the model, and what it takes from the answers.
--
--  Everything in a prompt that comes from a session or a note is data: it
--  stands between two markers, with secrets taken out. An answer is JSON, and
--  only what can be checked is taken from it.

package Synapse.Brain.Agents.Sleep_Prompts is

   use Ada.Strings.Unbounded;

   --  The most bytes of turns or of a note in one prompt.
   Largest_Data : constant := 60 * 1_024;

   --  A fragment as the model proposes it, without ids, topic and source.
   type Draft is record
      Text     : Unbounded_String;
      Triggers : Fragments.Trigger_Vectors.Vector;
      Foreign  : Boolean := False;
      Version  : Unbounded_String;

      --  A date, or "".
      Tested   : Unbounded_String;

      --  The turn before the knowledge was needed; 0 for a note.
      Turn     : Natural := 0;
   end record;

   --  A list of drafts.
   package Draft_Vectors is new Ada.Containers.Vectors (Positive, Draft);

   ---------------------------------------------------------------------------
   --  Replay
   ---------------------------------------------------------------------------

   --  The part of a transcript that one prompt shows: First .. Last, of which
   --  those before New_From were replayed earlier and only help to
   --  understand the others.
   type Part is record
      First    : Positive := 1;
      New_From : Positive := 1;
      Last     : Natural := 0;
   end record;

   --  The part after the first Replayed turns, with as many turns as
   --  Largest_Data allows, at least one new one.
   function Next_Part
     (Turns : Conversations.Turn_Vectors.Vector; Replayed : Natural)
      return Part
   with Pre => Replayed < Natural (Turns.Length);

   --  Shown has a line for everything the session was shown or opened, a
   --  fragment with its id first; Stored one for everything it kept itself.
   --
   --  With Asks_Memories it also asks what happened and where the work
   --  stands. Stand is what is known of that so far, or "".
   --
   --  With Asks_Traits it also asks which traits of the agent showed, and
   --  gives those of Character, the candidates too, with their ids.
   function Replay
     (Turns         : Conversations.Turn_Vectors.Vector;
      Shows         : Part;
      Shown, Stored : Core.Text_Lists.Vector;
      Asks_Memories : Boolean := False;
      Stand         : String := "";
      Asks_Traits   : Boolean := False;
      Character     : Personalities.Personality := (others => <>))
      return String;

   --  An experience as the model proposes it, never a stand.
   type Memory is record
      Matter : Unbounded_String;
      Text   : Unbounded_String;
      Kind   : Experiences.Experience_Kind := Experiences.Happened;

      --  Without ids, the matter first.
      Triggers : Fragments.Trigger_Vectors.Vector;
   end record;

   --  A list of proposed experiences.
   package Memory_Vectors is new Ada.Containers.Vectors (Positive, Memory);

   --  A trait that showed at a turn of the agent.
   type Seen_Trait is record
      --  Of a trait or candidate in the question, or "" for a new one.
      Id   : Unbounded_String;

      --  Of a new one, else "".
      Text : Unbounded_String;
      Turn : Positive := 1;
   end record;

   --  A list of traits that showed.
   package Seen_Trait_Vectors is new
     Ada.Containers.Vectors (Positive, Seen_Trait);

   --  The most new traits that are taken from one answer.
   Most_New_Traits : constant := 3;

   --  What is taken from the answer to Replay.
   type Replay_Answer (Ok : Boolean := False) is record
      case Ok is
         when True =>
            --  The fragments the agent acted on.
            Used        : Core.Text_Lists.Vector;
            Corrections : Entries.Step_Numbers.Vector;
            Lessons     : Draft_Vectors.Vector;
            Memories    : Memory_Vectors.Vector;

            --  Where the work stands, or "".
            Stand       : Unbounded_String;

            Traits      : Seen_Trait_Vectors.Vector;

         when False =>
            null;
      end case;
   end record;

   --  Not Ok when Answer is no JSON object. What does not fit is left out:
   --
   --  - a used id that is not in Shown_Ids,
   --  - a correction that is no new turn of the person,
   --  - a lesson whose text cannot be that of a fragment, or whose turn is
   --    not shown or is one that no hook sees, because the agent spoke,
   --  - a cue word that does not occur in that turn; a command and its result
   --    count as one turn, as in a lookup,
   --  - a lesson that is left with nothing but Common words as its cue,
   --  - a memory or a stand whose text cannot be that of one, and a memory
   --    whose matter has only Common words,
   --  - a trait with an id that is not in Trait_Ids, a new one whose text
   --    cannot be that of one, one that showed at no new turn of the agent,
   --    the second of the same id or text, and new ones after
   --    Most_New_Traits.
   --
   --  The variants of a cue need not occur in the turn. They count only for a
   --  lesson whose cue does.
   function Read_Replay
     (Answer    : String;
      Turns     : Conversations.Turn_Vectors.Vector;
      Shows     : Part;
      Shown_Ids : Core.Text_Lists.Set;
      Harness   : Harness_Kind;
      Common    : Core.Text_Lists.Set;
      Trait_Ids : Core.Text_Lists.Set := []) return Replay_Answer;

   ---------------------------------------------------------------------------
   --  Where a topic stands
   ---------------------------------------------------------------------------

   --  The newest turns after the first Seen, as many as Largest_Data allows,
   --  at least the last one. When all of them fit, some older ones go before
   --  them.
   function Last_Part
     (Turns : Conversations.Turn_Vectors.Vector; Seen : Natural) return Part
   with Pre => Seen < Natural (Turns.Length);

   --  Asks where Topic stands after the turns of Shows. Seen turns were read
   --  before. Before is the stand as it is, or "". When another session wrote
   --  it, Older is the last turn that is not later than it, or 0: the new
   --  turns up to that one may only add to the stand.
   function Stand
     (Turns  : Conversations.Turn_Vectors.Vector;
      Shows  : Part;
      Seen   : Natural;
      Topic  : String;
      Before : String;
      Older  : Natural := 0) return String;

   --  What is taken from the answer to Stand.
   type Stand_Answer (Ok : Boolean := False) is record
      case Ok is
         when True =>
            --  The new stand, or "" when the old one stays.
            Text : Unbounded_String;

         when False =>
            null;
      end case;
   end record;

   --  Not Ok when Answer is no JSON object with a text "stand", or when that
   --  text cannot be the one of a stand. Text is "" too when it is Before.
   function Read_Stand (Answer, Before : String) return Stand_Answer;

   ---------------------------------------------------------------------------
   --  Condensing a note
   ---------------------------------------------------------------------------

   Most_Fragments : constant := 3;

   --  A text of more than Largest_Data bytes is cut.
   function Condense (Title, Text : String) return String;

   --  What is taken from the answer to Condense or Dream.
   type Condensed_Answer (Ok : Boolean := False) is record
      case Ok is
         when True =>
            Drafts : Draft_Vectors.Vector;

         when False =>
            null;
      end case;
   end record;

   --  The first Most_Fragments fragments that can be used, each with those of
   --  its cues that have more than Common words. Not Ok when Answer is no
   --  JSON object with a list of fragments.
   function Read_Condensed
     (Answer : String; Common : Core.Text_Lists.Set) return Condensed_Answer;

   ---------------------------------------------------------------------------
   --  A narrower cue
   ---------------------------------------------------------------------------

   --  Examples are texts at which T fired for nothing.
   function Narrow
     (Fragment_Text : String;
      T             : Fragments.Trigger;
      Examples      : Core.Text_Lists.Vector) return String;

   --  What is taken from the answer to Narrow.
   type Narrowed_Answer (Ok : Boolean := False) is record
      case Ok is
         when True =>
            --  Without an id, for the same harness as T.
            Trigger : Fragments.Trigger;

         when False =>
            null;
      end case;
   end record;

   --  Not Ok when Answer has no cue that can be used.
   function Read_Narrowed
     (Answer : String;
      T      : Fragments.Trigger;
      Common : Core.Text_Lists.Set) return Narrowed_Answer;

   ---------------------------------------------------------------------------
   --  Comparing fragments
   ---------------------------------------------------------------------------

   --  Two fragments to be compared.
   type Fragment_Pair is record
      Left, Right : Fragments.Fragment;
   end record;

   --  The pairs of one question.
   package Fragment_Pairs is new
     Ada.Containers.Vectors (Positive, Fragment_Pair);

   Most_Pairs : constant := 20;

   --  All pairs in one question, because every question costs what the
   --  harness adds to it.
   function Compare (Pairs : Fragment_Pairs.Vector) return String
   with Pre => Natural (Pairs.Length) <= Most_Pairs;

   --  Numbers in a list of the question, counted from 1.
   package Pair_Numbers is new Ada.Containers.Vectors (Positive, Positive);

   --  What is taken from the answer to Compare.
   type Compared_Answer (Ok : Boolean := False) is record
      case Ok is
         when True =>
            --  The pairs that contradict each other, each once.
            Contradictions : Pair_Numbers.Vector;

         when False =>
            null;
      end case;
   end record;

   --  Asked is how many pairs there were; another number is left out. Not Ok
   --  when Answer is no JSON object with a list of contradictions.
   function Read_Compared
     (Answer : String; Asked : Natural) return Compared_Answer;

   ---------------------------------------------------------------------------
   --  Experiences on the same matter
   ---------------------------------------------------------------------------

   --  How many of Items, from the first on, fit into Largest_Data.
   function Most_That_Fit
     (Items : Experiences.Experience_Vectors.Vector) return Natural;

   --  Items as a numbered list, as many as fit.
   function Same_Matter
     (Items : Experiences.Experience_Vectors.Vector) return String;

   --  Groups of numbers of one question.
   package Group_Vectors is new
     Ada.Containers.Vectors
       (Positive, Pair_Numbers.Vector, "=" => Pair_Numbers."=");

   --  What is taken from the answer to Same_Matter.
   type Same_Answer (Ok : Boolean := False) is record
      case Ok is
         when True =>
            --  The numbers of those that say the same, at least two in each.
            Groups : Group_Vectors.Vector;

         when False =>
            null;
      end case;
   end record;

   --  Asked is how many were in the list. A number that was not asked, or is
   --  in an earlier group, is left out. Not Ok when Answer is no JSON object
   --  with a list of groups.
   function Read_Same (Answer : String; Asked : Natural) return Same_Answer;

   ---------------------------------------------------------------------------
   --  Dreaming
   ---------------------------------------------------------------------------

   --  The most bytes of each note in the question.
   Largest_Dream : constant := 12 * 1_024;

   --  The title and text of a note to dream of.
   type Dream_Note is record
      Title, Text : Unbounded_String;
   end record;

   --  The three notes of one dream.
   type Dream_Notes is array (1 .. 3) of Dream_Note;

   --  Asks whether the three Notes share a pattern.
   function Dream (Notes : Dream_Notes) return String;

   --  As Read_Condensed, with one fragment at most: the pattern. It has no
   --  version and no date, because nobody tested it.
   function Read_Dream
     (Answer : String; Common : Core.Text_Lists.Set) return Condensed_Answer;

end Synapse.Brain.Agents.Sleep_Prompts;
