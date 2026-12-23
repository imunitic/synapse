with Synapse.Brain.Entries;

--  The record on disk: a file every session appends entries to, and that is
--  never rewritten or shortened.

package Synapse.Brain.Record_File is

   --  Appends Items to the file at Path, which is created when it is missing;
   --  its folder has to be there. Whether everything was written: it never
   --  raises.
   --
   --  The whole batch goes out in one write, so that batches of several
   --  processes do not mix. It starts and ends with a line feed: a line that
   --  a crash cut off never runs into the next one. Windows does not append
   --  in one step, so there `record.lock` beside the file is held meanwhile.
   function Append
     (Path : String; Items : Entries.Entry_Vectors.Vector) return Boolean;

   --  The entries from byte Offset on, counted from 0, and in Next the offset
   --  after the last complete line. A line that is no entry is skipped, and
   --  one without its line feed is left for the next time. When there is
   --  nothing to read, as in a missing file, Next is Offset.
   procedure Read_From
     (Path   : String;
      Offset : Natural;
      Items  : out Entries.Entry_Vectors.Vector;
      Next   : out Natural);

end Synapse.Brain.Record_File;
