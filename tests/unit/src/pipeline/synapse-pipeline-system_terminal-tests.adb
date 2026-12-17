with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

with GNAT.OS_Lib;
with GNAT.Sockets;

with AUnit.Assertions;

with Synapse.Test_Scratch;
with Synapse.Test_Terminals;

package body Synapse.Pipeline.System_Terminal.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   --  The tests run the programs a POSIX system has, or the ones Windows has.
   function On_Windows return Boolean is
     (GNAT.OS_Lib.Directory_Separator = '\');

   function Has_Posix return Boolean
   is (not On_Windows and then Ada.Directories.Exists ("/bin/sh"));

   --  Whether the programs the tests run are there.
   function Can_Run return Boolean is (Has_Posix or else On_Windows);

   --  The command interpreter of the system, run with a command.
   function Shell
     (Posix : String; Windows : String := "")
      return Session_Process.Process_Request
   is
      Result : Session_Process.Process_Request;
   begin
      if On_Windows then
         Result.Program := To_Unbounded_String ("cmd.exe");
         Result.Arguments.Append (To_Unbounded_String ("/c"));
         Result.Arguments.Append
           (To_Unbounded_String (if Windows = "" then Posix else Windows));
      else
         Result.Program := To_Unbounded_String ("sh");
         Result.Arguments.Append (To_Unbounded_String ("-c"));
         Result.Arguments.Append (To_Unbounded_String (Posix));
      end if;
      return Result;
   end Shell;

   --  The program's progress once it has ended, or what it was after about
   --  five seconds.
   function Ended
     (T : in out System_Terminal; Id : Terminal_Process.Handle)
      return Terminal_Process.Progress is
   begin
      for Tenth in 1 .. 50 loop
         if not T.Look (Id).Running then
            return T.Look (Id);
         end if;
         delay 0.1;
      end loop;
      return (Running => True);
   end Ended;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   function Read_File (Path : String) return String is
      File : Ada.Text_IO.File_Type;
      Line : String (1 .. 4096);
      Last : Natural;
   begin
      Ada.Text_IO.Open (File, Ada.Text_IO.In_File, Path);
      Ada.Text_IO.Get_Line (File, Line, Last);
      Ada.Text_IO.Close (File);
      return Line (1 .. Last);
   end Read_File;

   procedure A_Program_Is_Watched_Until_It_Ends (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Terminal : System_Terminal;
   begin
      if not Can_Run then
         return;
      end if;
      declare
         Made : constant Terminal_Process.Launch :=
           Terminal.Start (Shell ("exit 3"));
      begin
         Assert (Made.Started, "it is started");
         declare
            Done : constant Terminal_Process.Progress :=
              Ended (Terminal, Made.Id);
         begin
            Assert
              (not Done.Running and then Done.Exit_Code = 3,
               "it ends with its own exit code");
            Assert
              (not Terminal.Look (Made.Id).Running,
               "and a look after that says it ended");
         end;
      end;
   end A_Program_Is_Watched_Until_It_Ends;

   procedure A_Program_That_Runs_Is_Stopped (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Terminal : System_Terminal;
   begin
      if not Can_Run then
         return;
      end if;
      declare
         Made : constant Terminal_Process.Launch :=
           Terminal.Start (Shell ("sleep 30", "ping -n 60 127.0.0.1 >nul"));
      begin
         Assert (Made.Started, "it is started");
         Assert (Terminal.Look (Made.Id).Running, "and still running");
         Terminal.Stop (Made.Id);
         Assert
           (not Terminal.Look (Made.Id).Running,
            "asked to stop, it has ended when Stop returns");
      end;
   end A_Program_That_Runs_Is_Stopped;

   procedure The_Program_Is_Given_Its_Directory_And_Environment
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Scratch  : constant Synapse.Test_Scratch.Scratch :=
        Synapse.Test_Scratch.Make_Outside_Git;
      Terminal : System_Terminal;
      Out_File : constant String :=
        Synapse.Test_Scratch.Path (Scratch, "out.txt");
      Request  : Session_Process.Process_Request :=
        Shell
          ("echo ""$PIPELINE_PROBE $(pwd)"" > " & Out_File,
           "echo %PIPELINE_PROBE% %CD%> " & Out_File);
   begin
      if not Can_Run then
         return;
      end if;
      Request.Environment.Append (To_Unbounded_String ("PIPELINE_PROBE=env"));
      Request.Directory :=
        To_Unbounded_String (Synapse.Test_Scratch.Path (Scratch));
      declare
         Made : constant Terminal_Process.Launch := Terminal.Start (Request);
      begin
         Assert (Made.Started, "it is started");
         Assert (not Ended (Terminal, Made.Id).Running, "and it ends");
         Assert
           (Ada.Strings.Fixed.Index (Read_File (Out_File), "env ") = 1
            and then Has
                       (Read_File (Out_File),
                        Ada.Directories.Simple_Name
                          (Synapse.Test_Scratch.Path (Scratch))),
            "the added variable and the directory: " & Read_File (Out_File));
      end;
      Synapse.Test_Scratch.Remove (Scratch);
   end The_Program_Is_Given_Its_Directory_And_Environment;

   procedure A_Command_Line_That_Is_Too_Long_Is_Not_Started
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Terminal : System_Terminal;
      Request  : Session_Process.Process_Request := Shell ("exit 0");
   begin
      if not On_Windows then
         return;
      end if;
      Request.Arguments.Append
        (To_Unbounded_String ([1 .. 40_000 => 'x']));
      declare
         Made : constant Terminal_Process.Launch := Terminal.Start (Request);
      begin
         Assert
           (not Made.Started
            and then Has (To_String (Made.Problem), "more than Windows takes"),
            "a prompt that cannot be an argument is refused, and says why");
      end;
   end A_Command_Line_That_Is_Too_Long_Is_Not_Started;

   procedure A_Program_That_Is_Not_There_Is_Not_Started
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Terminal : System_Terminal;
      Request  : Session_Process.Process_Request;
   begin
      if not Can_Run then
         return;
      end if;
      Request.Program := To_Unbounded_String ("no-such-program-for-sessions");
      declare
         Made : constant Terminal_Process.Launch := Terminal.Start (Request);
      begin
         Assert
           (not Made.Started
            and then Ada.Strings.Fixed.Index
                       (To_String (Made.Problem),
                        "no-such-program-for-sessions") > 0,
            "it says which program was not found");
      end;
   end A_Program_That_Is_Not_There_Is_Not_Started;

   procedure Type_In (Descriptor : Integer; Text : String) is
      Written : constant Integer :=
        GNAT.OS_Lib.Write
          (GNAT.OS_Lib.File_Descriptor (Descriptor), Text'Address,
           Text'Length);
   begin
      Assert (Written = Text'Length, "the input is written");
   end Type_In;

   procedure Close (Descriptor : Integer) is
   begin
      GNAT.OS_Lib.Close (GNAT.OS_Lib.File_Descriptor (Descriptor));
   end Close;

   --  The next line the terminal reads, in brackets, or `end` at the end of
   --  the input.
   function Next_Line (Terminal : in out System_Terminal) return String is
      Line : constant Synapse.Core.Optional_Text.Option := Terminal.Read_Line;
   begin
      return
        (if Line.Found then "[" & To_String (Line.Value) & "]" else "end");
   end Next_Line;

   procedure Lines_Are_Read_Until_The_Input_Ends (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Terminal       : System_Terminal;
      Reader, Writer : Integer;
   begin
      if not Synapse.Test_Terminals.Available then
         return;
      end if;
      Synapse.Test_Terminals.Open_Pipe (Reader, Writer);
      Terminal.Input := Reader;
      Type_In (Writer, "yes" & ASCII.LF & "no" & ASCII.CR & ASCII.LF);
      Type_In (Writer, ASCII.LF & "last");
      Close (Writer);
      --  A pipe is not a terminal: nothing of it is discarded, with a program
      --  started before or without.
      Terminal.Ready_For_Answer;
      declare
         Made : constant Terminal_Process.Launch :=
           Terminal.Start (Shell ("exit 0"));
      begin
         Assert (Made.Started, "it is started");
         Assert (not Ended (Terminal, Made.Id).Running, "and it ends");
      end;
      Terminal.Ready_For_Answer;
      Assert (Next_Line (Terminal) = "[yes]", "the first line");
      Assert (Next_Line (Terminal) = "[no]", "without a carriage return");
      Assert (Next_Line (Terminal) = "[]", "an empty line is a line");
      Assert (Next_Line (Terminal) = "[last]", "so is one with no line end");
      Assert (Next_Line (Terminal) = "end", "then the input ends");
      Assert (Next_Line (Terminal) = "end", "and stays ended");
      Close (Reader);
   end Lines_Are_Read_Until_The_Input_Ends;

   procedure A_Read_Waits_On_An_Input_That_Does_Not_Block
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      if not Synapse.Test_Terminals.Available then
         return;
      end if;
      declare
         Terminal       : System_Terminal;
         Reader, Writer : GNAT.Sockets.Socket_Type;
         Option         : GNAT.Sockets.Request_Type :=
           (Name => GNAT.Sockets.Non_Blocking_IO, Enabled => True);
      begin
         GNAT.Sockets.Create_Socket_Pair
           (Reader, Writer, GNAT.Sockets.Family_Unix);
         GNAT.Sockets.Control_Socket (Reader, Option);
         Terminal.Input := GNAT.Sockets.To_C (Reader);
         declare
            task Later;
            task body Later is
            begin
               delay 0.3;
               Type_In (GNAT.Sockets.To_C (Writer), "late" & ASCII.LF);
            end Later;
         begin
            Assert
              (Next_Line (Terminal) = "[late]",
               "an input with nothing yet is not an ended one");
         end;
         GNAT.Sockets.Close_Socket (Reader);
         GNAT.Sockets.Close_Socket (Writer);
      end;
   end A_Read_Waits_On_An_Input_That_Does_Not_Block;

   --  Runs a shell command on another terminal object, so the one under test
   --  keeps what it kept.
   procedure Run_Shell (Command : String) is
      Other : System_Terminal;
      Made  : constant Terminal_Process.Launch :=
        Other.Start (Shell (Command));
   begin
      Assert (Made.Started, "it is started: " & Command);
      declare
         Done : constant Terminal_Process.Progress := Ended (Other, Made.Id);
      begin
         Assert
           (not Done.Running and then Done.Exit_Code = 0,
            "it succeeds: " & Command);
      end;
   end Run_Shell;

   --  How long a terminal is given to take in what was typed.
   Typing : constant Duration := 0.2;

   procedure A_Terminal_Gets_Its_Mode_Back_And_Loses_What_Was_Typed
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      if not Synapse.Test_Terminals.Available then
         return;
      end if;
      declare
         Scratch       : constant Synapse.Test_Scratch.Scratch :=
           Synapse.Test_Scratch.Make_Outside_Git;
         Before        : constant String :=
           Synapse.Test_Scratch.Path (Scratch, "before.txt");
         Changed       : constant String :=
           Synapse.Test_Scratch.Path (Scratch, "changed.txt");
         After         : constant String :=
           Synapse.Test_Scratch.Path (Scratch, "after.txt");
         Terminal      : System_Terminal;
         Master, Slave : Integer;
         Path          : Unbounded_String;
      begin
         Synapse.Test_Terminals.Open_Terminal (Master, Slave, Path);
         Terminal.Input := Slave;
         Run_Shell ("stty -g < " & To_String (Path) & " > " & Before);
         declare
            Made : constant Terminal_Process.Launch :=
              Terminal.Start
                (Shell ("stty raw -echo < " & To_String (Path)));
         begin
            Assert (Made.Started, "it is started");
            Assert (not Ended (Terminal, Made.Id).Running, "and it ends");
         end;
         Run_Shell ("stty -g < " & To_String (Path) & " > " & Changed);
         Assert
           (Read_File (Changed) /= Read_File (Before),
            "the program changed the mode");
         Type_In (Master, "typed ahead" & ASCII.LF);
         delay Typing;

         Terminal.Ready_For_Answer;
         Run_Shell ("stty -g < " & To_String (Path) & " > " & After);
         Assert
           (Read_File (After) = Read_File (Before),
            "the mode from before the program is back: " & Read_File (After));
         Type_In (Master, "answer" & ASCII.LF);
         Assert
           (Next_Line (Terminal) = "[answer]",
            "only what is typed from now on is read");
         Close (Master);
         Assert (Next_Line (Terminal) = "end", "a terminal that has gone");
         Close (Slave);
         Synapse.Test_Scratch.Remove (Scratch);
      end;
   end A_Terminal_Gets_Its_Mode_Back_And_Loses_What_Was_Typed;

   procedure The_Mode_From_Before_The_First_Program_Is_Given_Back
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      if not Synapse.Test_Terminals.Available then
         return;
      end if;
      declare
         Scratch       : constant Synapse.Test_Scratch.Scratch :=
           Synapse.Test_Scratch.Make_Outside_Git;
         Before        : constant String :=
           Synapse.Test_Scratch.Path (Scratch, "before.txt");
         After         : constant String :=
           Synapse.Test_Scratch.Path (Scratch, "after.txt");
         Terminal      : System_Terminal;
         Master, Slave : Integer;
         Path          : Unbounded_String;

         procedure Run_Program (Command : String) is
            Made : constant Terminal_Process.Launch :=
              Terminal.Start (Shell (Command));
         begin
            Assert (Made.Started, "it is started: " & Command);
            Assert (not Ended (Terminal, Made.Id).Running, "and it ends");
         end Run_Program;
      begin
         Synapse.Test_Terminals.Open_Terminal (Master, Slave, Path);
         Terminal.Input := Slave;
         Run_Shell ("stty -g < " & To_String (Path) & " > " & Before);
         --  The first leaves the terminal raw, and the second starts so.
         Run_Program ("stty raw -echo < " & To_String (Path));
         Run_Program ("exit 0");

         Terminal.Ready_For_Answer;
         Run_Shell ("stty -g < " & To_String (Path) & " > " & After);
         Assert
           (Read_File (After) = Read_File (Before),
            "the mode from before the first program is back: "
            & Read_File (After));
         Close (Master);
         Close (Slave);
         Synapse.Test_Scratch.Remove (Scratch);
      end;
   end The_Mode_From_Before_The_First_Program_Is_Given_Back;

   procedure Typed_Input_Is_Discarded_With_No_Program_Before
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      if not Synapse.Test_Terminals.Available then
         return;
      end if;
      declare
         Terminal      : System_Terminal;
         Master, Slave : Integer;
         Path          : Unbounded_String;
      begin
         Synapse.Test_Terminals.Open_Terminal (Master, Slave, Path);
         Terminal.Input := Slave;
         --  Nothing reads what the terminal would echo.
         Run_Shell ("stty -echo < " & To_String (Path));
         Type_In (Master, "typed ahead" & ASCII.LF);
         delay Typing;
         Terminal.Ready_For_Answer;
         Type_In (Master, "answer" & ASCII.LF);
         Assert (Next_Line (Terminal) = "[answer]", "the line typed after");
         Close (Master);
         Close (Slave);
      end;
   end Typed_Input_Is_Discarded_With_No_Program_Before;

   procedure Standard_Error_Is_A_Terminal_Only_When_It_Is_One
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      if not Synapse.Test_Terminals.Available then
         return;
      end if;
      declare
         Terminal       : System_Terminal;
         Reader, Writer : Integer;
         Master, Slave  : Integer;
         Path           : Unbounded_String;
      begin
         Synapse.Test_Terminals.Open_Pipe (Reader, Writer);
         Terminal.Error := Writer;
         Assert (not Terminal.Error_Is_Terminal, "a pipe is not a terminal");
         Synapse.Test_Terminals.Open_Terminal (Master, Slave, Path);
         Terminal.Error := Slave;
         Assert (Terminal.Error_Is_Terminal, "a pseudo-terminal is one");
         Close (Reader);
         Close (Writer);
         Close (Master);
         Close (Slave);
      end;
   end Standard_Error_Is_A_Terminal_Only_When_It_Is_One;

   procedure Standard_Output_Is_A_Terminal_Only_When_It_Is_One
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      if not Synapse.Test_Terminals.Available then
         return;
      end if;
      declare
         Terminal       : System_Terminal;
         Reader, Writer : Integer;
         Master, Slave  : Integer;
         Path           : Unbounded_String;
      begin
         Synapse.Test_Terminals.Open_Pipe (Reader, Writer);
         Synapse.Test_Terminals.Open_Terminal (Master, Slave, Path);
         Terminal.Error := Slave;
         Terminal.Output := Writer;
         Assert (not Terminal.Output_Is_Terminal, "a pipe is not a terminal");
         Terminal.Error := Writer;
         Terminal.Output := Slave;
         Assert (Terminal.Output_Is_Terminal, "a pseudo-terminal is one");
         Close (Reader);
         Close (Writer);
         Close (Master);
         Close (Slave);
      end;
   end Standard_Output_Is_A_Terminal_Only_When_It_Is_One;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.System_Terminal");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Program_Is_Watched_Until_It_Ends'Access,
         "A program is watched until it ends");
      Register_Routine
        (T, A_Program_That_Runs_Is_Stopped'Access,
         "A program that runs is stopped");
      Register_Routine
        (T, The_Program_Is_Given_Its_Directory_And_Environment'Access,
         "The program is given its directory and environment");
      Register_Routine
        (T, A_Command_Line_That_Is_Too_Long_Is_Not_Started'Access,
         "A command line that is too long is not started");
      Register_Routine
        (T, A_Program_That_Is_Not_There_Is_Not_Started'Access,
         "A program that is not there is not started");
      Register_Routine
        (T, Lines_Are_Read_Until_The_Input_Ends'Access,
         "Lines are read until the input ends");
      Register_Routine
        (T, A_Read_Waits_On_An_Input_That_Does_Not_Block'Access,
         "A read waits on an input that does not block");
      Register_Routine
        (T, A_Terminal_Gets_Its_Mode_Back_And_Loses_What_Was_Typed'Access,
         "A terminal gets its mode back and loses what was typed");
      Register_Routine
        (T, The_Mode_From_Before_The_First_Program_Is_Given_Back'Access,
         "The mode from before the first program is given back");
      Register_Routine
        (T, Typed_Input_Is_Discarded_With_No_Program_Before'Access,
         "Typed input is discarded with no program before");
      Register_Routine
        (T, Standard_Error_Is_A_Terminal_Only_When_It_Is_One'Access,
         "Standard error is a terminal only when it is one");
      Register_Routine
        (T, Standard_Output_Is_A_Terminal_Only_When_It_Is_One'Access,
         "Standard output is a terminal only when it is one");
   end Register_Tests;

end Synapse.Pipeline.System_Terminal.Tests;
