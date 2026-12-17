with Ada.Calendar;
with Ada.Strings.Fixed;

with Synapse.Pipeline.Configs;
with Synapse.Pipeline.Continuations;
with Synapse.Pipeline.Durations;
with Synapse.Pipeline.Process_Ids;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Timestamps;

package body Synapse.Pipeline.Commands.Clients is

   use Ada.Strings.Unbounded;
   use type Synapse.Core.JSON.Kind;
   use type Registry_Store.Holder;

   package JSON renames Synapse.Core.JSON;

   LF : constant Character := Character'Val (10);

   procedure Work_Directory
     (Env       : Environment;
      Directory : out Unbounded_String;
      Found     : out Boolean)
   is
      Settled : constant Configs.Config_Results.Result :=
        Configs.Resolve (Env.Vars.all, Env.Files.Current_Directory);
   begin
      Directory := Null_Unbounded_String;
      Found := False;
      if not Configs.Config_Results.Is_Success (Settled) then
         Complain
           (Env,
            "error: " & To_String (Configs.Config_Results.Error (Settled))
            & LF);
         return;
      end if;
      declare
         Settings : constant Configs.Config :=
           Configs.Config_Results.Value (Settled);
      begin
         if Length (Settings.Records_Root) = 0 then
            Complain
              (Env,
               "error: there is no work directory; set "
               & Configs.Work_Dir_Key & LF);
            return;
         end if;
         Directory := Settings.Records_Root;
         Found := True;
      end;
   end Work_Directory;

   --  The member Key of Item, or null when it has none.
   function Of_Item (Item : JSON.Value; Key : String) return JSON.Value is
     (if JSON.Kind_Of (Item) = JSON.JSON_Object
        and then JSON.Has_Member (Item, Key)
      then JSON.Member_Value (Item, Key) else JSON.Null_Value);

   --  The string member Key of Within, or "" when it has none.
   function Text_Of (Within : JSON.Value; Key : String) return String is
     (if JSON.Kind_Of (Of_Item (Within, Key)) = JSON.JSON_String
      then JSON.As_String (Of_Item (Within, Key)) else "");

   --  The process id a run's summary records, or 0 when it has none.
   function Recorded_Pid (Summary : JSON.Value) return Natural is
      Pid : constant JSON.Value := Of_Item (Summary, "pid");
   begin
      return
        (if JSON.Kind_Of (Pid) = JSON.JSON_Integer
           and then JSON.As_Integer (Pid)
                      in 1 .. Long_Long_Integer (Positive'Last)
         then Natural (JSON.As_Integer (Pid)) else 0);
   end Recorded_Pid;

   --  Whether a brief or a summary says that the run holds between two steps.
   function Is_Paused (Item : JSON.Value) return Boolean is
     (Text_Of (Of_Item (Item, "attention"), "state") = "paused");

   --  Whether a brief or a summary says that the run waits for a quota.
   function Is_In_Quota_Wait (Item : JSON.Value) return Boolean is
     (Text_Of (Of_Item (Item, "attention"), "state") = "quota");

   --  Whether a brief says that the run waits for a person.
   function Is_Waiting (Item : JSON.Value) return Boolean is
     (Text_Of (Of_Item (Item, "attention"), "state") = "waiting");

   --  Whether the record of Id, which is open, asks the run to hold.
   function Is_Asked_To_Pause (Env : Environment; Id : String) return Boolean
   is
      Request : constant Waits.Pause_Options.Option :=
        Waits.Pause_Asked (Env.Registry.all, Id);
   begin
      return Request.Found and then Request.Value.Paused;
   end Is_Asked_To_Pause;

   function Is_Recorded (Env : Environment; Id : String) return Boolean is
     (for some Known of Env.Registry.Ids => To_String (Known) = Id);

   procedure Recorded_Brief
     (Env   : Environment;
      Work  : String;
      Id    : String;
      Found : out Boolean;
      Brief : out JSON.Value)
   is
      function Member (Key : String; Item : JSON.Value) return JSON.Member is
        (Key => To_Unbounded_String (Key), Item => Item);

      function Text_Or_Empty (Item : JSON.Value) return JSON.Value is
        (if JSON.Kind_Of (Item) = JSON.JSON_String then Item
         else JSON.Make_String (""));

      Held : Registry_Store.Maybe_Content;
   begin
      Brief := JSON.Null_Value;
      Env.Registry.Open (Work);
      Found := Is_Recorded (Env, Id);
      if not Found then
         return;
      end if;
      Held := Env.Registry.Read_Summary (Id);
      declare
         Parsed : constant JSON.Parse_Result :=
           (if Held.Found then JSON.Parse (To_String (Held.Value))
            else (Ok => False, others => <>));
      begin
         if not Parsed.Ok
           or else JSON.Kind_Of (Parsed.Item) /= JSON.JSON_Object
         then
            Brief :=
              JSON.Make_Object
                ([Member ("execution_id", JSON.Make_String (Id)),
                  Member ("pipeline", JSON.Make_String ("")),
                  Member ("status", JSON.Make_String ("incomplete")),
                  Member ("current_step", JSON.Make_String (""))]);
            return;
         end if;
         declare
            Summary : constant JSON.Value := Parsed.Item;
            State   : constant JSON.Value := Of_Item (Summary, "state");
            Status  : constant String :=
              (if JSON.Kind_Of (Of_Item (Summary, "status")) =
                  JSON.JSON_String
               then JSON.As_String (Of_Item (Summary, "status"))
               else "incomplete");

            --  A run that is paused, about to be or waits for a quota, and
            --  whose program is still there, is going on, although nothing
            --  answered for it.
            Pausing : constant Boolean :=
              Status = "running"
              and then (Is_Paused (Summary)
                        or else Is_In_Quota_Wait (Summary)
                        or else Is_Asked_To_Pause (Env, Id))
              and then Is_There (Env, Work, Id, Summary);

            use type JSON.Member_Array;
            Base : constant JSON.Member_Array :=
              [Member ("execution_id", JSON.Make_String (Id)),
               Member
                 ("pipeline",
                  Text_Or_Empty (Of_Item (Summary, "pipeline"))),
               Member
                 ("status",
                  JSON.Make_String
                    (if Status = "running" and then not Pausing
                     then "interrupted" else Status)),
               Member
                 ("current_step",
                  Text_Or_Empty (Of_Item (Summary, "current_step"))),
               Member ("steps_run", Of_Item (State, "steps_run")),
               Member ("failure", Of_Item (State, "failure")),
               Member ("parent", Of_Item (Summary, "parent"))];

            --  The time under Key, or nothing when the record has none.
            function Time_Member (Key : String) return JSON.Member_Array is
              (if Text_Of (Summary, Key) = ""
               then JSON.Member_Array'(1 .. 0 => <>)
               else [Member (Key, Of_Item (Summary, Key))]);

            Known : constant JSON.Member_Array :=
              Base & Time_Member ("started")
              & (if Status = "running"
                 then JSON.Member_Array'(1 .. 0 => <>)
                 else Time_Member ("ended"));
         begin
            Brief :=
              JSON.Make_Object
                (if Pausing and then JSON.Has_Member (Summary, "attention")
                 then Known
                      & JSON.Member_Array'
                          [Member
                             ("attention", Of_Item (Summary, "attention"))]
                 elsif Can_Continue (Env, Work, Id, Summary)
                 then Known
                      & JSON.Member_Array'
                          [Member ("can_continue", JSON.Make_Boolean (True))]
                 else Known);
         end;
      end;
   end Recorded_Brief;

   function Shown_Status
     (Env : Environment; Id : String; Brief : JSON.Value) return String
   is
      Status : constant String := Text_Of (Brief, "status");
   begin
      if Status /= "running" then
         return Status;
      elsif Is_Paused (Brief) then
         return "paused";
      elsif Is_Waiting (Brief) then
         return "waiting";
      elsif Is_In_Quota_Wait (Brief) then
         return Quota_Status
           (Env, Text_Of (Of_Item (Brief, "attention"), "until"));
      elsif Is_Asked_To_Pause (Env, Id) then
         return "pausing after " & Text_Of (Brief, "current_step");
      else
         return Status;
      end if;
   end Shown_Status;

   function Quota_Status
     (Env : Environment; Until_Time : String) return String
   is
      --  Both start with `yyyy-mm-ddThh:mm` and are this machine's time.
      Ends   : constant String (1 .. Until_Time'Length) := Until_Time;
      Now    : constant String := Env.Clock.Timestamp;
      Status : constant String := "waiting for the quota";
   begin
      if not Timestamps.Time_Of (Ends).Found then
         return Status;
      end if;
      return
        Status & " until "
        & (if Ada.Strings.Fixed.Head (Now, 10) = Ends (1 .. 10) then ""
           else Ends (1 .. 10) & " ")
        & Ends (12 .. 16);
   end Quota_Status;

   function Run_Time (Env : Environment; Brief : JSON.Value) return String is
      use type Ada.Calendar.Time;

      Started : constant Timestamps.Time_Options.Option :=
        Timestamps.Time_Of (Text_Of (Brief, "started"));
      Until_Time : constant Timestamps.Time_Options.Option :=
        Timestamps.Time_Of
          (if Text_Of (Brief, "status") = "running"
           then Env.Clock.Timestamp else Text_Of (Brief, "ended"));
   begin
      return
        (if Started.Found and then Until_Time.Found
         then Timestamps.Length_Of (Until_Time.Value - Started.Value)
         else "");
   end Run_Time;

   procedure Read_Answer
     (Text    : String;
      Ok      : out Boolean;
      Result  : out JSON.Value;
      Message : out Unbounded_String)
   is
      Parsed : constant JSON.Parse_Result := JSON.Parse (Text);
   begin
      Ok := False;
      Result := JSON.Null_Value;
      if not Parsed.Ok
        or else JSON.Kind_Of (Parsed.Item) /= JSON.JSON_Object
        or else not JSON.Has_Member (Parsed.Item, "ok")
        or else JSON.Kind_Of (JSON.Member_Value (Parsed.Item, "ok")) /=
                JSON.JSON_Boolean
      then
         Message :=
           To_Unbounded_String ("what answered is not a pipeline run");
      elsif JSON.As_Boolean (JSON.Member_Value (Parsed.Item, "ok"))
        and then JSON.Has_Member (Parsed.Item, "result")
      then
         Ok := True;
         Result := JSON.Member_Value (Parsed.Item, "result");
      elsif JSON.Has_Member (Parsed.Item, "error")
        and then JSON.Kind_Of (JSON.Member_Value (Parsed.Item, "error")) =
                 JSON.JSON_String
      then
         Message :=
           To_Unbounded_String
             (JSON.As_String (JSON.Member_Value (Parsed.Item, "error")));
      else
         Message := To_Unbounded_String ("the answer is not ok");
      end if;
   end Read_Answer;

   procedure Read_By
     (Env  : Environment;
      Name : String;
      By   : out Synapse.Core.Optional_Text.Option;
      Ok   : out Boolean) is
   begin
      By := Synapse.Core.Optional_Text.None;
      Ok := Registry_Store.Is_Run_Name (Name);
      if Ok then
         By := Synapse.Core.Optional_Text.Of_Value
           (To_Unbounded_String (Name));
      else
         Complain
           (Env,
            "error: the name after --by must be one line of 1 to 120 "
            & "characters, not only spaces" & LF);
      end if;
   end Read_By;

   procedure Read_Limit
     (Env    : Environment;
      Option : String;
      Text   : String;
      Limit  : out Duration;
      Ok     : out Boolean)
   is
      Seconds : constant Durations.Timeout_Seconds := Durations.Seconds (Text);

      --  Whether Text is a duration of nothing, such as `0s`, which
      --  Durations.Seconds does not tell from something that is not one.
      function Is_No_Time return Boolean is
        (Text'Length >= 2
         and then Text (Text'Last) in 's' | 'm' | 'h'
         and then (for all C of Text (Text'First .. Text'Last - 1) =>
                     C = '0'));
   begin
      Limit := Duration (Seconds);
      Ok := Seconds > 0 or else Is_No_Time;
      if not Ok then
         Complain
           (Env,
            "error: " & Option & " must be a duration such as 90s, 30m "
            & "or 2h, at most 30 days" & LF);
      end if;
   end Read_Limit;

   function Is_There
     (Env      : Environment;
      Work, Id : String;
      Summary  : JSON.Value) return Boolean
   is
      Pid      : constant Natural := Recorded_Pid (Summary);
      Answered : Boolean;
      Answer   : Unbounded_String;
   begin
      case Env.Registry.Is_Held (Id) is
         when Registry_Store.Yes     => return True;
         when Registry_Store.No      => return False;
         when Registry_Store.Unknown => null;
      end case;
      if Pid > 0 then
         return Process_Ids.Is_Alive (Pid);
      end if;
      Env.Inspector.Ask
        (Env.Inspector.Endpoint_For (Work, Id), "{""command"":""info""}",
         Answered, Answer);
      return Answered;
   end Is_There;

   function Can_Continue
     (Env      : Environment;
      Work, Id : String;
      Summary  : JSON.Value) return Boolean
   is
      Status : constant String := Text_Of (Summary, "status");
   begin
      --  A run that is over can have a process id that now belongs to another
      --  program, so only its lock says that it is held. What its events and
      --  its wait hold never keeps a run from going on, so they are not read.
      return
        Status in "failed" | "running"
        and then Continuations.Continuation_Results.Is_Success
                   (Continuations.Read
                      (Summary,
                       Events  => "",
                       Waiting => Synapse.Core.Optional_Text.None,
                       Held    =>
                         (if Status = "running"
                          then Is_There (Env, Work, Id, Summary)
                          else Env.Registry.Is_Held (Id)
                                 = Registry_Store.Yes)));
   end Can_Continue;

   procedure Find_Going_Run
     (Env   : Environment;
      Args  : Lists.Vector;
      Usage : String;
      Item  : out Going_Run;
      Code  : out Exit_Code)
   is
      Work : Unbounded_String;
      Ok   : Boolean;
   begin
      Item := (others => <>);
      if Natural (Args.Length) not in 1 | 3
        or else (Natural (Args.Length) = 3
                 and then To_String (Args (Args.First_Index + 1)) /= "--by")
      then
         Code := Usage_Error (Env, Usage);
         return;
      end if;
      Item.Id := Args.First_Element;
      if Natural (Args.Length) = 3 then
         Read_By (Env, To_String (Args.Last_Element), Item.By, Ok);
         if not Ok then
            Code := Usage_Error (Env, Usage);
            return;
         end if;
      end if;
      Code := 1;
      Work_Directory (Env, Work, Ok);
      if not Ok then
         return;
      end if;
      Env.Registry.Open (To_String (Work));
      declare
         Id : constant String := To_String (Item.Id);
      begin
         if not Is_Recorded (Env, Id) then
            Complain (Env, "error: no execution " & Id & LF);
            return;
         end if;
         declare
            Held    : constant Registry_Store.Maybe_Content :=
              Env.Registry.Read_Summary (Id);
            Parsed  : constant JSON.Parse_Result :=
              (if Held.Found then JSON.Parse (To_String (Held.Value))
               else (Ok => False, others => <>));
            Summary : constant JSON.Value :=
              (if Parsed.Ok then Parsed.Item else JSON.Null_Value);
         begin
            if Text_Of (Summary, "status") /= "running"
              or else not Is_There (Env, To_String (Work), Id, Summary)
            then
               Complain (Env, "error: " & Id & " is not running" & LF);
               return;
            end if;
            Item.Step := To_Unbounded_String
              (Text_Of (Summary, "current_step"));
            Item.Holds := Is_Paused (Summary);
            Item.Waits_For_Quota := Is_In_Quota_Wait (Summary);
         end;
         Item.Request := Waits.Pause_Asked (Env.Registry.all, Id);
         Code := 0;
      end;
   end Find_Going_Run;

   function Ask_To_Pause
     (Env : Environment; Item : Going_Run; Paused : Boolean) return Boolean
   is
     (Env.Registry.Replace_Pause
        (To_String (Item.Id),
         JSON.To_String
           (Waits.To_JSON
              (Waits.Pause_Request'
                 (Paused => Paused,
                  By     => Item.By,
                  Since  => To_Unbounded_String (Env.Clock.Timestamp))))));

end Synapse.Pipeline.Commands.Clients;
