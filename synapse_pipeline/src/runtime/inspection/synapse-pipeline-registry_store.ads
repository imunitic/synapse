with Ada.Calendar;

with Synapse.Core.Optional_Text;
with Synapse.Core.Options;
with Synapse.Core.Text_Lists;

--  Where the record of each execution is kept: one directory per execution,
--  holding its summary, its event history and one transcript, and one patch
--  of the changes it made, per step attempt.
--  While a run waits for a person it also holds what the run waits for, and
--  once someone answers, the reply to it, until the run has taken it.
--  It holds a request to pause the run or to let it go on, until the run has
--  read that it may go on.
--  The program of a run holds its record for as long as it lives, so that
--  others can tell whether it is still there.
--  The record also keeps what the execution ran: the description of its
--  pipeline and the definition files it was made from, so that it can be
--  looked at later as it was, whatever has happened to those files since.
--  Everything that writes or reads that record goes through this port, so the
--  disk is reached in one place and a test can stand in for it.
--
--  Writing is best effort. An operation that cannot do its work says so and
--  never raises, and what calls it goes on. Implementations are Disk_Registry
--  for the machine the program runs on, Fake_Registry for tests, and
--  Retrying_Registry, which wraps either and tries again.

package Synapse.Pipeline.Registry_Store is

   --  Whether Create made the execution's directory, found it already there
   --  or could not make it. Already_Exists is not a failure: the id is taken
   --  and the caller draws another.
   type Create_Result is (Created, Already_Exists, Failed);

   --  The content of a file of a record, or nothing.
   subtype Maybe_Content is Synapse.Core.Optional_Text.Option;

   --  A time, or none.
   package Time_Options is new Synapse.Core.Options (Ada.Calendar.Time);

   --  Whether Name is one plain name: not empty, not starting with a dot and
   --  holding no slash, backslash or colon, so that it cannot leave the
   --  directory it is given in.
   function Is_Plain_Name (Name : String) return Boolean;

   --  Whether Path names a file inside a directory: plain names separated by
   --  '/', none empty, none starting with a dot and none holding a backslash
   --  or a colon, so that it cannot leave the directory it is given in.
   function Is_Plain_Path (Path : String) return Boolean;

   --  The most characters a run name may hold.
   Longest_Run_Name : constant := 120;

   --  Whether Name can be the name of a run: one line of 1 to 120
   --  characters, not only spaces, with no control character. Name is UTF-8
   --  and its characters are counted as code points.
   function Is_Run_Name (Name : String) return Boolean;

   --  The port to the records of executions.
   type Store is limited interface;

   --  Tells the store where the program keeps its work. It is told before it
   --  is used, once the run knows it; a store that holds nothing on a disk
   --  has nothing to do.
   procedure Open (S : in out Store; Work_Directory : String) is abstract;

   --  Makes the directory of the execution Id, which only the user may enter.
   --  It does not touch a directory that is already there.
   function Create (S : in out Store; Id : String) return Create_Result
   is abstract;

   --  How holding an execution ended.
   type Hold_Result is (Held, Taken, Failed);

   --  Holds the execution Id for as long as this program lives. Taken when
   --  another program holds it. Tries for up to a second, since a reader that
   --  only looks can be in the way for a moment.
   function Hold (S : in out Store; Id : String) return Hold_Result
   is abstract;

   --  Replaces the execution's summary with Content, whole: a reader sees the
   --  old summary or the new one and never part of one. True when it was
   --  written.
   function Replace_Summary
     (S : in out Store; Id, Content : String) return Boolean is abstract;

   --  Adds Line, which holds no line break, to the end of the execution's
   --  event history. True when it was written.
   function Append_Event
     (S : in out Store; Id, Line : String) return Boolean is abstract;

   --  Keeps Content as the transcript called Name of the execution, replacing
   --  one of that name. True when it was written.
   function Write_Transcript
     (S : in out Store; Id, Name, Content : String) return Boolean
   is abstract;

   --  Adds Content, as it is, to the end of the transcript called Name of
   --  the execution, which is made when there is none. True when it was
   --  written.
   function Append_Transcript
     (S : in out Store; Id, Name, Content : String) return Boolean
   is abstract;

   --  Keeps Content as the description of the pipeline the execution ran,
   --  replacing one, whole as Replace_Summary does. True when it was written.
   function Write_Description
     (S : in out Store; Id, Content : String) return Boolean is abstract;

   --  Keeps Content as the definition file Path of the execution: a
   --  `.synapse` file of its pipeline, a system, an agent or a prompt, laid
   --  out as a configuration directory is, so that Path is
   --  `synapse-pipeline/Name.synapse`. A Path that Is_Plain_Path does not
   --  accept is refused. True when it was written. The files are history:
   --  nothing runs from them.
   function Write_Definition
     (S : in out Store; Id, Path, Content : String) return Boolean
   is abstract;

   --  Keeps Content as the patch called Name of the execution: what one
   --  session changed in its working tree, as `git diff` prints it. Replaces
   --  one of that name. Name is a plain name. True when it was written.
   function Write_Patch
     (S : in out Store; Id, Name, Content : String) return Boolean
   is abstract;

   --  Keeps Content as the result called Name of the execution: what one
   --  step visit reported, as the run read it when it chose the route.
   --  Replaces one of that name. Name is a plain name. True when written.
   function Write_Output
     (S : in out Store; Id, Name, Content : String) return Boolean
   is abstract;

   --  Replaces the execution's name with Content, whole: a reader sees the
   --  old name or the new one and never part of one. An empty Content
   --  removes the name, and a name that is already gone counts as removed.
   --  True when it was written or removed.
   function Replace_Name
     (S : in out Store; Id, Content : String) return Boolean is abstract;

   --  Replaces what the execution waits for with Content, whole as
   --  Replace_Summary does. The run writes it while it waits for a person.
   --  True when it was written.
   function Replace_Waiting
     (S : in out Store; Id, Content : String) return Boolean is abstract;

   --  Removes what the execution waits for. One that is already gone counts
   --  as removed. True when it is gone.
   function Remove_Waiting
     (S : in out Store; Id : String) return Boolean is abstract;

   --  Replaces the reply to what the execution waits for with Content, whole
   --  as Replace_Summary does. A person's answer writes it. True when it was
   --  written.
   function Replace_Reply
     (S : in out Store; Id, Content : String) return Boolean is abstract;

   --  Writes Content as the reply to what the execution waits for, only when
   --  there is none yet: of two writers at once, one gets True and the other
   --  False. False also when it could not be written. A person's `answer`
   --  and `attach` write it this way, so neither replaces a reply already
   --  there.
   function Create_Reply
     (S : in out Store; Id, Content : String) return Boolean is abstract;

   --  Removes the reply to what the execution waits for. One that is already
   --  gone counts as removed. True when it is gone.
   function Remove_Reply
     (S : in out Store; Id : String) return Boolean is abstract;

   --  Replaces the request to pause the execution, or to let it go on, with
   --  Content, whole as Replace_Summary does. True when it was written.
   function Replace_Pause
     (S : in out Store; Id, Content : String) return Boolean is abstract;

   --  Removes the request to pause the execution or to let it go on. One
   --  that is already gone counts as removed. True when it is gone.
   function Remove_Pause
     (S : in out Store; Id : String) return Boolean is abstract;

   --  Removes the execution's directory and everything in it. True when it
   --  is gone, which includes when it was never there.
   function Remove (S : in out Store; Id : String) return Boolean is abstract;

   --  The ids of the recorded executions, in alphabetical order.
   function Ids (S : Store) return Synapse.Core.Text_Lists.Vector is abstract;

   --  Whether a program holds an execution.
   type Holder is (Yes, No, Unknown);

   --  Whether a program holds the execution Id; Unknown when its record has no
   --  lock, such as one an older version wrote.
   function Is_Held (S : Store; Id : String) return Holder is abstract;

   --  The execution's summary, or nothing when there is none or it cannot be
   --  read.
   function Read_Summary (S : Store; Id : String) return Maybe_Content
   is abstract;

   --  The execution's name, or nothing when it has none or it cannot be
   --  read.
   function Read_Name (S : Store; Id : String) return Maybe_Content
   is abstract;

   --  What the execution waits for, or nothing when it waits for nothing or
   --  it cannot be read.
   function Read_Waiting (S : Store; Id : String) return Maybe_Content
   is abstract;

   --  The reply to what the execution waits for, or nothing when there is
   --  none or it cannot be read.
   function Read_Reply (S : Store; Id : String) return Maybe_Content
   is abstract;

   --  The request to pause the execution or to let it go on, or nothing when
   --  there is none or it cannot be read.
   function Read_Pause (S : Store; Id : String) return Maybe_Content
   is abstract;

   --  The execution's event history, each event ended by a line break, or
   --  nothing when there is none or it cannot be read.
   function Read_Events (S : Store; Id : String) return Maybe_Content
   is abstract;

   --  The description of the pipeline the execution ran, or nothing when
   --  there is none or it cannot be read.
   function Read_Description (S : Store; Id : String) return Maybe_Content
   is abstract;

   --  The definition file Path of the execution, or nothing when there is none
   --  or it cannot be read.
   function Read_Definition
     (S : Store; Id, Path : String) return Maybe_Content is abstract;

   --  The patch called Name of the execution, or nothing when there is none or
   --  it cannot be read.
   function Read_Patch (S : Store; Id, Name : String) return Maybe_Content
   is abstract;

   --  The result called Name of the execution, or nothing when there is
   --  none or it cannot be read.
   function Read_Output (S : Store; Id, Name : String) return Maybe_Content
   is abstract;

   --  The names of the execution's patches, in alphabetical order.
   function Patch_Names
     (S : Store; Id : String) return Synapse.Core.Text_Lists.Vector
   is abstract;

   --  Where the transcript called Name of the execution is kept, whether or
   --  not it has been written.
   function Transcript_Path
     (S : Store; Id, Name : String) return String is abstract;

   --  Where the result called Name of the execution is kept, whether or not
   --  it has been written.
   function Output_Path (S : Store; Id, Name : String) return String
   is abstract;

   --  The names of the execution's transcripts, in alphabetical order.
   function Transcript_Names
     (S : Store; Id : String) return Synapse.Core.Text_Lists.Vector
   is abstract;

   --  When the execution's summary was last written, or nothing when it has
   --  none.
   function Last_Write (S : Store; Id : String) return Time_Options.Option
   is abstract;

end Synapse.Pipeline.Registry_Store;
