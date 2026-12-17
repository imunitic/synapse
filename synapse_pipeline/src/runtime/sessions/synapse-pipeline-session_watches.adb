with Ada.Strings.Fixed;

with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Last_Actions;

package body Synapse.Pipeline.Session_Watches is

   use type Ada.Calendar.Time;

   package Optional_Text renames Synapse.Core.Optional_Text;

   --  How Last_Actions writes a command, before its text.
   Runs : constant String := "running ";

   --  Seconds in the largest unit that gives a whole number: `15 minutes`.
   function In_Words (Seconds : Positive) return String is
      function Counted (Count : Positive; Unit : String) return String
      is (Ada.Strings.Fixed.Trim (Positive'Image (Count), Ada.Strings.Left)
          & " " & Unit & (if Count = 1 then "" else "s"));
   begin
      if Seconds mod 3_600 = 0 then
         return Counted (Seconds / 3_600, "hour");
      elsif Seconds mod 60 = 0 then
         return Counted (Seconds / 60, "minute");
      end if;
      return Counted (Seconds, "second");
   end In_Words;

   function Length_Of (Time : Duration) return String
   renames Timestamps.Length_Of;

   --  Whether Text, an open call, is a command.
   function Is_Command (Text : String) return Boolean
   is (Ada.Strings.Fixed.Head (Text, Runs'Length) = Runs);

   --  The command of Text, an open call that is one.
   function Command_Of (Text : String) return String
   is (Text (Text'First + Runs'Length .. Text'Last));

   function Watching
     (Harness         : Harnesses.Harness_Kind;
      Idle_Seconds    : Positive;
      Command_Seconds : Positive;
      Timeout_Seconds : Natural;
      Clock           : not null Time_Source;
      Escalation      : access Escalations.Escalation'Class := null;
      About           : Waits.Wait := (others => <>);
      Times           : access Process_Times.Reader'Class := null;
      Files           : access File_System.File_System'Class := null;
      Listener        : access Call_Listener'Class := null)
      return Session_Watch
   is (Harness         => Harness,
       Idle_Seconds    => Idle_Seconds,
       Command_Seconds => Command_Seconds,
       Timeout_Seconds => Timeout_Seconds,
       Clock           => Clock,
       Escalation      => Escalation,
       About           => About,
       Times           => Times,
       Files           => Files,
       Listener        => Listener,
       Last_Look       => Clock.all,
       others          => <>);

   --  Adds the time since the last look to every length. A clock that was
   --  set back adds nothing.
   procedure Count_Time (W : in out Session_Watch) is
      Now : constant Ada.Calendar.Time := W.Clock.all;
      Gap : constant Duration :=
        (if Now <= W.Last_Look
         then 0.0
         elsif Now >= W.Last_Look + Longest_Gap
         then Longest_Gap
         else Now - W.Last_Look);
   begin
      W.Last_Look := Now;
      W.Running := W.Running + Gap;
      W.Silent := W.Silent + Gap;
      W.Since_Sample := W.Since_Sample + Gap;
      W.Unused := W.Unused + Gap;
   end Count_Time;

   --  What the person is asked when the command limit is reached.
   function Question_Of (W : Session_Watch) return String is
      Open    : constant Optional_Text.Option := W.Activity.Open_Call;
      Text    : constant String :=
        (if Open.Found
         then Ada.Strings.Unbounded.To_String (Open.Value) else "");
      Silence : constant String := Length_Of (W.Allowed + W.Silent);
   begin
      if not Open.Found then
         return
           "The agent has printed nothing for " & Silence & ". Wait longer, "
           & "or stop it and tell it what to do instead?";
      end if;
      return
        (if Is_Command (Text)
         then "The command """ & Command_Of (Text) & """ has run for "
              & Silence
         else "A call of the agent has had no result for " & Silence & ": "
              & Text)
        & ". Wait longer, or stop it and tell the agent what to do instead?";
   end Question_Of;

   --  What helps to judge the question, each on a line of its own.
   function Clues_Of (W : Session_Watch) return String is
      LF : constant Character := ASCII.LF;

      function Changes return String is
         Newest : constant File_System.Time_Options.Option :=
           W.Files.Newest_Change
             (Ada.Strings.Unbounded.To_String (W.About.Directory),
              File_System.Longest_Walk);
      begin
         return
           (if Newest.Found
            then
              LF & "No file in the working folder has changed for "
              & Length_Of (W.Last_Look - Newest.Value) & "."
            else "");
      end Changes;
   begin
      return
        (if W.Is_Unused
         then
           LF & "The programs it started have used no processor time for "
           & Length_Of (W.Unused) & "."
         else "")
        & (if W.Files = null then "" else Changes);
   end Clues_Of;

   procedure Ask (W : in out Session_Watch) is
   begin
      W.About.Kind := Waits.Command;
      W.About.Question :=
        Ada.Strings.Unbounded.To_Unbounded_String
          (Question_Of (W) & Clues_Of (W));
      W.Escalation.Put (W.About);
      W.Asking := True;
   end Ask;

   --  Does what the person has said about the question, if anything.
   procedure Hear (W : in out Session_Watch) is
      Reply : constant Escalations.Reply := W.Escalation.Reply_So_Far;
   begin
      case Reply.Kind is
         when Escalations.Not_Yet | Escalations.Final =>
            null;  --  A session that still runs is attached to by nobody.

         when Escalations.Took =>
            W.Asking := False;
            W.Allowed := W.Allowed + W.Silent;
            W.Silent := 0.0;
            W.Running := 0.0;

         when Escalations.Answered | Escalations.Unanswered =>
            W.Asking := False;
            W.Said := Reply;
            W.Reached := Command;
      end case;
   end Hear;

   procedure Withdraw (W : in out Session_Watch) is
   begin
      if W.Asking then
         W.Asking := False;
         W.Escalation.Withdraw;
      end if;
   end Withdraw;

   --  Looks at the programs the open call, which began at Since, has started
   --  in the process Pid. Whether what is known about them has changed.
   function Sample
     (W : in out Session_Watch; Pid : Positive; Since : Ada.Calendar.Time)
      return Boolean
   is
      --  A program that is older than this was there before the call, whose
      --  beginning is seen up to a look after it and to a whole second.
      Oldest : constant Duration := W.Last_Look - Since + 3.0;

      Before : constant Boolean := W.Is_Unused;
      Used   : Duration := -1.0;
   begin
      for Item of W.Times.Below (Pid) loop
         if Item.Age <= Oldest then
            Used := Duration'Max (Used, 0.0) + Item.Used;
         end if;
      end loop;
      W.Since_Sample := 0.0;
      W.Is_Unused := Used >= 0.0 and then Used = W.Used;
      if not W.Is_Unused then
         W.Used := Used;
         W.Last_Use := W.Last_Look;
         W.Unused := 0.0;
      end if;
      return W.Is_Unused /= Before;
   end Sample;

   --  Keeps up with which call is open and what its programs use, and tells
   --  the listener.
   procedure Follow_Call (W : in out Session_Watch; Pid : Natural) is
      Number : constant Natural := W.Activity.Open_Number;
      News   : Boolean := Number /= W.Open_Call;
   begin
      while W.Call_Times.Last_Index < W.Activity.Calls loop
         W.Call_Times.Append (W.Last_Look);
      end loop;
      if News then
         W.Open_Call := Number;
         W.Used := -1.0;
         W.Is_Unused := False;
         W.Since_Sample := Sample_Interval;
      end if;
      if Number = 0 then
         if News and then W.Listener /= null then
            W.Listener.Call_Ended;
         end if;
         return;
      end if;
      if W.Times /= null
        and then Pid > 0
        and then W.Since_Sample >= Sample_Interval
        and then Sample (W, Pid, W.Call_Times (Number))
      then
         News := True;
      end if;
      if News and then W.Listener /= null then
         W.Listener.Call_Open
           ((Text       => W.Activity.Open_Call.Value,
             Since      => W.Call_Times (Number),
             Idle_Since =>
               (if W.Is_Unused
                then Timestamps.Time_Options.Of_Value (W.Last_Use)
                else Timestamps.Time_Options.None)));
      end if;
   end Follow_Call;

   procedure Finish (W : in out Session_Watch) is
   begin
      Withdraw (W);
      if W.Open_Call /= 0 then
         W.Open_Call := 0;
         if W.Listener /= null then
            W.Listener.Call_Ended;
         end if;
      end if;
   end Finish;

   function Reply_Of (W : Session_Watch) return Escalations.Reply
   is (W.Said);

   overriding
   function Look
     (W : in out Session_Watch; Pid : Natural; Written : String)
      return Session_Process.Verdict
   is
      Before : constant Natural := W.Activity.Lines;
   begin
      Count_Time (W);
      --  First what the person said, which a new line would withdraw unread.
      if W.Asking then
         Hear (W);
         if W.Reached /= None then
            return Session_Process.Stop;
         end if;
      end if;
      W.Activity.Take (Written);
      if W.Activity.Lines > Before then
         W.Silent := 0.0;
         W.Allowed := 0.0;
         Withdraw (W);
      end if;
      Follow_Call (W, Pid);

      if W.Timeout_Seconds > 0
        and then W.Running >= Duration (W.Timeout_Seconds)
      then
         Withdraw (W);
         W.Reached := Timeout;
      elsif W.Asking then
         null;
      elsif W.Activity.Open_Call.Found
        or else not Activities.Shows_Calls (W.Harness)
      then
         if W.Silent < Duration (W.Command_Seconds) then
            null;
         elsif W.Escalation /= null then
            Ask (W);
         else
            W.Reached := Command;
         end if;
      elsif W.Silent >= Duration (W.Idle_Seconds) then
         W.Reached := Idle;
      end if;
      return
        (if W.Reached = None
         then Session_Process.Go_On
         else Session_Process.Stop);
   end Look;

   function Why_Stopped
     (W : Session_Watch; Transcript : String) return String
   is
      --  What the agent did last, as the end of a message.
      function Last_Action return String is
         Action : constant String :=
           Last_Actions.Of_Transcript (W.Harness, Transcript);
      begin
         return (if Action = "" then "" else "; last action: " & Action);
      end Last_Action;

      --  The command limit, reached while the call Text was open.
      function Still_Open (Text : String) return String
      is (if Is_Command (Text)
          then
            "stopped because the command """
            & Command_Of (Text)
            & """ ran for more than " & In_Words (W.Command_Seconds)
          else
            "stopped after " & In_Words (W.Command_Seconds)
            & " without output while a call had no result: " & Text);

      Open : constant Optional_Text.Option := W.Activity.Open_Call;
   begin
      case W.Reached is
         when None    =>
            return "";

         when Timeout =>
            return
              "timed out after" & Natural'Image (W.Timeout_Seconds)
              & " seconds";

         when Idle    =>
            return
              "stopped after " & In_Words (W.Idle_Seconds)
              & " without output and without a running command"
              & Last_Action;

         when Command =>
            if Open.Found then
               return
                 Still_Open (Ada.Strings.Unbounded.To_String (Open.Value));
            end if;
            return
              "stopped after " & In_Words (W.Command_Seconds)
              & " without output" & Last_Action;
      end case;
   end Why_Stopped;

end Synapse.Pipeline.Session_Watches;
