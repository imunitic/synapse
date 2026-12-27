with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Optional_Text;
with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Fake_Files;
with Synapse.Pipeline.Fake_Process;
with Synapse.Pipeline.Session_Process;
with Synapse.Pipeline.Terminal_Process;

--  A terminal that runs nothing. It records the program it is asked to start,
--  and each time it is looked at it does what it was told to do at that look:
--  append to a file, as a harness writing its transcript would, and perhaps
--  end. It records how its input is used, and answers a read from the lines
--  it was given.

package Synapse.Pipeline.Fake_Terminal is

   --  What the program does at one look.
   type Tick is record
      --  The file to append Text to; empty appends nothing.
      Path  : Ada.Strings.Unbounded.Unbounded_String;
      Text  : Ada.Strings.Unbounded.Unbounded_String;

      --  The program ends at this look, with Code.
      Ends  : Boolean := False;
      Code  : Integer := 0;
   end record;

   --  The ticks, in order.
   package Tick_Vectors is new Ada.Containers.Vectors (Positive, Tick);

   --  How the input was used.
   type Input_Use is (Readied, Line_Read);

   --  The uses of the input, in order.
   package Input_Use_Vectors is new
     Ada.Containers.Vectors (Positive, Input_Use);

   --  A terminal with a scripted program.
   type Fake_Terminal is limited new Terminal_Process.Terminal with record
      --  The file system the ticks write into.
      Files    : access Fake_Files.Fake_Files;

      Requests : Fake_Process.Request_Vectors.Vector;

      --  When not empty, the program cannot be started, for this reason.
      Refusal  : Ada.Strings.Unbounded.Unbounded_String;

      --  The first look does the first tick, the second the second, and a
      --  look past the last does nothing.
      Ticks    : Tick_Vectors.Vector;

      Looks    : Natural := 0;
      Stopped  : Boolean := False;

      --  The lines not read yet. Each read takes the first, and a read with
      --  none left is at the end of the input.
      Lines    : Synapse.Core.Text_Lists.Vector;

      --  Every readying and read, in order.
      Uses     : Input_Use_Vectors.Vector;

      --  What Error_Is_Terminal says.
      Error_Terminal : Boolean := False;

      --  What Output_Is_Terminal says.
      Output_Terminal : Boolean := False;
   end record;

   --  Records the request and starts, unless a Refusal is set.
   overriding
   function Start
     (T       : in out Fake_Terminal;
      Request : Session_Process.Process_Request)
      return Terminal_Process.Launch;

   --  Does the next tick and says how the program stands.
   overriding
   function Look
     (T  : in out Fake_Terminal;
      Id : Terminal_Process.Handle) return Terminal_Process.Progress;

   --  Records that the program was stopped.
   overriding
   procedure Stop
     (T  : in out Fake_Terminal;
      Id : Terminal_Process.Handle);

   --  Records that the input was readied.
   overriding
   procedure Ready_For_Answer (T : in out Fake_Terminal);

   --  Takes the next of the Lines, or nothing at the end.
   overriding
   function Read_Line
     (T : in out Fake_Terminal) return Synapse.Core.Optional_Text.Option;

   --  What Error_Terminal says.
   overriding
   function Error_Is_Terminal (T : Fake_Terminal) return Boolean is
     (T.Error_Terminal);

   --  What Output_Terminal says.
   overriding
   function Output_Is_Terminal (T : Fake_Terminal) return Boolean is
     (T.Output_Terminal);

end Synapse.Pipeline.Fake_Terminal;
