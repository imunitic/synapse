with Synapse.Pipeline.Harnesses;

package body Synapse.Pipeline.Recorders is

   use Ada.Strings.Unbounded;
   use type Prompts.Answer_Mode;

   package JSON renames Synapse.Core.JSON;

   function Member (Key : String; Item : JSON.Value) return JSON.Member is
     (Key => To_Unbounded_String (Key), Item => Item);

   --  The "selection" member: the harness, with the model and the effort that
   --  were chosen.
   function Selection_JSON (Item : Selections.Selection) return JSON.Value is
      use type JSON.Member_Array;
      Harness : constant JSON.Member_Array :=
        [Member
           ("harness", JSON.Make_String (Harnesses.Name_Of (Item.Harness)))];
      Model   : constant JSON.Member_Array :=
        (if Item.Model.Found
         then
           [Member
              ("model", JSON.Make_String (To_String (Item.Model.Value)))]
         else JSON.Member_Array'(1 .. 0 => <>));
      Effort  : constant JSON.Member_Array :=
        (if Item.Effort.Found
         then
           [Member
              ("effort", JSON.Make_String (To_String (Item.Effort.Value)))]
         else JSON.Member_Array'(1 .. 0 => <>));
   begin
      return JSON.Make_Object (Harness & Model & Effort);
   end Selection_JSON;

   function Summary
     (Id, Started, Ended : String;
      Item               : States.State;
      Attention          : Inspection.Attention := (others => <>);
      Directory          : String := "";
      Interactive        : Boolean := False;
      Selection          : Selections.Selection := Selections.No_Selection;
      Parent             : Inspection.Parent_Link := (others => <>);
      Pid                : Natural := 0;
      Asked              : Open_Question := (Present => False);
      Command            : Inspection.Running_Command := (others => <>))
      return JSON.Value
   is
      use type Inspection.Attention_State;
      use type JSON.Member_Array;
      Head    : constant JSON.Member_Array :=
        [Member ("format", JSON.Make_String (Format)),
         Member ("id", JSON.Make_String (Id)),
         Member ("pipeline", JSON.Make_String (To_String (Item.Pipeline)))];
      Where   : constant JSON.Member_Array :=
        (if Directory = ""
         then JSON.Member_Array'(1 .. 0 => <>)
         else [Member ("directory", JSON.Make_String (Directory))]);
      Chosen  : constant JSON.Member_Array :=
        (if not Selection.Chosen
         then JSON.Member_Array'(1 .. 0 => <>)
         else [Member ("selection", Selection_JSON (Selection))]);
      Tail    : constant JSON.Member_Array :=
        [Member ("started", JSON.Make_String (Started)),
         Member
           ("ended",
            (if Ended = "" then JSON.Null_Value
             else JSON.Make_String (Ended))),
         Member
           ("status", JSON.Make_String (States.Reported_Status (Item))),
         Member
           ("current_step",
            (if States.Is_Terminal (Item) then JSON.Null_Value
             else JSON.Make_String (To_String (Item.Current_Step)))),
         Member ("state", States.To_JSON (Item)),
         Member ("interactive", JSON.Make_Boolean (Interactive))];
      Process : constant JSON.Member_Array :=
        (if Pid = 0
         then JSON.Member_Array'(1 .. 0 => <>)
         else [Member ("pid", JSON.Make_Integer (Long_Long_Integer (Pid)))]);
      Started_By : constant JSON.Member_Array :=
        (if not Inspection.Has_Parent (Parent)
         then JSON.Member_Array'(1 .. 0 => <>)
         else [Member ("parent", Inspection.Parent_JSON (Parent))]);
      Attending : constant JSON.Member_Array :=
        (if Attention.State = Inspection.Absent
         then JSON.Member_Array'(1 .. 0 => <>)
         else [Member ("attention", Inspection.Attention_JSON (Attention))]);
      Open : constant JSON.Member_Array :=
        (if not Asked.Present
         then JSON.Member_Array'(1 .. 0 => <>)
         else
           [Member
              ("asked",
               JSON.Make_Object
                 ([Member ("state", States.To_JSON (Asked.State)),
                   Member ("before", States.To_JSON (Asked.Before))]))]);
      Running : constant JSON.Member_Array :=
        (if not Inspection.Is_Running (Command)
         then JSON.Member_Array'(1 .. 0 => <>)
         else [Member ("command", Inspection.Command_JSON (Command))]);
      Members : constant JSON.Member_Array :=
        Head & Where & Chosen & Tail & Process & Started_By & Attending
        & Open & Running;
   begin
      return JSON.Make_Object (Members);
   end Summary;

   --  Writes the summary of the run in state Item.
   procedure Write_Summary
     (R : in out Recorder; Item : States.State)
   is
      Written : constant Boolean :=
        R.Store.Replace_Summary
          (To_String (R.Id),
           JSON.To_String
             (Summary
                (To_String (R.Id), To_String (R.Started),
                 To_String (R.Context.Current.Ended), Item,
                 R.Context.Current.Attention, To_String (R.Directory),
                 R.Answering = Prompts.In_Terminal, R.Selection, R.Parent,
                 R.Pid, R.Asked, R.Context.Current.Command)));
      pragma Unreferenced (Written);
   begin
      null;
   end Write_Summary;

   --  Begins the context and writes the summary and the description: what
   --  Start and Continue have in common. R.Started and R.Asked are set
   --  before. Since is when the attention of a run a person can answer began.
   procedure Begin_Record
     (R           : in out Recorder;
      Id          : String;
      Registered  : Boolean;
      Description : JSON.Value;
      Initial     : States.State;
      First_Event : Positive;
      Since       : String;
      Directory   : String;
      Answering   : Prompts.Answer_Mode;
      Selection   : Selections.Selection;
      Parent      : Inspection.Parent_Link;
      Pid         : Natural)
   is
   begin
      R.Answering := Answering;
      R.Parent := Parent;
      R.Pid := Pid;
      R.Selection := Selection;
      R.Id := To_Unbounded_String (Id);
      R.Directory := To_Unbounded_String (Directory);
      R.Registered := Registered;
      R.Context.Start
        (Id, Description, Initial, Parent, First_Event,
         To_String (R.Started));
      if Answering /= Prompts.Nobody then
         R.Context.Set_Attention
           ((State  => Inspection.Running,
             Since  => To_Unbounded_String (Since),
             others => <>));
      end if;
      if R.Registered then
         Write_Summary (R, Initial);
         declare
            Written : constant Boolean :=
              R.Store.Write_Description (Id, JSON.To_String (Description));
            pragma Unreferenced (Written);
         begin
            null;
         end;
      end if;
   end Begin_Record;

   procedure Start
     (R           : in out Recorder;
      Id          : String;
      Registered  : Boolean;
      Description : JSON.Value;
      Initial     : States.State;
      Directory   : String := "";
      Answering   : Prompts.Answer_Mode := Prompts.Nobody;
      Selection   : Selections.Selection := Selections.No_Selection;
      Parent      : Inspection.Parent_Link := (others => <>);
      Pid         : Natural := 0)
   is
   begin
      R.Started := To_Unbounded_String (R.Clock.Timestamp);
      R.Asked := (Present => False);
      Begin_Record
        (R, Id, Registered, Description, Initial,
         First_Event => 1,
         Since       => To_String (R.Started),
         Directory   => Directory,
         Answering   => Answering,
         Selection   => Selection,
         Parent      => Parent,
         Pid         => Pid);
   end Start;

   --  Ends a last line of the recorded events that a program which was
   --  stopped has cut, so that the next event has a line of its own.
   procedure End_Cut_Line (R : in out Recorder) is
      Held : constant Registry_Store.Maybe_Content :=
        R.Store.Read_Events (To_String (R.Id));
   begin
      if Held.Found
        and then Length (Held.Value) > 0
        and then Element (Held.Value, Length (Held.Value))
                 /= Character'Val (10)
      then
         declare
            Written : constant Boolean :=
              R.Store.Append_Event (To_String (R.Id), "");
            pragma Unreferenced (Written);
         begin
            null;
         end;
      end if;
   end End_Cut_Line;

   procedure Continue
     (R           : in out Recorder;
      Id          : String;
      Description : JSON.Value;
      Run         : States.State;
      Started     : String;
      Last_Event  : Natural;
      Failure     : Synapse.Core.Optional_Text.Option;
      Asked       : Open_Question := (Present => False);
      Directory   : String := "";
      Answering   : Prompts.Answer_Mode := Prompts.Nobody;
      Selection   : Selections.Selection := Selections.No_Selection;
      Parent      : Inspection.Parent_Link := (others => <>);
      Pid         : Natural := 0)
   is
   begin
      R.Started := To_Unbounded_String (Started);
      R.Asked := Asked;
      Begin_Record
        (R, Id,
         Registered  => True,
         Description => Description,
         Initial     => Run,
         First_Event => Last_Event + 1,
         Since       => R.Clock.Timestamp,
         Directory   => Directory,
         Answering   => Answering,
         Selection   => Selection,
         Parent      => Parent,
         Pid         => Pid);
      End_Cut_Line (R);
      R.Record_Event
        ("run.continued", To_String (Run.Current_Step),
         JSON.Make_Object
           ([Member
               ("after",
                JSON.Make_String
                  (if Failure.Found then "failed" else "interrupted")),
             Member
               ("failure",
                (if Failure.Found
                 then JSON.Make_String (To_String (Failure.Value))
                 else JSON.Null_Value))]));
   end Continue;

   procedure Record_Definition (R : in out Recorder; Path, Content : String) is
   begin
      if R.Registered then
         declare
            Written : constant Boolean :=
              R.Store.Write_Definition (To_String (R.Id), Path, Content);
            pragma Unreferenced (Written);
         begin
            null;
         end;
      end if;
   end Record_Definition;

   procedure Record_Patch (R : in out Recorder; Name, Content : String) is
   begin
      if R.Registered then
         declare
            Written : constant Boolean :=
              R.Store.Write_Patch (To_String (R.Id), Name, Content);
            pragma Unreferenced (Written);
         begin
            null;
         end;
      end if;
   end Record_Patch;

   procedure Record_Output (R : in out Recorder; Name, Content : String) is
   begin
      if R.Registered then
         declare
            Written : constant Boolean :=
              R.Store.Write_Output (To_String (R.Id), Name, Content);
            pragma Unreferenced (Written);
         begin
            null;
         end;
      end if;
   end Record_Output;

   procedure Publish
     (R     : in out Recorder;
      Item  : States.State;
      Asked : Open_Question := (Present => False)) is
   begin
      R.Asked := Asked;
      R.Context.Publish
        (Item,
         Ended =>
           (if States.Is_Terminal (Item) then R.Clock.Timestamp else ""));
      if R.Registered then
         Write_Summary (R, Item);
      end if;
   end Publish;

   procedure Attend
     (R          : in out Recorder;
      Step       : String;
      State      : Inspection.Attention_State;
      Reason     : String := "";
      In_Session : Boolean := True;
      Kind       : Inspection.Wait_Kind := Inspection.None)
   is
      use type Inspection.Attention_State;
      use type Inspection.Wait_Kind;
      use type JSON.Member_Array;
      Before : constant Inspection.Attention_State :=
        R.Context.Current.Attention.State;
   begin
      R.Context.Set_Attention
        ((State  => State,
          Reason => To_Unbounded_String (Reason),
          Since  => To_Unbounded_String (R.Clock.Timestamp),
          Kind   =>
            (if State = Inspection.Waiting then Kind else Inspection.None),
          others => <>));
      if In_Session and then State = Inspection.Waiting then
         R.Record_Event
           ("session.waiting", Step,
            JSON.Make_Object
              (JSON.Member_Array'[Member ("reason", JSON.Make_String (Reason))]
               & (if Kind = Inspection.None
                  then JSON.Member_Array'(1 .. 0 => <>)
                  else
                    JSON.Member_Array'[Member
                       ("kind",
                        JSON.Make_String (Inspection.Name_Of (Kind)))])));
      elsif In_Session and then Before = Inspection.Waiting then
         R.Record_Event ("session.resumed", Step, JSON.Null_Value);
      end if;
      if R.Registered then
         Write_Summary (R, R.Context.Current.Run);
      end if;
   end Attend;

   procedure Follow_Command
     (R : in out Recorder; Item : Inspection.Running_Command) is
   begin
      R.Context.Set_Command (Item);
      if R.Registered then
         Write_Summary (R, R.Context.Current.Run);
      end if;
   end Follow_Command;

   --  Who asked for a pause, or for its end or that of a wait for a quota, as
   --  the detail of its event.
   function Asked_By (By : Synapse.Core.Optional_Text.Option)
      return JSON.Value
   is
     (if By.Found
      then JSON.Make_Object
             ([1 => Member
                      ("by", JSON.Make_String (To_String (By.Value)))])
      else JSON.Null_Value);

   procedure Pause
     (R    : in out Recorder;
      Step : String;
      By   : Synapse.Core.Optional_Text.Option) is
   begin
      R.Attend (Step, Inspection.Paused, In_Session => False);
      R.Record_Event ("run.paused", Step, Asked_By (By));
   end Pause;

   --  The attention is again what it is for a run that works.
   procedure Attend_To_Work (R : in out Recorder; Step : String) is
   begin
      R.Attend
        (Step,
         (if R.Answering = Prompts.Nobody then Inspection.Absent
          else Inspection.Running),
         In_Session => False);
   end Attend_To_Work;

   procedure Resume
     (R    : in out Recorder;
      Step : String;
      By   : Synapse.Core.Optional_Text.Option) is
   begin
      Attend_To_Work (R, Step);
      R.Record_Event ("run.resumed", Step, Asked_By (By));
   end Resume;

   procedure Wait_For_Quota
     (R          : in out Recorder;
      Step       : String;
      Reason     : String;
      Reset      : Synapse.Core.Optional_Text.Option;
      Until_Time : String) is
   begin
      R.Context.Set_Attention
        ((State      => Inspection.Quota,
          Reason     => To_Unbounded_String (Reason),
          Since      => To_Unbounded_String (R.Clock.Timestamp),
          Until_Time => To_Unbounded_String (Until_Time),
          others     => <>));
      if R.Registered then
         Write_Summary (R, R.Context.Current.Run);
      end if;
      R.Record_Event
        ("quota.waiting", Step,
         JSON.Make_Object
           ([Member
               ("reset",
                (if Reset.Found
                 then JSON.Make_String (To_String (Reset.Value))
                 else JSON.Null_Value)),
             Member ("until", JSON.Make_String (Until_Time))]));
   end Wait_For_Quota;

   procedure Quota_Over
     (R    : in out Recorder;
      Step : String;
      By   : Synapse.Core.Optional_Text.Option) is
   begin
      Attend_To_Work (R, Step);
      R.Record_Event ("quota.over", Step, Asked_By (By));
   end Quota_Over;

   procedure Record_Event
     (R      : in out Recorder;
      Kind   : String;
      Step   : String;
      Detail : JSON.Value) is
   begin
      R.Context.Record_Event (Kind, Step, Detail);
      if R.Registered then
         declare
            Events  : constant Inspection.Event_Vectors.Vector :=
              R.Context.Current.Events;
            Written : constant Boolean :=
              (Events.Is_Empty
               or else R.Store.Append_Event
                         (To_String (R.Id),
                          JSON.To_String
                            (Inspection.Event_JSON (Events.Last_Element))));
            pragma Unreferenced (Written);
         begin
            null;
         end;
      end if;
   end Record_Event;

end Synapse.Pipeline.Recorders;
