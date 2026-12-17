with Ada.Calendar;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Streams.Stream_IO;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with GNAT.OS_Lib;

with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Fake_Process;
with Synapse.Pipeline.Process_Ids;
with Synapse.Test_Scratch;

package body Synapse.Pipeline.System_Process.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  The first tests run programs a POSIX system has; the ones for Windows
   --  run programs it has.
   function Has_Posix return Boolean
   is (Ada.Directories.Exists ("/bin/sh"));

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   --  A shell command as a request.
   function Shell
     (Command : String; Seconds : Positive := 30)
      return Session_Process.Process_Request
   is
      Result : Session_Process.Process_Request;
   begin
      Result.Program := To_Unbounded_String ("sh");
      Result.Arguments.Append (To_Unbounded_String ("-c"));
      Result.Arguments.Append (To_Unbounded_String (Command));
      Result.Timeout_Seconds := Seconds;
      return Result;
   end Shell;

   procedure What_The_Program_Wrote_Is_Returned
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P   : System_Process;
      Got : constant Session_Process.Process_Outcome :=
        P.Run (Shell ("echo out; echo err >&2; exit 3"));
   begin
      if not Has_Posix then
         return;
      end if;
      Assert
        (Got.Started and then not Got.Timed_Out,
         "it ran to its end: started=" & Got.Started'Image & " timed_out="
         & Got.Timed_Out'Image & " problem=" & To_String (Got.Problem));
      Assert
        (Got.Exit_Code = 3
         and then To_String (Got.Output) = "out" & LF
         and then To_String (Got.Errors) = "err" & LF,
         "its exit code and both streams: "
         & Integer'Image (Got.Exit_Code) & To_String (Got.Output));
   end What_The_Program_Wrote_Is_Returned;

   procedure The_Program_Is_Given_Its_Input_Directory_And_Environment
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Scratch : constant Synapse.Test_Scratch.Scratch :=
        Synapse.Test_Scratch.Make_Outside_Git;
      P       : System_Process;
      Request : Session_Process.Process_Request :=
        Shell ("read line; echo ""$line $PIPELINE_PROBE""; pwd");
   begin
      if not Has_Posix then
         return;
      end if;
      Request.Standard_Input := To_Unbounded_String ("from stdin" & LF);
      Request.Environment.Append (To_Unbounded_String ("PIPELINE_PROBE=env"));
      Request.Directory :=
        To_Unbounded_String (Synapse.Test_Scratch.Path (Scratch));
      declare
         Got : constant Session_Process.Process_Outcome := P.Run (Request);
      begin
         Assert
           (Has (To_String (Got.Output), "from stdin env" & LF),
            "stdin and the added variable: " & To_String (Got.Output));
         Assert
           (Has
              (To_String (Got.Output),
               Ada.Strings.Fixed.Trim
                 (Synapse.Test_Scratch.Path (Scratch),
                  Ada.Strings.Right)),
            "the directory: " & To_String (Got.Output));
      end;
      Synapse.Test_Scratch.Remove (Scratch);
   end The_Program_Is_Given_Its_Input_Directory_And_Environment;

   procedure A_Program_That_Is_Not_There_Is_Not_Started
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P       : System_Process;
      Request : Session_Process.Process_Request;
   begin
      if not Has_Posix then
         return;
      end if;
      Request.Program := To_Unbounded_String ("no-such-harness-program");
      declare
         Got : constant Session_Process.Process_Outcome := P.Run (Request);
      begin
         Assert
           (not Got.Started
            and then Has (To_String (Got.Problem), "no-such-harness-program"),
            "it says which: " & To_String (Got.Problem));
      end;
   end A_Program_That_Is_Not_There_Is_Not_Started;

   procedure A_Program_Past_Its_Limit_Is_Stopped_With_What_It_Started
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P       : System_Process;
      Started : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      Got     : constant Session_Process.Process_Outcome :=
        P.Run (Shell ("sleep 60 & wait", Seconds => 1));
      Taken   : constant Duration :=
        Ada.Calendar."-" (Ada.Calendar.Clock, Started);
   begin
      if not Has_Posix then
         return;
      end if;
      Assert (Got.Started and then Got.Timed_Out, "it timed out");
      Assert (Taken < 20.0, "and was stopped, not waited for:" & Taken'Image);
   end A_Program_Past_Its_Limit_Is_Stopped_With_What_It_Started;

   procedure A_Program_Within_Its_Limit_Is_Not_Marked_Timed_Out
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P   : System_Process;
      Got : constant Session_Process.Process_Outcome :=
        P.Run (Shell ("exit 0", Seconds => 30));
   begin
      if not Has_Posix then
         return;
      end if;
      Assert
        (Got.Started and then not Got.Timed_Out and then Got.Exit_Code = 0,
         "it finished in time");
   end A_Program_Within_Its_Limit_Is_Not_Marked_Timed_Out;

   ---------------------------------------------------------------------------
   --  Windows
   ---------------------------------------------------------------------------

   CR : constant Character := Character'Val (13);

   function On_Windows return Boolean is
     (GNAT.OS_Lib.Directory_Separator = '\');

   --  A program with its arguments as a request.
   function Program
     (Name : String; A1, A2, A3 : String := ""; Seconds : Positive := 30)
      return Session_Process.Process_Request
   is
      Result : Session_Process.Process_Request;

      procedure Add (Arg : String) is
      begin
         if Arg /= "" then
            Result.Arguments.Append (To_Unbounded_String (Arg));
         end if;
      end Add;
   begin
      Result.Program := To_Unbounded_String (Name);
      Add (A1);
      Add (A2);
      Add (A3);
      Result.Timeout_Seconds := Seconds;
      return Result;
   end Program;

   procedure On_Windows_What_The_Program_Wrote_Is_Returned
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : System_Process;
   begin
      if not On_Windows then
         return;
      end if;
      declare
         Got : constant Session_Process.Process_Outcome :=
           P.Run
             (Program
                ("cmd.exe", "/c", "echo out& echo err>&2& exit /b 3"));
      begin
         Assert
           (Got.Started and then not Got.Timed_Out,
            "it ran to its end: " & To_String (Got.Problem));
         Assert (Got.Exit_Code = 3, "its exit code:" & Got.Exit_Code'Image);
         Assert
           (Has (To_String (Got.Output), "out")
            and then not Has (To_String (Got.Output), "err"),
            "what it wrote to its output: " & To_String (Got.Output));
         Assert
           (Has (To_String (Got.Errors), "err")
            and then not Has (To_String (Got.Errors), "out"),
            "and to its errors: " & To_String (Got.Errors));
      end;
   end On_Windows_What_The_Program_Wrote_Is_Returned;

   procedure On_Windows_The_Program_Is_Given_Its_Input_And_Surroundings
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Scratch : constant Synapse.Test_Scratch.Scratch :=
        Synapse.Test_Scratch.Make_Outside_Git;
      P : System_Process;
   begin
      if not On_Windows then
         return;
      end if;
      declare
         Asked : Session_Process.Process_Request :=
           Program ("findstr", "^");
      begin
         Asked.Standard_Input := To_Unbounded_String ("from stdin" & LF);
         declare
            Got : constant Session_Process.Process_Outcome := P.Run (Asked);
         begin
            Assert
              (Got.Started and then Has (To_String (Got.Output), "from stdin"),
               "its input reaches it: " & To_String (Got.Output)
               & To_String (Got.Problem));
         end;
      end;
      declare
         Asked : Session_Process.Process_Request :=
           Program ("cmd.exe", "/c", "echo %PIPELINE_PROBE%& cd");
      begin
         Asked.Environment.Append
           (To_Unbounded_String ("PIPELINE_PROBE=env"));
         Asked.Directory :=
           To_Unbounded_String (Synapse.Test_Scratch.Path (Scratch));
         declare
            Got : constant Session_Process.Process_Outcome := P.Run (Asked);
         begin
            Assert
              (Has (To_String (Got.Output), "env"),
               "the variable it was given: " & To_String (Got.Output));
            Assert
              (Has
                 (To_String (Got.Output),
                  Ada.Directories.Simple_Name
                    (Synapse.Test_Scratch.Path (Scratch))),
               "and the directory: " & To_String (Got.Output));
         end;
      end;
   end On_Windows_The_Program_Is_Given_Its_Input_And_Surroundings;

   procedure On_Windows_A_Program_That_Is_Not_There_Is_Not_Started
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : System_Process;
   begin
      if not On_Windows then
         return;
      end if;
      declare
         Got : constant Session_Process.Process_Outcome :=
           P.Run (Program ("no-such-harness-program"));
      begin
         Assert
           (not Got.Started
            and then Has (To_String (Got.Problem), "no-such-harness-program"),
            "it says which: " & To_String (Got.Problem));
      end;
   end On_Windows_A_Program_That_Is_Not_There_Is_Not_Started;

   procedure On_Windows_A_Program_Past_Its_Limit_Is_Stopped
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P : System_Process;
   begin
      if not On_Windows then
         return;
      end if;
      declare
         Started : constant Ada.Calendar.Time := Ada.Calendar.Clock;
         Got     : constant Session_Process.Process_Outcome :=
           P.Run (Program ("ping", "-n", "60", "127.0.0.1", Seconds => 1));
         Taken   : constant Duration :=
           Ada.Calendar."-" (Ada.Calendar.Clock, Started);
      begin
         Assert
           (Got.Started and then Got.Timed_Out,
            "it timed out: " & To_String (Got.Problem));
         Assert
           (Taken < 30.0, "and was stopped, not waited for:" & Taken'Image);
      end;
      declare
         Got : constant Session_Process.Process_Outcome :=
           P.Run (Program ("cmd.exe", "/c", "exit 0", Seconds => 30));
      begin
         Assert
           (Got.Started and then not Got.Timed_Out and then Got.Exit_Code = 0,
            "a program within its limit is not marked timed out");
      end;
   end On_Windows_A_Program_Past_Its_Limit_Is_Stopped;

   procedure On_Windows_A_Command_Script_Is_Run
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Scratch : constant Synapse.Test_Scratch.Scratch :=
        Synapse.Test_Scratch.Make_Outside_Git;
      Script  : constant String :=
        Synapse.Test_Scratch.Path (Scratch) & "\show-argument.cmd";
      File    : Ada.Streams.Stream_IO.File_Type;
      P       : System_Process;
   begin
      if not On_Windows then
         return;
      end if;
      Ada.Streams.Stream_IO.Create
        (File, Ada.Streams.Stream_IO.Out_File, Script);
      String'Write
        (Ada.Streams.Stream_IO.Stream (File),
         "@echo off" & CR & LF & "echo got %1" & CR & LF);
      Ada.Streams.Stream_IO.Close (File);
      declare
         Got : constant Session_Process.Process_Outcome :=
           P.Run (Program (Script, "a b"));
      begin
         Assert
           (Got.Started and then Has (To_String (Got.Output), "got ""a b"""),
            "a script gets its argument as one: " & To_String (Got.Output)
            & To_String (Got.Problem));
      end;
   end On_Windows_A_Command_Script_Is_Run;

   function Read_All (Path : String) return String is
      use Ada.Streams.Stream_IO;
      File : File_Type;
   begin
      Open (File, In_File, Path);
      declare
         Data : String (1 .. Natural (Size (File)));
      begin
         String'Read (Stream (File), Data);
         Close (File);
         return Data;
      end;
   end Read_All;

   procedure Output_Goes_To_The_Path_It_Is_Given
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Scratch : constant Synapse.Test_Scratch.Scratch :=
        Synapse.Test_Scratch.Make_Outside_Git;
      Target  : constant String :=
        Synapse.Test_Scratch.Path (Scratch, "kept.jsonl");
      P       : System_Process;
      Request : Session_Process.Process_Request :=
        Shell ("echo one; echo two");
   begin
      if not Has_Posix then
         return;
      end if;
      Request.Output_Path := To_Unbounded_String (Target);
      declare
         Got : constant Session_Process.Process_Outcome := P.Run (Request);
      begin
         Assert
           (Got.Started
            and then To_String (Got.Output) = "one" & LF & "two" & LF,
            "the outcome still holds the output: " & To_String (Got.Output));
         Assert
           (Ada.Directories.Exists (Target)
            and then Read_All (Target) = "one" & LF & "two" & LF,
            "the file is kept with both lines");
      end;
      Synapse.Test_Scratch.Remove (Scratch);
   end Output_Goes_To_The_Path_It_Is_Given;

   procedure A_Second_Run_Appends_To_The_Output_Path
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Scratch : constant Synapse.Test_Scratch.Scratch :=
        Synapse.Test_Scratch.Make_Outside_Git;
      Target  : constant String :=
        Synapse.Test_Scratch.Path (Scratch, "session.jsonl");
      P       : System_Process;
      First   : Session_Process.Process_Request := Shell ("echo first");
      Second  : Session_Process.Process_Request := Shell ("echo second");
   begin
      if not Has_Posix then
         return;
      end if;
      First.Output_Path := To_Unbounded_String (Target);
      Second.Output_Path := To_Unbounded_String (Target);
      Second.Append_Output := True;
      declare
         Got_First  : constant Session_Process.Process_Outcome :=
           P.Run (First);
         Got_Second : constant Session_Process.Process_Outcome :=
           P.Run (Second);
      begin
         Assert
           (To_String (Got_First.Output) = "first" & LF,
            "the first outcome: " & To_String (Got_First.Output));
         Assert
           (Got_Second.Started
            and then To_String (Got_Second.Output) = "second" & LF,
            "the second outcome holds only the second output: "
            & To_String (Got_Second.Output));
         Assert
           (Read_All (Target) = "first" & LF & "second" & LF,
            "the file holds both outputs in order: " & Read_All (Target));
      end;
      Synapse.Test_Scratch.Remove (Scratch);
   end A_Second_Run_Appends_To_The_Output_Path;

   function Entries_In (Dir : String) return Natural is
      Search : Ada.Directories.Search_Type;
      Item   : Ada.Directories.Directory_Entry_Type;
      Count  : Natural := 0;
   begin
      Ada.Directories.Start_Search
        (Search, Dir, "",
         [Ada.Directories.Ordinary_File => True, others => False]);
      while Ada.Directories.More_Entries (Search) loop
         Ada.Directories.Get_Next_Entry (Search, Item);
         Count := Count + 1;
      end loop;
      Ada.Directories.End_Search (Search);
      return Count;
   end Entries_In;

   --  Runs the request with TMPDIR pointing at an empty directory, and
   --  says how many files the run left in it.
   function Left_In_Temp
     (Scratch : Synapse.Test_Scratch.Scratch;
      Request : Session_Process.Process_Request;
      Got     : out Session_Process.Process_Outcome) return Natural
   is
      Temp : constant String := Synapse.Test_Scratch.Path (Scratch, "tmp");
      Had  : constant Boolean := Ada.Environment_Variables.Exists ("TMPDIR");
      Old  : constant String :=
        (if Had then Ada.Environment_Variables.Value ("TMPDIR") else "");
      P    : System_Process;
   begin
      Ada.Directories.Create_Path (Temp);
      Ada.Environment_Variables.Set ("TMPDIR", Temp);
      Got := P.Run (Request);
      if Had then
         Ada.Environment_Variables.Set ("TMPDIR", Old);
      else
         Ada.Environment_Variables.Clear ("TMPDIR");
      end if;
      return Entries_In (Temp);
   exception
      when others =>
         if Had then
            Ada.Environment_Variables.Set ("TMPDIR", Old);
         else
            Ada.Environment_Variables.Clear ("TMPDIR");
         end if;
         raise;
   end Left_In_Temp;

   procedure A_Run_Without_A_Path_Leaves_No_File
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Scratch : constant Synapse.Test_Scratch.Scratch :=
        Synapse.Test_Scratch.Make_Outside_Git;
      Got     : Session_Process.Process_Outcome;
   begin
      if not Has_Posix then
         return;
      end if;
      Assert
        (Left_In_Temp (Scratch, Shell ("echo one"), Got) = 0
         and then Got.Started
         and then To_String (Got.Output) = "one" & LF,
         "no temporary file is left behind");
      Synapse.Test_Scratch.Remove (Scratch);
   end A_Run_Without_A_Path_Leaves_No_File;

   procedure Too_Much_Output_Does_Not_Keep_The_File
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Scratch : constant Synapse.Test_Scratch.Scratch :=
        Synapse.Test_Scratch.Make_Outside_Git;
      Target  : constant String :=
        Synapse.Test_Scratch.Path (Scratch, "big.jsonl");
      Request : Session_Process.Process_Request :=
        Shell ("head -c 70000000 /dev/zero");
      Got     : Session_Process.Process_Outcome;
   begin
      if not Has_Posix then
         return;
      end if;
      Request.Output_Path := To_Unbounded_String (Target);
      Assert
        (Left_In_Temp (Scratch, Request, Got) = 0
         and then not Got.Started,
         "the run is reported as not started");
      Assert
        (not Ada.Directories.Exists (Target),
         "the oversized file is not kept");
      Synapse.Test_Scratch.Remove (Scratch);
   end Too_Much_Output_Does_Not_Keep_The_File;

   ---------------------------------------------------------------------------
   --  Watching
   ---------------------------------------------------------------------------

   --  Keeps what it is shown. Says Stop once it has seen Stop_At, when that
   --  is not empty, and raises at every look when Raises.
   type Recording_Watcher is limited new Session_Process.Watcher with record
      Stop_At  : Unbounded_String;
      Raises   : Boolean := False;
      Looks    : Natural := 0;
      Last_Pid : Natural := 0;
      Pieces   : Synapse.Core.Text_Lists.Vector;
      Seen     : Unbounded_String;
   end record;

   overriding
   function Look
     (W : in out Recording_Watcher; Pid : Natural; Written : String)
      return Session_Process.Verdict;

   overriding
   function Look
     (W : in out Recording_Watcher; Pid : Natural; Written : String)
      return Session_Process.Verdict is
   begin
      W.Looks := W.Looks + 1;
      W.Last_Pid := Natural'Max (W.Last_Pid, Pid);
      if Written /= "" then
         W.Pieces.Append (To_Unbounded_String (Written));
         Append (W.Seen, Written);
      end if;
      if W.Raises then
         raise Program_Error with "a watcher that fails";
      end if;
      return
        (if Length (W.Stop_At) > 0
           and then Has (To_String (W.Seen), To_String (W.Stop_At))
         then Session_Process.Stop else Session_Process.Go_On);
   end Look;

   procedure A_Watcher_Stops_A_Program_With_What_It_Started
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Scratch : constant Synapse.Test_Scratch.Scratch :=
        Synapse.Test_Scratch.Make_Outside_Git;
      Late    : constant String :=
        Synapse.Test_Scratch.Path (Scratch, "late");
      Watcher : aliased Recording_Watcher;
      Request : Session_Process.Process_Request :=
        Shell ("(sleep 6; : >'" & Late & "') & echo begun; wait",
               Seconds => 60);
      Started : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      Got     : Session_Process.Process_Outcome;
      Taken   : Duration;
   begin
      if not Has_Posix then
         return;
      end if;
      Watcher.Stop_At := To_Unbounded_String ("begun");
      Request.Watch := Watcher'Unchecked_Access;
      Assert
        (Left_In_Temp (Scratch, Request, Got) = 0,
         "no temporary file is left behind");
      Taken := Ada.Calendar."-" (Ada.Calendar.Clock, Started);
      Assert
        (Got.Started and then Got.Stopped and then not Got.Timed_Out,
         "it was stopped by its watcher and not by its limit: stopped="
         & Got.Stopped'Image & " timed_out=" & Got.Timed_Out'Image);
      Assert
        (To_String (Got.Output) = "begun" & LF,
         "what it wrote is kept: " & To_String (Got.Output));
      Assert (Taken < 6.0, "it was not waited for:" & Taken'Image);
      delay Duration'Max (0.0, 8.0 - Taken);
      Assert
        (not Ada.Directories.Exists (Late),
         "what it started was stopped with it");
      Synapse.Test_Scratch.Remove (Scratch);
   end A_Watcher_Stops_A_Program_With_What_It_Started;

   procedure A_Watcher_Is_Shown_All_The_Output_In_Pieces
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Scratch : constant Synapse.Test_Scratch.Scratch :=
        Synapse.Test_Scratch.Make_Outside_Git;
      Target  : constant String :=
        Synapse.Test_Scratch.Path (Scratch, "watched.jsonl");
      P       : System_Process;
      Watcher : aliased Recording_Watcher;
      First   : Session_Process.Process_Request := Shell ("echo before");
      Second  : Session_Process.Process_Request :=
        Shell ("echo $$; sleep 3; echo two; exit 4");
   begin
      if not Has_Posix then
         return;
      end if;
      First.Output_Path := To_Unbounded_String (Target);
      Second.Output_Path := To_Unbounded_String (Target);
      Second.Append_Output := True;
      Second.Watch := Watcher'Unchecked_Access;
      declare
         Before : constant Session_Process.Process_Outcome := P.Run (First);
         Got    : constant Session_Process.Process_Outcome := P.Run (Second);
         Pid    : constant String :=
           Ada.Strings.Fixed.Trim (Watcher.Last_Pid'Image, Ada.Strings.Both);
      begin
         Assert (Before.Started, "the first program ran");
         Assert
           (Got.Started and then Got.Exit_Code = 4
            and then not Got.Stopped and then not Got.Timed_Out,
            "it ended by itself:" & Got.Exit_Code'Image);
         Assert
           (Watcher.Seen = Got.Output
            and then To_String (Got.Output) = Pid & LF & "two" & LF,
            "the pieces are the output of this program, whose first line is "
            & "the process id the watcher was given: "
            & To_String (Watcher.Seen) & " pid " & Pid);
         Assert
           (Natural (Watcher.Pieces.Length) = 2 and then Watcher.Looks >= 3,
            "each line was shown when it was there, and it was looked at "
            & "without new output too:" & Watcher.Looks'Image);
      end;
      Synapse.Test_Scratch.Remove (Scratch);
   end A_Watcher_Is_Shown_All_The_Output_In_Pieces;

   procedure The_Limit_Holds_With_A_Watcher (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      P       : System_Process;
      Watcher : aliased Recording_Watcher;
      Request : Session_Process.Process_Request :=
        Shell ("sleep 60 & wait", Seconds => 2);
      Started : constant Ada.Calendar.Time := Ada.Calendar.Clock;
   begin
      if not Has_Posix then
         return;
      end if;
      Request.Watch := Watcher'Unchecked_Access;
      declare
         Got : constant Session_Process.Process_Outcome := P.Run (Request);
      begin
         Assert
           (Got.Timed_Out and then not Got.Stopped,
            "it was stopped by its limit");
         Assert
           (Ada.Calendar."-" (Ada.Calendar.Clock, Started) < 20.0,
            "and not waited for");
      end;
   end The_Limit_Holds_With_A_Watcher;

   procedure A_Watcher_That_Raises_Ends_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P       : System_Process;
      Watcher : aliased Recording_Watcher;
      Request : Session_Process.Process_Request :=
        Shell ("echo one; sleep 3; echo two");
   begin
      if not Has_Posix then
         return;
      end if;
      Watcher.Raises := True;
      Request.Watch := Watcher'Unchecked_Access;
      declare
         Got : constant Session_Process.Process_Outcome := P.Run (Request);
      begin
         Assert
           (Got.Started and then not Got.Stopped and then not Got.Timed_Out
            and then Got.Exit_Code = 0
            and then To_String (Got.Output) = "one" & LF & "two" & LF,
            "the program ran to its end: " & To_String (Got.Output));
         Assert
           (Watcher.Looks >= 2,
            "and the watcher was still called:" & Watcher.Looks'Image);
      end;
   end A_Watcher_That_Raises_Ends_Nothing;

   procedure On_Windows_A_Program_Is_Watched (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      P : System_Process;
   begin
      if not On_Windows then
         return;
      end if;
      declare
         Watcher : aliased Recording_Watcher;
         Asked   : Session_Process.Process_Request :=
           Program ("ping", "-n", "60", "127.0.0.1", Seconds => 50);
         Started : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      begin
         Watcher.Stop_At := To_Unbounded_String ("127.0.0.1");
         Asked.Watch := Watcher'Unchecked_Access;
         declare
            Got : constant Session_Process.Process_Outcome := P.Run (Asked);
         begin
            Assert
              (Got.Started and then Got.Stopped and then not Got.Timed_Out,
               "the watcher stopped it: " & To_String (Got.Problem));
            Assert
              (Ada.Calendar."-" (Ada.Calendar.Clock, Started) < 30.0,
               "and it was not waited for");
            Assert (Watcher.Last_Pid > 0, "the watcher got its process id");
         end;
      end;
      declare
         Watcher : aliased Recording_Watcher;
         Asked   : Session_Process.Process_Request :=
           Program ("ping", "-n", "4", "127.0.0.1");
      begin
         Asked.Watch := Watcher'Unchecked_Access;
         declare
            Got : constant Session_Process.Process_Outcome := P.Run (Asked);
         begin
            Assert
              (Got.Started and then not Got.Stopped
               and then not Got.Timed_Out,
               "it ended by itself: " & To_String (Got.Problem));
            Assert
              (Length (Got.Output) > 0 and then Watcher.Seen = Got.Output,
               "the pieces add up to the output: "
               & To_String (Watcher.Seen));
         end;
      end;
      declare
         Watcher : aliased Recording_Watcher;
         Asked   : Session_Process.Process_Request :=
           Program ("ping", "-n", "60", "127.0.0.1", Seconds => 2);
      begin
         Asked.Watch := Watcher'Unchecked_Access;
         declare
            Got : constant Session_Process.Process_Outcome := P.Run (Asked);
         begin
            Assert
              (Got.Timed_Out and then not Got.Stopped,
               "the limit holds with a watcher");
         end;
      end;
   end On_Windows_A_Program_Is_Watched;

   procedure The_Fake_Shows_A_Watcher_Its_Pieces
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      P       : Fake_Process.Fake_Process;
      Watcher : aliased Recording_Watcher;
      Request : Session_Process.Process_Request;
      Pieces  : Synapse.Core.Text_Lists.Vector;
   begin
      Pieces.Append (To_Unbounded_String ("one"));
      Pieces.Append (To_Unbounded_String ("two"));
      Pieces.Append (To_Unbounded_String ("three"));
      for Run in 1 .. 2 loop
         P.Written.Append (Pieces);
         P.Outcomes.Append (Fake_Process.Exited ("onetwothree"));
      end loop;
      Request.Watch := Watcher'Unchecked_Access;
      declare
         Got : constant Session_Process.Process_Outcome := P.Run (Request);
      begin
         Assert
           (not Got.Stopped and then Watcher.Seen = Got.Output
            and then Watcher.Looks = 3
            and then Watcher.Last_Pid = Fake_Process.Pid,
            "each piece is one look: " & To_String (Watcher.Seen));
      end;
      Watcher.Seen := Null_Unbounded_String;
      Watcher.Stop_At := To_Unbounded_String ("two");
      declare
         Got : constant Session_Process.Process_Outcome := P.Run (Request);
      begin
         Assert
           (Got.Started and then Got.Stopped
            and then To_String (Got.Output) = "onetwo",
            "a stopped program wrote the pieces so far: "
            & To_String (Got.Output));
      end;
   end The_Fake_Shows_A_Watcher_Its_Pieces;

   procedure The_Process_Id_Is_Above_Zero_And_Stays_The_Same
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      First  : constant Positive := Process_Ids.Current;
      Second : constant Positive := Process_Ids.Current;
   begin
      Assert (First > 0, "the process id is above 0: " & First'Image);
      Assert
        (First = Second,
         "the process id is the same on two calls: " & First'Image & " and "
         & Second'Image);
   end The_Process_Id_Is_Above_Zero_And_Stays_The_Same;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.System_Process");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, What_The_Program_Wrote_Is_Returned'Access,
         "What the program wrote is returned");
      Register_Routine
        (T, Output_Goes_To_The_Path_It_Is_Given'Access,
         "Output goes to the path it is given");
      Register_Routine
        (T, A_Second_Run_Appends_To_The_Output_Path'Access,
         "A second run appends to the output path");
      Register_Routine
        (T, A_Run_Without_A_Path_Leaves_No_File'Access,
         "A run without an output path leaves no file");
      Register_Routine
        (T, Too_Much_Output_Does_Not_Keep_The_File'Access,
         "Too much output does not keep the file");
      Register_Routine
        (T, The_Program_Is_Given_Its_Input_Directory_And_Environment'Access,
         "The program is given its input, directory and environment");
      Register_Routine
        (T, A_Program_That_Is_Not_There_Is_Not_Started'Access,
         "A program that is not there is not started");
      Register_Routine
        (T, A_Program_Past_Its_Limit_Is_Stopped_With_What_It_Started'Access,
         "A program past its limit is stopped with what it started");
      Register_Routine
        (T, A_Program_Within_Its_Limit_Is_Not_Marked_Timed_Out'Access,
         "A program within its limit is not marked timed out");
      Register_Routine
        (T, On_Windows_What_The_Program_Wrote_Is_Returned'Access,
         "On Windows what the program wrote is returned");
      Register_Routine
        (T, On_Windows_The_Program_Is_Given_Its_Input_And_Surroundings'Access,
         "On Windows the program is given its input, directory and "
         & "environment");
      Register_Routine
        (T, On_Windows_A_Program_That_Is_Not_There_Is_Not_Started'Access,
         "On Windows a program that is not there is not started");
      Register_Routine
        (T, On_Windows_A_Program_Past_Its_Limit_Is_Stopped'Access,
         "On Windows a program past its limit is stopped");
      Register_Routine
        (T, On_Windows_A_Command_Script_Is_Run'Access,
         "On Windows a command script is run");
      Register_Routine
        (T, A_Watcher_Stops_A_Program_With_What_It_Started'Access,
         "A watcher stops a program with what it started");
      Register_Routine
        (T, A_Watcher_Is_Shown_All_The_Output_In_Pieces'Access,
         "A watcher is shown all the output in pieces");
      Register_Routine
        (T, The_Limit_Holds_With_A_Watcher'Access,
         "The limit holds with a watcher");
      Register_Routine
        (T, A_Watcher_That_Raises_Ends_Nothing'Access,
         "A watcher that raises ends nothing");
      Register_Routine
        (T, On_Windows_A_Program_Is_Watched'Access,
         "On Windows a program is watched");
      Register_Routine
        (T, The_Fake_Shows_A_Watcher_Its_Pieces'Access,
         "The fake shows a watcher its pieces");
      Register_Routine
        (T, The_Process_Id_Is_Above_Zero_And_Stays_The_Same'Access,
         "The process id is above 0 and stays the same");
   end Register_Tests;

end Synapse.Pipeline.System_Process.Tests;
