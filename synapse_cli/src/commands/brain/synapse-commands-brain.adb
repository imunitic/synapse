with Ada.Characters.Handling;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Brain_Settings;
with Synapse.Adapters.Child_Environment;
with Synapse.Adapters.Conf_Files;
with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.Projects;
with Synapse.Adapters.Work_Dirs;
with Synapse.Brain.Agents.Models;
with Synapse.Brain.Agents.Sleeps;
with Synapse.Brain.Agents.Stand_Runs;
with Synapse.Brain.Base;
with Synapse.Brain.Certainties;
with Synapse.Brain.Cues;
with Synapse.Brain.Entries;
with Synapse.Brain.Events;
with Synapse.Brain.Experiences;
with Synapse.Brain.Fragments;
with Synapse.Brain.Intentions;
with Synapse.Brain.Layers;
with Synapse.Brain.Light_Sleeps;
with Synapse.Brain.Lists;
with Synapse.Brain.Lookups;
with Synapse.Brain.Naps;
with Synapse.Brain.Record_File;
with Synapse.Brain.Source;
with Synapse.Brain.Store;
with Synapse.Brain.Topics;
with Synapse.Brain.Vault_Source;
with Synapse.Commands.Brain_Log;
with Synapse.Commands.Brain_Support;
with Synapse.Commands.Cli_Args;
with Synapse.Commands.Turn_Counts;
with Synapse.Core.JSON;
with Synapse.Harness.Registry;
with Synapse.Ports.Process_Runner;

package body Synapse.Commands.Brain is

   use Ada.Strings.Unbounded;
   use Synapse.Commands.Brain_Support;
   use type Ada.Directories.File_Kind;
   use type Synapse.Adapters.Brain_Settings.Sleep_Kind;
   use type Synapse.Brain.Experiences.Experience_Kind;
   use type Synapse.Brain.Agents.Harness_Kind;
   use type Synapse.Brain.Severity;
   use type Synapse.Brain.Store.State;

   package Agents renames Synapse.Brain.Agents;
   package Base renames Synapse.Brain.Base;
   package Certainties renames Synapse.Brain.Certainties;
   package Entries renames Synapse.Brain.Entries;
   package Events renames Synapse.Brain.Events;
   package Experiences renames Synapse.Brain.Experiences;
   package Fragments renames Synapse.Brain.Fragments;
   package Intentions renames Synapse.Brain.Intentions;
   package JSON renames Synapse.Core.JSON;
   package Lookups renames Synapse.Brain.Lookups;
   package Store renames Synapse.Brain.Store;
   package Vault_Source renames Synapse.Brain.Vault_Source;

   subtype Settings is Synapse.Adapters.Brain_Settings.Settings;

   LF : constant Character := Character'Val (10);

   Prog : constant String := "synapse brain";

   --  The most that `ask` prints of each.
   Most_Fragments : constant := 5;
   Most_Notes     : constant := 10;
   Most_Memories  : constant := 3;

   --  The most triggers an experience has, that of its matter included.
   Most_Triggers : constant := 6;

   Usage_Text : constant String :=
     "usage: synapse brain ask <text>" & LF &
     "       synapse brain learn --cue <words> [--cue <words>]..." & LF &
     "                           [--state " &
     "after-error|before-irreversible]" & LF &
     "                           [--source <note path> | --session " &
     "<harness>:<id>]" & LF &
     "                           [--general | [--private] " &
     "[--topic <name> [--new-topic]]]" & LF &
     "                           [--corrects <id>] [--from <id>]" & LF &
     "       synapse brain remember --matter <words> --session " &
     "<harness>:<id>" & LF &
     "                              [--cue <words>]... " &
     "[--closed | --small]" & LF &
     "                              [--private] " &
     "[--topic <name> [--new-topic]]" & LF &
     "       synapse brain remember --open --matter <words> --session " &
     "<harness>:<id>" & LF &
     "                              [--before <command>] " &
     "[--from <date>] [--until <date>]" & LF &
     "                              [--cue <words>]... [--private]" & LF &
     "                              [--topic <name> [--new-topic]]" & LF &
     "       synapse brain remember --dropped --matter <words> --session " &
     "<harness>:<id>" & LF &
     "                              [--topic <name>]" & LF &
     "       synapse brain remember --stand --session <harness>:<id> " &
     "[--replaces <id>]" & LF &
     "                              [--private] " &
     "[--topic <name> [--new-topic]]" & LF &
     "       synapse brain forget <id>" & LF &
     "       synapse brain unmark <id>" & LF &
     "       synapse brain list [--topic <name>] [--format json|text]" &
     LF &
     "       synapse brain log [--since <time>] [--topic <name>] " &
     "[--format json|text]" & LF &
     "                         [--follow]" & LF &
     "       synapse brain pin [--severity warn|ask] <id>" & LF &
     "       synapse brain unpin <id>" & LF &
     "       synapse brain nap [--rebuild]" & LF &
     "       synapse brain sleep [--harness claude|codex|opencode]" & LF &
     "       synapse brain stand --session <harness>:<id>" & LF &
     "       synapse brain report [<date>]" & LF &
     LF &
     "  ask    searches the brain and then the vault, and says for each " &
     "line where" & LF &
     "         it comes from; last come open intentions and memories of " &
     "past" & LF &
     "         sessions, each with its day" & LF &
     "  learn  keeps the lesson on standard input, at most 600 bytes, and " &
     "prints its" & LF &
     "         id. It comes up when all words of one --cue occur, with " &
     "--state only" & LF &
     "         in that situation. It needs a source: a note, or the " &
     "session with" & LF &
     "         claude, codex or opencode as its harness. Its topic is that " &
     "of the note," & LF &
     "         or of this checkout for a session; --general gives it none. " &
     "Outside its" & LF &
     "         topic it comes up only when its cue is clear by itself: two " &
     "words, or" & LF &
     "         one that looks like a name." & LF &
     "         --corrects takes out the fragment that is wrong; the new " &
     "one keeps" & LF &
     "         its topic and stays private. With the same text only its cues " &
     "change:" & LF &
     "         those given take the place of the old ones. --from deletes " &
     "the" & LF &
     "         experience that the lesson was made from" & LF &
     "  remember" & LF &
     "         keeps the experience on standard input, at most 600 bytes, " &
     "and prints" & LF &
     "         its id: what was done and why, with --closed that something " &
     "is no longer" & LF &
     "         open, with --small a small thing beside the work. It comes " &
     "up by its" & LF &
     "         matter or by a --cue. A later one on the same matter of the " &
     "topic" & LF &
     "         replaces it. --stand says where the topic stands, in at most " &
     "1200 bytes;" & LF &
     "         each topic has one, and it is replaced only by its id. The " &
     "topic is that" & LF &
     "         of this checkout." & LF &
     "         --open keeps what is to be done as an intention and prints " &
     "its id. It" & LF &
     "         is open until it is done, dropped or missed. --from and " &
     "--until are the" & LF &
     "         first and last day it is due, such as 2026-01-31, and " &
     "--before the" & LF &
     "         command it is to be done before. --closed on the matter and " &
     "topic of an" & LF &
     "         open intention says that it is done: it is removed, and the " &
     "text is kept" & LF &
     "         as a closed experience, or not at all with " &
     "SYNAPSE_BRAIN_EXPERIENCE off." & LF &
     "         --dropped removes it and reads no standard input" & LF &
     "  --topic" & LF &
     "         names another topic: a project prefix, or anything else such " &
     "as ""tax" & LF &
     "         return"". A new name that is almost a known one is refused " &
     "unless" & LF &
     "         --new-topic says that it is meant" & LF &
     "  --private" & LF &
     "         keeps it from coming up outside its topic, also with ask" & LF &
     "  forget deletes a fragment or an experience, and drops an " &
     "intention. A" & LF &
     "         pinned fragment stays until its pin is taken away" & LF &
     "  unmark says that an experience is no fact after all; its time runs " &
     "on" & LF &
     "  list   the pinned fragments, the others with the last used first, " &
     "the" & LF &
     "         open intentions, the experiences, open contradictions and " &
     "what was" & LF &
     "         searched for and not found" & LF &
     "  log    what happened, such as what came up, was used or learned, " &
     "the oldest" & LF &
     "         first. --since takes a day, such as 2026-01-31, or a time, " &
     "such as" & LF &
     "         2026-01-31T15:00:00+01:00; without it, today. --follow goes " &
     "on with" & LF &
     "         what happens from then on, until it is stopped" & LF &
     "  pin    keeps a fragment outside the list: it is never forgotten, " &
     "and stops" & LF &
     "         a command that wakes it once. With --severity warn, the " &
     "default, the" & LF &
     "         agent has to take care, with ask it has to ask you first. " &
     "Pinning" & LF &
     "         again changes the severity" & LF &
     "  nap    works what is new in the record and the vault into the " &
     "brain;" & LF &
     "         --rebuild does so from the beginning" & LF &
     "  sleep  puts in order what the brain holds, without a model: joins " &
     "fragments" & LF &
     "         that say the same, links those that are used together, learns" &
     " cues from" & LF &
     "         searches and drops cues that never help. With --harness it " &
     "then learns" & LF &
     "         from past sessions and from notes with the model of the " &
     "harness, which" & LF &
     "         gets the text of its own sessions and of notes. That runs " &
     "only when" & LF &
     "         SYNAPSE_BRAIN_SLEEP is deep, and uses at most" & LF &
     "         SYNAPSE_BRAIN_SLEEP_TOKENS a day" & LF &
     "  stand  brings where the topic of a session stands up to date, with " &
     "the model" & LF &
     "         of its harness, which gets the text of the session. The " &
     "hooks run it" & LF &
     "         by themselves when SYNAPSE_BRAIN_SLEEP is deep" & LF &
     "  report what the sleep runs of a day did, such as 2026-01-31, or of " &
     "the last" & LF &
     "         day that has a report" & LF;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   --  A line on standard error, and the code of a failure.
   function Failure (Env : Environment; Text : String) return Exit_Code is
   begin
      Complain (Env, Prog & ": " & Text & LF);
      return 1;
   end Failure;

   function Root_Of (Env : Environment) return String is
     (Synapse.Adapters.Work_Dirs.Root (Env.Vars.all));

   function Topic_Here (Env : Environment) return String is
     (Synapse.Adapters.Projects.Project_At (Env.Vars.all, "."));

   --  Opens the vault. Ok is False without one, also when its folder is not
   --  there: that would look like a vault whose notes were all deleted.
   procedure Open_Vault
     (Env   : Environment;
      Vault : in out Vault_Source.Vault_Source;
      Ok    : out Boolean)
   is
      Dir : constant Synapse.Adapters.Conf_Files.Maybe_Path :=
        Synapse.Adapters.Conf_Files.Vault_Dir (Env.Vars.all);
   begin
      Ok :=
        Dir.Found
        and then Ada.Directories.Exists (To_String (Dir.Value))
        and then
          Ada.Directories.Kind (To_String (Dir.Value))
          = Ada.Directories.Directory;
      if Ok then
         Vault_Source.Open (Vault, Env.Vars, Ok);
      end if;
   exception
      when others =>
         Ok := False;
   end Open_Vault;

   Unreadable_Text : constant String :=
     "the brain cannot be read; `synapse brain nap` builds it again";

   Unwritten_Text : constant String := "the record cannot be written";

   Private_Text : constant String :=
     "nothing is private without a topic; name one with --topic";

   ---------------------------------------------------------------------------
   --  ask
   ---------------------------------------------------------------------------

   function Fragment_Line
     (B : Base.Base; F : Fragments.Fragment; R : Lookups.Request)
      return String
   is
      From : constant String := One_Line (Lookups.Origin (B, F));
   begin
      return
        "brain " & To_String (F.Id) & " " & Lookups.Statement (B, F, R)
        & (if From = "" then "" else " [" & From & "]") & LF;
   end Fragment_Line;

   function Note_Line (It : Synapse.Brain.Source.Item) return String is
     ("vault " & (if It.Id = "" then "-" else One_Line (To_String (It.Id)))
      & " " & To_String (It.Locator) & " """
      & One_Line (To_String (It.Title)) & """" & LF);

   function Memory_Line
     (E : Experiences.Experience; Here : Unbounded_String) return String is
     ("memory " & To_String (E.What.Id) & " "
      & Lookups.Memory_Statement (E, Here)
      & (if E.What.Source = "" then ""
         else " [" & One_Line (To_String (E.What.Source)) & "]")
      & LF);

   function Intention_Line
     (I : Intentions.Intention; Here : Unbounded_String) return String is
     ("intention " & To_String (I.What.Id) & " "
      & Lookups.Intention_Statement (I, Here)
      & (if I.What.Source = "" then ""
         else " [" & One_Line (To_String (I.What.Source)) & "]")
      & LF);

   --  Prints the notes that Query finds. Searched is False when there is no
   --  vault or it cannot be searched.
   procedure Ask_Vault
     (Env      : Environment;
      Query    : String;
      Found    : in out Boolean;
      Searched : out Boolean)
   is
      Vault : Vault_Source.Vault_Source;
   begin
      Open_Vault (Env, Vault, Searched);
      if Searched then
         for It of Vault.Search (Query, Most_Notes) loop
            Found := True;
            Say (Env, Note_Line (It));
         end loop;
      end if;
   exception
      when others =>
         Searched := False;
   end Ask_Vault;

   --  What ask says when it found nothing. It says that nothing is
   --  known only when both the brain and the vault were searched.
   function Nothing_Found
     (Brain_Searched, Vault_Searched : Boolean) return String
   is (if Brain_Searched and then Vault_Searched
       then "nothing found in the brain or the vault. Nothing is known about "
            & "this here: look it up, and do not answer from memory"
       elsif Brain_Searched
       then "nothing found in the brain. The vault could not be searched, so "
            & "it may still be known there"
       elsif Vault_Searched
       then "nothing found in the vault. The brain could not be read, so it "
            & "may still be known there"
       else "neither the brain nor the vault could be searched, so nothing "
            & "can be said about what is known");

   function Run_Ask
     (Env : Environment; Query : String; Set : Settings) return Exit_Code
   is
      Root     : constant String := Root_Of (Env);
      Topic    : constant String := Topic_Here (Env);
      Today    : constant String :=
        To_String (Head (+Env.Clock.Timestamp, 10));
      R        : constant Lookups.Request :=
        (Text => +Query, Topic => +Topic, others => <>);
      Opened   : constant Store.Opened := Store.Open (Root, Set);
      Readable : constant Boolean := Opened.State /= Store.Unreadable;
      Found    : Boolean := False;
      Searched : Boolean;
      Items    : Entries.Entry_Vectors.Vector;
      Written  : Boolean;
   begin
      if Opened.State = Store.Ready then
         for F of
           Lookups.Find (Opened.Base, Query, Topic, Most_Fragments)
         loop
            Found := True;
            Say (Env, Fragment_Line (Opened.Base, F, R));
         end loop;
      elsif not Readable then
         Complain (Env, Prog & ": " & Unreadable_Text & LF);
      end if;
      Ask_Vault (Env, Query, Found, Searched);
      if not Searched then
         Complain (Env, Prog & ": there is no vault to search" & LF);
      end if;
      for F of
        Lookups.Find
          (Opened.Base, Query, Topic, Most_Memories,
           Synapse.Brain.Layers.Intentions, Today)
      loop
         Found := True;
         Say
           (Env,
            Intention_Line
              (Opened.Base.Intentions (To_String (F.Id)), +Topic));
      end loop;
      for F of
        Lookups.Find
          (Opened.Base, Query, Topic, Most_Memories,
           Synapse.Brain.Layers.Experience)
      loop
         Found := True;
         Say
           (Env,
            Memory_Line
              (Opened.Base.Experiences (To_String (F.Id)), +Topic));
      end loop;

      Items.Append
        (Entries.Item'
           (Kind    => Entries.Searched,
            At_Time => +Env.Clock.Timestamp,
            Topic   => +Topic,
            Query   => +Query,
            others  => <>));
      if not Found then
         Say
           (Env,
            Nothing_Found
              (Brain_Searched => Readable, Vault_Searched => Searched)
            & LF);
         --  Where only one of the two was searched nothing is known to be
         --  missing.
         if Readable and then Searched then
            Items.Append
              (Entries.Item'
                 (Kind    => Entries.Gap,
                  At_Time => +Env.Clock.Timestamp,
                  Topic   => +Topic,
                  Query   => +Query,
                  others  => <>));
         end if;
      end if;
      Written := Store.Add (Root, Items);
      if not Written then
         Complain (Env, Prog & ": " & Unwritten_Text & LF);
      end if;
      return 0;
   end Run_Ask;

   ---------------------------------------------------------------------------
   --  learn
   ---------------------------------------------------------------------------

   --  What the options about the topic say.
   type Topic_Options is record
      --  The name after --topic, or "".
      Name       : Unbounded_String;
      Is_New     : Boolean := False;
      Is_Private : Boolean := False;
   end record;

   type Lesson is record
      Cues       : Lists.Vector;
      Any        : Boolean := True;
      State      : Synapse.Brain.Situation := Synapse.Brain.Neither;
      Note       : Unbounded_String;
      Harness    : Agents.Harness_Kind := Agents.Unknown;
      Session    : Unbounded_String;
      Is_General : Boolean := False;
      About      : Topic_Options;
      Corrects   : Unbounded_String;

      --  The experience the lesson was made from, or "".
      From : Unbounded_String;
   end record;

   procedure Parse_Lesson
     (Args : Lists.Vector; L : out Lesson; Ok : out Boolean)
   is
      I     : Positive := 2;
      Value : Unbounded_String;
   begin
      L := (others => <>);
      Ok := True;
      while Ok and then I <= Natural (Args.Length) loop
         declare
            Flag : constant String := To_String (Args (I));
         begin
            if Flag = "--general" then
               L.Is_General := True;
            elsif Flag = "--private" then
               L.About.Is_Private := True;
            elsif Flag = "--new-topic" then
               L.About.Is_New := True;
            else
               Cli_Args.Take_Value (Args, I, Value, Ok);
               Ok := Ok and then Value /= "";
               if not Ok then
                  null;
               elsif Flag = "--cue" then
                  L.Cues.Append (Value);
               elsif Flag = "--state" then
                  L.Any := False;
                  if Value = "after-error" then
                     L.State := Synapse.Brain.After_Error;
                  elsif Value = "before-irreversible" then
                     L.State := Synapse.Brain.Before_Irreversible;
                  else
                     Ok := False;
                  end if;
               elsif Flag = "--source" then
                  L.Note := Value;
               elsif Flag = "--session" then
                  Take_Session (To_String (Value), L.Harness, L.Session, Ok);
               elsif Flag = "--topic" then
                  L.About.Name := Value;
               elsif Flag = "--corrects" then
                  L.Corrects := Value;
               elsif Flag = "--from" then
                  L.From := Value;
               else
                  Ok := False;
               end if;
            end if;
         end;
         I := I + 1;
      end loop;
      Ok :=
        Ok and then not L.Cues.Is_Empty
        and then (L.Note = "") /= (L.Session = "")
        and then
          not (L.Is_General
               and then (L.About.Name /= "" or else L.About.Is_Private))
        and then not (L.About.Is_New and then L.About.Name = "");
   end Parse_Lesson;

   --  The words of Cue, each once.
   function Terms_Of (Cue : String) return Lists.Vector is
      Result : Lists.Vector;
   begin
      for Word of Synapse.Brain.Cues.Words_Of (Cue) loop
         if not Result.Contains (Word) then
            Result.Append (Word);
         end if;
      end loop;
      return Result;
   end Terms_Of;

   --  Why Cue cannot wake a fragment, or "" when it can. Name is what the
   --  person knows it as.
   function Why_No_Cue
     (Cue       : String;
      Stopwords : Synapse.Core.Text_Lists.Set;
      Name      : String := "cue") return String
   is
      Reason : constant String := Fragments.Why_Not (Cue);
      Common : constant Synapse.Core.Text_Lists.Set :=
        Synapse.Brain.Naps.Common_Words.Union (Stopwords);
   begin
      return
        (if Reason /= "" then "a " & Name & " cannot be used: " & Reason
         elsif (for all Term of Terms_Of (Cue) =>
                  Common.Contains (To_String (Term)))
         then "the " & Name & " """ & Cue & """ has only common words"
         else "");
   end Why_No_Cue;

   --  Adds a trigger for each of Cues that F does not have yet.
   procedure Add_Triggers
     (F     : in out Fragments.Fragment;
      Cues  : Lists.Vector;
      Any   : Boolean := True;
      State : Synapse.Brain.Situation := Synapse.Brain.Neither)
   is
      T     : Fragments.Trigger;
      Known : Boolean;
   begin
      for Cue of Cues loop
         T.Terms := Terms_Of (To_String (Cue));
         T.Any   := Any;
         T.State := State;
         T.Id := +Fragments.Id_For (T, To_String (F.Id));
         Known := (for some Old of F.Triggers => Old.Id = T.Id);
         if not Known then
            F.Triggers.Append (T);
         end if;
      end loop;
   end Add_Triggers;

   --  The most bytes the name of a topic has.
   Longest_Topic : constant := 60;

   --  The topics there are: the known projects, that of this checkout, and
   --  what the brain has something about.
   function Known_Topics
     (Env : Environment; B : Base.Base) return Synapse.Core.Text_Lists.Set
   is
      Result : Synapse.Core.Text_Lists.Set;
   begin
      for P of Synapse.Adapters.Projects.Known (Env.Vars.all) loop
         Result.Include (To_String (P.Prefix));
      end loop;
      Result.Include (Topic_Here (Env));
      for F of B.Fragments loop
         Result.Include (To_String (F.Topic));
      end loop;
      for E of B.Experiences loop
         Result.Include (To_String (E.What.Topic));
      end loop;
      for I of B.Intentions loop
         Result.Include (To_String (I.What.Topic));
      end loop;
      Result.Exclude (Synapse.Brain.General);
      return Result;
   end Known_Topics;

   --  The topic that O names: a known one in its spelling, the prefix of a
   --  project named in full, or a new one. Why says what is against it, else
   --  it is "".
   procedure Find_Topic
     (Env       : Environment;
      B         : Base.Base;
      O         : Topic_Options;
      Stopwords : Synapse.Core.Text_Lists.Set;
      Topic     : out Unbounded_String;
      Why       : out Unbounded_String)
   is
      use Ada.Characters.Handling;

      Name  : constant String := Trimmed (To_String (O.Name));
      Known : constant Synapse.Core.Text_Lists.Set := Known_Topics (Env, B);

      function Almost (T : String) return String is
        ("there is no topic " & Name & ", but there is " & T
         & "; --new-topic makes a new one");
   begin
      Topic := +Name;
      Why := Null_Unbounded_String;
      for T of Known loop
         if To_Lower (T) = To_Lower (Name) then
            Topic := +T;
            return;
         end if;
      end loop;
      for P of Synapse.Adapters.Projects.Known (Env.Vars.all) loop
         if To_Lower (To_String (P.Name)) = To_Lower (Name) then
            Topic := P.Prefix;
            return;
         end if;
      end loop;
      Why := +Why_No_Cue (Name, Stopwords, "topic");
      if Why = "" and then Name'Length > Longest_Topic then
         Why :=
           +("a topic has at most" & Integer'Image (Longest_Topic) & " bytes");
      elsif Why = "" and then (for some C of Name => C < ' ') then
         Why := +"a topic is one line";
      elsif Why = "" and then not O.Is_New then
         for T of Known loop
            if Synapse.Brain.Topics.Is_Similar (T, Name) then
               Why := +Almost (T);
               return;
            end if;
         end loop;
         for P of Synapse.Adapters.Projects.Known (Env.Vars.all) loop
            if Synapse.Brain.Topics.Is_Similar (To_String (P.Name), Name) then
               Why := +Almost (To_String (P.Prefix));
               return;
            end if;
         end loop;
      end if;
   end Find_Topic;

   --  Records the lesson L. From is the note it comes from, or nothing for a
   --  session. Named is the topic it names, or "".
   function Keep
     (Env    : Environment;
      Text   : String;
      L      : Lesson;
      Named  : Unbounded_String;
      From   : Synapse.Brain.Source.Maybe_Item;
      Opened : Store.Opened) return Exit_Code
   is
      B       : Base.Base renames Opened.Base;
      Old     : constant String := To_String (L.Corrects);
      Topic   : constant String :=
        (if L.Is_General then Synapse.Brain.General
         elsif Named /= "" then To_String (Named)
         elsif Old /= "" then To_String (B.Fragments (Old).Topic)
         elsif From.Found then To_String (From.Value.Topic)
         else Topic_Here (Env));
      Now     : constant String := Env.Clock.Timestamp;

      --  As far as its id needs it.
      Begun   : constant Fragments.Fragment :=
        (Text       => +Text,
         Topic      => +Topic,
         Is_Private =>
           Topic /= Synapse.Brain.General
           and then
             (L.About.Is_Private
              or else (Old /= "" and then B.Fragments (Old).Is_Private)),
         others     => <>);
      Id      : constant String := Base.Id_For (B, Begun);
      F       : Fragments.Fragment := Begun;
      Items   : Entries.Entry_Vectors.Vector;
   begin
      if L.About.Is_Private and then Topic = Synapse.Brain.General then
         return Failure (Env, Private_Text);
      end if;
      if B.Fragments.Contains (Id) then
         --  A correction with the same text is about the cues, so the new ones
         --  take the place of the old ones.
         if Old /= Id then
            F.Triggers := B.Fragments (Id).Triggers;
         end if;
         F.Foreign  := B.Fragments (Id).Foreign;
         --  What was learned about two topics is about neither.
         if B.Fragments (Id).Topic /= Topic then
            F.Topic := +Synapse.Brain.General;
         end if;
      end if;
      F.Id := +Id;
      if From.Found then
         F.Source := From.Value.Locator;
         F.Title  := From.Value.Title;
      else
         F.Source :=
           +Fragments.Episode_Source
                (Agents.Image (L.Harness), To_String (L.Session));
      end if;
      Add_Triggers (F, L.Cues, L.Any, L.State);

      --  The wrong one goes first, so that it does not push another out.
      if Old /= "" and then Old /= Id then
         Items.Append
           (Entries.Item'
              (Kind    => Entries.Retired,
               At_Time => +Now,
               Origin  => Agents.Origin_Of (L.Harness),
               Episode => L.Session,
               Topic   => +Topic,
               Target  => +Old,
               Other   => +Id));
      end if;
      Items.Append
        (Entries.Item'
           (Kind    => Entries.Fragment_Made,
            At_Time => +Now,
            Origin  => Agents.Origin_Of (L.Harness),
            Episode => L.Session,
            Topic   => +Topic,
            Made    => F));
      if not Store.Add (Root_Of (Env), Items) then
         return Failure (Env, Unwritten_Text);
      end if;
      Say (Env, Id & LF);
      if L.From /= "" then
         declare
            Why : Unbounded_String;
         begin
            Store.Forget (Root_Of (Env), To_String (L.From), Now, Why);
            if Why /= "" then
               return
                 Failure
                   (Env,
                    "the lesson is kept, but deleting " & To_String (L.From)
                    & " went wrong: " & To_String (Why));
            end if;
         end;
      end if;
      return 0;
   end Keep;

   function Run_Learn
     (Env : Environment; Args : Lists.Vector; Set : Settings) return Exit_Code
   is
      --  Set with experience switched on, because one can be deleted also when
      --  it is off.
      function With_Experience return Settings is
        ((Set with delta Experience => True));

      L  : Lesson;
      Ok : Boolean;
   begin
      Parse_Lesson (Args, L, Ok);
      if not Ok then
         return Usage_Error (Env, Usage_Text);
      end if;
      declare
         Text      : constant String := Trimmed (Env.Console.Read_Stdin);
         Reason    : constant String := Fragments.Why_Not (Text);
         Stopwords : constant Synapse.Core.Text_Lists.Set :=
           Synapse.Adapters.Conf_Files.Load_Stopwords (Env.Vars.all);
         Opened    : constant Store.Opened :=
           Store.Open (Root_Of (Env), With_Experience);
         Vault     : Vault_Source.Vault_Source;
         From      : Synapse.Brain.Source.Maybe_Item;
         Topic     : Unbounded_String;
         Why_Not   : Unbounded_String;
      begin
         if Reason /= "" then
            return Failure (Env, "the lesson cannot be kept: " & Reason);
         end if;
         for Cue of L.Cues loop
            declare
               Why : constant String :=
                 Why_No_Cue (To_String (Cue), Stopwords);
            begin
               if Why /= "" then
                  return Failure (Env, Why);
               end if;
            end;
         end loop;
         if L.Corrects /= "" then
            if Opened.State = Store.Unreadable then
               return Failure (Env, Unreadable_Text);
            elsif not Opened.Base.Fragments.Contains (To_String (L.Corrects))
            then
               return
                 Failure
                   (Env, "there is no fragment " & To_String (L.Corrects));
            end if;
         end if;
         if L.From /= "" then
            if Opened.State = Store.Unreadable then
               return Failure (Env, Unreadable_Text);
            elsif not Opened.Base.Experiences.Contains (To_String (L.From))
            then
               return
                 Failure
                   (Env, "there is no experience " & To_String (L.From));
            end if;
         end if;
         if L.About.Name /= "" then
            Find_Topic
              (Env, Opened.Base, L.About, Stopwords, Topic, Why_Not);
            if Why_Not /= "" then
               return Failure (Env, To_String (Why_Not));
            end if;
         end if;
         if L.Note /= "" then
            Open_Vault (Env, Vault, Ok);
            if not Ok then
               return Failure (Env, "there is no vault to find the note in");
            end if;
            From := Vault.Describe (To_String (L.Note));
            if not From.Found then
               return
                 Failure (Env, "there is no note " & To_String (L.Note));
            end if;
         end if;
         return Keep (Env, Text, L, Topic, From, Opened);
      end;
   end Run_Learn;

   ---------------------------------------------------------------------------
   --  remember, forget and unmark
   ---------------------------------------------------------------------------

   type Memory is record
      Kind     : Experiences.Experience_Kind := Experiences.Happened;
      Matter   : Unbounded_String;
      Cues     : Lists.Vector;
      Harness  : Agents.Harness_Kind := Agents.Unknown;
      Session  : Unbounded_String;
      Replaces : Unbounded_String;
      About    : Topic_Options;

      --  An intention is dropped, so nothing is kept.
      Is_Dropped : Boolean := False;

      --  The trigger of an intention.
      Before, First_Day, Last_Day : Unbounded_String;
   end record;

   procedure Parse_Memory
     (Args : Lists.Vector; M : out Memory; Ok : out Boolean)
   is
      I     : Positive := 2;
      Value : Unbounded_String;

      --  At most one of the options that name a kind or --dropped can be
      --  given.
      function Has_No_Kind return Boolean is
        (M.Kind = Experiences.Happened and then not M.Is_Dropped);

      procedure Take_Kind (K : Experiences.Experience_Kind) is
      begin
         Ok := Has_No_Kind;
         M.Kind := K;
      end Take_Kind;
   begin
      M := (others => <>);
      Ok := True;
      while Ok and then I <= Natural (Args.Length) loop
         declare
            Flag : constant String := To_String (Args (I));
         begin
            if Flag = "--stand" then
               Take_Kind (Experiences.Stand);
            elsif Flag = "--open" then
               Take_Kind (Experiences.Open_Point);
            elsif Flag = "--closed" then
               Take_Kind (Experiences.Closed_Point);
            elsif Flag = "--small" then
               Take_Kind (Experiences.Small);
            elsif Flag = "--dropped" then
               Ok := Has_No_Kind;
               M.Is_Dropped := True;
            elsif Flag = "--private" then
               M.About.Is_Private := True;
            elsif Flag = "--new-topic" then
               M.About.Is_New := True;
            else
               Cli_Args.Take_Value (Args, I, Value, Ok);
               Ok := Ok and then Value /= "";
               if not Ok then
                  null;
               elsif Flag = "--matter" then
                  M.Matter := Value;
               elsif Flag = "--cue" then
                  M.Cues.Append (Value);
               elsif Flag = "--session" then
                  Take_Session (To_String (Value), M.Harness, M.Session, Ok);
               elsif Flag = "--replaces" then
                  M.Replaces := Value;
               elsif Flag = "--topic" then
                  M.About.Name := Value;
               elsif Flag = "--before" then
                  M.Before := Value;
               elsif Flag = "--from" then
                  M.First_Day := Value;
               elsif Flag = "--until" then
                  M.Last_Day := Value;
               else
                  Ok := False;
               end if;
            end if;
         end;
         I := I + 1;
      end loop;
      Ok :=
        Ok and then M.Session /= ""
        and then not (M.About.Is_New and then M.About.Name = "")
        and then
          (if M.Kind = Experiences.Stand
           then M.Matter = "" and then M.Cues.Is_Empty
           else M.Matter /= "" and then M.Replaces = "")
        and then
          (M.Kind = Experiences.Open_Point
           or else
             (M.Before = "" and then M.First_Day = ""
              and then M.Last_Day = ""))
        and then
          not (M.Is_Dropped
               and then
                 (not M.Cues.Is_Empty or else M.About.Is_Private));
   end Parse_Memory;

   --  Whether Text is a day of the calendar, as in `2026-01-31`.
   function Is_Day (Text : String) return Boolean is
   begin
      if not Is_Date (Text) then
         return False;
      end if;
      declare
         First : constant Positive := Text'First;
         Year  : constant Natural :=
           Natural'Value (Text (First .. First + 3));
         Month : constant Natural :=
           Natural'Value (Text (First + 5 .. First + 6));
         Day   : constant Natural :=
           Natural'Value (Text (First + 8 .. First + 9));
         Leap  : constant Boolean :=
           Year mod 4 = 0
           and then (Year mod 100 /= 0 or else Year mod 400 = 0);
      begin
         return
           Month in 1 .. 12 and then Day >= 1
           and then Day <=
             (case Month is
                 when 4 | 6 | 9 | 11 => 30,
                 when 2 => (if Leap then 29 else 28),
                 when others => 31);
      end;
   end Is_Day;

   --  Why the conditions of M make no trigger on Today, a date as in
   --  `2026-01-31`, or "" when they do.
   function Why_No_Trigger (M : Memory; Today : String) return String is
      First   : constant String := To_String (M.First_Day);
      Last    : constant String := To_String (M.Last_Day);
      Command : constant String := To_String (M.Before);
   begin
      return
        (if First /= "" and then not Is_Day (First)
         then "--from takes a day, such as 2026-01-31, not " & First
         elsif Last /= "" and then not Is_Day (Last)
         then "--until takes a day, such as 2026-01-31, not " & Last
         elsif First /= "" and then Last /= "" and then First > Last
         then "it would never be due: --from is after --until"
         elsif Last /= "" and then Last < Today
         then "it would never be due: --until is before today, " & Today
         elsif Command /= ""
           and then
             (Trimmed (Command) = ""
              or else (for some C of Command => C < ' '))
         then "--before takes a command of one line"
         else "");
   end Why_No_Trigger;

   Experience_Off_Text : constant String :=
     "switched off (SYNAPSE_BRAIN_EXPERIENCE)";

   --  Gives F the matter of M as its title, and a trigger for it and for each
   --  cue. Why is "" when that was done, and else calls F Noun.
   procedure Add_Matter
     (F         : in out Fragments.Fragment;
      M         : Memory;
      Stopwords : Synapse.Core.Text_Lists.Set;
      Noun      : String;
      Why       : out Unbounded_String) is
   begin
      Why := +Why_No_Cue (To_String (M.Matter), Stopwords, "matter");
      for Cue of M.Cues loop
         if Why = "" then
            Why := +Why_No_Cue (To_String (Cue), Stopwords);
         end if;
      end loop;
      if Why /= "" then
         return;
      end if;
      F.Title := +One_Line (Trimmed (To_String (M.Matter)));
      Add_Triggers (F, [M.Matter]);
      Add_Triggers (F, M.Cues);
      if Natural (F.Triggers.Length) > Most_Triggers then
         Why :=
           +(Noun & " has at most" & Integer'Image (Most_Triggers)
             & " triggers, its matter and"
             & Integer'Image (Most_Triggers - 1) & " cues");
      end if;
   end Add_Matter;

   function Episode_Of (M : Memory) return Unbounded_String is
     (+Fragments.Episode_Source
         (Agents.Image (M.Harness), To_String (M.Session)));

   --  Keeps the intention that M and Text make, on Topic.
   function Keep_Intention
     (Env       : Environment;
      M         : Memory;
      Text      : String;
      Topic     : Unbounded_String;
      Stopwords : Synapse.Core.Text_Lists.Set;
      Set       : Settings) return Exit_Code
   is
      Now     : constant String := Env.Clock.Timestamp;
      Reason  : constant String := Fragments.Why_Not (Text);
      Trigger : constant String :=
        Why_No_Trigger (M, Now (Now'First .. Now'First + 9));
      N       : Intentions.Intention;
      Id, Why : Unbounded_String;
   begin
      if Reason /= "" then
         return Failure (Env, "the intention cannot be kept: " & Reason);
      elsif Trigger /= "" then
         return Failure (Env, Trigger);
      end if;
      Add_Matter (N.What, M, Stopwords, "an intention", Why);
      if Why /= "" then
         return Failure (Env, To_String (Why));
      end if;
      N.What.Text       := +Text;
      N.What.Topic      := Topic;
      N.What.Is_Private := M.About.Is_Private;
      N.What.Source     := Episode_Of (M);
      N.Made            := +Now;
      N.When_Due        :=
        (First_Day => M.First_Day,
         Last_Day  => M.Last_Day,
         Command   => +Trimmed (To_String (M.Before)));
      Store.Remember_Intention (Root_Of (Env), N, Set, Id, Why);
      if Why /= "" then
         return Failure (Env, To_String (Why));
      end if;
      Say (Env, To_String (Id) & LF);
      return 0;
   end Keep_Intention;

   --  The open intention on the matter of M and Topic, or nothing. Why is ""
   --  unless the intentions cannot be read.
   procedure Find_Open
     (Env   : Environment;
      M     : Memory;
      Topic : Unbounded_String;
      Found : out Intentions.Maybe_Intention;
      Why   : out Unbounded_String)
   is
      Now   : constant String := Env.Clock.Timestamp;
      Today : constant String := Now (Now'First .. Now'First + 9);
      Items : Intentions.Intention_Vectors.Vector;
      Fine  : Boolean;
   begin
      Found := (Found => False);
      Why := Null_Unbounded_String;
      Store.Read_Intentions (Root_Of (Env), Items, Fine);
      if not Fine then
         Why := +"the intentions cannot be read";
         return;
      end if;
      for N of Items loop
         if Intentions.Is_About
              (N, To_String (M.Matter), To_String (Topic))
           and then not Intentions.Is_Missed (N, Today)
         then
            Found := (Found => True, Value => N);
            return;
         end if;
      end loop;
   end Find_Open;

   --  Ends the intention Id as How.
   function End_Intention
     (Env        : Environment;
      Id         : String;
      How        : Entries.Intention_End;
      Experience : String := "") return Exit_Code
   is
      Why : Unbounded_String;
   begin
      Store.Forget_Intention
        (Root_Of (Env), Id, Env.Clock.Timestamp, How, Why, Experience);
      return (if Why = "" then 0 else Failure (Env, To_String (Why)));
   end End_Intention;

   function Run_Remember
     (Env : Environment; Args : Lists.Vector; Set : Settings) return Exit_Code
   is
      M  : Memory;
      Ok : Boolean;
   begin
      Parse_Memory (Args, M, Ok);
      if not Ok then
         return Usage_Error (Env, Usage_Text);
      elsif not Set.Experience and then not M.Is_Dropped
        and then
          M.Kind not in Experiences.Open_Point | Experiences.Closed_Point
      then
         return Failure (Env, Experience_Off_Text);
      end if;
      declare
         Text      : constant String :=
           (if M.Is_Dropped then "" else Trimmed (Env.Console.Read_Stdin));
         Stopwords : constant Synapse.Core.Text_Lists.Set :=
           Synapse.Adapters.Conf_Files.Load_Stopwords (Env.Vars.all);
         E         : Experiences.Experience;
         Done      : Intentions.Maybe_Intention := (Found => False);
         Topic     : Unbounded_String := +Topic_Here (Env);
         Id, Why   : Unbounded_String;
      begin
         if M.About.Name /= "" then
            Find_Topic
              (Env, Store.Open (Root_Of (Env), Set).Base, M.About, Stopwords,
               Topic, Why);
            if Why /= "" then
               return Failure (Env, To_String (Why));
            end if;
         end if;
         if M.About.Is_Private and then Topic = Synapse.Brain.General then
            return Failure (Env, Private_Text);
         end if;
         if M.Is_Dropped or else M.Kind = Experiences.Closed_Point then
            Find_Open (Env, M, Topic, Done, Why);
            if Why /= "" then
               return Failure (Env, To_String (Why));
            end if;
         end if;
         if M.Is_Dropped then
            return
              (if Done.Found
               then
                 End_Intention
                   (Env, To_String (Done.Value.What.Id),
                    Entries.Intention_Dropped)
               else
                 Failure
                   (Env,
                    "there is no open intention on "
                    & To_String (M.Matter)));
         elsif M.Kind = Experiences.Open_Point then
            return Keep_Intention (Env, M, Text, Topic, Stopwords, Set);
         elsif not Set.Experience then
            return
              (if Done.Found
               then
                 End_Intention
                   (Env, To_String (Done.Value.What.Id),
                    Entries.Intention_Done)
               else Failure (Env, Experience_Off_Text));
         end if;
         declare
            Reason : constant String :=
              Fragments.Why_Not (Text, Experiences.Largest_Text (M.Kind));
         begin
            if Reason /= "" then
               return
                 Failure (Env, "the experience cannot be kept: " & Reason);
            end if;
         end;
         if M.Kind /= Experiences.Stand then
            Add_Matter (E.What, M, Stopwords, "an experience", Why);
            if Why /= "" then
               return Failure (Env, To_String (Why));
            end if;
         end if;
         E.Kind            := M.Kind;
         E.What.Text       := +Text;
         E.What.Topic      := Topic;
         E.What.Is_Private :=
           M.About.Is_Private
           or else (Done.Found and then Done.Value.What.Is_Private);
         E.What.Source     := Episode_Of (M);
         E.Made            := +Env.Clock.Timestamp;
         E.Changed         := E.Made;
         --  What is done is kept, however much the episode has written, so
         --  that its intention does not stay open.
         Store.Remember
           (Root_Of (Env), E, To_String (M.Replaces),
            (if Done.Found
             then (Set with delta Experience_Episode => Positive'Last)
             else Set),
            Id, Why);
         if Why /= "" then
            return Failure (Env, To_String (Why));
         end if;
         if M.Kind = Experiences.Stand and then Topic = Topic_Here (Env) then
            Turn_Counts.Restart_Stand (Env, To_String (M.Session));
         end if;
         Say (Env, To_String (Id) & LF);
         return
           (if Done.Found
            then
              End_Intention
                (Env, To_String (Done.Value.What.Id), Entries.Intention_Done,
                 To_String (Id))
            else 0);
      end;
   end Run_Remember;

   function Forget_Fragment
     (Env : Environment; Id : String; Set : Settings) return Exit_Code
   is
      Root   : constant String := Root_Of (Env);
      Opened : constant Store.Opened := Store.Open (Root, Set);
      Gone   : Entries.Item (Entries.Forgotten);
   begin
      if Opened.State = Store.Unreadable then
         return Failure (Env, Unreadable_Text);
      elsif not Opened.Base.Fragments.Contains (Id) then
         return Failure (Env, "there is no fragment " & Id);
      elsif Opened.Base.Pins.Contains (Id) then
         return
           Failure
             (Env,
              Id & " is pinned; take the pin away first with ""synapse brain "
              & "unpin " & Id & """");
      end if;
      declare
         F : Fragments.Fragment renames Opened.Base.Fragments (Id);
      begin
         Gone.At_Time := +Env.Clock.Timestamp;
         Gone.Topic   := F.Topic;
         Gone.Target  := +Id;
         if not Fragments.Is_Episode (To_String (F.Source)) then
            Gone.Other := F.Source;
         end if;
      end;
      return
        (if Store.Add (Root, Entries.Entry_Vectors.To_Vector (Gone, 1)) then 0
         else Failure (Env, Unwritten_Text));
   end Forget_Fragment;

   function Run_Forget
     (Env : Environment; Id : String; Set : Settings) return Exit_Code
   is
      Why : Unbounded_String;
   begin
      if Ada.Strings.Fixed.Index (Id, "f-") = Id'First then
         return Forget_Fragment (Env, Id, Set);
      elsif Ada.Strings.Fixed.Index (Id, "i-") = Id'First then
         return End_Intention (Env, Id, Entries.Intention_Dropped);
      end if;
      Store.Forget (Root_Of (Env), Id, Env.Clock.Timestamp, Why);
      return (if Why = "" then 0 else Failure (Env, To_String (Why)));
   end Run_Forget;

   function Run_Unmark
     (Env : Environment; Id : String; Set : Settings) return Exit_Code
   is
      Why : Unbounded_String;
   begin
      if not Set.Experience then
         return Failure (Env, Experience_Off_Text);
      end if;
      Store.Unmark (Root_Of (Env), Id, Env.Clock.Timestamp, Why);
      return (if Why = "" then 0 else Failure (Env, To_String (Why)));
   end Run_Unmark;

   ---------------------------------------------------------------------------
   --  list
   ---------------------------------------------------------------------------

   --  The situation as `--state` takes it.
   function State_Name (T : Fragments.Trigger) return String is
     (if T.Any then "any"
      else
        (case T.State is
            when Synapse.Brain.Neither         => "neither",
            when Synapse.Brain.After_Error     => "after-error",
            when Synapse.Brain.Before_Irreversible => "before-irreversible"));

   function Count_Of
     (B : Base.Base; T : Fragments.Trigger) return Base.Count is
     (if B.Counts.Contains (To_String (T.Id)) then B.Counts (To_String (T.Id))
      else (others => 0));

   --  What `list` shows of the base: that of one topic, or everything. An
   --  intention that is missed on Today is not shown.
   type View is record
      All_Topics : Boolean := True;
      Topic        : Unbounded_String;
      Today        : Unbounded_String;
   end record;

   function Shows (V : View; Topic : Unbounded_String) return Boolean is
     (V.All_Topics or else V.Topic = Topic);

   --  Whether a contradiction is about something that V shows.
   function Shows
     (V : View; B : Base.Base; C : Base.Contradiction) return Boolean is
     (V.All_Topics
      or else
        (for some Id of Lists.Vector'[C.Target, C.Other] =>
           B.Fragments.Contains (To_String (Id))
           and then Shows (V, B.Fragments (To_String (Id)).Topic)));

   function Image (N : Natural) return String is
     (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));

   function Goes_Before
     (Left, Right : Experiences.Experience) return Boolean is
     (if (Left.Kind = Experiences.Stand) /= (Right.Kind = Experiences.Stand)
      then Left.Kind = Experiences.Stand
      else
        Experiences.Instant (Left.Changed)
        > Experiences.Instant (Right.Changed));

   package Sorting is new
     Experiences.Experience_Vectors.Generic_Sorting ("<" => Goes_Before);

   --  The experiences that V shows: the stands first, then the one that was
   --  changed last.
   function Shown_Experiences
     (B : Base.Base; V : View) return Experiences.Experience_Vectors.Vector
   is
      Result : Experiences.Experience_Vectors.Vector;
   begin
      for E of B.Experiences loop
         if Shows (V, E.What.Topic) then
            Result.Append (E);
         end if;
      end loop;
      Sorting.Sort (Result);
      return Result;
   end Shown_Experiences;

   function Made_Later (Left, Right : Intentions.Intention) return Boolean is
     (Experiences.Instant (Left.Made) > Experiences.Instant (Right.Made));

   package Intention_Sorting is new
     Intentions.Intention_Vectors.Generic_Sorting ("<" => Made_Later);

   --  The open intentions that V shows, the one made last first.
   function Shown_Intentions
     (B : Base.Base; V : View) return Intentions.Intention_Vectors.Vector
   is
      Result : Intentions.Intention_Vectors.Vector;
   begin
      for I of B.Intentions loop
         if Shows (V, I.What.Topic)
           and then not Intentions.Is_Missed (I, To_String (V.Today))
         then
            Result.Append (I);
         end if;
      end loop;
      Intention_Sorting.Sort (Result);
      return Result;
   end Shown_Intentions;

   --  The triggers of F, each on a line of its own.
   --  The counts are left out for an experience and an intention, because the
   --  base does not count how often their triggers fired.
   function Triggers_Text
     (B : Base.Base; F : Fragments.Fragment; Counts : Boolean := True)
      return String
   is
      Result : Unbounded_String;
   begin
      for T of F.Triggers loop
         Append (Result, "    " & T.Id);
         for Term of T.Terms loop
            Append (Result, " " & Term);
         end loop;
         Append
           (Result,
            (if T.Any then "" else " (" & State_Name (T) & ")")
            & (if T.Origin = "" then ""
               else " (" & To_String (T.Origin) & ")")
            & (if Counts
               then
                 ": fired " & Image (Count_Of (B, T).Fired) & ", helped "
                 & Image (Count_Of (B, T).Helped)
               else "")
            & LF);
      end loop;
      return To_String (Result);
   end Triggers_Text;

   --  The topic of F and whether it is private, for a line of its own.
   function Topic_Text (F : Fragments.Fragment) return String is
     ((if F.Topic = "" then "" else ", about " & To_String (F.Topic))
      & (if F.Is_Private then ", private" else ""));

   function Fragment_Text
     (B : Base.Base; F : Fragments.Fragment) return String
   is
      Id   : constant String := To_String (F.Id);
      From : constant String := One_Line (Lookups.Origin (B, F));
   begin
      return
        "  " & Id & Topic_Text (F)
        & (if B.Pins.Contains (Id) then ", " & Entries.Image (B.Pins (Id))
           else "")
        & ": "
        & One_Line (To_String (F.Text))
        & (if From = "" then "" else " [" & From & "]") & LF
        & Triggers_Text (B, F);
   end Fragment_Text;

   function Experience_Text
     (B : Base.Base; E : Experiences.Experience) return String is
     ("  " & To_String (E.What.Id) & " " & To_String (Head (E.Changed, 10))
      & " " & Experiences.Image (E.Kind)
      & Topic_Text (E.What)
      & (if E.Marked = "" then "" else ", may be a fact") & ": "
      & (if E.What.Title = "" then ""
         else One_Line (To_String (E.What.Title)) & ": ")
      & One_Line (To_String (E.What.Text))
      & (if E.What.Source = "" then ""
         else " [" & One_Line (To_String (E.What.Source)) & "]")
      & LF & Triggers_Text (B, E.What, Counts => False));

   function Intention_Text
     (B : Base.Base; I : Intentions.Intention) return String
   is
      Conditions : constant String := Intentions.Conditions (I);
   begin
      return
        "  " & To_String (I.What.Id) & " " & To_String (Head (I.Made, 10))
        & Topic_Text (I.What)
        & (if Conditions = "" then ""
           else ", " & One_Line (Conditions))
        & ": " & One_Line (To_String (I.What.Title)) & ": "
        & One_Line (To_String (I.What.Text))
        & (if I.What.Source = "" then ""
           else " [" & One_Line (To_String (I.What.Source)) & "]")
        & LF & Triggers_Text (B, I.What, Counts => False);
   end Intention_Text;

   function List_Text (B : Base.Base; V : View) return String is
      Result : Unbounded_String;
      Part   : Unbounded_String;

      --  Adds Part under its title, unless it is empty.
      procedure Close_Part (Title : String) is
      begin
         if Part /= "" then
            Append (Result, Title & ":" & LF & Part);
            Part := Null_Unbounded_String;
         end if;
      end Close_Part;
   begin
      for C in B.Pins.Iterate loop
         declare
            Id : constant String := Base.Pin_Maps.Key (C);
         begin
            if Shows (V, B.Fragments (Id).Topic) then
               Append (Part, Fragment_Text (B, B.Fragments (Id)));
            end if;
         end;
      end loop;
      Close_Part ("pinned");
      for P of Synapse.Brain.Lists.Places (B.List) loop
         if Shows (V, B.Fragments (To_String (P.Id)).Topic) then
            Append (Part, Fragment_Text (B, B.Fragments (To_String (P.Id))));
         end if;
      end loop;
      Close_Part ("fragments");
      for I of Shown_Intentions (B, V) loop
         Append (Part, Intention_Text (B, I));
      end loop;
      Close_Part ("intentions");
      for E of Shown_Experiences (B, V) loop
         Append (Part, Experience_Text (B, E));
      end loop;
      Close_Part ("experience");
      for C of B.Open loop
         if Shows (V, B, C) then
            Append (Part, "  " & C.Target & " against " & C.Other & LF);
         end if;
      end loop;
      Close_Part ("contradictions");
      for Query of B.Gaps loop
         Append (Part, "  " & One_Line (To_String (Query)) & LF);
      end loop;
      Close_Part ("searched for and not found");
      return
        (if Result = "" then "the brain is empty" & LF
         else To_String (Result));
   end List_Text;

   package Value_Vectors is new
     Ada.Containers.Vectors (Positive, JSON.Value, "=" => JSON."=");

   function To_Array (Items : Value_Vectors.Vector) return JSON.Value is
      Result : JSON.Value_Array (1 .. Natural (Items.Length));
   begin
      for I in Result'Range loop
         Result (I) := Items (I);
      end loop;
      return JSON.Make_Array (Result);
   end To_Array;

   function Text_Json (Text : Unbounded_String) return JSON.Value is
     (JSON.Make_String (To_String (Text)));

   function Number_Json (N : Natural) return JSON.Value is
     (JSON.Make_Integer (Long_Long_Integer (N)));

   function Trigger_Json
     (T : Fragments.Trigger; Counted : Base.Count) return JSON.Value
   is
      Terms : Value_Vectors.Vector;
   begin
      for Term of T.Terms loop
         Terms.Append (Text_Json (Term));
      end loop;
      return
        JSON.Make_Object
          ([(+"id", Text_Json (T.Id)),
            (+"terms", To_Array (Terms)),
            (+"state", JSON.Make_String (State_Name (T))),
            (+"origin",
             (if T.Origin = "" then JSON.Null_Value
              else JSON.Make_String (To_String (T.Origin)))),
            (+"fired", Number_Json (Counted.Fired)),
            (+"helped", Number_Json (Counted.Helped))]);
   end Trigger_Json;

   --  The triggers of F, which is in the layer K. The base counts those of
   --  fragments, and only Past those of the others.
   function Triggers_Json
     (B    : Base.Base;
      Past : Events.Reader;
      K    : Synapse.Brain.Layers.Layer_Kind;
      F    : Fragments.Fragment) return JSON.Value
   is
      Triggers : Value_Vectors.Vector;
   begin
      for T of F.Triggers loop
         Triggers.Append
           (Trigger_Json
              (T,
               (case K is
                  when Synapse.Brain.Layers.Facts      => Count_Of (B, T),
                  when Synapse.Brain.Layers.Experience
                     | Synapse.Brain.Layers.Intentions =>
                    Events.Count_Of (Past, To_String (T.Id)))));
      end loop;
      return To_Array (Triggers);
   end Triggers_Json;

   function Certainty_Json (C : Certainties.Certainty) return JSON.Value is
     (JSON.Make_Object
        ([(+"level",
           JSON.Make_String
             (if C.Is_Rule then "rule"
              else Ada.Characters.Handling.To_Lower (C.Level'Image))),
          (+"why", Text_Json (C.Why))]));

   --  What happened to an entry, and how sure it is.
   function Story_Members
     (S : Events.Story; C : Certainties.Certainty) return JSON.Member_Array is
     ([(+"uses", Number_Json (S.Uses)),
       (+"last_used", Text_Json (S.Last_Used)),
       (+"last_woken",
        (if S.Last_Woken = "" then JSON.Null_Value
         else
           JSON.Make_Object
             ([(+"at", Text_Json (S.Last_Woken)),
               (+"cue", Text_Json (S.Last_Cue))]))),
       (+"certainty", Certainty_Json (C))]);

   --  The fragments that bring Id up or that it brings up, in order.
   function Links_Json (B : Base.Base; Id : String) return JSON.Value is
      Ids    : Synapse.Core.Text_Lists.Set;
      Result : Value_Vectors.Vector;
   begin
      if B.Links.Contains (Id) then
         Ids := B.Links (Id);
      end if;
      for C in B.Links.Iterate loop
         if B.Links (C).Contains (Id) then
            Ids.Include (Base.Link_Maps.Key (C));
         end if;
      end loop;
      for Other of Ids loop
         Result.Append (JSON.Make_String (Other));
      end loop;
      return To_Array (Result);
   end Links_Json;

   function Experience_Json
     (B : Base.Base; Past : Events.Reader; E : Experiences.Experience)
      return JSON.Value
   is
      use type JSON.Member_Array;

      Days : Value_Vectors.Vector;
   begin
      for Day of E.Days loop
         Days.Append (JSON.Make_String (Day));
      end loop;
      return
        JSON.Make_Object
          (JSON.Member_Array'
             [(+"id", Text_Json (E.What.Id)),
              (+"kind", JSON.Make_String (Experiences.Image (E.Kind))),
              (+"matter", Text_Json (E.What.Title)),
              (+"text", Text_Json (E.What.Text)),
              (+"topic", Text_Json (E.What.Topic)),
              (+"private", JSON.Make_Boolean (E.What.Is_Private)),
              (+"source", Text_Json (E.What.Source)),
              (+"made", Text_Json (E.Made)),
              (+"changed", Text_Json (E.Changed)),
              (+"days", To_Array (Days)),
              (+"candidate", JSON.Make_Boolean (E.Marked /= "")),
              (+"triggers",
               Triggers_Json
                 (B, Past, Synapse.Brain.Layers.Experience, E.What))]
           & Story_Members
               (Events.Story_Of (Past, To_String (E.What.Id)),
                Certainties.Of_Experience (E, Synapse.Brain.Neither)));
   end Experience_Json;

   function Intention_Json
     (B : Base.Base; Past : Events.Reader; I : Intentions.Intention)
      return JSON.Value
   is
      use type JSON.Member_Array;
   begin
      return
        JSON.Make_Object
          (JSON.Member_Array'
             [(+"id", Text_Json (I.What.Id)),
              (+"matter", Text_Json (I.What.Title)),
              (+"text", Text_Json (I.What.Text)),
              (+"topic", Text_Json (I.What.Topic)),
              (+"private", JSON.Make_Boolean (I.What.Is_Private)),
              (+"source", Text_Json (I.What.Source)),
              (+"made", Text_Json (I.Made)),
              (+"first_day", Text_Json (I.When_Due.First_Day)),
              (+"last_day", Text_Json (I.When_Due.Last_Day)),
              (+"command", Text_Json (I.When_Due.Command)),
              (+"triggers",
               Triggers_Json
                 (B, Past, Synapse.Brain.Layers.Intentions, I.What))]
           & Story_Members
               (Events.Story_Of (Past, To_String (I.What.Id)),
                Certainties.Of_Intention (I, Synapse.Brain.Neither)));
   end Intention_Json;

   --  Only a pinned one has a severity.
   function Fragment_Json
     (B : Base.Base; Past : Events.Reader; F : Fragments.Fragment)
      return JSON.Value
   is
      use type JSON.Member_Array;

      Id   : constant String := To_String (F.Id);
      None : constant JSON.Member_Array (1 .. 0) := [others => <>];
   begin
      return
        JSON.Make_Object
          (JSON.Member_Array'
             [(+"id", Text_Json (F.Id)),
              (+"text", Text_Json (F.Text)),
              (+"topic", Text_Json (F.Topic)),
              (+"private", JSON.Make_Boolean (F.Is_Private)),
              (+"source", Text_Json (F.Source)),
              (+"title", Text_Json (F.Title)),
              (+"tested", Text_Json (F.Tested)),
              (+"version", Text_Json (F.Version)),
              (+"foreign", JSON.Make_Boolean (F.Foreign)),
              (+"guess", JSON.Make_Boolean (F.Guess)),
              (+"triggers",
               Triggers_Json (B, Past, Synapse.Brain.Layers.Facts, F)),
              (+"made",
               (if B.Pasts.Contains (Id) then Text_Json (B.Pasts (Id).Made)
                else JSON.Make_String (""))),
              (+"links", Links_Json (B, Id))]
           & Story_Members
               (Events.Story_Of (Past, Id),
                Certainties.Of_Fragment
                  (B, F,
                   Text  => "",
                   Here  => F.Topic,
                   State => Synapse.Brain.Neither))
           & (if B.Pins.Contains (Id)
              then
                JSON.Member_Array'
                  [1 =>
                     (+"severity",
                      JSON.Make_String (Entries.Image (B.Pins (Id))))]
              else None));
   end Fragment_Json;

   --  Past has read the whole record.
   function List_Json
     (B : Base.Base; Past : Events.Reader; V : View) return String
   is
      Pinned : Value_Vectors.Vector;
      Shown  : Value_Vectors.Vector;
      Due    : Value_Vectors.Vector;
      Known  : Value_Vectors.Vector;
      Open   : Value_Vectors.Vector;
      Gaps   : Value_Vectors.Vector;
   begin
      for C in B.Pins.Iterate loop
         declare
            Id : constant String := Base.Pin_Maps.Key (C);
         begin
            if Shows (V, B.Fragments (Id).Topic) then
               Pinned.Append (Fragment_Json (B, Past, B.Fragments (Id)));
            end if;
         end;
      end loop;
      for P of Synapse.Brain.Lists.Places (B.List) loop
         if Shows (V, B.Fragments (To_String (P.Id)).Topic) then
            Shown.Append
              (Fragment_Json (B, Past, B.Fragments (To_String (P.Id))));
         end if;
      end loop;
      for I of Shown_Intentions (B, V) loop
         Due.Append (Intention_Json (B, Past, I));
      end loop;
      for E of Shown_Experiences (B, V) loop
         Known.Append (Experience_Json (B, Past, E));
      end loop;
      for C of B.Open loop
         if Shows (V, B, C) then
            Open.Append
              (JSON.Make_Object
                 ([(+"target", Text_Json (C.Target)),
                   (+"other", Text_Json (C.Other))]));
         end if;
      end loop;
      for Query of B.Gaps loop
         Gaps.Append (Text_Json (Query));
      end loop;
      return
        JSON.To_String
          (JSON.Make_Object
             ([(+"format", JSON.Make_String ("synapse-brain/v1")),
               (+"pinned", To_Array (Pinned)),
               (+"fragments", To_Array (Shown)),
               (+"intentions", To_Array (Due)),
               (+"experiences", To_Array (Known)),
               (+"contradictions", To_Array (Open)),
               (+"gaps", To_Array (Gaps))])) & LF;
   end List_Json;

   --  What the whole record under Root says. Known and Intended are the
   --  experiences and the intentions there are now.
   function Past_Of
     (Root     : String;
      Known    : Base.Experience_Maps.Map;
      Intended : Base.Intention_Maps.Map;
      Set      : Settings) return Events.Reader
   is
      Items  : Entries.Entry_Vectors.Vector;
      Next   : Natural;
      Unused : Events.Event_Vectors.Vector;
   begin
      return Result : Events.Reader do
         if Root /= "" then
            Synapse.Brain.Record_File.Read_From
              (Store.Record_Path (Root), 0, Items, Next);
            Events.Take (Result, Items, Known, Intended, Set, Unused);
         end if;
      end return;
   end Past_Of;

   function Run_List
     (Env : Environment; Args : Lists.Vector; Set : Settings) return Exit_Code
   is
      Format : Unbounded_String := +"text";
      V      : View;
      I      : Positive := 2;
      Found  : Boolean;
   begin
      while I <= Natural (Args.Length) loop
         declare
            Flag : constant String := To_String (Args (I));
         begin
            if Flag = "--format" then
               Cli_Args.Take_Value (Args, I, Format, Found);
            elsif Flag = "--topic" then
               V.All_Topics := False;
               Cli_Args.Take_Value (Args, I, V.Topic, Found);
            else
               Found := False;
            end if;
            if not Found then
               return Usage_Error (Env, Usage_Text);
            end if;
         end;
         I := I + 1;
      end loop;
      if Format /= "json" and then Format /= "text" then
         return Usage_Error (Env, Usage_Text);
      end if;
      declare
         Root   : constant String := Root_Of (Env);
         Opened : constant Store.Opened := Store.Open (Root, Set);
      begin
         if Opened.State = Store.Unreadable then
            return Failure (Env, Unreadable_Text);
         end if;
         V.Today := Head (+Env.Clock.Timestamp, 10);
         Say
           (Env,
            (if Format = "json"
             then
               List_Json
                 (Opened.Base,
                  Past_Of
                    (Root, Opened.Base.Experiences, Opened.Base.Intentions,
                     Set), V)
             else List_Text (Opened.Base, V)));
         return 0;
      end;
   end Run_List;

   function Run_Log
     (Env : Environment; Args : Lists.Vector; Set : Settings) return Exit_Code
   is
      Given : Brain_Log.Options;
      Ok    : Boolean;
   begin
      Brain_Log.Read_Options (Env, Args, Given, Ok);
      return
        (if Ok then Brain_Log.Run (Env, Given, Set)
         else Usage_Error (Env, Usage_Text));
   end Run_Log;

   ---------------------------------------------------------------------------
   --  pin, unpin and nap
   ---------------------------------------------------------------------------

   --  A fragment that is as it should be already is no error, and nothing is
   --  recorded. Severity counts only with Pin.
   function Run_Pin
     (Env      : Environment;
      Id       : String;
      Pin      : Boolean;
      Set      : Settings;
      Severity : Synapse.Brain.Severity := Synapse.Brain.Warn)
      return Exit_Code
   is
      Root   : constant String := Root_Of (Env);
      Opened : constant Store.Opened := Store.Open (Root, Set);
      Items  : Entries.Entry_Vectors.Vector;
   begin
      if Opened.State = Store.Unreadable then
         return Failure (Env, Unreadable_Text);
      elsif not Opened.Base.Fragments.Contains (Id) then
         return Failure (Env, "there is no fragment " & Id);
      elsif Pin and then Opened.Base.Fragments (Id).Foreign then
         return
           Failure
             (Env, Id & " comes from text others wrote and cannot be pinned");
      elsif Opened.Base.Pins.Contains (Id) = Pin
        and then (not Pin or else Opened.Base.Pins (Id) = Severity)
      then
         return 0;
      end if;
      declare
         E : Entries.Item
           (if Pin then Entries.Pinned else Entries.Unpinned);
      begin
         E.At_Time := +Env.Clock.Timestamp;
         E.Topic   := Opened.Base.Fragments (Id).Topic;
         E.Target  := +Id;
         if Pin then
            E.Severity := Severity;
         end if;
         Items.Append (E);
      end;
      return
        (if Store.Add (Root, Items) then 0
         else Failure (Env, Unwritten_Text));
   end Run_Pin;

   function Run_Nap
     (Env : Environment; Rebuild : Boolean; Set : Settings) return Exit_Code
   is
      --  Before the nap begins to read.
      Now   : constant String := Env.Clock.Timestamp;
      Vault : Vault_Source.Vault_Source;
      Ok    : Boolean;
   begin
      Open_Vault (Env, Vault, Ok);
      if not Ok then
         return Failure (Env, "there is no vault");
      end if;
      case Store.Run_Nap
             (Root_Of (Env), Vault, Now, Rebuild,
              Synapse.Adapters.Conf_Files.Load_Stopwords (Env.Vars.all), Set)
      is
         when Store.Done   =>
            return 0;

         when Store.Held   =>
            Complain (Env, Prog & ": another nap is at work" & LF);
            return 0;

         when Store.Failed =>
            return Failure (Env, "the nap failed; the brain is as it was");
      end case;
   end Run_Nap;

   ---------------------------------------------------------------------------
   --  sleep
   ---------------------------------------------------------------------------

   package Light_Sleeps renames Synapse.Brain.Light_Sleeps;
   package Models renames Agents.Models;
   package Sleeps renames Agents.Sleeps;

   Held_Text      : constant String := "another sleep run is at work";
   Sleep_Off_Text : constant String :=
     "the sleep run is switched off (SYNAPSE_BRAIN_SLEEP)";

   --  Why the model of a harness may not be asked, or "" when it may.
   function Why_Not_Deep (Set : Settings) return String is
     (case Set.Sleep is
         when Synapse.Adapters.Brain_Settings.Off   => Sleep_Off_Text,
         when Synapse.Adapters.Brain_Settings.Light =>
           "the deep sleep is switched off (SYNAPSE_BRAIN_SLEEP is light)",
         when Synapse.Adapters.Brain_Settings.Deep  => "");

   --  Runs the light sleep and says what went wrong.
   function Sleep_Lightly
     (Env : Environment; Set : Settings) return Light_Sleeps.State
   is
      use type Light_Sleeps.State;

      Ended : constant Light_Sleeps.Outcome :=
        Light_Sleeps.Run
          (Root_Of (Env), Env.Clock.Timestamp,
           Synapse.Adapters.Conf_Files.Load_Stopwords (Env.Vars.all), Set);
   begin
      if Ended.State = Light_Sleeps.Failed then
         Complain
           (Env,
            Prog & ": the light sleep failed: " & To_String (Ended.Problem)
            & LF);
      elsif Ended.Problem /= "" then
         Complain (Env, Prog & ": " & To_String (Ended.Problem) & LF);
      end if;
      return Ended.State;
   end Sleep_Lightly;

   function Run_Light_Sleep
     (Env : Environment; Set : Settings) return Exit_Code is
   begin
      case Sleep_Lightly (Env, Set) is
         when Light_Sleeps.Done   =>
            return 0;

         when Light_Sleeps.Held   =>
            Complain (Env, Prog & ": " & Held_Text & LF);
            return 0;

         when Light_Sleeps.Failed =>
            return 1;
      end case;
   end Run_Light_Sleep;

   --  Runs the light sleep unless there was one today. Whatever comes of it,
   --  the deep one can go on, which also says when another one is at work.
   procedure Sleep_Lightly_First (Env : Environment; Set : Settings) is
      --  The date is the first ten characters of the time.
      Today   : constant Unbounded_String := Head (+Env.Clock.Timestamp, 10);
      Known   : constant Base.Base := Store.Open (Root_Of (Env), Set).Base;
      Ignored : Light_Sleeps.State;
   begin
      if not Known.Last_Sleep.Contains ("")
        or else Known.Last_Sleep ("") /= Today
      then
         Ignored := Sleep_Lightly (Env, Set);
      end if;
   end Sleep_Lightly_First;

   --  The model of a harness.
   type Harness_Model
     (Runner : not null access Synapse.Ports.Process_Runner.Runner'Class)
   is
     limited new Sleeps.Model with record
      Harness : Models.Asked_Harness;
      Root    : Unbounded_String;
   end record;

   overriding
   function Ask
     (M : in out Harness_Model; Prompt : String) return Models.Reply is
     (Models.Ask (M.Runner.all, To_String (M.Root), M.Harness, Prompt));

   --  Sees to it that the session of the model gets no brain and no tools,
   --  so that no run starts another one. It holds for every program that is
   --  started from here on.
   procedure Keep_The_Brain_Out (Harness : Models.Asked_Harness) is
   begin
      Synapse.Adapters.Child_Environment.Set ("SYNAPSE_BRAIN", "off");
      for Item of
        Synapse.Harness.Registry.Caller_For (Harness.Value).Environment
      loop
         Synapse.Adapters.Child_Environment.Set
           (To_String (Item.Name), To_String (Item.Value));
      end loop;
   end Keep_The_Brain_Out;

   function Run_Deep_Sleep
     (Env : Environment; Harness : Models.Asked_Harness; Set : Settings)
      return Exit_Code
   is
      use type Sleeps.State;

      Vault : Vault_Source.Vault_Source;
      Ok    : Boolean;
      Model : Harness_Model (Env.Runner);
      Ended : Sleeps.Outcome;
   begin
      Sleep_Lightly_First (Env, Set);
      Open_Vault (Env, Vault, Ok);
      if not Ok then
         return Failure (Env, "there is no vault");
      end if;
      Model.Harness := Harness;
      Model.Root := +Root_Of (Env);
      Keep_The_Brain_Out (Harness);
      Ended :=
        Sleeps.Run
          (Root_Of (Env), Harness, Vault, Model, Env.Runner.all,
           Env.Clock.all,
           Synapse.Adapters.Conf_Files.Load_Stopwords (Env.Vars.all), Set);
      if Ended.State = Sleeps.Held then
         Complain (Env, Prog & ": " & Held_Text & LF);
      elsif Ended.State = Sleeps.Failed then
         return
           Failure
             (Env, "the sleep run failed: " & To_String (Ended.Problem));
      elsif Ended.Problem /= "" then
         Complain (Env, Prog & ": " & To_String (Ended.Problem) & LF);
      end if;
      return 0;
   end Run_Deep_Sleep;

   ---------------------------------------------------------------------------
   --  stand
   ---------------------------------------------------------------------------

   function Run_Stand
     (Env : Environment; Args : Lists.Vector; Set : Settings) return Exit_Code
   is
      package Stand_Runs renames Agents.Stand_Runs;

      Harness : Agents.Harness_Kind := Agents.Unknown;
      Session : Unbounded_String;
      Ok      : Boolean := False;
   begin
      if Natural (Args.Length) = 3 and then Args (2) = "--session" then
         Take_Session (To_String (Args (3)), Harness, Session, Ok);
      end if;
      if not Ok then
         return Usage_Error (Env, Usage_Text);
      elsif not Set.Experience then
         return Failure (Env, Experience_Off_Text);
      elsif Why_Not_Deep (Set) /= "" then
         return Failure (Env, Why_Not_Deep (Set));
      elsif Set.Stand_Turns = 0 then
         return
           Failure (Env, "switched off (SYNAPSE_BRAIN_STAND_TURNS is 0)");
      end if;
      declare
         Model : Harness_Model (Env.Runner);
         Ended : Stand_Runs.Outcome;
      begin
         Model.Harness := Harness;
         Model.Root := +Root_Of (Env);
         Keep_The_Brain_Out (Harness);
         Ended :=
           Stand_Runs.Run
             (Root_Of (Env), Harness, To_String (Session), Model,
              Env.Runner.all, Env.Clock.all, Set);
         case Ended.State is
            when Stand_Runs.Written | Stand_Runs.Unchanged
               | Stand_Runs.Nothing_New =>
               return 0;

            when Stand_Runs.Held        =>
               Complain
                 (Env,
                  Prog & ": another run is at work on the topic" & LF);
               return 0;

            when Stand_Runs.Failed      =>
               return
                 Failure
                   (Env,
                    "the stand is as it was: " & To_String (Ended.Problem));
         end case;
      end;
   end Run_Stand;

   ---------------------------------------------------------------------------
   --  report
   ---------------------------------------------------------------------------

   Largest_Report : constant := 20 * 1_024 * 1_024;

   --  The last day with a report, or "".
   function Last_Report (Folder : String) return String is
      Result : Unbounded_String;

      procedure Look_At (Found : Ada.Directories.Directory_Entry_Type) is
         Name : constant String := Ada.Directories.Simple_Name (Found);
         Date : constant String := Ada.Directories.Base_Name (Name);
      begin
         if Is_Date (Date) and then Name = Date & ".md"
           and then Date > To_String (Result)
         then
            Result := +Date;
         end if;
      end Look_At;
   begin
      if Ada.Directories.Exists (Folder) then
         Ada.Directories.Search
           (Folder, "", [Ada.Directories.Ordinary_File => True,
                         others                        => False],
            Look_At'Access);
      end if;
      return To_String (Result);
   end Last_Report;

   --  Date is "" for the last one.
   function Run_Report (Env : Environment; Date : String) return Exit_Code is
      Root : constant String := Root_Of (Env);
      Day  : constant String :=
        (if Date = "" then Last_Report (Store.Reports (Root)) else Date);
      Path : constant String := Store.Report_Path (Root, Day);
   begin
      if Day = "" then
         return Failure (Env, "there is no report yet");
      elsif not Ada.Directories.Exists (Path) then
         return Failure (Env, "there is no report of " & Day);
      end if;
      Say (Env, Synapse.Adapters.File_Bytes.Read (Path, Largest_Report));
      return 0;
   exception
      when others =>
         return Failure (Env, "the report of " & Day & " cannot be read");
   end Run_Report;

   ---------------------------------------------------------------------------

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Count : constant Natural := Natural (Args.Length);
   begin
      if Count = 0 then
         return Usage_Error (Env, Usage_Text);
      elsif Cli_Args.Is_Help (To_String (Args (1)))
        or else (Count = 2 and then Cli_Args.Is_Help (To_String (Args (2))))
      then
         Complain (Env, Usage_Text);
         return 0;
      end if;
      declare
         Sub : constant String := To_String (Args (1));
         Set : constant Settings :=
           Synapse.Adapters.Brain_Settings.Load (Env.Vars.all);
      begin
         if not Set.Enabled then
            return Failure (Env, "switched off (SYNAPSE_BRAIN)");
         elsif Sub = "ask" and then Count = 2
           and then Trimmed (To_String (Args (2))) /= ""
         then
            return Run_Ask (Env, To_String (Args (2)), Set);
         elsif Sub = "learn" then
            return Run_Learn (Env, Args, Set);
         elsif Sub = "remember" then
            return Run_Remember (Env, Args, Set);
         elsif Sub = "forget" and then Count = 2 then
            return Run_Forget (Env, To_String (Args (2)), Set);
         elsif Sub = "unmark" and then Count = 2 then
            return Run_Unmark (Env, To_String (Args (2)), Set);
         elsif Sub = "list" then
            return Run_List (Env, Args, Set);
         elsif Sub = "log" then
            return Run_Log (Env, Args, Set);
         elsif Sub in "pin" | "unpin" and then Count = 2 then
            return Run_Pin (Env, To_String (Args (2)), Sub = "pin", Set);
         elsif Sub = "pin" and then Count = 4
           and then Args (2) = "--severity"
           and then To_String (Args (3)) in "warn" | "ask"
         then
            return
              Run_Pin
                (Env, To_String (Args (4)), True, Set,
                 (if Args (3) = "ask" then Synapse.Brain.Ask
                  else Synapse.Brain.Warn));
         elsif Sub = "nap" and then Count = 1 then
            return Run_Nap (Env, Rebuild => False, Set => Set);
         elsif Sub = "nap" and then Count = 2
           and then Args (2) = "--rebuild"
         then
            return Run_Nap (Env, Rebuild => True, Set => Set);
         elsif Sub = "report" and then Count = 1 then
            return Run_Report (Env, "");
         elsif Sub = "report" and then Count = 2
           and then Is_Date (To_String (Args (2)))
         then
            return Run_Report (Env, To_String (Args (2)));
         elsif Sub = "sleep" and then Count = 1 then
            if Set.Sleep = Synapse.Adapters.Brain_Settings.Off then
               return Failure (Env, Sleep_Off_Text);
            end if;
            return Run_Light_Sleep (Env, Set);
         elsif Sub = "sleep" and then Count = 3
           and then Args (2) = "--harness"
           and then Agents.Harness_Of (To_String (Args (3))).Found
         then
            return
              (if Why_Not_Deep (Set) /= ""
               then Failure (Env, Why_Not_Deep (Set))
               else
                 Run_Deep_Sleep
                   (Env, Agents.Harness_Of (To_String (Args (3))), Set));
         elsif Sub = "stand" then
            return Run_Stand (Env, Args, Set);
         end if;
         return Usage_Error (Env, Usage_Text);
      end;
   end Run;

end Synapse.Commands.Brain;
