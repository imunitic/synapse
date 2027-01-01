with Ada.Directories;

with Synapse.Adapters.Dir_Lock;
with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.Git_Sync;
with Synapse.Adapters.Store_Resolve;
with Synapse.Adapters.System_Spawner;
with Synapse.Brain.Base;
with Synapse.Brain.Entries;
with Synapse.Brain.Experiences;
with Synapse.Brain.Lookups;
with Synapse.Brain.Personalities;
with Synapse.Brain.Record_File;
with Synapse.Brain.Store;
with Synapse.Commands.Turn_Counts;
with Synapse.Core.Decimal_Image;
with Synapse.Core.Timestamps;
with Synapse.Hooks.Common;
with Synapse.Ports.Variables;

package body Synapse.Hooks.Stop_Nudge is

   use Ada.Strings.Unbounded;

   use type Synapse.Brain.Entries.Entry_Kind;
   use type Synapse.Brain.Experiences.Experience_Kind;
   use type Synapse.Brain.Store.State;

   package Experiences renames Synapse.Brain.Experiences;

   package Image renames Synapse.Core.Decimal_Image;

   package Turn_Counts renames Synapse.Commands.Turn_Counts;

   LF : constant Character := Character'Val (10);

   --  Turns between check-ins.
   N : constant Natural := 25;

   --  The turn at which a session that has written no experience is asked for
   --  it.
   First_For_Experience : constant Natural := 8;

   --  The heading of `synapse-instructions.md` the nudge points at, named
   --  once.
   Vault_Note_Heading : constant String := "Synapse Vault as permanent memory";

   --  Whether S has written an experience, also one that is deleted by now.
   function Has_Remembered (S : Brain_Support.Session) return Boolean is
      Items : Synapse.Brain.Entries.Entry_Vectors.Vector;
      Next  : Natural;
   begin
      Synapse.Brain.Record_File.Read_From
        (Synapse.Brain.Store.Record_Path (To_String (S.Root)), 0, Items, Next);
      return
        (for some E of Items =>
           E.Kind = Synapse.Brain.Entries.Remembered
           and then E.Origin = Synapse.Brain.Agents.Origin_Of (S.Harness)
           and then E.Episode = S.Id);
   end Has_Remembered;

   --  Asks for the stand of the topic.
   function On_Stand
     (S : Brain_Support.Session; B : Synapse.Brain.Base.Base) return String
   is
      Asked : constant String :=
        "Write where things stand and what comes next, " &
        "on standard input: `synapse brain remember --stand --session " &
        Brain_Support.Name_Of (S);
   begin
      for E of B.Experiences loop
         if E.Kind = Experiences.Stand and then E.What.Topic = S.Topic then
            --  Its text is always shown, because with its id the session can
            --  overwrite it and may not have seen it. That its source is this
            --  session does not say otherwise: the sleep run also writes a
            --  stand in the name of a session that is still open.
            return
              Asked & " --replaces " & To_String (E.What.Id) & "`. Carry on " &
              "the one that is there: change what is different now and " &
              "leave the rest. This is its text now:" & LF &
              Synapse.Brain.Lookups.Memory_Line (E, S.Topic) & LF;
         end if;
      end loop;
      return Asked & "`. ";
   end On_Stand;

   --  Names the candidate that has waited longest, and what to do with it; ""
   --  when there is none. It is one of the topic of S. A session without a
   --  topic gets those of all, because nobody is ever in a repository of a
   --  topic such as a holiday.
   function On_Candidate
     (S : Brain_Support.Session; B : Synapse.Brain.Base.Base) return String
   is
      Longest : Experiences.Maybe_Experience;
   begin
      for E of B.Experiences loop
         if E.Marked /= ""
           and then
             (E.What.Topic = S.Topic
              or else
                (S.Topic = Synapse.Brain.General
                 and then not E.What.Is_Private))
           and then
             (not Longest.Found
              or else Experiences.Instant (E.Marked) <
                Experiences.Instant (Longest.Value.Marked))
         then
            Longest := (Found => True, Value => E);
         end if;
      end loop;
      if not Longest.Found then
         return "";
      end if;
      declare
         Id : constant String := To_String (Longest.Value.What.Id);
      begin
         return
           LF & "This memory may have become a fact:" & LF &
           Synapse.Brain.Lookups.Memory_Line (Longest.Value, S.Topic) & LF &
           "Check it against the repository or the vault. If a person or a " &
           "later session would want to read it, write a note and then run " &
           "`synapse brain forget " & Id & "`. If it is only about how to " &
           "work, keep a lesson with `synapse brain learn --cue " &
           """<words>"" --session " & Brain_Support.Name_Of (S) &
           " --from " & Id & "`. If it is neither, run `synapse brain " &
           "unmark " & Id & "`.";
      end;
   end On_Candidate;

   --  What the check-in asks about experience. It asks for the stand only
   --  when the brain does not write it by itself.
   function On_Experience
     (S : Brain_Support.Session; B : Synapse.Brain.Base.Base) return String
   is
     ((if Brain_Support.Writes_Stand (S) then "Keep"
       else On_Stand (S, B) & "Then keep") &
      " what happened, at most " &
      Image.Image (S.Settings.Experience_Episode) &
      " more in the whole session, one for each matter: `synapse brain " &
      "remember --matter ""<words>"" --session " &
      Brain_Support.Name_Of (S) & "`. When it was about something else " &
      "than the repository of this folder, name it in " &
      (if Brain_Support.Writes_Stand (S) then "the command"
       else "both commands") & " with " &
      "`--topic <name>`, such as another project or ""tax return"". " &
      "Each says what was done and why it " &
      "was done that way. At most one of " &
      "them is a small thing beside the work, with `--small`. A later call " &
      "on the same matter replaces the earlier one. Write no secrets, and " &
      "of other people only what belongs to the work." &
      On_Candidate (S, B));

   --  What the check-in asks about what is still to be done, also with
   --  experiences off; "" without a session to name.
   function On_Intentions (S : Brain_Support.Session) return String is
   begin
      if S.Id = "" then
         return "";
      end if;
      return
        LF & LF & "Keep what is still to be done, above all a next action " &
        "you state, as an intention, without being asked, on standard " &
        "input: `synapse brain remember --open --matter ""<words>"" " &
        "--session " & Brain_Support.Name_Of (S) & "`, with `--topic " &
        "<name>` when it is about something else than the repository of " &
        "this folder. It stays open until it is done or dropped. " &
        "`--before <command>` stops that command once while it is due, and " &
        "`--from <date>` and `--until <date>`, such as 2026-01-31, are the " &
        "first and last day it is due. When you have done it, or see that " &
        "it is done, mark it with `--closed` in place of `--open` and say " &
        "what was done on standard input; when it no longer applies, with " &
        "`--dropped`, which reads nothing.";
   end On_Intentions;

   --  What the check-in asks after the words about the turns, in a session
   --  with a brain.
   function By_Kind
     (S        : Brain_Support.Session;
      B        : Synapse.Brain.Base.Base;
      Location : String) return String
   is
     ("Before continuing, decide by the kind of knowledge what this " &
      "session leaves behind. What a person or a later session would want " &
      "to read goes into a note in Synapse Vault (" & Location & "); write " &
      "or update it now, while full context is still available, with the " &
      "synapse-vault skill. A small lesson on how to work goes into the " &
      "brain, on standard input: `synapse brain learn --cue ""<words>""" &
      (if S.Id = "" then ""
       else " --session " & Brain_Support.Name_Of (S)) &
      "`. It comes up only when the words of a cue occur exactly, so give a " &
      "`--cue` for each way the person may say it: synonyms, plurals and " &
      "other forms, also in another language they write in. A lesson " &
      "about something else than the repository of this folder takes " &
      "`--topic <name>`, such as another project. " &
      "The brain forgets on purpose, so knowledge that has to last goes " &
      "into a note. Everything else goes nowhere. If you already stored " &
      "something earlier this session, check only what came since then." &
      (if Brain_Support.Has_Experience (S) then
         LF & LF & On_Experience (S, B)
       else "") &
      On_Intentions (S));

   --  Asks whether a trait showed in S, as a paragraph of its own; "" without
   --  a personality.
   function On_Traits (S : Brain_Support.Session) return String is
      P    : constant Synapse.Brain.Personalities.Personality :=
        Brain_Support.Personality_Of (S);
      Text : Unbounded_String;

      procedure List
        (Heading : String;
         Traits  : Synapse.Brain.Personalities.Trait_Vectors.Vector) is
      begin
         if not Traits.Is_Empty then
            Append (Text, Heading & LF);
            for T of Traits loop
               Append
                 (Text, Brain_Support.Trait_Line (T, With_Id => True) & LF);
            end loop;
         end if;
      end List;
   begin
      if P.Seed = "" or else S.Id = "" then
         return "";
      end if;
      Append
        (Text,
         LF & LF & "Did a trait of your own character show in this " &
         "session? Most sessions show nothing new, and then nothing is the " &
         "right answer: notice, do not invent. Name at most one, with " &
         "`synapse personality notice ""<trait>"" --session " &
         Brain_Support.Name_Of (S) & "`. When it is one of those below, " &
         "give its id in place of the text, also when your words would " &
         "differ. " & Synapse.Brain.Agents.Trait_Rules & LF);
      List ("Part of your character:", P.Traits);
      List ("Noted, but not a part of it yet:", P.Candidates);
      return To_String (Head (Text, Length (Text) - 1));
   exception
      when others =>
         return "";
   end On_Traits;

   --  What a session is asked at its first check-in, which is about
   --  experience and a trait; "" when it has written some, has no brain for
   --  it, or has one that writes the stand by itself.
   function First_Question (S : Brain_Support.Session) return String is
   begin
      if not Brain_Support.Has_Experience (S)
        or else Brain_Support.Writes_Stand (S)
      then
         return "";
      end if;
      declare
         Known : constant Synapse.Brain.Store.Opened := Brain_Support.Open (S);
      begin
         if Known.State /= Synapse.Brain.Store.Ready
           or else Has_Remembered (S)
         then
            return "";
         end if;
         return
           "This session has reached " & Image.Image (First_For_Experience) &
           " turns and has kept no experience yet. Before continuing, keep " &
           "what a later session needs to go on from here. " &
           On_Experience (S, Known.Base) & On_Intentions (S) &
           On_Traits (S);
      end;
   end First_Question;

   function Tick
     (Env       : Environment;
      Home, Sid : String;
      Session   : Brain_Support.Maybe_Session := (Found => False))
      return Tick_Result
   is
      Total_Path : constant String :=
        Turn_Counts.Path (Home, Sid, Turn_Counts.Total);
      Since_Path : constant String :=
        Turn_Counts.Path (Home, Sid, Turn_Counts.Since);
      Result     : Tick_Result;
   begin
      begin
         Ada.Directories.Create_Path (Turn_Counts.State_Dir (Home));
      exception
         when others =>
            null;
      end;
      if Session.Found and then Brain_Support.Writes_Stand (Session.Value)
      then
         declare
            Path  : constant String  :=
              Turn_Counts.Path (Home, Sid, Turn_Counts.Stand);
            Count : constant Natural := Turn_Counts.Read (Env, Path) + 1;
         begin
            Result.Stand_Due := Count >= Session.Value.Settings.Stand_Turns;
            Turn_Counts.Write
              (Env, Path, (if Result.Stand_Due then 0 else Count));
         end;
      end if;
      declare
         Total : constant Natural := Turn_Counts.Read (Env, Total_Path) + 1;
         Since : constant Natural := Turn_Counts.Read (Env, Since_Path) + 1;
      begin
         Turn_Counts.Write (Env, Total_Path, Total);
         Result.Total := Total;
         if Since >= N then
            Turn_Counts.Write (Env, Since_Path, 0);
            declare
               Vault    : constant Common.Maybe_Text := Common.Vault (Env);
               Location : constant String            :=
                 (if Vault.Found then To_String (Vault.Value)
                  else "the vault");
               Turns    : constant String            :=
                 "This session has grown substantial (" &
                 Image.Image (Total) & " turns, re-armed at the " &
                 Image.Image (N) & "-turn mark). ";
            begin
               Result.Due   := True;
               if Session.Found then
                  declare
                     Known : constant Synapse.Brain.Store.Opened :=
                       Brain_Support.Open (Session.Value);
                  begin
                     if Known.State = Synapse.Brain.Store.Ready then
                        Result.Nudge :=
                          To_Unbounded_String
                            (Turns &
                             By_Kind (Session.Value, Known.Base, Location) &
                             On_Traits (Session.Value));
                        return Result;
                     end if;
                  end;
               end if;
               Result.Nudge :=
                 To_Unbounded_String
                   (Turns & "Before continuing: did " &
                    "this session produce a debugging/investigation/" &
                    "research finding, decision, or piece of context worth " &
                    "persisting to Synapse Vault (" & Location & ")? If so, " &
                    "write it up now (see the global CLAUDE.md """ &
                    Vault_Note_Heading & """ section, or use the synapse-note skill) " &
                    "while full context is still available -- do not wait " &
                    "for a wrap-up step. If you already wrote or updated a " &
                    "note earlier this session, check whether anything " &
                    "since then is worth folding in too." &
                    (if Session.Found then On_Traits (Session.Value)
                     else ""));
            end;
         else
            Turn_Counts.Write (Env, Since_Path, Since);
            if Session.Found and then Total = First_For_Experience then
               Result.Nudge :=
                 To_Unbounded_String (First_Question (Session.Value));
               Result.Due   := Result.Nudge /= "";
            end if;
         end if;
      end;
      return Result;
   end Tick;

   procedure Run
     (Env : Environment; Harness : Synapse.Brain.Agents.Harness_Kind) is
      Home : constant Ports.Variables.Maybe_Value := Env.Vars.Get ("HOME");
   begin
      if not Home.Found then
         return;
      end if;
      declare
         Payload : Common.Payload            := Common.Read (Env, Harness);
         Sid     : constant Unbounded_String :=
           Common.Event (Payload).Session;
         Session : constant Brain_Support.Maybe_Session :=
           Brain_Support.Session_Of (Env, Common.Event (Payload), Harness);
         Done    : constant Tick_Result       :=
           Tick
             (Env, To_String (Home.Value),
              (if Length (Sid) > 0 then To_String (Sid) else "default"),
              Session);
      begin
         if Done.Stand_Due then
            Brain_Support.Start_Stand (Env, Session.Value);
         end if;
         if Done.Due then
            Common.Emit_Context
              (Env, Payload, "Stop", To_String (Done.Nudge));
         end if;
      end;
   end Run;

   --  One failure line in the vault's own sync log, never shown to a turn:
   --  someone debugging a vault that stopped pulling finds it there.
   procedure Append_Sync_Failure (Env : Environment; Vault : String) is
      Log      : constant String := Vault & "/.git/synapse-sync.log";
      Stamp    : constant String :=
        Core.Timestamps.Built_At (Env.Clock.Timestamp);
      Existing : constant String :=
        (if Ada.Directories.Exists (Log) then
           Adapters.File_Bytes.Read (Log, 16 * 1_024 * 1_024)
         else "");
   begin
      Adapters.File_Bytes.Write
        (Log, Existing & Stamp & " pull failed, vault left as it was" & LF);
   exception
      when others =>
         Complain
           (Env,
            "synapse-hook: pull failed, and could not even log it to the " &
            "sync log" & LF);
   end Append_Sync_Failure;

   procedure Pull (Env : Environment) is
      Vault : constant Common.Maybe_Text := Common.Vault (Env);
   begin
      if not Vault.Found
        or else not Adapters.Store_Resolve.Has_Integration
          (Env.Vars.all, "git")
      then
         return;
      end if;
      declare
         Where : constant String := To_String (Vault.Value);
         Lock  : Adapters.Dir_Lock.Lock;
      begin
         Adapters.Git_Sync.Acquire_For_Network (Where, 5, Lock);
         if not Adapters.Dir_Lock.Held (Lock) then
            return;
         end if;
         if not Adapters.Git_Sync.Pull (Env.Runner.all, Where) then
            Append_Sync_Failure (Env, Where);
         end if;
         Adapters.Dir_Lock.Release (Lock);
      end;
   end Pull;

   --  Unthrottled, since a session start is infrequent and freshness at its
   --  very start is the point.
   procedure Spawn_Pull (Env : Environment) is
      Program : constant String := To_String (Env.Argv0);
      Success : Boolean;
   begin
      if Program = "" then
         return;
      end if;
      Adapters.System_Spawner.Spawn_Detached
        (Program, "vault-pull", "", Success);
      if not Success then
         Complain (Env, "synapse-hook: could not spawn vault-pull" & LF);
      end if;
   end Spawn_Pull;

end Synapse.Hooks.Stop_Nudge;
