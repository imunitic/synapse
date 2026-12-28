with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded;

with Synapse.Pipeline.Session_Process;

--  Reads what a running program adds to its output file and shows it to the
--  program's watcher, for the platforms' bodies of System_Process.

package Synapse.Pipeline.Output_Readers is

   --  Where the reading of one output file has got to.
   type Output_Reader is tagged limited private;

   --  A reader of the file at Path that leaves out its first Skipped bytes.
   function Reading (Path : String; Skipped : Natural) return Output_Reader;

   --  Has Watcher look at what was written since the last call. Never
   --  raises: a file that cannot be read has nothing new, and an exception of
   --  the watcher is Go_On. With Only_New the watcher is not called when
   --  nothing was written.
   procedure Show
     (R        : in out Output_Reader;
      Watcher  : in out Session_Process.Watcher'Class;
      Pid      : Natural;
      Said     : out Session_Process.Verdict;
      Only_New : Boolean := False);

private

   type Output_Reader is tagged limited record
      Path : Ada.Strings.Unbounded.Unbounded_String;

      --  How many bytes of the file have been read or left out.
      Done : Ada.Streams.Stream_IO.Count := 0;
   end record;

end Synapse.Pipeline.Output_Readers;
