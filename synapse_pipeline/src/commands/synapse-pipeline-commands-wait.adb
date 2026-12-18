with Ada.Calendar;
with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Core.JSON;
with Synapse.Pipeline.Commands.Clients;
with Synapse.Pipeline.Commands.Progress;
with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Json_Lines;
with Synapse.Pipeline.News;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Waits;

package body Synapse.Pipeline.Commands.Wait is

   use Ada.Strings.Unbounded;
   use type Ada.Calendar.Time;
   use type News.News_Kind;
   use type Synapse.Core.JSON.Kind;

   package JSON renames Synapse.Core.JSON;

   LF : constant Character := Character'Val (10);

   --  Makes a terminal ring.
   Bell : constant String := [1 => Character'Val (7)];

   Usage : constant String :=
     Commands.Usage.Synopsis (Commands.Usage.Wait_Help);

   --  How often the records are read.
   Poll : constant Duration := 1.0;

   --  What Run returns when the time given passed first.
   Timed_Out : constant Exit_Code := 3;

   --  The last event already seen of each run, by its execution id.
   package Sequences is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Natural);

   type Options is record
      Ids       : Lists.Vector;
      After     : Sequences.Map;
      Steps     : Boolean := False;
      Follow    : Boolean := False;
      As_JSON   : Boolean := False;
      Has_Limit : Boolean := False;
      Limit     : Duration := 0.0;
   end record;

   type Watched_Run is record
      Id        : Unbounded_String;

      --  Whether it was named, and is not only the child of one that was.
      Given     : Boolean := True;
      After     : Natural := 0;

      --  Whether what happened before the first look at it is left out when
      --  it is followed.
      Skip_Past : Boolean := False;

      --  It is over: there is nothing more to read.
      Over      : Boolean := False;

      --  How often in a row its summary could not be read.
      Missed    : Natural := 0;
   end record;

   package Run_Vectors is new Ada.Containers.Vectors (Positive, Watched_Run);

   --  The execution id of each recorded run's parent, "" for a run without
   --  one. A run's parent never changes, so each summary is read for it once.
   package Parents is new Ada.Containers.Indefinite_Ordered_Maps
     (String, String);

   function Image (Number : Natural) return String is
     (Ada.Strings.Fixed.Trim (Number'Image, Ada.Strings.Left));

   --  Reads the number of an event. Ok is False when Text is not one.
   procedure Read_Number
     (Text : String; Number : out Natural; Ok : out Boolean) is
   begin
      Number := 0;
      Ok := Text'Length in 1 .. 9
        and then (for all C of Text => C in '0' .. '9');
      if Ok then
         Number := Natural'Value (Text);
      end if;
   end Read_Number;

   --  Reads the command line. Ok is False for a usage error, with any reason
   --  beyond the synopsis on standard error.
   procedure Read_Options
     (Env   : Environment;
      Args  : Lists.Vector;
      Given : out Options;
      Ok    : out Boolean)
   is
      Has_Format : Boolean := False;
      Alone      : Boolean := False;  --  --after had a number alone.
      Only       : Natural := 0;      --  That number.
      I          : Positive := Args.First_Index;

      --  One value of --after.
      procedure Read_After (Text : String) is
         Colon  : constant Natural := Ada.Strings.Fixed.Index (Text, ":");
         Number : Natural;
      begin
         Read_Number
           ((if Colon = 0 then Text else Text (Colon + 1 .. Text'Last)),
            Number, Ok);
         if not Ok then
            return;
         elsif Colon = 0 then
            Ok := not Alone;
            Alone := True;
            Only := Number;
         else
            declare
               Id : constant String := Text (Text'First .. Colon - 1);
            begin
               Ok := Id /= "" and then not Given.After.Contains (Id);
               if Ok then
                  Given.After.Insert (Id, Number);
               end if;
            end;
         end if;
      end Read_After;
   begin
      Given := (others => <>);
      Ok := True;
      while Ok and then I <= Args.Last_Index loop
         declare
            Arg : constant String := To_String (Args (I));
         begin
            if Arg = "--steps" then
               Ok := not Given.Steps;
               Given.Steps := True;
            elsif Arg = "--follow" then
               Ok := not Given.Follow;
               Given.Follow := True;
            elsif Arg in "--after" | "--timeout" | "--format" then
               Ok := I < Args.Last_Index;
               exit when not Ok;
               I := I + 1;
               declare
                  Value : constant String := To_String (Args (I));
               begin
                  if Arg = "--after" then
                     Read_After (Value);
                     --  The numbers of several runs may follow each other,
                     --  as the report prints them.
                     while Ok and then I < Args.Last_Index
                       and then Index (Args (I + 1), ":") > 0
                     loop
                        I := I + 1;
                        Read_After (To_String (Args (I)));
                     end loop;
                  elsif Arg = "--timeout" then
                     Ok := not Given.Has_Limit;
                     if Ok then
                        Clients.Read_Limit
                          (Env, "--timeout", Value, Given.Limit, Ok);
                        Given.Has_Limit := True;
                     end if;
                  else
                     Ok := not Has_Format and then Value in "json" | "text";
                     Has_Format := True;
                     Given.As_JSON := Value = "json";
                  end if;
               end;
            elsif Arg'Length = 0 or else Arg (Arg'First) = '-' then
               Ok := False;
            elsif not Given.Ids.Contains (Args (I)) then
               Given.Ids.Append (Args (I));
            end if;
         end;
         I := I + 1;
      end loop;
      Ok := Ok and then not Given.Ids.Is_Empty
        and then not (Given.Steps and then Given.Follow);
      if Ok and then Alone then
         --  A number alone says nothing about which of several runs it is of.
         Ok := Natural (Given.Ids.Length) = 1 and then Given.After.Is_Empty;
         if Ok then
            Given.After.Insert (To_String (Given.Ids.First_Element), Only);
         end if;
      end if;
   end Read_Options;

   --  The summary of the run Id, or null when there is none to read.
   function Summary_Of (Env : Environment; Id : String) return JSON.Value is
      Held : constant Registry_Store.Maybe_Content :=
        Env.Registry.Read_Summary (Id);
   begin
      if Held.Found then
         declare
            Parsed : constant JSON.Parse_Result :=
              JSON.Parse (To_String (Held.Value));
         begin
            if Parsed.Ok
              and then JSON.Kind_Of (Parsed.Item) = JSON.JSON_Object
            then
               return Parsed.Item;
            end if;
         end;
      end if;
      return JSON.Null_Value;
   end Summary_Of;

   --  Adds to Runs the children, at any depth, of the runs in it. First says
   --  whether this is the first time, so that they began before this program.
   procedure Add_Children
     (Env   : Environment;
      After : Sequences.Map;
      First : Boolean;
      Known : in out Parents.Map;
      Runs  : in out Run_Vectors.Vector)
   is
      function Is_Watched (Id : String) return Boolean is
        (for some Item of Runs => To_String (Item.Id) = Id);

      Added : Boolean := True;
   begin
      for Id of Env.Registry.Ids loop
         if not Known.Contains (To_String (Id)) then
            declare
               Summary : constant JSON.Value :=
                 Summary_Of (Env, To_String (Id));
            begin
               --  One that is only just being made is read again next time.
               if JSON.Kind_Of (Summary) = JSON.JSON_Object then
                  Known.Insert
                    (To_String (Id),
                     Json_Lines.Text_Member
                       (Json_Lines.Object_Member (Summary, "parent"),
                        "execution"));
               end if;
            end;
         end if;
      end loop;
      while Added loop
         Added := False;
         for Place in Known.Iterate loop
            declare
               Id     : constant String := Parents.Key (Place);
               Parent : constant String := Parents.Element (Place);
            begin
               if Parent /= "" and then Is_Watched (Parent)
                 and then not Is_Watched (Id)
               then
                  Runs.Append
                    (Watched_Run'
                       (Id        => To_Unbounded_String (Id),
                        Given     => False,
                        After     =>
                          (if After.Contains (Id) then After (Id) else 0),
                        Skip_Past => First and then not After.Contains (Id),
                        others    => <>));
                  Added := True;
               end if;
            end;
         end loop;
      end loop;
   end Add_Children;

   --  What there is to report about Item now, Nothing when there is nothing
   --  to report. Steps, Quotas and Pauses say whether a finished step, a wait
   --  for a quota and a pause that is over are. Item.After moves past what was
   --  seen.
   procedure Look
     (Env    : Environment;
      Work   : String;
      Steps  : Boolean;
      Quotas : Boolean;
      Pauses : Boolean;
      Item   : in out Watched_Run;
      Seen   : out News.News)
   is
      Id       : constant String := To_String (Item.Id);

      --  The order matters, as News.Next says: what the run writes last is
      --  read last.
      Answered : constant Boolean := Env.Registry.Read_Reply (Id).Found;
      First    : constant JSON.Value := Summary_Of (Env, Id);
   begin
      Seen := (others => <>);
      if JSON.Kind_Of (First) /= JSON.JSON_Object then
         Item.Missed := Item.Missed + 1;
         return;
      end if;
      Item.Missed := 0;
      declare
         Alive   : constant Boolean := Clients.Is_There (Env, Work, Id, First);
         Summary : constant JSON.Value := Summary_Of (Env, Id);
         Events  : constant Registry_Store.Maybe_Content :=
           Env.Registry.Read_Events (Id);
         Name    : constant Registry_Store.Maybe_Content :=
           Env.Registry.Read_Name (Id);
      begin
         loop
            Seen :=
              News.Next
                (Summary,
                 (if Events.Found then To_String (Events.Value) else ""),
                 Answered => Answered,
                 Alive    => Alive,
                 After    => Item.After,
                 Name     =>
                   (if Name.Found then To_String (Name.Value) else ""));
            Item.After := Natural'Max (Item.After, Seen.Sequence);
            exit when (case Seen.Kind is
                          when News.Step_Finished => Steps,
                          when News.Quota         => Quotas,
                          when News.Resumed       => Pauses,
                          when others             => True);
         end loop;
      end;
      if Seen.Kind in News.Completed | News.Failed | News.Interrupted then
         Item.Over := True;
         if not Item.Given then
            --  Its parent goes on from there, and reports what came of it.
            Seen := (others => <>);
         end if;
      end if;
   end Look;

   --  The name of Kind as `--format json` gives it.
   function Name_Of (Kind : News.News_Kind) return String is
     (case Kind is
         when News.Nothing       => "timeout",
         when News.Question      => "question",
         when News.Edge          => "edge",
         when News.Command       => "command",
         when News.Steps         => "steps",
         when News.Paused        => "paused",
         when News.Quota         => "quota",
         when News.Step_Finished => "step_finished",
         when News.Resumed       => "resumed",
         when News.Completed     => "completed",
         when News.Failed        => "failed",
         when News.Interrupted   => "interrupted");

   --  Prints Seen, with Nothing for a time that passed first, and the last
   --  event seen of each of Runs. With Follow, the text has the commands that
   --  go on from what it says in place of those numbers.
   procedure Report
     (Env     : Environment;
      Seen    : News.News;
      Runs    : Run_Vectors.Vector;
      As_JSON : Boolean;
      Follow  : Boolean := False)
   is
      function Member (Key : String; Item : JSON.Value) return JSON.Member is
        (Key => To_Unbounded_String (Key), Item => Item);

      function Text (Item : Unbounded_String) return JSON.Value is
        (JSON.Make_String (To_String (Item)));

      function After_Of (Item : Watched_Run) return String is
        (To_String (Item.Id) & ":" & Image (Item.After));

      procedure Print_JSON is
         use type JSON.Member_Array;
         After : JSON.Value_Array (1 .. Natural (Runs.Length));
         Head  : constant JSON.Member_Array :=
           [Member ("format", JSON.Make_String ("synapse-pipeline-wait/v1")),
            Member ("kind", JSON.Make_String (Name_Of (Seen.Kind)))];
      begin
         for I in After'Range loop
            After (I) := JSON.Make_String (After_Of (Runs (I)));
         end loop;
         declare
            Last : constant JSON.Member_Array :=
              [1 => Member ("after", JSON.Make_Array (After))];
         begin
            Say
              (Env,
               JSON.To_String
                 (JSON.Make_Object
                    (if Seen.Kind = News.Nothing then Head & Last
                     else Head
                          & JSON.Member_Array'
                              [Member ("execution_id", Text (Seen.Id)),
                               Member
                                 ("name",
                                  (if Length (Seen.Name) = 0
                                   then JSON.Null_Value
                                   else Text (Seen.Name))),
                               Member ("step", Text (Seen.Step)),
                               Member ("text", Text (Seen.Text)),
                               Member
                                 ("sequence",
                                  JSON.Make_Integer
                                    (Long_Long_Integer (Seen.Sequence)))]
                          & Last))
               & LF);
         end;
      end Print_JSON;

      procedure Print_Text is
         Result : Unbounded_String;

         --  A line of Label and Value, left out when Value is empty.
         procedure Line (Label, Value : String) is
         begin
            if Value /= "" then
               Append (Result, Label & Value & LF);
            end if;
         end Line;
      begin
         Line ("execution  ", To_String (Seen.Id));
         Line ("name       ", To_String (Seen.Name));
         Line
           ("status     ",
            (case Seen.Kind is
                when News.Step_Finished => "step finished",
                when News.Quota         =>
                  Clients.Quota_Status (Env, To_String (Seen.Text)),
                when others             => Name_Of (Seen.Kind)));
         Line ("step       ", To_String (Seen.Step));
         if Seen.Kind = News.Quota then
            Line ("", Clients.Try_At_Once (To_String (Seen.Id)));
         else
            Line
              ("",
               Progress.Printable
                 (To_String (Seen.Text), Keep_Lines => True));
         end if;
         if Follow then
            case Seen.Kind is
               when News.Question | News.Edge | News.Command | News.Steps =>
                  --  'answer' and 'attach' refuse a run that asks in its own
                  --  terminal.
                  Append
                    (Result,
                     (if Seen.In_Terminal
                      then "answer it in the run's own terminal" & LF
                      else Progress.How_To_Answer
                             (To_String (Seen.Id),
                              (case Seen.Kind is
                                  when News.Edge    => Waits.Edge,
                                  when News.Command => Waits.Command,
                                  when News.Steps   => Waits.Steps,
                                  when others       => Waits.Question))));
               when News.Paused =>
                  Append
                    (Result,
                     "go on with: synapse-pipeline resume "
                     & To_String (Seen.Id) & LF);
               when others =>
                  null;
            end case;
         else
            Append (Result, "after:");
            for Item of Runs loop
               Append (Result, " " & After_Of (Item));
            end loop;
         end if;
         Say (Env, To_String (Result) & LF);
      end Print_Text;
   begin
      if As_JSON then
         Print_JSON;
      else
         Print_Text;
      end if;
   end Report;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Began : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      Given : Options;
      Work  : Unbounded_String;
      Ok    : Boolean;
      Runs  : Run_Vectors.Vector;
      Known : Parents.Map;

      --  Whether the records have not been read yet, and whether one of the
      --  runs that were named failed or was interrupted.
      First  : Boolean := True;
      Broken : Boolean := False;

      --  Whether every run named on the command line is recorded; the ones
      --  that are not have been named on standard error.
      function All_Recorded return Boolean is
         Recorded : constant Lists.Vector := Env.Registry.Ids;
         Result   : Boolean := True;

         procedure Check (Id : String) is
         begin
            if not Recorded.Contains (To_Unbounded_String (Id)) then
               Complain (Env, "error: no execution " & Id & LF);
               Result := False;
            end if;
         end Check;
      begin
         for Id of Given.Ids loop
            Check (To_String (Id));
         end loop;
         for Place in Given.After.Iterate loop
            if not Given.Ids.Contains
                     (To_Unbounded_String (Sequences.Key (Place)))
            then
               Check (Sequences.Key (Place));
            end if;
         end loop;
         return Result;
      end All_Recorded;
   begin
      Read_Options (Env, Args, Given, Ok);
      if not Ok then
         return Usage_Error (Env, Usage);
      end if;
      Clients.Work_Directory (Env, Work, Ok);
      if not Ok then
         return 1;
      end if;
      Env.Registry.Open (To_String (Work));
      if not All_Recorded then
         return 1;
      end if;
      for Id of Given.Ids loop
         Runs.Append
           (Watched_Run'
              (Id        => Id,
               After     =>
                 (if Given.After.Contains (To_String (Id))
                  then Given.After (To_String (Id)) else 0),
               Skip_Past => not Given.After.Contains (To_String (Id)),
               others    => <>));
      end loop;
      loop
         Add_Children (Env, Given.After, First, Known, Runs);
         First := False;
         for Item of Runs loop
            while not Item.Over loop
               declare
                  Passed : constant Boolean :=
                    Given.Follow and then not Item.Skip_Past;
                  Seen   : News.News;
               begin
                  Look
                    (Env, To_String (Work),
                     Steps  => Given.Steps or else Passed,
                     Quotas => Given.Steps or else Given.Follow,
                     Pauses => Passed,
                     Item   => Item,
                     Seen   => Seen);
                  if Item.Missed = 0 then
                     Item.Skip_Past := False;
                  end if;
                  exit when Seen.Kind = News.Nothing;
                  Report (Env, Seen, Runs, Given.As_JSON, Given.Follow);
                  Broken := Broken
                    or else Seen.Kind in News.Failed | News.Interrupted;
                  if not Given.Follow then
                     return (if Broken then 1 else 0);
                  elsif Seen.Kind in News.Question | News.Edge | News.Command
                                     | News.Steps | News.Paused | News.Failed
                                     | News.Interrupted
                    and then Env.Terminal.Output_Is_Terminal
                  then
                     Say (Env, Bell);
                  end if;
               end;
            end loop;
            if Item.Given and then Item.Missed > 1 then
               --  A run that has just started may have none yet, but not a
               --  second later.
               Complain
                 (Env,
                  "error: the record of " & To_String (Item.Id)
                  & " cannot be read" & LF);
               return 1;
            end if;
         end loop;
         if (for all Item of Runs => Item.Over or else not Item.Given) then
            return (if Broken then 1 else 0);
         end if;
         declare
            Left : constant Duration :=
              (if Given.Has_Limit
               then Given.Limit - (Ada.Calendar.Clock - Began) else Poll);
         begin
            if Left <= 0.0 then
               Report (Env, (others => <>), Runs, Given.As_JSON);
               return Timed_Out;
            end if;
            delay Duration'Min (Poll, Left);
         end;
      end loop;
   end Run;

end Synapse.Pipeline.Commands.Wait;
