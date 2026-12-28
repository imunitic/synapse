with Ada.Containers.Ordered_Maps;

with Interfaces;

with System;

with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Session_Process;
with Synapse.Pipeline.Terminal_Process;

--  Runs programs on the terminal of this program, through the operating
--  system. The body is chosen per platform. A program started this way stays
--  in this program's process group, which a terminal gives its input to.

package Synapse.Pipeline.System_Terminal is

   --  Exit codes of ended programs, by handle.
   package Ended_Maps is new Ada.Containers.Ordered_Maps
     (Terminal_Process.Handle, Integer, "<" => Terminal_Process."<");

   --  What Windows keeps of a program that is going: its handle, and the
   --  handle of the job that holds it and whatever it starts.
   type Live_Process is record
      Process : System.Address := System.Null_Address;
      Job     : System.Address := System.Null_Address;
   end record;

   --  The programs going on, by handle.
   package Live_Maps is new Ada.Containers.Ordered_Maps
     (Terminal_Process.Handle, Live_Process, "<" => Terminal_Process."<");

   --  The modes of a POSIX terminal, in the system's own layout, which
   --  nothing here reads: room for what any system keeps of them.
   type Terminal_Modes is array (1 .. 32) of Interfaces.Unsigned_64;

   --  The system gives a program's end once, so what it said is kept.
   type System_Terminal is limited new Terminal_Process.Terminal with record
      Ended : Ended_Maps.Map;

      --  Where the system keeps programs: the ones that are going.
      Live  : Live_Maps.Map;

      --  The modes the console had before a program that changes them was
      --  started, given back when it ends; below zero when there are none.
      Console_Input  : Integer := -1;
      Console_Output : Integer := -1;

      --  The POSIX descriptor an answer is read from, whose modes are kept:
      --  standard input unless a test gives another. Windows reads the
      --  standard input of the program.
      Input          : Integer := 0;

      --  The POSIX descriptor of standard error, unless a test gives another.
      --  Windows asks for the standard error of the program.
      Error          : Integer := 2;

      --  The same for standard output.
      Output         : Integer := 1;

      --  The modes Input had when the first program was started on it as a
      --  terminal; Modes_Kept says whether there are any.
      Modes          : Terminal_Modes := [others => 0];
      Modes_Kept     : Boolean := False;
   end record;

   --  Starts the program of Request on this program's terminal.
   overriding
   function Start
     (T       : in out System_Terminal;
      Request : Session_Process.Process_Request)
      return Terminal_Process.Launch;

   --  Says whether the program Id is running or how it ended.
   overriding
   function Look
     (T  : in out System_Terminal;
      Id : Terminal_Process.Handle) return Terminal_Process.Progress;

   --  Ends the program Id.
   overriding
   procedure Stop
     (T  : in out System_Terminal;
      Id : Terminal_Process.Handle);

   --  Drops pending input, and on POSIX sets the kept modes again, before an
   --  answer is read.
   overriding
   procedure Ready_For_Answer (T : in out System_Terminal);

   --  Reads one line of the answer, or nothing at the end of the input.
   overriding
   function Read_Line
     (T : in out System_Terminal) return Synapse.Core.Optional_Text.Option;

   --  Whether standard error is a terminal.
   overriding
   function Error_Is_Terminal (T : System_Terminal) return Boolean;

   --  Whether standard output is a terminal.
   overriding
   function Output_Is_Terminal (T : System_Terminal) return Boolean;

end Synapse.Pipeline.System_Terminal;
