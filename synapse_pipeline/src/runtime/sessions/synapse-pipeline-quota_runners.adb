with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Timestamps;
with Synapse.Pipeline.Waits;

package body Synapse.Pipeline.Quota_Runners is

   use Ada.Strings.Unbounded;
   use type Ada.Calendar.Time;
   use type Failures.Failure_Kind;

   package Optional_Text renames Synapse.Core.Optional_Text;

   --  What the run's record asks for, when it has one.
   function Asked (R : Quota_Runner) return Waits.Pause_Options.Option
   is (if Length (R.Id) = 0
       then Waits.Pause_Options.None
       else Waits.Pause_Asked (R.Recorder.Store.all, To_String (R.Id)));

   procedure Remove_Request (R : in out Quota_Runner) is
      Removed : constant Boolean :=
        R.Recorder.Store.Remove_Pause (To_String (R.Id));
      pragma Unreferenced (Removed);
   begin
      null;
   end Remove_Request;

   --  Holds the run in Step, as By asked, until its record lets it go on.
   procedure Hold
     (R : in out Quota_Runner; Step : String; By : Optional_Text.Option) is
   begin
      R.Recorder.Pause (Step, By);
      loop
         declare
            Request : constant Waits.Pause_Options.Option := Asked (R);
         begin
            if not Request.Found or else not Request.Value.Paused then
               Remove_Request (R);
               R.Recorder.Resume
                 (Step,
                  (if Request.Found
                   then Request.Value.By
                   else Optional_Text.None));
               return;
            end if;
         end;
         delay R.Poll;
      end loop;
   end Hold;

   --  Waits until the quota that Cause says is used up has reset, or until
   --  the run's record lets the run go on.
   procedure Wait_Out
     (R : in out Quota_Runner; Step : String; Cause : Failures.Failure)
   is
      Now      : constant Ada.Calendar.Time := R.Clock.all;
      Reset    : constant Timestamps.Time_Options.Option :=
        (if Cause.Reset.Found
         then Quota_Resets.Next_Reset
                (To_String (Cause.Reset.Value), Now, R.Zones.all)
         else Timestamps.Time_Options.None);
      End_Time : constant Ada.Calendar.Time :=
        (if Reset.Found
         then Reset.Value + After_Reset
         else Now + Without_Reset);
      Left     : constant Waits.Pause_Options.Option := Asked (R);
   begin
      --  A pause that was taken back before the wait is no word about it.
      if Left.Found and then not Left.Value.Paused then
         Remove_Request (R);
      end if;
      R.Recorder.Wait_For_Quota
        (Step,
         Reason     => To_String (Cause.Message),
         Reset      => Cause.Reset,
         Until_Time => Timestamps.Image (End_Time));
      if R.Told /= null then
         R.Told.Quota_Waiting
           (Step, Timestamps.Image (End_Time), To_String (R.Id));
      end if;
      while R.Clock.all < End_Time loop
         declare
            Request : constant Waits.Pause_Options.Option := Asked (R);
         begin
            if Request.Found and then Request.Value.Paused then
               Hold (R, Step, Request.Value.By);
               exit;
            elsif Request.Found then
               Remove_Request (R);
               R.Recorder.Quota_Over (Step, Request.Value.By);
               return;
            end if;
         end;
         delay R.Poll;
      end loop;
      R.Recorder.Quota_Over (Step, Optional_Text.None);
   end Wait_Out;

   overriding
   function Run_Session
     (R       : in out Quota_Runner;
      Request : Sessions.Session_Request) return Sessions.Session_Result
   is
      Next : Sessions.Session_Request := Request;
   begin
      loop
         declare
            Given : constant Sessions.Session_Result :=
              R.Inner.Run_Session (Next);
         begin
            if not R.Waits
              or else Given.Succeeded
              or else Given.Failure.Kind /= Failures.Quota_Exhausted
            then
               return Given;
            end if;
            Wait_Out (R, To_String (Request.Step.Name), Given.Failure);
         end;
         Next.After_Quota := True;
      end loop;
   end Run_Session;

end Synapse.Pipeline.Quota_Runners;
