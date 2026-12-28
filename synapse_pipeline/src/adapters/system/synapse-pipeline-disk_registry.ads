private with Ada.Containers.Indefinite_Ordered_Maps;
private with Ada.Finalization;
with Ada.Strings.Unbounded;

with Synapse.Core.Text_Lists;
private with Synapse.Pipeline.File_Locks;
with Synapse.Pipeline.Registry_Store;

--  The registry on the disk of the machine the program runs on:
--  `<work directory>/pipelines/<id>/`, which only the user may enter, holds
--
--    execution.json     the summary, replaced whole
--    events.jsonl       the events, one a line, added to
--    name               the run's name, when it has one, replaced whole
--    waiting.json       what the run waits for, while it waits, replaced
--                       whole
--    reply.json         the reply to it, until the run takes it, replaced
--                       whole
--    pause.json         the request to pause the run or to let it go on,
--                       until the run has read that it may go on, replaced
--                       whole
--    run.lock           an empty file the run's program has locked while it
--                       lives
--    transcripts/       one file a step attempt
--
--  Each operation makes one attempt.

package Synapse.Pipeline.Disk_Registry is

   --  The registry kept in files under a work directory.
   type Disk_Registry is limited new Registry_Store.Store with private;

   --  Keeps the registry in Work_Directory.
   overriding
   procedure Open (R : in out Disk_Registry; Work_Directory : String);

   --  The directory of the execution Id, whether or not it exists.
   function Directory_Of (R : Disk_Registry; Id : String) return String;

   --  Makes the directory of the execution Id.
   overriding
   function Create
     (R : in out Disk_Registry; Id : String)
      return Registry_Store.Create_Result;

   --  Takes the lock on the execution Id.
   overriding
   function Hold
     (R : in out Disk_Registry; Id : String)
      return Registry_Store.Hold_Result;

   --  Writes `execution.json`.
   overriding
   function Replace_Summary
     (R : in out Disk_Registry; Id, Content : String) return Boolean;

   --  Adds a line to `events.jsonl`.
   overriding
   function Append_Event
     (R : in out Disk_Registry; Id, Line : String) return Boolean;

   --  Writes the transcript Name.
   overriding
   function Write_Transcript
     (R : in out Disk_Registry; Id, Name, Content : String) return Boolean;

   --  Adds to the transcript Name.
   overriding
   function Append_Transcript
     (R : in out Disk_Registry; Id, Name, Content : String) return Boolean;

   --  Writes the patch Name.
   overriding
   function Write_Patch
     (R : in out Disk_Registry; Id, Name, Content : String) return Boolean;

   --  Writes the output Name.
   overriding
   function Write_Output
     (R : in out Disk_Registry; Id, Name, Content : String) return Boolean;

   --  Writes the description of the pipeline.
   overriding
   function Write_Description
     (R : in out Disk_Registry; Id, Content : String) return Boolean;

   --  Writes the definition file Path.
   overriding
   function Write_Definition
     (R : in out Disk_Registry; Id, Path, Content : String) return Boolean;

   --  Writes `name`, or removes it when Content is empty.
   overriding
   function Replace_Name
     (R : in out Disk_Registry; Id, Content : String) return Boolean;

   --  Writes `waiting.json`.
   overriding
   function Replace_Waiting
     (R : in out Disk_Registry; Id, Content : String) return Boolean;

   --  Removes `waiting.json`.
   overriding
   function Remove_Waiting
     (R : in out Disk_Registry; Id : String) return Boolean;

   --  Writes `reply.json`.
   overriding
   function Replace_Reply
     (R : in out Disk_Registry; Id, Content : String) return Boolean;

   --  Writes `reply.json` only when there is none.
   overriding
   function Create_Reply
     (R : in out Disk_Registry; Id, Content : String) return Boolean;

   --  Removes `reply.json`.
   overriding
   function Remove_Reply
     (R : in out Disk_Registry; Id : String) return Boolean;

   --  Writes `pause.json`.
   overriding
   function Replace_Pause
     (R : in out Disk_Registry; Id, Content : String) return Boolean;

   --  Removes `pause.json`.
   overriding
   function Remove_Pause
     (R : in out Disk_Registry; Id : String) return Boolean;

   --  Removes the directory of the execution Id.
   overriding
   function Remove (R : in out Disk_Registry; Id : String) return Boolean;

   --  The ids of the executions that have a directory.
   overriding
   function Ids (R : Disk_Registry) return Synapse.Core.Text_Lists.Vector;

   --  Who has the lock on the execution Id.
   overriding
   function Is_Held
     (R : Disk_Registry; Id : String) return Registry_Store.Holder;

   --  Reads `execution.json`.
   overriding
   function Read_Summary
     (R : Disk_Registry; Id : String) return Registry_Store.Maybe_Content;

   --  Reads `name`.
   overriding
   function Read_Name
     (R : Disk_Registry; Id : String) return Registry_Store.Maybe_Content;

   --  Reads `waiting.json`.
   overriding
   function Read_Waiting
     (R : Disk_Registry; Id : String) return Registry_Store.Maybe_Content;

   --  Reads `reply.json`.
   overriding
   function Read_Reply
     (R : Disk_Registry; Id : String) return Registry_Store.Maybe_Content;

   --  Reads `pause.json`.
   overriding
   function Read_Pause
     (R : Disk_Registry; Id : String) return Registry_Store.Maybe_Content;

   --  Reads `events.jsonl`.
   overriding
   function Read_Events
     (R : Disk_Registry; Id : String) return Registry_Store.Maybe_Content;

   --  Reads the patch Name.
   overriding
   function Read_Patch
     (R : Disk_Registry; Id, Name : String)
      return Registry_Store.Maybe_Content;

   --  Reads the output Name.
   overriding
   function Read_Output
     (R : Disk_Registry; Id, Name : String)
      return Registry_Store.Maybe_Content;

   --  The names of the patches.
   overriding
   function Patch_Names
     (R : Disk_Registry; Id : String) return Synapse.Core.Text_Lists.Vector;

   --  Reads the description of the pipeline.
   overriding
   function Read_Description
     (R : Disk_Registry; Id : String) return Registry_Store.Maybe_Content;

   --  Reads the definition file Path.
   overriding
   function Read_Definition
     (R : Disk_Registry; Id, Path : String)
      return Registry_Store.Maybe_Content;

   --  The path of the transcript Name.
   overriding
   function Transcript_Path
     (R : Disk_Registry; Id, Name : String) return String;

   --  The path of the output Name.
   overriding
   function Output_Path
     (R : Disk_Registry; Id, Name : String) return String;

   --  The names of the transcripts.
   overriding
   function Transcript_Names
     (R : Disk_Registry; Id : String) return Synapse.Core.Text_Lists.Vector;

   --  When `execution.json` was last written.
   overriding
   function Last_Write
     (R : Disk_Registry; Id : String)
      return Registry_Store.Time_Options.Option;

private

   package Lock_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, File_Locks.Lock, "=" => File_Locks."=");

   --  The locks on the executions this store holds, by id. They are let go of
   --  with the store.
   type Held_Locks is new Ada.Finalization.Limited_Controlled with record
      Items : Lock_Maps.Map;
   end record;

   --  Lets go of the lock on the execution Id, if it has one.
   procedure Let_Go (L : in out Held_Locks; Id : String);

   overriding
   procedure Finalize (L : in out Held_Locks);

   type Disk_Registry is limited new Registry_Store.Store with record
      Root  : Ada.Strings.Unbounded.Unbounded_String;
      Locks : Held_Locks;
   end record;

end Synapse.Pipeline.Disk_Registry;
