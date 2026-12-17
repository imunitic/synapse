with Ada.Strings.Fixed;

with Synapse.Core.JSON;
with Synapse.Pipeline.Earlier_Tries;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Permission_Levels;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Session_Support;

package body Synapse.Pipeline.Recording_Runners is

   use Ada.Strings.Unbounded;
   use type Permission_Levels.Level;

   LF : constant Character := Character'Val (10);

   package JSON renames Synapse.Core.JSON;

   function Member (Key : String; Item : JSON.Value) return JSON.Member is
     (Key => To_Unbounded_String (Key), Item => Item);

   function Image (Item : Natural) return String is
     (Ada.Strings.Fixed.Trim (Natural'Image (Item), Ada.Strings.Left));

   function Label (Id : String; Visit, Attempt : Positive) return String is
      Text : String := Id & "-" & Image (Visit) & "-" & Image (Attempt);
   begin
      for C of Text loop
         if C not in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_' then
            C := '_';
         end if;
      end loop;
      return Text;
   end Label;

   function Label (Id : String; Request : Sessions.Session_Request)
      return String is (Label (Id, Request.Visit, Request.Attempt));

   procedure Go_On
     (R              : in out Recording_Runner;
      Visit, Attempt : Positive;
      Before         : Synapse.Core.Optional_Text.Option;
      Directory      : String) is
   begin
      R.Last_Attempt := Attempt;
      R.Visit_Label :=
        To_Unbounded_String (Label (To_String (R.Id), Visit, Attempt));
      if Before.Found then
         R.Visit_Before := (Found => True, Value => Before.Value);
      else
         R.Visit_Before := (Found => False);
      end if;
      if R.Trees = null then
         R.Visit_Head := (Found => False);
      else
         R.Visit_Head := R.Trees.Head (Directory);
      end if;
   end Go_On;

   --  Whether both are there to compare, and are not the same.
   function Differ (Before, After : Working_Trees.Maybe_Text) return Boolean is
     (Before.Found and then After.Found
      and then Before.Value /= After.Value);

   --  Keeps what the session changed, when there is something to keep.
   procedure Keep_Changes
     (R             : in out Recording_Runner;
      Request       : Sessions.Session_Request;
      Directory     : String;
      Before, After : Working_Trees.Maybe_Text)
   is
   begin
      if not Differ (Before, After) then
         return;
      end if;
      declare
         Diff : constant Working_Trees.Maybe_Text :=
           R.Trees.Changes
             (Directory, To_String (Before.Value), To_String (After.Value));
      begin
         if Diff.Found and then Length (Diff.Value) > 0 then
            R.Recorder.Record_Patch
              (Image (Request.Visit) & "-" & To_String (Request.Step.Name)
               & "-" & Image (Request.Attempt) & ".patch",
               Patches.Capped (To_String (Diff.Value), R.Largest));
         end if;
      end;
   end Keep_Changes;

   --  The lines that say which files differ between two snapshots.
   function Files_Between
     (R             : in out Recording_Runner;
      Directory     : String;
      Before, After : String) return String
   is
      Files : constant Working_Trees.Maybe_Text :=
        R.Trees.Changed_Files (Directory, Before, After);
   begin
      if not Files.Found or else Length (Files.Value) = 0 then
         return LF & "the working tree differs; its changed files could not "
           & "be listed";
      end if;
      return LF & "changed files:" & LF & To_String (Files.Value);
   end Files_Between;

   --  Answer, unless the repository of Directory is seen to differ after the
   --  session from before it: then the failure that says how, with Answer's
   --  usage and transcript.
   function Unless_Changed
     (R                       : in out Recording_Runner;
      Request                 : Sessions.Session_Request;
      Directory               : String;
      Before, After           : Working_Trees.Maybe_Text;
      Head_Before, Head_After : Working_Trees.Maybe_Text;
      Answer                  : Sessions.Session_Result)
      return Sessions.Session_Result
   is
      How : Unbounded_String;
   begin
      if Differ (Before, After) then
         Append
           (How,
            Files_Between
              (R, Directory, To_String (Before.Value),
               To_String (After.Value)));
      end if;
      if Differ (Head_Before, Head_After) then
         Append
           (How,
            LF & "HEAD was " & To_String (Head_Before.Value)
            & " and is now " & To_String (Head_After.Value));
      end if;
      if Length (How) = 0 then
         return Answer;
      end if;
      return Session_Support.With_Transcript
        (Session_Support.Failed_Session
           (Request, Failures.Repository_Changed,
            "the repository changed during a Read_Only session"
            & To_String (How),
            Answer.Usage),
         Answer.Transcript);
   end Unless_Changed;

   --  Says that nothing checks what the session of Request left behind.
   procedure Warn_Unchecked
     (R : in out Recording_Runner; Request : Sessions.Session_Request) is
   begin
      if R.Warnings /= null then
         R.Warnings.Warn
           ("step " & To_String (Request.Step.Name) & " is Read_Only, but "
            & "nothing checks that its session left the files as they were: "
            & "the working tree and HEAD could not be read both before and "
            & "after it");
      end if;
   end Warn_Unchecked;

   --  What the record says of the sessions Visit has had; nothing when the
   --  run is not recorded.
   function Earlier_Of (R : Recording_Runner; Visit : Positive)
      return Earlier_Tries.Report
   is
      Events : constant Registry_Store.Maybe_Content :=
        R.Recorder.Store.Read_Events (To_String (R.Id));
   begin
      return
        (if Events.Found
         then Earlier_Tries.Read (To_String (Events.Value), Visit)
         else (others => <>));
   end Earlier_Of;

   overriding
   function Run_Session
     (R       : in out Recording_Runner;
      Request : Sessions.Session_Request) return Sessions.Session_Result
   is
      Stamped     : Sessions.Session_Request := Request;
      Directory   : constant String :=
        To_String (Request.Settings.Working_Directory);
      Name        : constant String := Label (To_String (R.Id), Request);
      Named       : constant Permission_Levels.Level_Options.Option :=
        Permission_Levels.Of_Permissions (Request.Step.Permissions);
      --  A step with no level runs as Workspace_Write, which is not checked.
      Read_Only   : constant Boolean :=
        Named.Found and then Named.Value = Permission_Levels.Read_Only;
      Nothing     : constant Working_Trees.Maybe_Text := (Found => False);
      --  A continued session of the visit and attempt the last one had is
      --  compared with what was there before the visit's first session. One
      --  without instructions waits again for the answer to its question.
      Same_Visit  : constant Boolean := To_String (R.Visit_Label) = Name;
      Continued   : constant Boolean :=
        Same_Visit or else Request.Instructions.Found;
      Before      : constant Working_Trees.Maybe_Text :=
        (if Same_Visit then R.Visit_Before
         elsif R.Trees = null then Nothing
         else R.Trees.Snapshot (Directory, Name & "-before"));
      Head_Before : constant Working_Trees.Maybe_Text :=
        (if Same_Visit then R.Visit_Head
         elsif R.Trees = null or else not Read_Only then Nothing
         else R.Trees.Head (Directory));
   begin
      R.Visit_Label := To_Unbounded_String (Name);
      R.Visit_Before := Before;
      R.Visit_Head := Head_Before;
      --  After Engine.Execute_Step succeeds, this is the attempt the run
      --  routed on: the engine's retry loop stops at the first attempt it
      --  accepts, so no later session runs for that step.
      R.Last_Attempt := Request.Attempt;
      Stamped.Execution_Id := R.Id;
      Stamped.Earlier := Earlier_Of (R, Request.Visit);
      if Before.Found and then Length (R.Start) = 0 then
         R.Start := Before.Value;
      end if;
      declare
         use type JSON.Member_Array;
         Members : constant JSON.Member_Array :=
           [Member
              ("attempt",
               JSON.Make_Integer (Long_Long_Integer (Request.Attempt))),
            Member
              ("visit",
               JSON.Make_Integer (Long_Long_Integer (Request.Visit))),
            Member
              ("transcript",
               JSON.Make_String
                 (R.Recorder.Store.Transcript_Path
                    (To_String (R.Id),
                     Session_Support.Transcript_Name (Request)))),
            Member
              ("before",
               (if Before.Found
                then JSON.Make_String (To_String (Before.Value))
                else JSON.Null_Value))];
      begin
         R.Recorder.Record_Event
           ("session.started", To_String (Request.Step.Name),
            JSON.Make_Object
              (if Continued
               then Members
                    & Member ("continued", JSON.Make_Boolean (True))
               else Members));
      end;
      declare
         Given      : constant Sessions.Session_Result :=
           R.Inner.Run_Session (Stamped);
         After      : constant Working_Trees.Maybe_Text :=
           (if Before.Found then R.Trees.Snapshot (Directory, Name & "-after")
            else Nothing);
         Head_After : constant Working_Trees.Maybe_Text :=
           (if Head_Before.Found then R.Trees.Head (Directory) else Nothing);
         Answer     : constant Sessions.Session_Result :=
           (if Read_Only
            then Unless_Changed
                   (R, Request, Directory, Before, After, Head_Before,
                    Head_After, Given)
            else Given);
      begin
         if Read_Only
           and then not (After.Found and then Head_After.Found)
           and then not Differ (Before, After)
           and then not Differ (Head_Before, Head_After)
         then
            Warn_Unchecked (R, Request);
         end if;
         Keep_Changes (R, Request, Directory, Before, After);
         R.Recorder.Record_Event
           ("session.finished", To_String (Request.Step.Name),
            JSON.Make_Object
              ([Member
                  ("attempt",
                   JSON.Make_Integer (Long_Long_Integer (Request.Attempt))),
               Member ("succeeded", JSON.Make_Boolean (Answer.Succeeded)),
               Member
                 ("transcript",
                  (if Answer.Transcript.Found
                   then JSON.Make_String (To_String (Answer.Transcript.Value))
                   else JSON.Null_Value))]));
         return Answer;
      end;
   end Run_Session;

   procedure Finish (R : in out Recording_Runner; Directory : String) is
   begin
      if R.Trees = null or else Length (R.Start) = 0 then
         return;
      end if;
      declare
         After : constant Working_Trees.Maybe_Text :=
           R.Trees.Snapshot (Directory, To_String (R.Id) & "-end");
      begin
         if not After.Found then
            return;
         end if;
         declare
            Diff : constant Working_Trees.Maybe_Text :=
              R.Trees.Changes
                (Directory, To_String (R.Start), To_String (After.Value));
         begin
            if Diff.Found then
               R.Recorder.Record_Patch
                 (Run_Patch,
                  Patches.Capped (To_String (Diff.Value), R.Largest));
            end if;
         end;
      end;
   end Finish;

end Synapse.Pipeline.Recording_Runners;
