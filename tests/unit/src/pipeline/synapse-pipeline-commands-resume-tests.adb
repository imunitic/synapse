with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Process_Ids;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Test_Environment;

package body Synapse.Pipeline.Commands.Resume.Tests is

   use AUnit.Assertions;
   use Synapse.Pipeline.Test_Environment;
   use Ada.Strings.Unbounded;
   use type Registry_Store.Create_Result;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  This program's own process, which is there while the test runs.
   Own_Process : constant String :=
     Positive'Image (Process_Ids.Current);

   Held_Request : constant String :=
     "{""paused"":true,""by"":""claude"",""since"":""before""}";

   --  A work directory that holds the execution exec-a at the step
   --  Implement, in Status, run by the process Pid, or with no process
   --  recorded when that is empty. It holds before Implement when Holds is
   --  True, and Implement waits for a quota when In_Wait is. Request is its
   --  `pause.json`, if any.
   procedure Set_Up
     (F       : in out Fixture;
      Status  : String := "running";
      Pid     : String := Own_Process;
      Holds   : Boolean := False;
      In_Wait : Boolean := False;
      Request : String := "")
   is
   begin
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      F.Base.Clock.Now :=
        To_Unbounded_String ("2026-12-17T13:50:00+01:00");
      Assert (F.Registry.Create ("exec-a") = Registry_Store.Created, "made");
      Assert
        (F.Registry.Replace_Summary
           ("exec-a",
            "{""status"":""" & Status
            & """,""current_step"":""Implement"""
            & (if Pid = "" then "" else ",""pid"":" & Pid)
            & (if Holds then ",""attention"":{""state"":""paused""}"
               elsif In_Wait then ",""attention"":{""state"":""quota""}"
               else "")
            & "}"),
         "summary");
      if Request /= "" then
         Assert (F.Registry.Replace_Pause ("exec-a", Request), "request");
      end if;
   end Set_Up;

   --  The request the registry holds for exec-a, or "(none)".
   function Request_Of (F : Fixture) return String is
      Held : constant Registry_Store.Maybe_Content :=
        F.Registry.Read_Pause ("exec-a");
   begin
      return (if Held.Found then To_String (Held.Value) else "(none)");
   end Request_Of;

   --  The command with Given succeeds and prints only Said.
   procedure Succeeds
     (F : aliased in out Fixture; Given : Lists.Vector; Said : String) is
   begin
      F.Base.Console.Clear;
      Assert
        (Run (Env (F), Given) = 0,
         "it succeeds: " & F.Base.Console.Err_Text);
      Assert
        (F.Base.Console.Out_Text = Said & LF
         and then F.Base.Console.Err_Text = "",
         "it says so: " & F.Base.Console.Out_Text & F.Base.Console.Err_Text);
   end Succeeds;

   --  The command with Given fails with Code, says only Said and leaves the
   --  request of exec-a as it is.
   procedure Fails
     (F     : aliased in out Fixture;
      Given : Lists.Vector;
      Said  : String;
      Code  : Exit_Code := 1)
   is
      Before : constant String := Request_Of (F);
   begin
      F.Base.Console.Clear;
      Assert (Run (Env (F), Given) = Code, "its exit code: " & Said);
      Assert
        (F.Base.Console.Err_Text = Said and then F.Base.Console.Out_Text = "",
         "expected " & Said & ", got " & F.Base.Console.Err_Text
         & F.Base.Console.Out_Text);
      Assert (Request_Of (F) = Before, "nothing is written");
   end Fails;

   procedure A_Paused_Run_Goes_On (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Holds => True, Request => Held_Request);
      Succeeds (F, Args ("exec-a"), "exec-a goes on with the step Implement");
      Assert
        (Request_Of (F) =
         "{""paused"":false,""since"":""2026-12-17T13:50:00+01:00""}",
         "the request: " & Request_Of (F));
   end A_Paused_Run_Goes_On;

   procedure A_Pause_Not_Read_Yet_Is_Taken_Back
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Request => Held_Request);
      Succeeds
        (F, Args ("exec-a", "--by", "claude"),
         "exec-a no longer holds after the step Implement");
      Assert
        (Request_Of (F) =
         "{""paused"":false,""by"":""claude"","
         & """since"":""2026-12-17T13:50:00+01:00""}",
         "the request, with who asked: " & Request_Of (F));
   end A_Pause_Not_Read_Yet_Is_Taken_Back;

   procedure A_Wait_For_A_Quota_Is_Ended (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check (Request : String) is
         F : aliased Fixture;
      begin
         Set_Up (F, In_Wait => True, Request => Request);
         Succeeds
           (F, Args ("exec-a"), "exec-a goes on with the step Implement");
         Assert
           (Request_Of (F) =
            "{""paused"":false,""since"":""2026-12-17T13:50:00+01:00""}",
            "the request: " & Request_Of (F));
      end Check;
   begin
      --  Nobody paused the run, or the run has not read that yet.
      Check ("");
      Check (Held_Request);
   end A_Wait_For_A_Quota_Is_Ended;

   procedure A_Run_That_Is_Not_Paused_Is_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Refused (Request : String) is
         F : aliased Fixture;
      begin
         Set_Up (F, Request => Request);
         Fails (F, Args ("exec-a"), "error: exec-a is not paused" & LF);
      end Refused;
   begin
      Refused ("");
      Refused ("{""paused"":false,""since"":""before""}");
      Refused ("not a request");
   end A_Run_That_Is_Not_Paused_Is_An_Error;

   procedure A_Run_That_Is_Not_Recorded_Is_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Request => Held_Request);
      Fails (F, Args ("exec-z"), "error: no execution exec-z" & LF);
      Fails (F, Args ("../exec-a"), "error: no execution ../exec-a" & LF);
   end A_Run_That_Is_Not_Recorded_Is_An_Error;

   procedure A_Run_That_Is_Over_Is_An_Error (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Refused (Status, Pid : String) is
         F : aliased Fixture;
      begin
         Set_Up (F, Status, Pid, Request => Held_Request);
         Fails (F, Args ("exec-a"), "error: exec-a is not running" & LF);
      end Refused;
   begin
      Refused ("completed", Own_Process);
      Refused ("failed", Own_Process);
      --  The record says running, but the program is gone: no process has
      --  this id, and without one recorded nothing answers on the socket.
      Refused ("running", Positive'Image (Positive'Last));
      Refused ("running", "");
   end A_Run_That_Is_Over_Is_An_Error;

   procedure Usage_Errors (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F        : aliased Fixture;
      Synopsis : constant String :=
        "usage: synapse-pipeline resume <execution-id> [--by <name>]" & LF;
   begin
      Set_Up (F, Request => Held_Request);
      Assert
        (Commands.Usage.Synopsis (Commands.Usage.Resume_Help) = Synopsis,
         "the first line of the help");
      Fails (F, Args, Synopsis, 2);
      Fails (F, Args ("exec-a", "--by"), Synopsis, 2);
      Fails (F, Args ("exec-a", "now"), Synopsis, 2);
      Fails (F, Args ("exec-a", "claude", "--by"), Synopsis, 2);
      Fails (F, Args ("--by", "claude", "exec-a"), Synopsis, 2);
      Fails (F, Args ("exec-a", "--by", "claude", "now"), Synopsis, 2);
      Fails
        (F, Args ("exec-a", "--by", "  "),
         "error: the name after --by must be one line of 1 to 120 "
         & "characters, not only spaces" & LF & Synopsis,
         2);
   end Usage_Errors;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Commands.Resume");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Paused_Run_Goes_On'Access,
         "A paused run goes on");
      Register_Routine
        (T, A_Pause_Not_Read_Yet_Is_Taken_Back'Access,
         "A pause the run has not read yet is taken back");
      Register_Routine
        (T, A_Run_That_Is_Not_Paused_Is_An_Error'Access,
         "A run that is not paused is an error");
      Register_Routine
        (T, A_Run_That_Is_Not_Recorded_Is_An_Error'Access,
         "A run that is not recorded is an error");
      Register_Routine
        (T, A_Run_That_Is_Over_Is_An_Error'Access,
         "A run that is over, or whose program is gone, is an error");
      Register_Routine
        (T, Usage_Errors'Access,
         "Usage errors");
      Register_Routine
        (T, A_Wait_For_A_Quota_Is_Ended'Access,
         "A wait for a quota is ended");
   end Register_Tests;

end Synapse.Pipeline.Commands.Resume.Tests;
