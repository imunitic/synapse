with Ada.Calendar;
with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Indefinite_Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Registry_Store;

--  A registry held in memory, for tests. An operation can be made to fail, for
--  a number of attempts or for good, and every attempt is counted.

package Synapse.Pipeline.Fake_Registry is

   type Operation is
     (Create_Op, Hold_Op, Replace_Op, Append_Op, Transcript_Op, Description_Op,
      Definition_Op, Patch_Op, Output_Op, Name_Op, Waiting_Op, Reply_Op,
      Pause_Op, Remove_Op);

   package Contents is new Ada.Containers.Indefinite_Ordered_Maps
     (String, String);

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

   package Executions is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Execution);

   package Texts is new Ada.Containers.Indefinite_Vectors (Positive, String);

   type Counts is array (Operation) of Natural;

   type Fake_Registry is limited new Registry_Store.Store with record
      Held     : Executions.Map;

      --  The content of each transcript write that was accepted, in order.
      Transcript_Writes : Texts.Vector;

      --  What Open was last told.
      Work     : Ada.Strings.Unbounded.Unbounded_String;
      Failing  : Counts := [others => 0];
      Attempts : Counts := [others => 0];
   end record;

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

   overriding
   function Create
     (F : in out Fake_Registry; Id : String)
      return Registry_Store.Create_Result;

   overriding
   function Hold
     (F : in out Fake_Registry; Id : String)
      return Registry_Store.Hold_Result;

   overriding
   function Replace_Summary
     (F : in out Fake_Registry; Id, Content : String) return Boolean;

   overriding
   function Append_Event
     (F : in out Fake_Registry; Id, Line : String) return Boolean;

   overriding
   function Write_Transcript
     (F : in out Fake_Registry; Id, Name, Content : String) return Boolean;

   overriding
   function Append_Transcript
     (F : in out Fake_Registry; Id, Name, Content : String) return Boolean;

   overriding
   function Write_Description
     (F : in out Fake_Registry; Id, Content : String) return Boolean;

   overriding
   function Write_Definition
     (F : in out Fake_Registry; Id, Path, Content : String) return Boolean;

   overriding
   function Write_Patch
     (F : in out Fake_Registry; Id, Name, Content : String) return Boolean;

   overriding
   function Write_Output
     (F : in out Fake_Registry; Id, Name, Content : String) return Boolean;

   overriding
   function Replace_Name
     (F : in out Fake_Registry; Id, Content : String) return Boolean;

   overriding
   function Replace_Waiting
     (F : in out Fake_Registry; Id, Content : String) return Boolean;

   overriding
   function Remove_Waiting
     (F : in out Fake_Registry; Id : String) return Boolean;

   overriding
   function Replace_Reply
     (F : in out Fake_Registry; Id, Content : String) return Boolean;

   overriding
   function Create_Reply
     (F : in out Fake_Registry; Id, Content : String) return Boolean;

   overriding
   function Remove_Reply
     (F : in out Fake_Registry; Id : String) return Boolean;

   overriding
   function Replace_Pause
     (F : in out Fake_Registry; Id, Content : String) return Boolean;

   overriding
   function Remove_Pause
     (F : in out Fake_Registry; Id : String) return Boolean;

   overriding
   function Remove (F : in out Fake_Registry; Id : String) return Boolean;

   overriding
   function Ids (F : Fake_Registry) return Synapse.Core.Text_Lists.Vector;

   overriding
   function Is_Held
     (F : Fake_Registry; Id : String) return Registry_Store.Holder;

   overriding
   function Read_Summary
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content;

   overriding
   function Read_Name
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content;

   overriding
   function Read_Waiting
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content;

   overriding
   function Read_Reply
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content;

   overriding
   function Read_Pause
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content;

   overriding
   function Read_Events
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content;

   overriding
   function Read_Description
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content;

   overriding
   function Read_Definition
     (F : Fake_Registry; Id, Path : String)
      return Registry_Store.Maybe_Content;

   overriding
   function Read_Patch
     (F : Fake_Registry; Id, Name : String)
      return Registry_Store.Maybe_Content;

   overriding
   function Read_Output
     (F : Fake_Registry; Id, Name : String)
      return Registry_Store.Maybe_Content;

   overriding
   function Patch_Names
     (F : Fake_Registry; Id : String) return Synapse.Core.Text_Lists.Vector;

   overriding
   function Transcript_Path
     (F : Fake_Registry; Id, Name : String) return String;

   overriding
   function Output_Path
     (F : Fake_Registry; Id, Name : String) return String;

   overriding
   function Transcript_Names
     (F : Fake_Registry; Id : String) return Synapse.Core.Text_Lists.Vector;

   overriding
   function Last_Write
     (F : Fake_Registry; Id : String)
      return Registry_Store.Time_Options.Option;

end Synapse.Pipeline.Fake_Registry;
