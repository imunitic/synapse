with Synapse.Adapters.Work_Dirs;
with Synapse.Brain.Entries;
with Synapse.Brain.Experiences;
with Synapse.Brain.Record_File;
with Synapse.Brain.Store;
with Synapse.Commands.Brain_Support;
with Synapse.Commands.Cli_Args;
with Synapse.Core.JSON;

package body Synapse.Commands.Brain_Log is

   use Ada.Strings.Unbounded;
   use Synapse.Commands.Brain_Support;
   use type Ada.Directories.File_Size;

   package Events renames Synapse.Brain.Events;
   package Experiences renames Synapse.Brain.Experiences;
   package JSON renames Synapse.Core.JSON;
   package Store renames Synapse.Brain.Store;

   LF : constant Character := Character'Val (10);

   --  Between two looks at the record with `--follow`.
   Pause : constant Duration := 0.3;

   --  The length of a date, and where the hours of a time and its offset
   --  begin in an RFC 3339 time.
   Date_Length  : constant := 10;
   Hour_Place   : constant := 12;
   Offset_Place : constant := 20;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   --  The beginning of Day, with the offset of Now, an RFC 3339 time.
   function Midnight (Day, Now : String) return Unbounded_String is
     (+(Day & "T00:00:00" & Now (Now'First + Offset_Place - 1 .. Now'Last)));

   procedure Read_Options
     (Env   : Environment;
      Args  : Lists.Vector;
      Given : out Options;
      Ok    : out Boolean)
   is
      Now    : constant String := Env.Clock.Timestamp;
      Since  : Unbounded_String :=
        +Now (Now'First .. Now'First + Date_Length - 1);
      Format : Unbounded_String := +"text";
      I      : Positive := 2;
   begin
      Given := (others => <>);
      Ok := True;
      while Ok and then I <= Natural (Args.Length) loop
         declare
            Flag : constant String := To_String (Args (I));
         begin
            if Flag = "--since" then
               Cli_Args.Take_Value (Args, I, Since, Ok);
            elsif Flag = "--topic" then
               Given.All_Topics := False;
               Cli_Args.Take_Value (Args, I, Given.Topic, Ok);
            elsif Flag = "--format" then
               Cli_Args.Take_Value (Args, I, Format, Ok);
            elsif Flag = "--follow" then
               Given.Follow := True;
            else
               Ok := False;
            end if;
         end;
         I := I + 1;
      end loop;
      if Is_Date (To_String (Since)) then
         Since := Midnight (To_String (Since), Now);
      end if;
      Given.Since := Experiences.Instant (Since);
      Given.As_Json := Format = "json";
      Ok :=
        Ok
        and then Given.Since /= Experiences.No_Time
        and then (Format = "json" or else Format = "text");
   end Read_Options;

   ---------------------------------------------------------------------------
   --  One line for each event
   ---------------------------------------------------------------------------

   function Phrase (E : Events.Event) return String is
      Id    : constant String := One_Line (To_String (E.Id));
      Other : constant String := One_Line (To_String (E.Other));
      Query : constant String := "'" & One_Line (To_String (E.Query)) & "'";
      Cue   : constant String := "'" & One_Line (To_String (E.Cue)) & "'";

      Woken : constant String :=
        (if E.Cue = "" then "" else ", woken by " & Cue);

      --  The cue as the object of a sentence, also when it is not known.
      A_Cue : constant String :=
        (if E.Cue = "" then "a cue" else "the cue " & Cue);
   begin
      return
        (case E.Kind is
            when Events.Came_Up       => Id & " came up" & Woken,
            when Events.Used          => "used " & Id & Woken,
            when Events.Stopped       => Id & " stopped a command",
            when Events.Asked         => "asked for " & Query,
            when Events.Found_Nothing => "found nothing for " & Query,
            when Events.Learned       => "learned " & Id,
            when Events.Corrected     => "corrected " & Id & " by " & Other,
            when Events.Remembered    => "remembered " & Id,
            when Events.Forgotten     => "forgot " & Id,
            when Events.Pinned        => "pinned " & Id,
            when Events.Unpinned      => "unpinned " & Id,
            when Events.Cue_Added     => Id & " got " & A_Cue,
            when Events.Cue_Dropped   => Id & " lost " & A_Cue,
            when Events.Joined        => "joined " & Other & " into " & Id,
            when Events.Linked        => "linked " & Id & " with " & Other,
            when Events.Unlinked      => "unlinked " & Id & " from " & Other,
            when Events.Slept         => "slept",
            when Events.Done          =>
               Id & " is done"
               & (if E.Other = "" then "" else ", kept as " & Other));
   end Phrase;

   --  Today is a date. The At_Time of E is valid.
   function Text_Line (E : Events.Event; Today : String) return String is
      Date    : constant String := Slice (E.At_Time, 1, Date_Length);
      Time    : constant String :=
        Slice (E.At_Time, Hour_Place, Hour_Place + 4);
      Session : constant String :=
        (if E.Episode = "" then ""
         else
           " ["
           & (if E.Origin = "" then ""
              else One_Line (To_String (E.Origin)) & ":")
           & One_Line (To_String (E.Episode)) & "]");
   begin
      return
        (if Date = Today then "" else Date & " ") & Time & " "
        & (if E.Topic = "" then "everywhere"
           else One_Line (To_String (E.Topic)))
        & ": " & Phrase (E) & Session & LF;
   end Text_Line;

   function Json_Line (E : Events.Event) return String is

      function Text (Key : String; Value : Unbounded_String)
        return JSON.Member is
        (Key  => +Key,
         Item => JSON.Make_String (One_Line (To_String (Value))));
   begin
      return
        JSON.To_String
          (JSON.Make_Object
             ([Text ("at", E.At_Time),
               Text ("topic", E.Topic),
               Text ("harness", E.Origin),
               Text ("session", E.Episode),
               Text ("event", +Events.Image (E.Kind)),
               Text ("id", E.Id),
               Text ("other", E.Other),
               Text ("cue", E.Cue),
               Text ("query", E.Query)]))
        & LF;
   end Json_Line;

   --  Whether Given asks for E. One without a valid time is never shown.
   function Shows (Given : Options; E : Events.Event) return Boolean is
      At_Time : constant Long_Long_Integer := Experiences.Instant (E.At_Time);
   begin
      return
        At_Time /= Experiences.No_Time
        and then At_Time >= Given.Since
        and then (Given.All_Topics or else E.Topic = Given.Topic);
   end Shows;

   --  The size of the record at Path, 0 when there is none. It can be deleted
   --  while it is asked for.
   function Size_Of (Path : String) return Ada.Directories.File_Size is
   begin
      return
        (if Ada.Directories.Exists (Path) then Ada.Directories.Size (Path)
         else 0);
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         return 0;
   end Size_Of;

   procedure Look
     (F     : in out Follower;
      Env   : Environment;
      Given : Options;
      Set   : Synapse.Adapters.Brain_Settings.Settings)
   is
      Root  : constant String :=
        Synapse.Adapters.Work_Dirs.Root (Env.Vars.all);
      Path  : constant String := Store.Record_Path (Root);
      Now   : constant String := Env.Clock.Timestamp;
      Today : constant String :=
        Now (Now'First .. Now'First + Date_Length - 1);
      Size  : Ada.Directories.File_Size;
      Next  : Natural;
      Items : Synapse.Brain.Entries.Entry_Vectors.Vector;
      Found : Events.Event_Vectors.Vector;
      Text  : Unbounded_String;

      --  A reader that knows nothing yet.
      Beginning : Events.Reader;
   begin
      if Root = "" then
         return;
      end if;
      Size := Size_Of (Path);
      if Size = F.Size then
         return;
      elsif Size < F.Size
        or else Size < Ada.Directories.File_Size (F.Next)
      then
         F.Next := 0;
         F.Reader := Beginning;
      end if;
      F.Size := Size;
      Synapse.Brain.Record_File.Read_From (Path, F.Next, Items, Next);
      F.Next := Next;
      if Items.Is_Empty then
         return;
      end if;
      declare
         Now_Known : constant Store.Opened := Store.Open (Root, Set);
      begin
         Events.Take
           (F.Reader, Items, Now_Known.Base.Experiences,
            Now_Known.Base.Intentions, Set, Found);
      end;
      for E of Found loop
         if Shows (Given, E) then
            Append
              (Text,
               (if Given.As_Json then Json_Line (E)
                else Text_Line (E, Today)));
         end if;
      end loop;
      if Text /= "" then
         Say (Env, To_String (Text));
      end if;
   end Look;

   function Run
     (Env   : Environment;
      Given : Options;
      Set   : Synapse.Adapters.Brain_Settings.Settings) return Exit_Code
   is
      F : Follower;
   begin
      Look (F, Env, Given, Set);
      while Given.Follow loop
         delay Pause;
         Look (F, Env, Given, Set);
      end loop;
      return 0;
   end Run;

end Synapse.Commands.Brain_Log;
