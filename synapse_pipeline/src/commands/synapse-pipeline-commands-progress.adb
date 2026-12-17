with Synapse.Core.JSON;
with Synapse.Pipeline.Commands.Clients;
with Synapse.Pipeline.Json_Lines;
with Synapse.Pipeline.Last_Actions;

package body Synapse.Pipeline.Commands.Progress is

   use Ada.Strings.Unbounded;
   use type Ada.Calendar.Time;

   package JSON renames Synapse.Core.JSON;

   LF : constant Character := ASCII.LF;

   --  Back to the start of the line, and the rest of it erased.
   Clear_Line : constant String := ASCII.CR & ASCII.ESC & "[K";

   --  How much of the end of a transcript is read for the last action.
   Transcript_End : constant := 65_536;

   protected body Guard is
      entry Seize when not Held is
      begin
         Held := True;
      end Seize;

      procedure Release is
      begin
         Held := False;
      end Release;
   end Guard;

   function Printable (Text : String; Keep_Lines : Boolean) return String is
      Kept : String (1 .. Text'Length);
      Last : Natural := 0;
   begin
      for C of Text loop
         if C = ASCII.LF or else C = ASCII.HT then
            Last := Last + 1;
            Kept (Last) := (if Keep_Lines then C else ' ');
         elsif C >= ' ' and then C /= ASCII.DEL then
            Last := Last + 1;
            Kept (Last) := C;
         end if;
      end loop;
      return Kept (1 .. Last);
   end Printable;

   function How_To_Answer
     (Id : String; Kind : Waits.Wait_Kind) return String
   is
      Answer : constant String := "synapse-pipeline answer " & Id;
      Either : constant String :=
        "answer with: " & Answer & " ""<text>""" & LF
        & "or open it: synapse-pipeline attach " & Id & LF;
   begin
      return
        (case Kind is
            when Waits.Question => Either,
            when Waits.Edge     =>
              Either & "take the edge: " & Answer & " --take" & LF,
            when Waits.Command  =>
              "wait longer: " & Answer & " --take" & LF
              & "or stop it: " & Answer & " ""<what to do instead>""" & LF,
            when Waits.Steps    =>
              "allow more steps: " & Answer & " --take" & LF);
   end How_To_Answer;

   procedure Know (P : in out Printer) is
   begin
      if not P.Known then
         P.Live := P.Env.Terminal.Error_Is_Terminal;
         P.Known := True;
      end if;
   end Know;

   --  Writes Text, a whole line, to standard error; the status line is
   --  cleared first. With P.Lock held.
   procedure Write (P : in out Printer; Text : String) is
   begin
      if P.Shown then
         Complain (P.Env.all, Clear_Line);
         P.Shown := False;
      end if;
      Complain (P.Env.all, Text);
   end Write;

   procedure Write_Held (P : in out Printer; Text : String) is
   begin
      P.Lock.Seize;
      Write (P, Text);
      P.Lock.Release;
   exception
      when others =>
         P.Lock.Release;
         raise;
   end Write_Held;

   --  The transcript the latest `session.started` event of Step names in the
   --  record of the run Id, or empty when there is none.
   function Transcript_Of (P : Printer; Id, Step : String) return String is
      Events : constant Registry_Store.Maybe_Content :=
        P.Env.Registry.Read_Events (Id);
      Found  : Unbounded_String;

      procedure Read (Event : JSON.Value) is
         Detail : constant JSON.Value :=
           Json_Lines.Object_Member (Event, "detail");
      begin
         if Json_Lines.Text_Member (Event, "kind") = "session.started"
           and then Json_Lines.Text_Member (Event, "step") = Step
           and then Json_Lines.Text_Member (Detail, "transcript") /= ""
         then
            Found :=
              To_Unbounded_String
                (Json_Lines.Text_Member (Detail, "transcript"));
         end if;
      end Read;
   begin
      if Events.Found then
         Json_Lines.For_Each_Line (To_String (Events.Value), Read'Access);
      end if;
      return To_String (Found);
   end Transcript_Of;

   --  `<m>m<ss>s`.
   function Elapsed (Since : Ada.Calendar.Time) return String is
      Taken   : constant Duration := Ada.Calendar.Clock - Since;
      Seconds : constant Natural :=
        (if Taken < 1.0 then 0 else Natural (Taken - 0.5));
      Minutes : constant String := Natural'Image (Seconds / 60);
      Rest    : constant String := Natural'Image (Seconds mod 60);
   begin
      return
        Minutes (Minutes'First + 1 .. Minutes'Last) & "m"
        & (if Seconds mod 60 < 10 then "0" else "")
        & Rest (Rest'First + 1 .. Rest'Last) & "s";
   end Elapsed;

   --  Draws the status line of the step that runs again. With P.Lock held.
   procedure Redraw (P : in out Printer) is
      Path   : constant String :=
        Transcript_Of (P, To_String (P.Id), To_String (P.Step));
      Text   : constant Registry_Store.Maybe_Content :=
        (if Path = "" then Synapse.Core.Optional_Text.None
         else P.Env.Files.Read_End (Path, Transcript_End));
      Action : constant String :=
        (if Text.Found
         then Printable
                (Last_Actions.Of_Transcript
                   (P.Harness, To_String (Text.Value)),
                 Keep_Lines => False)
         else "");
   begin
      Complain
        (P.Env.all,
         Clear_Line & "  " & Elapsed (P.Began)
         & (if Action = "" then "" else "  " & Action));
      P.Shown := True;
   end Redraw;

   task body Ticker is
   begin
      Running :
      loop
         select
            accept Start;
         or
            accept Finish;
            exit Running;
         or
            terminate;
         end select;
         loop
            select
               accept Halt;
               exit;
            or
               delay 1.0;
               Owner.Lock.Seize;
               begin
                  Redraw (Owner.all);
               exception
                  --  A line that cannot be drawn is not drawn.
                  when others =>
                     null;
               end;
               Owner.Lock.Release;
            end select;
         end loop;
      end loop Running;
   end Ticker;

   procedure Halt (P : in out Printer) is
   begin
      if P.Ticking then
         P.Tick.Halt;
         P.Ticking := False;
      end if;
   end Halt;

   procedure Run_Started (P : in out Printer; Id : String) is
   begin
      Know (P);
      P.Id := To_Unbounded_String (Id);
      Write_Held (P, "run " & Id & LF);
   end Run_Started;

   procedure Step_Started
     (P       : in out Printer;
      Step    : String;
      Harness : Harnesses.Harness_Kind;
      Model   : Synapse.Core.Optional_Text.Option) is
   begin
      Know (P);
      Halt (P);
      P.Lock.Seize;
      P.Step := To_Unbounded_String (Step);
      P.Harness := Harness;
      P.Began := Ada.Calendar.Clock;
      begin
         Write
           (P,
            "step " & Step & " (" & Harnesses.Name_Of (Harness) & ", "
            & (if Model.Found then To_String (Model.Value)
               else "default model")
            & ")" & LF);
         if P.Live then
            Redraw (P);
         end if;
      exception
         when others =>
            P.Lock.Release;
            raise;
      end;
      P.Lock.Release;
      if P.Live then
         if P.Tick = null then
            P.Tick := new Ticker (P'Unchecked_Access);
         end if;
         P.Tick.Start;
         P.Ticking := True;
      end if;
   end Step_Started;

   procedure Step_Ended (P : in out Printer) is
   begin
      Halt (P);
      P.Lock.Seize;
      if P.Shown then
         Complain (P.Env.all, Clear_Line);
         P.Shown := False;
      end if;
      P.Lock.Release;
   end Step_Ended;

   overriding
   procedure Asked (P : in out Printer; Wait : Waits.Wait; Id : String) is
   begin
      Know (P);
      Write_Held
        (P,
         Printable (To_String (Wait.Question), Keep_Lines => True) & LF
         & How_To_Answer (Id, Wait.Kind));
   end Asked;

   overriding
   procedure Quota_Waiting
     (P : in out Printer; Step, Until_Time, Id : String) is
   begin
      P.Line
        ("step " & Step & " is "
         & Clients.Quota_Status (P.Env.all, Until_Time)
         & (if Id = "" then "" else "; " & Clients.Try_At_Once (Id)) & LF);
   end Quota_Waiting;

   procedure Line (P : in out Printer; Text : String) is
   begin
      Know (P);
      Write_Held (P, Text);
   end Line;

   overriding
   procedure Finalize (P : in out Printer) is
   begin
      Halt (P);
      if P.Tick /= null then
         P.Tick.Finish;
         P.Tick := null;
      end if;
   end Finalize;

end Synapse.Pipeline.Commands.Progress;
