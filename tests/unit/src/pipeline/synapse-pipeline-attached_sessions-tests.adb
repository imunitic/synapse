with AUnit.Assertions;

with Synapse.Pipeline.Fake_Files;
with Synapse.Pipeline.Fake_Process;

package body Synapse.Pipeline.Attached_Sessions.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   function J (Text : String) return String is
      Result : String := Text;
   begin
      for C of Result loop
         if C = ''' then
            C := '"';
         end if;
      end loop;
      return Result;
   end J;

   ---------------------------------------------------------------------------
   --  A Claude transcript, as the harness writes it
   ---------------------------------------------------------------------------

   Transcript : constant String :=
     "/home/u/.claude/projects/-work-tree/u-1.jsonl";

   function Asked (Words : String) return String is
     (J ("{'type':'user','isSidechain':false,"
         & "'message':{'role':'user','content':'" & Words & "'}}") & LF);

   function Said (Id, Words : String) return String is
     (J ("{'type':'assistant','isSidechain':false,'message':{'id':'" & Id
         & "','role':'assistant','content':[{'type':'text','text':'" & Words
         & "'}],'stop_reason':'end_turn'}}") & LF);

   One_Turn  : constant String := Asked ("go") & Said ("m1", "First.");
   Two_Turns : constant String :=
     One_Turn & Asked ("more") & Said ("m2", "Second.");

   function Handle_Of return Interactive_Harnesses.Session_Handle is
     (Id         => To_Unbounded_String ("u-1"),
      Directory  => To_Unbounded_String ("/work/tree"),
      Home       => To_Unbounded_String ("/home/u"),
      Day        => To_Unbounded_String ("2026/12/12"),
      Harness_Id => True);

   function Never return Boolean is (False);
   function At_Once return Boolean is (True);

   ---------------------------------------------------------------------------

   procedure A_Turn_Finished_After_Turns_Before_Is_Returned
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files : Fake_Files.Fake_Files;
   begin
      Files.Add_File (Transcript, Two_Turns);
      declare
         Got : constant Watched :=
           Watch
             (Files, null, Harnesses.Claude, Handle_Of, Turns_Before => 1,
              Stop => Never'Access, Poll => 0.0);
      begin
         Assert
           (Got.Found and then To_String (Got.Final) = "Second.",
            "the second turn's final message, not the first");
         Assert (Got.Turns = 2, "and the transcript held two turns");
      end;
      Assert
        (Finished_Turns (Files, null, Harnesses.Claude, Handle_Of) = 2,
         "two finished turns are counted");
   end A_Turn_Finished_After_Turns_Before_Is_Returned;

   procedure A_Stop_Ends_The_Watch_With_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files : Fake_Files.Fake_Files;
   begin
      Files.Add_File (Transcript, Two_Turns);
      declare
         Got : constant Watched :=
           Watch
             (Files, null, Harnesses.Claude, Handle_Of, Turns_Before => 1,
              Stop => At_Once'Access, Poll => 0.0);
      begin
         Assert (not Got.Found, "a stop at once finds nothing");
      end;
   end A_Stop_Ends_The_Watch_With_Nothing;

   procedure A_Transcript_Not_There_Yet_Is_Waited_For
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files : Fake_Files.Fake_Files;
      Looks : Natural := 0;

      --  Writes the transcript on the third look, as a harness that is
      --  slow to start would.
      function Written_Later return Boolean is
      begin
         Looks := Looks + 1;
         if Looks = 3 then
            Files.Add_File (Transcript, Two_Turns);
         end if;
         return Looks > 10;
      end Written_Later;
   begin
      declare
         Got : constant Watched :=
           Watch
             (Files, null, Harnesses.Claude, Handle_Of, Turns_Before => 1,
              Stop => Written_Later'Access, Poll => 0.0);
      begin
         Assert
           (Got.Found and then To_String (Got.Final) = "Second.",
            "the turn is found once the transcript is there");
         Assert (Looks = 3, "after looking until it was written");
      end;
   end A_Transcript_Not_There_Yet_Is_Waited_For;

   procedure A_Turn_Not_Yet_Finished_Keeps_The_Watch_Going
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files : Fake_Files.Fake_Files;
      Looks : Natural := 0;

      function Gives_Up return Boolean is
      begin
         Looks := Looks + 1;
         return Looks > 3;
      end Gives_Up;
   begin
      Files.Add_File (Transcript, One_Turn & Asked ("more"));
      declare
         Got : constant Watched :=
           Watch
             (Files, null, Harnesses.Claude, Handle_Of, Turns_Before => 1,
              Stop => Gives_Up'Access, Poll => 0.0);
      begin
         Assert
           (not Got.Found and then Got.Turns = 1,
            "the turn that was there before does not count");
      end;
   end A_Turn_Not_Yet_Finished_Keeps_The_Watch_Going;

   procedure An_OpenCode_Transcript_Is_Printed_By_Its_Export
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Files   : Fake_Files.Fake_Files;
      Process : aliased Fake_Process.Fake_Process;
      Export  : constant String :=
        J ("{'info':{'id':'ses_x'},'messages':["
           & "{'type':'user','text':'go','files':[]},"
           & "{'type':'assistant','agent':'build','content':"
           & "[{'type':'text','text':'Done.'}],'finish':'stop'},"
           & "{'type':'idle','outcome':'succeeded'}]}");
      Handle  : Interactive_Harnesses.Session_Handle := Handle_Of;
   begin
      Handle.Id := To_Unbounded_String ("ses_x");
      Process.Outcomes.Append (Fake_Process.Exited (Export));
      declare
         Got : constant Watched :=
           Watch
             (Files, Process'Access, Harnesses.Opencode, Handle,
              Turns_Before => 0, Stop => Never'Access, Poll => 0.0);
      begin
         Assert
           (Got.Found and then To_String (Got.Final) = "Done.",
            "the turn is read from what the export printed");
         Assert
           (Natural (Process.Requests.Length) = 1
            and then To_String (Process.Requests (1).Program) = "opencode",
            "by running opencode");
      end;
      Assert
        (Finished_Turns (Files, null, Harnesses.Opencode, Handle) = 0,
         "without a process an export reads as nothing yet");
   end An_OpenCode_Transcript_Is_Printed_By_Its_Export;

   ---------------------------------------------------------------------------

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
     (AUnit.Format ("Synapse.Pipeline.Attached_Sessions"));

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Turn_Finished_After_Turns_Before_Is_Returned'Access,
         "a turn finished after Turns_Before is returned");
      Register_Routine
        (T, A_Stop_Ends_The_Watch_With_Nothing'Access,
         "a stop ends the watch with nothing");
      Register_Routine
        (T, A_Transcript_Not_There_Yet_Is_Waited_For'Access,
         "a transcript not there yet is waited for");
      Register_Routine
        (T, A_Turn_Not_Yet_Finished_Keeps_The_Watch_Going'Access,
         "a turn not yet finished keeps the watch going");
      Register_Routine
        (T, An_OpenCode_Transcript_Is_Printed_By_Its_Export'Access,
         "an OpenCode transcript is printed by its export");
   end Register_Tests;

end Synapse.Pipeline.Attached_Sessions.Tests;
