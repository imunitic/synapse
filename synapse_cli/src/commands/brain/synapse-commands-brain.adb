with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Brain_Settings;
with Synapse.Adapters.Child_Environment;
with Synapse.Adapters.Conf_Files;
with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.Work_Dirs;
with Synapse.Brain.Base;
with Synapse.Brain.Cues;
with Synapse.Brain.Entries;
with Synapse.Brain.Fragments;
with Synapse.Brain.Lists;
with Synapse.Brain.Lookups;
with Synapse.Brain.Models;
with Synapse.Brain.Naps;
with Synapse.Brain.Projects;
with Synapse.Brain.Sleeps;
with Synapse.Brain.Source;
with Synapse.Brain.Store;
with Synapse.Brain.Vault_Source;
with Synapse.Commands.Cli_Args;
with Synapse.Core.JSON;
with Synapse.Ports.Process_Runner;

package body Synapse.Commands.Brain is

   use Ada.Strings.Unbounded;
   use type Ada.Directories.File_Kind;
   use type Synapse.Brain.Harness_Kind;
   use type Synapse.Brain.Store.State;

   package Base renames Synapse.Brain.Base;
   package Entries renames Synapse.Brain.Entries;
   package Fragments renames Synapse.Brain.Fragments;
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

   Usage_Text : constant String :=
     "usage: synapse brain ask <text>" & LF &
     "       synapse brain learn --cue <words> [--cue <words>]..." & LF &
     "                           [--state after-error|before-undoable]" & LF &
     "                           [--source <note path> | --session " &
     "<harness>:<id>]" & LF &
     "                           [--general] [--corrects <id>]" & LF &
     "       synapse brain list [--project <prefix>] [--format json|text]" &
     LF &
     "       synapse brain pin <id>" & LF &
     "       synapse brain unpin <id>" & LF &
     "       synapse brain nap [--rebuild]" & LF &
     "       synapse brain sleep --harness claude|codex|opencode" & LF &
     "       synapse brain report [<date>]" & LF &
     LF &
     "  ask    searches the brain and then the vault, and says for each " &
     "line where" & LF &
     "         it comes from" & LF &
     "  learn  keeps the lesson on standard input, at most 600 bytes, and " &
     "prints its" & LF &
     "         id. It comes up when all words of one --cue occur, with " &
     "--state only" & LF &
     "         in that situation. It needs a source: a note, or the " &
     "session with" & LF &
     "         claude, codex or opencode as its harness. It belongs to the " &
     "project of" & LF &
     "         the note, or of this checkout for a session, or with " &
     "--general to all." & LF &
     "         --corrects takes out the fragment that is wrong; the new " &
     "one keeps" & LF &
     "         its project" & LF &
     "  list   the pinned fragments, each list in its order, open " &
     "contradictions" & LF &
     "         and what was searched for and not found" & LF &
     "  pin    keeps a fragment outside the lists: it is never forgotten, " &
     "and stops" & LF &
     "         a command that wakes it once" & LF &
     "  nap    works what is new in the record and the vault into the " &
     "brain;" & LF &
     "         --rebuild does so from the beginning" & LF &
     "  sleep  learns from past sessions and from notes with the model of " &
     "the" & LF &
     "         harness, which gets the text of its own sessions and of " &
     "notes. It" & LF &
     "         runs only when SYNAPSE_BRAIN_SLEEP is on, and uses at most" &
     LF &
     "         SYNAPSE_BRAIN_SLEEP_TOKENS a day" & LF &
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

   function Project_Here (Env : Environment) return String is
     (Synapse.Brain.Projects.Of_Checkout (Env.Vars.all, "."));

   --  Text with every line break and other control character as a space.
   function One_Line (Text : String) return String is
      Result : String := Text;
   begin
      for C of Result loop
         if C < ' ' then
            C := ' ';
         end if;
      end loop;
      return Result;
   end One_Line;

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

   ---------------------------------------------------------------------------
   --  ask
   ---------------------------------------------------------------------------

   function Fragment_Line
     (B : Base.Base; F : Fragments.Fragment) return String
   is
      From : constant String := One_Line (Lookups.Origin (B, F));
   begin
      return
        "brain " & To_String (F.Id) & " " & Lookups.Statement (F)
        & (if From = "" then "" else " [" & From & "]") & LF;
   end Fragment_Line;

   function Note_Line (It : Synapse.Brain.Source.Item) return String is
     ("vault " & (if It.Id = "" then "-" else One_Line (To_String (It.Id)))
      & " " & To_String (It.Locator) & " """
      & One_Line (To_String (It.Title)) & """" & LF);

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

   function Run_Ask
     (Env : Environment; Query : String; Set : Settings) return Exit_Code
   is
      Root     : constant String := Root_Of (Env);
      Project  : constant String := Project_Here (Env);
      Opened   : constant Store.Opened := Store.Open (Root, Set);
      Readable : constant Boolean := Opened.State /= Store.Unreadable;
      Found    : Boolean := False;
      Searched : Boolean;
      Items    : Entries.Entry_Vectors.Vector;
      Written  : Boolean;
   begin
      if Opened.State = Store.Ready then
         for F of
           Lookups.Find (Opened.Base, Query, Project, Most_Fragments)
         loop
            Found := True;
            Say (Env, Fragment_Line (Opened.Base, F));
         end loop;
      elsif not Readable then
         Complain (Env, Prog & ": " & Unreadable_Text & LF);
      end if;
      Ask_Vault (Env, Query, Found, Searched);
      if not Searched then
         Complain (Env, Prog & ": there is no vault to search" & LF);
      end if;

      Items.Append
        (Entries.Item'
           (Kind    => Entries.Searched,
            At_Time => +Env.Clock.Timestamp,
            Project => +Project,
            Query   => +Query,
            others  => <>));
      if not Found then
         Say
           (Env,
            (if Readable and then Searched
             then "nothing found in the brain or the vault"
             else "nothing found") & LF);
         --  Where only one of the two was searched nothing is known to be
         --  missing.
         if Readable and then Searched then
            Items.Append
              (Entries.Item'
                 (Kind    => Entries.Gap,
                  At_Time => +Env.Clock.Timestamp,
                  Project => +Project,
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

   type Lesson is record
      Cues       : Lists.Vector;
      Any        : Boolean := True;
      State      : Synapse.Brain.Situation := Synapse.Brain.Neither;
      Note       : Unbounded_String;
      Harness    : Synapse.Brain.Harness_Kind := Synapse.Brain.Unknown;
      Session    : Unbounded_String;
      Is_General : Boolean := False;
      Corrects   : Unbounded_String;
   end record;

   --  Takes `<harness>:<id>` apart. Ok is False when it is not that.
   procedure Take_Session (Text : String; L : in out Lesson; Ok : out Boolean)
   is
      Colon : constant Natural := Ada.Strings.Fixed.Index (Text, ":");
   begin
      Ok := False;
      if Colon > 0 and then Colon < Text'Last then
         L.Harness :=
           Synapse.Brain.Harness_Of (Text (Text'First .. Colon - 1));
         L.Session := +Text (Colon + 1 .. Text'Last);
         Ok :=
           L.Harness /= Synapse.Brain.Unknown
           and then (for all C of To_String (L.Session) => C > ' ');
      end if;
   end Take_Session;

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
                  elsif Value = "before-undoable" then
                     L.State := Synapse.Brain.Before_Undoable;
                  else
                     Ok := False;
                  end if;
               elsif Flag = "--source" then
                  L.Note := Value;
               elsif Flag = "--session" then
                  Take_Session (To_String (Value), L, Ok);
               elsif Flag = "--corrects" then
                  L.Corrects := Value;
               else
                  Ok := False;
               end if;
            end if;
         end;
         I := I + 1;
      end loop;
      Ok :=
        Ok and then not L.Cues.Is_Empty
        and then (L.Note = "") /= (L.Session = "");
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

   --  Why Cue cannot wake a fragment, or "" when it can.
   function Why_No_Cue
     (Cue : String; Stopwords : Synapse.Core.Text_Lists.Set) return String
   is
      Reason : constant String := Fragments.Why_Not (Cue);
      Common : constant Synapse.Core.Text_Lists.Set :=
        Synapse.Brain.Naps.Common_Words.Union (Stopwords);
   begin
      return
        (if Reason /= "" then "a cue cannot be used: " & Reason
         elsif (for all Term of Terms_Of (Cue) =>
                  Common.Contains (To_String (Term)))
         then "the cue """ & Cue & """ has only common words"
         else "");
   end Why_No_Cue;

   --  Adds a trigger for each cue of L that F does not have yet.
   procedure Add_Triggers (F : in out Fragments.Fragment; L : Lesson) is
      T     : Fragments.Trigger;
      Known : Boolean;
   begin
      for Cue of L.Cues loop
         T.Terms := Terms_Of (To_String (Cue));
         T.Any   := L.Any;
         T.State := L.State;
         T.Id := +Fragments.Id_For (T, To_String (F.Id));
         Known := (for some Old of F.Triggers => Old.Id = T.Id);
         if not Known then
            F.Triggers.Append (T);
         end if;
      end loop;
   end Add_Triggers;

   --  Text without white space around it.
   function Trimmed (Text : String) return String is
      First : Positive := Text'First;
      Last  : Natural  := Text'Last;
   begin
      while First <= Last and then Text (First) <= ' ' loop
         First := First + 1;
      end loop;
      while Last >= First and then Text (Last) <= ' ' loop
         Last := Last - 1;
      end loop;
      return Text (First .. Last);
   end Trimmed;

   --  Records the lesson L. From is the note it comes from, or nothing for a
   --  session.
   function Keep
     (Env    : Environment;
      Text   : String;
      L      : Lesson;
      From   : Synapse.Brain.Source.Maybe_Item;
      Opened : Store.Opened) return Exit_Code
   is
      B       : Base.Base renames Opened.Base;
      Old     : constant String := To_String (L.Corrects);
      Project : constant String :=
        (if L.Is_General then Synapse.Brain.General
         elsif Old /= "" then To_String (B.Fragments (Old).Project)
         elsif From.Found then To_String (From.Value.Project)
         else Project_Here (Env));
      Id      : constant String :=
        Base.Id_For (B, Text, Project);
      Now     : constant String := Env.Clock.Timestamp;
      F       : Fragments.Fragment;
      Items   : Entries.Entry_Vectors.Vector;
   begin
      if B.Fragments.Contains (Id) then
         F.Triggers := B.Fragments (Id).Triggers;
         F.Foreign  := B.Fragments (Id).Foreign;
      end if;
      F.Id      := +Id;
      F.Text    := +Text;
      F.Project := +Project;
      if From.Found then
         F.Source := From.Value.Locator;
         F.Title  := From.Value.Title;
      else
         F.Source :=
           "session " & Synapse.Brain.Image (L.Harness) & " " & L.Session;
      end if;
      Add_Triggers (F, L);

      --  The wrong one goes first, so that it does not push another out.
      if Old /= "" and then Old /= Id then
         Items.Append
           (Entries.Item'
              (Kind    => Entries.Retired,
               At_Time => +Now,
               Harness => L.Harness,
               Session => L.Session,
               Project => +Project,
               Target  => +Old,
               Other   => +Id));
      end if;
      Items.Append
        (Entries.Item'
           (Kind    => Entries.Fragment_Made,
            At_Time => +Now,
            Harness => L.Harness,
            Session => L.Session,
            Project => +Project,
            Made    => F));
      if not Store.Add (Root_Of (Env), Items) then
         return Failure (Env, Unwritten_Text);
      end if;
      Say (Env, Id & LF);
      return 0;
   end Keep;

   function Run_Learn
     (Env : Environment; Args : Lists.Vector; Set : Settings) return Exit_Code
   is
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
         Opened    : constant Store.Opened := Store.Open (Root_Of (Env), Set);
         Vault     : Vault_Source.Vault_Source;
         From      : Synapse.Brain.Source.Maybe_Item;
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
         return Keep (Env, Text, L, From, Opened);
      end;
   end Run_Learn;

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
            when Synapse.Brain.Before_Undoable => "before-undoable"));

   function Count_Of
     (B : Base.Base; T : Fragments.Trigger) return Base.Count is
     (if B.Counts.Contains (To_String (T.Id)) then B.Counts (To_String (T.Id))
      else (others => 0));

   --  What `list` shows of the base: that of one project, or everything.
   type View is record
      All_Projects : Boolean := True;
      Project      : Unbounded_String;
   end record;

   function Shows (V : View; Project : Unbounded_String) return Boolean is
     (V.All_Projects or else V.Project = Project);

   --  Whether a contradiction is about something that V shows.
   function Shows
     (V : View; B : Base.Base; C : Base.Contradiction) return Boolean is
     (V.All_Projects
      or else
        (for some Id of Lists.Vector'[C.Target, C.Other] =>
           B.Fragments.Contains (To_String (Id))
           and then Shows (V, B.Fragments (To_String (Id)).Project)));

   function Image (N : Natural) return String is
     (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));

   function Fragment_Text
     (B : Base.Base; F : Fragments.Fragment) return String
   is
      From   : constant String := One_Line (Lookups.Origin (B, F));
      Result : Unbounded_String;
   begin
      Append
        (Result,
         "  " & F.Id & " " & One_Line (To_String (F.Text))
         & (if From = "" then "" else " [" & From & "]") & LF);
      for T of F.Triggers loop
         Append (Result, "    " & T.Id);
         for Term of T.Terms loop
            Append (Result, " " & Term);
         end loop;
         Append
           (Result,
            (if T.Any then "" else " (" & State_Name (T) & ")")
            & (if T.Harness = Synapse.Brain.Unknown then ""
               else " (" & Synapse.Brain.Image (T.Harness) & ")")
            & ": fired " & Image (Count_Of (B, T).Fired) & ", helped "
            & Image (Count_Of (B, T).Helped) & LF);
      end loop;
      return To_String (Result);
   end Fragment_Text;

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
      for Id of B.Pins loop
         if Shows (V, B.Fragments (Id).Project) then
            Append (Part, Fragment_Text (B, B.Fragments (Id)));
         end if;
      end loop;
      Close_Part ("pinned");
      for C in B.Lists.Iterate loop
         if Shows (V, +Base.List_Maps.Key (C)) then
            for P of Synapse.Brain.Lists.Places (B.Lists (C)) loop
               Append
                 (Part, Fragment_Text (B, B.Fragments (To_String (P.Id))));
            end loop;
            Close_Part
              (if Base.List_Maps.Key (C) = Synapse.Brain.General
               then "general"
               else "project " & Base.List_Maps.Key (C));
         end if;
      end loop;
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

   function Trigger_Json
     (B : Base.Base; T : Fragments.Trigger) return JSON.Value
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
            (+"harness",
             (if T.Harness = Synapse.Brain.Unknown then JSON.Null_Value
              else JSON.Make_String (Synapse.Brain.Image (T.Harness)))),
            (+"fired",
             JSON.Make_Integer
               (Long_Long_Integer (Count_Of (B, T).Fired))),
            (+"helped",
             JSON.Make_Integer
               (Long_Long_Integer (Count_Of (B, T).Helped)))]);
   end Trigger_Json;

   function Fragment_Json
     (B : Base.Base; F : Fragments.Fragment) return JSON.Value
   is
      Triggers : Value_Vectors.Vector;
   begin
      for T of F.Triggers loop
         Triggers.Append (Trigger_Json (B, T));
      end loop;
      return
        JSON.Make_Object
          ([(+"id", Text_Json (F.Id)),
            (+"text", Text_Json (F.Text)),
            (+"project", Text_Json (F.Project)),
            (+"source", Text_Json (F.Source)),
            (+"title", Text_Json (F.Title)),
            (+"tested", Text_Json (F.Tested)),
            (+"version", Text_Json (F.Version)),
            (+"foreign", JSON.Make_Boolean (F.Foreign)),
            (+"guess", JSON.Make_Boolean (F.Guess)),
            (+"triggers", To_Array (Triggers))]);
   end Fragment_Json;

   function List_Json (B : Base.Base; V : View) return String is
      Pinned : Value_Vectors.Vector;
      Shown  : Value_Vectors.Vector;
      Open   : Value_Vectors.Vector;
      Gaps   : Value_Vectors.Vector;
   begin
      for Id of B.Pins loop
         if Shows (V, B.Fragments (Id).Project) then
            Pinned.Append (Fragment_Json (B, B.Fragments (Id)));
         end if;
      end loop;
      for C in B.Lists.Iterate loop
         if Shows (V, +Base.List_Maps.Key (C)) then
            declare
               Members : Value_Vectors.Vector;
            begin
               for P of Synapse.Brain.Lists.Places (B.Lists (C)) loop
                  Members.Append
                    (Fragment_Json (B, B.Fragments (To_String (P.Id))));
               end loop;
               Shown.Append
                 (JSON.Make_Object
                    ([(+"project",
                       JSON.Make_String (Base.List_Maps.Key (C))),
                      (+"fragments", To_Array (Members))]));
            end;
         end if;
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
               (+"lists", To_Array (Shown)),
               (+"contradictions", To_Array (Open)),
               (+"gaps", To_Array (Gaps))])) & LF;
   end List_Json;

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
            elsif Flag = "--project" then
               V.All_Projects := False;
               Cli_Args.Take_Value (Args, I, V.Project, Found);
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
         Opened : constant Store.Opened := Store.Open (Root_Of (Env), Set);
      begin
         if Opened.State = Store.Unreadable then
            return Failure (Env, Unreadable_Text);
         end if;
         Say
           (Env,
            (if Format = "json" then List_Json (Opened.Base, V)
             else List_Text (Opened.Base, V)));
         return 0;
      end;
   end Run_List;

   ---------------------------------------------------------------------------
   --  pin, unpin and nap
   ---------------------------------------------------------------------------

   --  A fragment that is as it should be already is no error, and nothing is
   --  recorded.
   function Run_Pin
     (Env : Environment; Id : String; Pin : Boolean; Set : Settings)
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
      elsif Opened.Base.Pins.Contains (Id) = Pin then
         return 0;
      end if;
      declare
         E : Entries.Item
           (if Pin then Entries.Pinned else Entries.Unpinned);
      begin
         E.At_Time := +Env.Clock.Timestamp;
         E.Project := Opened.Base.Fragments (Id).Project;
         E.Target  := +Id;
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

   package Models renames Synapse.Brain.Models;
   package Sleeps renames Synapse.Brain.Sleeps;

   --  The model of a harness.
   type Harness_Model
     (Runner  : not null access Synapse.Ports.Process_Runner.Runner'Class;
      Harness : Models.Asked_Harness)
   is
     limited new Sleeps.Model with record
      Root : Unbounded_String;
   end record;

   overriding
   function Ask
     (M : in out Harness_Model; Prompt : String) return Models.Reply is
     (Models.Ask (M.Runner.all, To_String (M.Root), M.Harness, Prompt));

   function Run_Sleep
     (Env : Environment; Harness : Models.Asked_Harness; Set : Settings)
      return Exit_Code
   is
      use type Sleeps.State;

      Vault : Vault_Source.Vault_Source;
      Ok    : Boolean;
      Model : Harness_Model (Env.Runner, Harness);
      Ended : Sleeps.Outcome;
   begin
      Open_Vault (Env, Vault, Ok);
      if not Ok then
         return Failure (Env, "there is no vault");
      end if;
      Model.Root := +Root_Of (Env);

      --  The session of the model gets no brain and no tools.
      Synapse.Adapters.Child_Environment.Set ("SYNAPSE_BRAIN", "off");
      if Harness = Synapse.Brain.Opencode then
         Synapse.Adapters.Child_Environment.Set
           ("OPENCODE_CONFIG_CONTENT", Models.Opencode_Settings);
      end if;
      Ended :=
        Sleeps.Run
          (Root_Of (Env), Harness, Vault, Model, Env.Runner.all,
           Env.Clock.all,
           Synapse.Adapters.Conf_Files.Load_Stopwords (Env.Vars.all), Set);
      if Ended.State = Sleeps.Held then
         Complain (Env, Prog & ": another sleep run is at work" & LF);
      elsif Ended.State = Sleeps.Failed then
         return
           Failure
             (Env, "the sleep run failed: " & To_String (Ended.Problem));
      elsif Ended.Problem /= "" then
         Complain (Env, Prog & ": " & To_String (Ended.Problem) & LF);
      end if;
      return 0;
   end Run_Sleep;

   ---------------------------------------------------------------------------
   --  report
   ---------------------------------------------------------------------------

   Largest_Report : constant := 20 * 1_024 * 1_024;

   --  Whether Text has the form of `2026-01-31`, so that it can be part of a
   --  path.
   function Is_Date (Text : String) return Boolean is
     (Text'Length = 10
      and then
        (for all I in Text'Range =>
           (if I - Text'First in 4 | 7 then Text (I) = '-'
            else Text (I) in '0' .. '9')));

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
         elsif Sub = "list" then
            return Run_List (Env, Args, Set);
         elsif Sub in "pin" | "unpin" and then Count = 2 then
            return Run_Pin (Env, To_String (Args (2)), Sub = "pin", Set);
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
         elsif Sub = "sleep" and then Count = 3
           and then Args (2) = "--harness"
           and then
             Synapse.Brain.Harness_Of (To_String (Args (3)))
             in Models.Asked_Harness
         then
            if not Set.Sleep then
               return
                 Failure
                   (Env,
                    "the sleep run is switched off (SYNAPSE_BRAIN_SLEEP)");
            end if;
            return
              Run_Sleep
                (Env, Synapse.Brain.Harness_Of (To_String (Args (3))), Set);
         end if;
         return Usage_Error (Env, Usage_Text);
      end;
   end Run;

end Synapse.Commands.Brain;
