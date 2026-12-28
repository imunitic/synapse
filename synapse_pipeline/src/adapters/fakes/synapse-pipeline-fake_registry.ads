with Ada.Calendar;
with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Indefinite_Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Registry_Store;

--  A registry held in memory, for tests. An operation can be made to fail, for
--  a number of attempts or for good, and every attempt is counted.

package Synapse.Pipeline.Fake_Registry is

   --  The operations that can be made to fail.
   type Operation is
     (Create_Op, Hold_Op, Replace_Op, Append_Op, Transcript_Op, Description_Op,
      Definition_Op, Patch_Op, Output_Op, Name_Op, Waiting_Op, Reply_Op,
      Pause_Op, Remove_Op);

   --  Contents by name.
   package Contents is new Ada.Containers.Indefinite_Ordered_Maps
     (String, String);

   --  The record of one execution.
   type Execution is record
      Summary     : Ada.Strings.Unbounded.Unbounded_String;
      Has_Summary : Boolean := False;
      Events      : Ada.Strings.Unbounded.Unbounded_String;
      Has_Events  : Boolean := False;
      Name        : Ada.Strings.Unbounded.Unbounded_String;
      Has_Name    : Boolean := False;
      Waiting     : Ada.Strings.Unbounded.Unbounded_String;
      Has_Waiting : Boolean := False;
      Reply       : Ada.Strings.Unbounded.Unbounded_String;
      Has_Reply   : Boolean := False;
      Pause       : Ada.Strings.Unbounded.Unbounded_String;
      Has_Pause   : Boolean := False;
      Transcripts : Contents.Map;
      Description     : Ada.Strings.Unbounded.Unbounded_String;
      Has_Description : Boolean := False;
      Definitions : Contents.Map;
      Patches     : Contents.Map;
      Outputs     : Contents.Map;
      Written     : Ada.Calendar.Time := Ada.Calendar.Clock;
      Holder      : Registry_Store.Holder := Registry_Store.Unknown;

      --  Whether the program that holds it is this one.
      Is_Mine     : Boolean := False;
   end record;

   --  Records by execution id.
   package Executions is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Execution);

   --  A list of texts.
   package Texts is new Ada.Containers.Indefinite_Vectors (Positive, String);

   --  A count for each operation.
   type Counts is array (Operation) of Natural;

   --  The in-memory registry.
   type Fake_Registry is limited new Registry_Store.Store with record
      Held     : Executions.Map;

      --  The content of each transcript write that was accepted, in order.
      Transcript_Writes : Texts.Vector;

      --  What Open was last told.
      Work     : Ada.Strings.Unbounded.Unbounded_String;
      Failing  : Counts := [others => 0];
      Attempts : Counts := [others => 0];
   end record;

   --  Remembers the work directory.
   overriding
   procedure Open (F : in out Fake_Registry; Work_Directory : String);

   --  Makes the next Times attempts of Op fail.
   procedure Fail
     (F : in out Fake_Registry; Op : Operation; Times : Natural := 1_000_000);

   --  Lets Op work again.
   procedure Mend (F : in out Fake_Registry; Op : Operation);

   --  Sets the time the summary of Id counts as last written.
   procedure Set_Last_Write
     (F : in out Fake_Registry; Id : String; At_Time : Ada.Calendar.Time);

   --  Makes another program hold the execution Id (Yes) or let go of it (No),
   --  or gives it a record without a lock (Unknown).
   procedure Set_Holder
     (F : in out Fake_Registry; Id : String; Held : Registry_Store.Holder);

   --  Adds an empty record for Id.
   overriding
   function Create
     (F : in out Fake_Registry; Id : String)
      return Registry_Store.Create_Result;

   --  Makes this program the holder of Id.
   overriding
   function Hold
     (F : in out Fake_Registry; Id : String)
      return Registry_Store.Hold_Result;

   --  Stores the summary of Id.
   overriding
   function Replace_Summary
     (F : in out Fake_Registry; Id, Content : String) return Boolean;

   --  Adds Line to the events of Id.
   overriding
   function Append_Event
     (F : in out Fake_Registry; Id, Line : String) return Boolean;

   --  Stores the transcript Name of Id.
   overriding
   function Write_Transcript
     (F : in out Fake_Registry; Id, Name, Content : String) return Boolean;

   --  Adds to the transcript Name of Id.
   overriding
   function Append_Transcript
     (F : in out Fake_Registry; Id, Name, Content : String) return Boolean;

   --  Stores the description of Id.
   overriding
   function Write_Description
     (F : in out Fake_Registry; Id, Content : String) return Boolean;

   --  Stores the definition file Path of Id.
   overriding
   function Write_Definition
     (F : in out Fake_Registry; Id, Path, Content : String) return Boolean;

   --  Stores the patch Name of Id.
   overriding
   function Write_Patch
     (F : in out Fake_Registry; Id, Name, Content : String) return Boolean;

   --  Stores the output Name of Id.
   overriding
   function Write_Output
     (F : in out Fake_Registry; Id, Name, Content : String) return Boolean;

   --  Stores or removes the name of Id.
   overriding
   function Replace_Name
     (F : in out Fake_Registry; Id, Content : String) return Boolean;

   --  Stores what Id waits for.
   overriding
   function Replace_Waiting
     (F : in out Fake_Registry; Id, Content : String) return Boolean;

   --  Removes what Id waits for.
   overriding
   function Remove_Waiting
     (F : in out Fake_Registry; Id : String) return Boolean;

   --  Stores the reply of Id.
   overriding
   function Replace_Reply
     (F : in out Fake_Registry; Id, Content : String) return Boolean;

   --  Stores the reply of Id only when there is none.
   overriding
   function Create_Reply
     (F : in out Fake_Registry; Id, Content : String) return Boolean;

   --  Removes the reply of Id.
   overriding
   function Remove_Reply
     (F : in out Fake_Registry; Id : String) return Boolean;

   --  Stores the pause request of Id.
   overriding
   function Replace_Pause
     (F : in out Fake_Registry; Id, Content : String) return Boolean;

   --  Removes the pause request of Id.
   overriding
   function Remove_Pause
     (F : in out Fake_Registry; Id : String) return Boolean;

   --  Removes the record of Id.
   overriding
   function Remove (F : in out Fake_Registry; Id : String) return Boolean;

   --  The ids of the records, in order.
   overriding
   function Ids (F : Fake_Registry) return Synapse.Core.Text_Lists.Vector;

   --  Who holds Id.
   overriding
   function Is_Held
     (F : Fake_Registry; Id : String) return Registry_Store.Holder;

   --  The summary of Id.
   overriding
   function Read_Summary
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content;

   --  The name of Id.
   overriding
   function Read_Name
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content;

   --  What Id waits for.
   overriding
   function Read_Waiting
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content;

   --  The reply of Id.
   overriding
   function Read_Reply
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content;

   --  The pause request of Id.
   overriding
   function Read_Pause
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content;

   --  The events of Id.
   overriding
   function Read_Events
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content;

   --  The description of Id.
   overriding
   function Read_Description
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content;

   --  The definition file Path of Id.
   overriding
   function Read_Definition
     (F : Fake_Registry; Id, Path : String)
      return Registry_Store.Maybe_Content;

   --  The patch Name of Id.
   overriding
   function Read_Patch
     (F : Fake_Registry; Id, Name : String)
      return Registry_Store.Maybe_Content;

   --  The output Name of Id.
   overriding
   function Read_Output
     (F : Fake_Registry; Id, Name : String)
      return Registry_Store.Maybe_Content;

   --  The names of the patches of Id.
   overriding
   function Patch_Names
     (F : Fake_Registry; Id : String) return Synapse.Core.Text_Lists.Vector;

   --  The path the transcript Name of Id would have.
   overriding
   function Transcript_Path
     (F : Fake_Registry; Id, Name : String) return String;

   --  The path the output Name of Id would have.
   overriding
   function Output_Path
     (F : Fake_Registry; Id, Name : String) return String;

   --  The names of the transcripts of Id.
   overriding
   function Transcript_Names
     (F : Fake_Registry; Id : String) return Synapse.Core.Text_Lists.Vector;

   --  When the summary of Id was last written.
   overriding
   function Last_Write
     (F : Fake_Registry; Id : String)
      return Registry_Store.Time_Options.Option;

end Synapse.Pipeline.Fake_Registry;
