with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Brain_Settings;
with Synapse.Adapters.Work_Dirs;
with Synapse.Brain.Agents;
with Synapse.Brain.Fragment_Json;
with Synapse.Brain.Fragments;
with Synapse.Brain.Personalities;
with Synapse.Brain.Store;
with Synapse.Commands.Brain_Support;
with Synapse.Commands.Cli_Args;
with Synapse.Commands.Graph_Support;
with Synapse.Core.JSON.Builders;

package body Synapse.Commands.Personality is

   use Ada.Strings.Unbounded;
   use Synapse.Commands.Brain_Support;
   use type Ada.Directories.File_Size;

   package Agents renames Synapse.Brain.Agents;
   package Builders renames Synapse.Core.JSON.Builders;
   package Fragments renames Synapse.Brain.Fragments;
   package JSON renames Synapse.Core.JSON;
   package Personalities renames Synapse.Brain.Personalities;
   package Store renames Synapse.Brain.Store;

   subtype Settings is Synapse.Adapters.Brain_Settings.Settings;

   LF : constant Character := Character'Val (10);

   Prog : constant String := "synapse personality";

   --  The most bytes a file with a seed may hold, white space around the seed
   --  included.
   Largest_File : constant := 64 * 1_024;

   Usage_Text : constant String :=
     "usage: synapse personality seed ""<prompt>""" & LF &
     "       synapse personality seed --file <path>" & LF &
     "       synapse personality seed                 (the prompt on " &
     "standard input)" & LF &
     "       synapse personality notice ""<trait>"" --session " &
     "<harness>:<id>" & LF &
     "       synapse personality show [--format json|text]" & LF &
     "       synapse personality log" & LF &
     "       synapse personality reset [--to <date>]" & LF &
     LF &
     "  seed   begins the character that all agents share, from a text of " &
     "at most" & LF &
     "         2000 bytes. It is a starting point and no rule: the " &
     "character may move" & LF &
     "         away from it. There is only one at a time" & LF &
     "  notice says that a trait showed in this session, in one sentence " &
     "of at most" & LF &
     "         200 bytes on how it shows, or with the id of a trait that " &
     "is there or" & LF &
     "         noted, and prints its id. A trait enters when it has shown " &
     "in three" & LF &
     "         sessions on three days. The harness is claude, codex or " &
     "opencode" & LF &
     "  show   the seed and the traits, the newest first, then those that " &
     "are noted," & LF &
     "         the closest to entering first. json also has the traits that " &
     "left, every" & LF &
     "         session a trait showed in and every reset" & LF &
     "  log    what changed, when and from which sessions, the oldest " &
     "first" & LF &
     "  reset  goes back to the seed, or to how it was at the end of a " &
     "day, such as" & LF &
     "         2026-01-31. Nothing is deleted from the log" & LF;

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

   function Image (N : Natural) return String is
     (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));

   function Day_Of (Time : Unbounded_String) return String is
     (To_String (Head (Time, 10)));

   --  Text with its further lines indented like the first one.
   function Indented (Text : String) return String is
      Result : Unbounded_String := +"  ";
   begin
      for C of Text loop
         Append (Result, C);
         if C = LF then
            Append (Result, "  ");
         end if;
      end loop;
      return To_String (Result);
   end Indented;

   --  Whether the file of changes is there and says something.
   function Has_File (Root : String) return Boolean is
      Path : constant String := Store.Personality_Path (Root);
   begin
      return
        Ada.Directories.Exists (Path) and then Ada.Directories.Size (Path) > 0;
   end Has_File;

   --  Why there is no personality to work with.
   function None_Text (Root : String) return String is
     (if Has_File (Root)
      then Store.Personality_Path (Root) & " cannot be read"
      else "there is no personality; `synapse personality seed` begins one");

   --  The text of the trait or seed Id, on one line. The same id always has
   --  the same text.
   function Text_Of
     (Changes : Personalities.Change_Vectors.Vector; Id : Unbounded_String)
      return String is
   begin
      for C of Changes loop
         if C.Id = Id and then C.Text /= "" then
            return One_Line (To_String (C.Text));
         end if;
      end loop;
      return "";
   end Text_Of;

   ---------------------------------------------------------------------------
   --  seed
   ---------------------------------------------------------------------------

   function Run_Seed (Env : Environment; Given : String) return Exit_Code is
      Root   : constant String := Root_Of (Env);
      Text   : constant String := Trimmed (Given);
      Reason : constant String := Personalities.Why_No_Seed (Text);
      Now_Is : constant Personalities.Personality :=
        Personalities.State_Of (Store.Personality_Changes (Root));
      Why    : Unbounded_String;
   begin
      if Now_Is.Seed /= "" then
         return
           Failure
             (Env,
              "there is a personality already; `synapse personality reset` "
              & "goes back to its seed");
      elsif Reason /= "" then
         return Failure (Env, "the seed cannot be used: " & Reason);
      end if;
      Store.Seed_Personality (Root, Text, Env.Clock.Timestamp, Why);
      if Why /= "" then
         return Failure (Env, To_String (Why));
      end if;
      Say (Env, "a personality has begun from this seed" & LF);
      return 0;
   end Run_Seed;

   function Run_Seed_File (Env : Environment; Path : String) return Exit_Code
   is
      Text  : Unbounded_String;
      Found : Boolean;
   begin
      Graph_Support.Read_File (Path, Largest_File, Text, Found);
      return
        (if Found then Run_Seed (Env, To_String (Text))
         else Failure (Env, "cannot read " & Path));
   end Run_Seed_File;

   ---------------------------------------------------------------------------
   --  notice
   ---------------------------------------------------------------------------

   --  Whether Text is meant as an id: a trait is a sentence, never one word
   --  that begins like an id.
   function Is_Id (Text : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, "p-") = Text'First
      and then (for all C of Text => C > ' '));

   function Is_Known
     (P : Personalities.Personality; Id : Unbounded_String) return Boolean is
     ((for some T of P.Traits => T.Id = Id)
      or else (for some T of P.Candidates => T.Id = Id));

   --  Source is that of the session.
   function Run_Notice
     (Env : Environment; Given, Source : String; Set : Settings)
      return Exit_Code
   is
      Root   : constant String := Root_Of (Env);
      Text   : constant String := Trimmed (Given);
      By_Id  : constant Boolean := Is_Id (Text);
      Reason : constant String :=
        (if By_Id then "" else Personalities.Why_No_Trait (Text));
      Id     : constant Unbounded_String :=
        +(if By_Id then Text else Personalities.Id_For (Text));
      Now    : constant String := Env.Clock.Timestamp;
      Added  : Personalities.Change_Vectors.Vector;
      Why    : Unbounded_String;
   begin
      if Reason /= "" then
         return Failure (Env, "the trait cannot be noted: " & Reason);
      end if;
      Store.Notice_Traits
        (Root,
         [Personalities.Sighting'
            (Id      => (if By_Id then Id else Null_Unbounded_String),
             Text    => (if By_Id then Null_Unbounded_String else +Text),
             Episode => +Source,
             Shown   => +Now)],
         Now, Set, Added, Why);
      if Why /= "" then
         return Failure (Env, To_String (Why));
      end if;
      declare
         Changes : constant Personalities.Change_Vectors.Vector :=
           Store.Personality_Changes (Root);
         Now_Is  : constant Personalities.Personality :=
           Personalities.State_Of (Changes);
      begin
         --  Nothing came of it: the session noticed it already, or there is
         --  no such trait.
         if Added.Is_Empty and then not Is_Known (Now_Is, Id) then
            return Failure (Env, "there is no trait " & To_String (Id));
         end if;
         Say (Env, To_String (Id) & LF);
         for C of Added loop
            case C.Kind is
               when Personalities.Entered =>
                  Say (Env, "it is a part of the personality now" & LF);

               when Personalities.Left    =>
                  Say
                    (Env,
                     "one had to go for it: " & Text_Of (Changes, C.Id)
                     & LF);

               when others                =>
                  null;
            end case;
         end loop;
      end;
      return 0;
   end Run_Notice;

   ---------------------------------------------------------------------------
   --  show
   ---------------------------------------------------------------------------

   function Seed_Text
     (Changes : Personalities.Change_Vectors.Vector;
      Now_Is  : Personalities.Personality) return String
   is
      Since : Unbounded_String;
      Is_In : constant Boolean := (for some T of Now_Is.Traits => T.Is_Seed);
   begin
      for C of Changes loop
         if C.Kind in Personalities.Seeded then
            Since := C.At_Time;
         end if;
      end loop;
      return
        "The seed of " & Day_Of (Since)
        & (if Is_In then ", still a part of the personality:"
           else ", of which nothing is left:")
        & LF & Indented (To_String (Now_Is.Seed)) & LF;
   end Seed_Text;

   function Trait_Line (T : Personalities.Trait) return String is
     ("- " & One_Line (To_String (T.Text)) & " [" & To_String (T.Id)
      & "] since " & Day_Of (T.Entered) & ", shown in "
      & Image (Natural (T.Episodes.Length)) & " sessions, last on "
      & Day_Of (T.Last_Shown) & LF);

   --  How far N is on the way to Limit, never more than all of it.
   function Progress (N, Limit : Natural) return String is
     (Image (Natural'Min (N, Limit)) & " of " & Image (Limit));

   function Noted_Line (T : Personalities.Trait) return String is
     ("- " & One_Line (To_String (T.Text)) & " [" & To_String (T.Id)
      & "] shown in "
      & Progress
          (Natural (T.Episodes.Length), Personalities.Episodes_To_Enter)
      & " sessions, on "
      & Progress (Natural (T.Days.Length), Personalities.Days_To_Enter)
      & " days" & LF);

   function Run_Show (Env : Environment) return Exit_Code is
      Changes : constant Personalities.Change_Vectors.Vector :=
        Store.Personality_Changes (Root_Of (Env));
      Now_Is  : constant Personalities.Personality :=
        Personalities.State_Of (Changes);
      Lines   : Unbounded_String;
   begin
      for T of Now_Is.Traits loop
         if not T.Is_Seed then
            Append (Lines, Trait_Line (T));
         end if;
      end loop;
      Say (Env, Seed_Text (Changes, Now_Is) & LF);
      Say
        (Env,
         (if Lines = "" then "No trait has formed yet." & LF
          else "The traits, the newest first:" & LF & To_String (Lines)));
      if not Now_Is.Candidates.Is_Empty then
         Say (Env, LF & "Noted, but not shown often enough yet:" & LF);
         for T of Personalities.Closest_First (Now_Is.Candidates) loop
            Say (Env, Noted_Line (T));
         end loop;
      end if;
      return 0;
   end Run_Show;

   ---------------------------------------------------------------------------
   --  show --format json
   ---------------------------------------------------------------------------

   function Text_Value (S : Unbounded_String) return JSON.Value
   renames Synapse.Brain.Fragment_Json.Text_Value;

   function Number_Value (N : Natural) return JSON.Value is
     (JSON.Make_Integer (Long_Long_Integer (N)));

   --  S, or null when it is "".
   function Text_Or_Null (S : Unbounded_String) return JSON.Value is
     (if S = "" then JSON.Null_Value else Text_Value (S));

   function Image (S : Personalities.Standing) return String is
     (case S is
         when Personalities.Is_In      => "in",
         when Personalities.On_The_Way => "on_the_way",
         when Personalities.Gone       => "left");

   function To_Value (S : Personalities.Showing) return JSON.Value is
      Source  : constant String := To_String (S.Episode);
      Harness : Unbounded_String;
      Session : Unbounded_String := S.Episode;
      Members : Builders.Member_Lists.Vector;
   begin
      if Fragments.Is_Episode (Source) then
         Fragments.Take_Episode (Source, Harness, Session);
      end if;
      Builders.Add (Members, "at", Text_Value (S.Shown));
      Builders.Add (Members, "harness", Text_Value (Harness));
      Builders.Add (Members, "session", Text_Value (Session));
      return Builders.To_Object (Members);
   end To_Value;

   function To_Value (S : Personalities.Span) return JSON.Value is
      Members : Builders.Member_Lists.Vector;
   begin
      Builders.Add (Members, "from", Text_Value (S.From));
      Builders.Add (Members, "to", Text_Or_Null (S.To));
      return Builders.To_Object (Members);
   end To_Value;

   function To_Value (C : Personalities.Course) return JSON.Value is
      T         : Personalities.Trait renames C.What;
      Members   : Builders.Member_Lists.Vector;
      Sightings : Builders.Value_Lists.Vector;
      Spans     : Builders.Value_Lists.Vector;
   begin
      for S of C.Showings loop
         Sightings.Append (To_Value (S));
      end loop;
      for S of C.Spans loop
         Spans.Append (To_Value (S));
      end loop;
      Builders.Add (Members, "id", Text_Value (T.Id));
      Builders.Add (Members, "text", Text_Value (T.Text));
      Builders.Add (Members, "state", JSON.Make_String (Image (C.Stands)));
      Builders.Add (Members, "entered", Text_Value (T.Entered));
      Builders.Add
        (Members, "sessions", Number_Value (Natural (T.Episodes.Length)));
      Builders.Add (Members, "days", Number_Value (Natural (T.Days.Length)));
      Builders.Add (Members, "last_shown", Text_Value (T.Last_Shown));
      Builders.Add (Members, "sightings", Builders.To_Array (Sightings));
      Builders.Add (Members, "spans", Builders.To_Array (Spans));
      return Builders.To_Object (Members);
   end To_Value;

   --  The limits a trait has to reach, and how many places there are.
   function Limits_Value return JSON.Value is
      Members : Builders.Member_Lists.Vector;
   begin
      Builders.Add
        (Members, "places", Number_Value (Personalities.Most_Traits));
      Builders.Add
        (Members, "sessions", Number_Value (Personalities.Episodes_To_Enter));
      Builders.Add
        (Members, "days", Number_Value (Personalities.Days_To_Enter));
      return Builders.To_Object (Members);
   end Limits_Value;

   --  Also answers when there is no personality yet, but not when its file
   --  cannot be read.
   function Run_Show_Json (Env : Environment; Set : Settings) return Exit_Code
   is
      Root    : constant String := Root_Of (Env);
      Changes : constant Personalities.Change_Vectors.Vector :=
        Store.Personality_Changes (Root);
      Now_Is  : constant Personalities.Personality :=
        Personalities.State_Of (Changes);
      Past    : constant Personalities.History :=
        Personalities.History_Of (Changes);
      Members : Builders.Member_Lists.Vector;
      Traits  : Builders.Value_Lists.Vector;
      Resets  : Builders.Value_Lists.Vector;
   begin
      if Now_Is.Seed = "" and then Has_File (Root) then
         return Failure (Env, None_Text (Root));
      end if;
      for C of Past.Traits loop
         Traits.Append (To_Value (C));
      end loop;
      for R of Past.Resets loop
         declare
            Parts : Builders.Member_Lists.Vector;
         begin
            Builders.Add (Parts, "at", Text_Value (R.At_Time));
            Builders.Add (Parts, "to", Text_Or_Null (R.To));
            Resets.Append (Builders.To_Object (Parts));
         end;
      end loop;
      Builders.Add
        (Members, "format", JSON.Make_String ("synapse-personality/v1"));
      Builders.Add (Members, "limits", Limits_Value);
      Builders.Add
        (Members, "evict",
         JSON.Make_String
           (case Set.Personality_Evict is
               when Synapse.Adapters.Brain_Settings.Oldest => "oldest",
               when Synapse.Adapters.Brain_Settings.Random => "random"));
      Builders.Add
        (Members, "next_to_go",
         Text_Or_Null
           (Personalities.Next_To_Go (Now_Is, Set.Personality_Evict)));
      Builders.Add
        (Members, "seed",
         (if Now_Is.Seed = "" then JSON.Null_Value
          else To_Value (Past.Seed)));
      Builders.Add (Members, "traits", Builders.To_Array (Traits));
      Builders.Add (Members, "resets", Builders.To_Array (Resets));
      Say (Env, JSON.To_String (Builders.To_Object (Members)) & LF);
      return 0;
   end Run_Show_Json;

   ---------------------------------------------------------------------------
   --  log
   ---------------------------------------------------------------------------

   --  The sessions that T showed in, for the end of a line.
   function Sessions_Text (T : Personalities.Trait) return String is
      Result : Unbounded_String;
   begin
      for Episode of T.Episodes loop
         Append
           (Result,
            (if Result = "" then " (" else ", ")
            & One_Line (To_String (Episode)));
      end loop;
      return (if Result = "" then "" else To_String (Result) & ")");
   end Sessions_Text;

   function Run_Log (Env : Environment) return Exit_Code is
      Changes : constant Personalities.Change_Vectors.Vector :=
        Store.Personality_Changes (Root_Of (Env));

      --  The changes up to the one that is printed.
      So_Far : Personalities.Change_Vectors.Vector;

      --  The sessions Id had shown in when it entered.
      function Sessions_Of (Id : Unbounded_String) return String is
         Then_Was : constant Personalities.Personality :=
           Personalities.State_Of (So_Far);
      begin
         for T of Then_Was.Traits loop
            if T.Id = Id then
               return Sessions_Text (T);
            end if;
         end loop;
         return "";
      end Sessions_Of;

      procedure Print (C : Personalities.Change; What : String) is
      begin
         Say (Env, To_String (C.At_Time) & " " & What & LF);
      end Print;
   begin
      for C of Changes loop
         So_Far.Append (C);
         case C.Kind is
            when Personalities.Seeded  =>
               Print (C, "seed: " & Text_Of (Changes, C.Id));

            when Personalities.Noticed =>
               null;

            when Personalities.Entered =>
               Print
                 (C,
                  "entered: " & Text_Of (Changes, C.Id)
                  & Sessions_Of (C.Id));

            when Personalities.Left    =>
               Print (C, "left: " & Text_Of (Changes, C.Id));

            when Personalities.Reset   =>
               Print
                 (C,
                  "reset to "
                  & (if C.To = "" then "the seed"
                     else "the end of " & To_String (C.To)));
         end case;
      end loop;
      return 0;
   end Run_Log;

   ---------------------------------------------------------------------------
   --  reset
   ---------------------------------------------------------------------------

   --  To is a date, or "" for the seed.
   function Run_Reset (Env : Environment; To : String) return Exit_Code is
      Why : Unbounded_String;
   begin
      Store.Reset_Personality (Root_Of (Env), To, Env.Clock.Timestamp, Why);
      if Why /= "" then
         return Failure (Env, To_String (Why));
      end if;
      Say
        (Env,
         "the personality is back to "
         & (if To = "" then "its seed" else "the end of " & To) & LF);
      return 0;
   end Run_Reset;

   ---------------------------------------------------------------------------

   function Has_Personality (Env : Environment) return Boolean is
      Now_Is : constant Personalities.Personality :=
        Personalities.State_Of (Store.Personality_Changes (Root_Of (Env)));
   begin
      return Now_Is.Seed /= "";
   end Has_Personality;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Count : constant Natural := Natural (Args.Length);

      --  The argument at I, or "".
      function Arg (I : Positive) return String is
        (if I <= Count then To_String (Args (I)) else "");

      Sub     : constant String := Arg (1);
      Harness : Agents.Harness_Kind;
      Session : Unbounded_String;
      Fits    : Boolean;
   begin
      if Cli_Args.Is_Help (Sub)
        or else (Count = 2 and then Cli_Args.Is_Help (Arg (2)))
      then
         Complain (Env, Usage_Text);
         return 0;
      elsif Count = 0 then
         return Usage_Error (Env, Usage_Text);
      end if;
      declare
         Set : constant Settings :=
           Synapse.Adapters.Brain_Settings.Load (Env.Vars.all);
      begin
         if not Set.Enabled then
            return Failure (Env, "switched off (SYNAPSE_BRAIN)");
         elsif not Set.Personality then
            return Failure (Env, "switched off (SYNAPSE_PERSONALITY)");
         end if;

         if Sub = "seed" then
            if Count = 1 then
               return Run_Seed (Env, Env.Console.Read_Stdin);
            elsif Count = 2 and then not Cli_Args.Is_Flag (Arg (2)) then
               return Run_Seed (Env, Arg (2));
            elsif Count = 3 and then Arg (2) = "--file"
              and then Arg (3) /= ""
            then
               return Run_Seed_File (Env, Arg (3));
            end if;
            return Usage_Error (Env, Usage_Text);
         end if;

         if Sub = "notice" then
            Take_Session (Arg (4), Harness, Session, Fits);
            Fits := Fits and then Count = 4 and then Arg (3) = "--session";
         elsif Sub = "show" then
            Fits :=
              Count = 1
              or else
                (Count = 3 and then Arg (2) = "--format"
                 and then Arg (3) in "json" | "text");
         elsif Sub = "log" then
            Fits := Count = 1;
         elsif Sub = "reset" then
            Fits :=
              Count = 1
              or else
                (Count = 3 and then Arg (2) = "--to"
                 and then Is_Date (Arg (3)));
         else
            Fits := False;
         end if;
         if not Fits then
            return Usage_Error (Env, Usage_Text);
         elsif Sub = "show" and then Arg (3) = "json" then
            return Run_Show_Json (Env, Set);
         elsif not Has_Personality (Env) then
            return Failure (Env, None_Text (Root_Of (Env)));
         elsif Sub = "notice" then
            return
              Run_Notice
                (Env, Arg (2),
                 Fragments.Episode_Source
                   (Agents.Image (Harness), To_String (Session)),
                 Set);
         elsif Sub = "show" then
            return Run_Show (Env);
         elsif Sub = "log" then
            return Run_Log (Env);
         end if;
         return Run_Reset (Env, Arg (3));
      end;
   end Run;

end Synapse.Commands.Personality;
