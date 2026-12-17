package body Synapse.Pipeline.Fake_Registry is

   use Ada.Strings.Unbounded;
   use type Registry_Store.Create_Result;
   use type Registry_Store.Holder;

   overriding
   procedure Open (F : in out Fake_Registry; Work_Directory : String) is
   begin
      F.Work := To_Unbounded_String (Work_Directory);
   end Open;

   procedure Fail
     (F : in out Fake_Registry; Op : Operation; Times : Natural := 1_000_000)
   is
   begin
      F.Failing (Op) := Times;
   end Fail;

   procedure Mend (F : in out Fake_Registry; Op : Operation) is
   begin
      F.Failing (Op) := 0;
   end Mend;

   --  Counts the attempt and says whether it is to fail.
   function Attempt (F : in out Fake_Registry; Op : Operation) return Boolean
   is
   begin
      F.Attempts (Op) := F.Attempts (Op) + 1;
      if F.Failing (Op) > 0 then
         F.Failing (Op) := F.Failing (Op) - 1;
         return False;
      end if;
      return True;
   end Attempt;

   procedure Set_Last_Write
     (F : in out Fake_Registry; Id : String; At_Time : Ada.Calendar.Time)
   is
      Place : constant Executions.Cursor := F.Held.Find (Id);
   begin
      if Executions.Has_Element (Place) then
         declare
            Item : Execution := Executions.Element (Place);
         begin
            Item.Written := At_Time;
            F.Held.Replace_Element (Place, Item);
         end;
      end if;
   end Set_Last_Write;

   overriding
   function Create
     (F : in out Fake_Registry; Id : String)
      return Registry_Store.Create_Result
   is
   begin
      if not Attempt (F, Create_Op) then
         return Registry_Store.Failed;
      elsif F.Held.Contains (Id) then
         return Registry_Store.Already_Exists;
      end if;
      F.Held.Insert (Id, Execution'(others => <>));
      return Registry_Store.Created;
   end Create;

   --  Changes the execution Id by Change, when there is one.
   procedure Update
     (F      : in out Fake_Registry; Id : String;
      Change : not null access procedure (Item : in out Execution);
      Found  : out Boolean)
   is
      Place : constant Executions.Cursor := F.Held.Find (Id);
   begin
      Found := Executions.Has_Element (Place);
      if Found then
         declare
            Item : Execution := Executions.Element (Place);
         begin
            Change (Item);
            F.Held.Replace_Element (Place, Item);
         end;
      end if;
   end Update;

   procedure Set_Holder
     (F : in out Fake_Registry; Id : String; Held : Registry_Store.Holder)
   is
      Found : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         Item.Holder := Held;
         Item.Is_Mine := False;
      end Change;
   begin
      Update (F, Id, Change'Access, Found);
   end Set_Holder;

   overriding
   function Hold
     (F : in out Fake_Registry; Id : String)
      return Registry_Store.Hold_Result
   is
      Result : Registry_Store.Hold_Result := Registry_Store.Failed;
      Found  : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         if Item.Holder = Registry_Store.Yes and then not Item.Is_Mine then
            Result := Registry_Store.Taken;
         else
            Item.Holder := Registry_Store.Yes;
            Item.Is_Mine := True;
            Result := Registry_Store.Held;
         end if;
      end Change;
   begin
      if Attempt (F, Hold_Op) then
         Update (F, Id, Change'Access, Found);
      end if;
      return Result;
   end Hold;

   overriding
   function Replace_Summary
     (F : in out Fake_Registry; Id, Content : String) return Boolean
   is
      Found : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         Item.Summary := To_Unbounded_String (Content);
         Item.Has_Summary := True;
         Item.Written := Ada.Calendar.Clock;
      end Change;
   begin
      if not Attempt (F, Replace_Op) then
         return False;
      end if;
      Update (F, Id, Change'Access, Found);
      return Found;
   end Replace_Summary;

   overriding
   function Append_Event
     (F : in out Fake_Registry; Id, Line : String) return Boolean
   is
      Found : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         Append (Item.Events, Line & Character'Val (10));
         Item.Has_Events := True;
      end Change;
   begin
      if not Attempt (F, Append_Op) then
         return False;
      end if;
      Update (F, Id, Change'Access, Found);
      return Found;
   end Append_Event;

   overriding
   function Write_Transcript
     (F : in out Fake_Registry; Id, Name, Content : String) return Boolean
   is
      Found : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         Item.Transcripts.Include (Name, Content);
      end Change;
   begin
      if not Attempt (F, Transcript_Op) then
         return False;
      end if;
      Update (F, Id, Change'Access, Found);
      if Found then
         F.Transcript_Writes.Append (Content);
      end if;
      return Found;
   end Write_Transcript;

   overriding
   function Append_Transcript
     (F : in out Fake_Registry; Id, Name, Content : String) return Boolean
   is
      Found : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         if Item.Transcripts.Contains (Name) then
            Item.Transcripts.Replace
              (Name, Item.Transcripts.Element (Name) & Content);
         else
            Item.Transcripts.Insert (Name, Content);
         end if;
      end Change;
   begin
      if not Registry_Store.Is_Plain_Name (Name)
        or else not Attempt (F, Transcript_Op)
      then
         return False;
      end if;
      Update (F, Id, Change'Access, Found);
      return Found;
   end Append_Transcript;

   overriding
   function Write_Patch
     (F : in out Fake_Registry; Id, Name, Content : String) return Boolean
   is
      Found : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         Item.Patches.Include (Name, Content);
      end Change;
   begin
      if not Registry_Store.Is_Plain_Name (Name)
        or else not Attempt (F, Patch_Op) then
         return False;
      end if;
      Update (F, Id, Change'Access, Found);
      return Found;
   end Write_Patch;

   overriding
   function Write_Output
     (F : in out Fake_Registry; Id, Name, Content : String) return Boolean
   is
      Found : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         Item.Outputs.Include (Name, Content);
      end Change;
   begin
      if not Registry_Store.Is_Plain_Name (Name)
        or else not Attempt (F, Output_Op) then
         return False;
      end if;
      Update (F, Id, Change'Access, Found);
      return Found;
   end Write_Output;

   overriding
   function Write_Description
     (F : in out Fake_Registry; Id, Content : String) return Boolean
   is
      Found : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         Item.Description := To_Unbounded_String (Content);
         Item.Has_Description := True;
      end Change;
   begin
      if not Attempt (F, Description_Op) then
         return False;
      end if;
      Update (F, Id, Change'Access, Found);
      return Found;
   end Write_Description;

   overriding
   function Write_Definition
     (F : in out Fake_Registry; Id, Path, Content : String) return Boolean
   is
      Found : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         Item.Definitions.Include (Path, Content);
      end Change;
   begin
      if not Attempt (F, Definition_Op) then
         return False;
      end if;
      if not Registry_Store.Is_Plain_Path (Path) then
         return False;
      end if;
      Update (F, Id, Change'Access, Found);
      return Found;
   end Write_Definition;

   overriding
   function Replace_Name
     (F : in out Fake_Registry; Id, Content : String) return Boolean
   is
      Found : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         Item.Name := To_Unbounded_String (Content);
         Item.Has_Name := Content'Length > 0;
      end Change;
   begin
      if not Attempt (F, Name_Op) then
         return False;
      end if;
      Update (F, Id, Change'Access, Found);
      return Found;
   end Replace_Name;

   overriding
   function Replace_Waiting
     (F : in out Fake_Registry; Id, Content : String) return Boolean
   is
      Found : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         Item.Waiting := To_Unbounded_String (Content);
         Item.Has_Waiting := True;
      end Change;
   begin
      if not Attempt (F, Waiting_Op) then
         return False;
      end if;
      Update (F, Id, Change'Access, Found);
      return Found;
   end Replace_Waiting;

   --  An execution that is not held has nothing to remove, so that counts
   --  as removed.
   overriding
   function Remove_Waiting
     (F : in out Fake_Registry; Id : String) return Boolean
   is
      Found : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         Item.Waiting := Null_Unbounded_String;
         Item.Has_Waiting := False;
      end Change;
   begin
      if not Attempt (F, Waiting_Op) then
         return False;
      end if;
      Update (F, Id, Change'Access, Found);
      return True;
   end Remove_Waiting;

   overriding
   function Replace_Reply
     (F : in out Fake_Registry; Id, Content : String) return Boolean
   is
      Found : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         Item.Reply := To_Unbounded_String (Content);
         Item.Has_Reply := True;
      end Change;
   begin
      if not Attempt (F, Reply_Op) then
         return False;
      end if;
      Update (F, Id, Change'Access, Found);
      return Found;
   end Replace_Reply;

   overriding
   function Create_Reply
     (F : in out Fake_Registry; Id, Content : String) return Boolean
   is
      Taken : Boolean := False;
      Found : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         if Item.Has_Reply then
            Taken := True;
         else
            Item.Reply := To_Unbounded_String (Content);
            Item.Has_Reply := True;
         end if;
      end Change;
   begin
      if not Attempt (F, Reply_Op) then
         return False;
      end if;
      Update (F, Id, Change'Access, Found);
      return Found and then not Taken;
   end Create_Reply;

   overriding
   function Remove_Reply
     (F : in out Fake_Registry; Id : String) return Boolean
   is
      Found : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         Item.Reply := Null_Unbounded_String;
         Item.Has_Reply := False;
      end Change;
   begin
      if not Attempt (F, Reply_Op) then
         return False;
      end if;
      Update (F, Id, Change'Access, Found);
      return True;
   end Remove_Reply;

   overriding
   function Replace_Pause
     (F : in out Fake_Registry; Id, Content : String) return Boolean
   is
      Found : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         Item.Pause := To_Unbounded_String (Content);
         Item.Has_Pause := True;
      end Change;
   begin
      if not Attempt (F, Pause_Op) then
         return False;
      end if;
      Update (F, Id, Change'Access, Found);
      return Found;
   end Replace_Pause;

   overriding
   function Remove_Pause
     (F : in out Fake_Registry; Id : String) return Boolean
   is
      Found : Boolean;

      procedure Change (Item : in out Execution) is
      begin
         Item.Pause := Null_Unbounded_String;
         Item.Has_Pause := False;
      end Change;
   begin
      if not Attempt (F, Pause_Op) then
         return False;
      end if;
      Update (F, Id, Change'Access, Found);
      return True;
   end Remove_Pause;

   overriding
   function Remove (F : in out Fake_Registry; Id : String) return Boolean is
   begin
      if not Attempt (F, Remove_Op) then
         return False;
      end if;
      F.Held.Exclude (Id);
      return True;
   end Remove;

   overriding
   function Ids (F : Fake_Registry) return Synapse.Core.Text_Lists.Vector is
      Result : Synapse.Core.Text_Lists.Vector;
   begin
      for Place in F.Held.Iterate loop
         Result.Append (To_Unbounded_String (Executions.Key (Place)));
      end loop;
      return Result;
   end Ids;

   overriding
   function Is_Held
     (F : Fake_Registry; Id : String) return Registry_Store.Holder is
     (if F.Held.Contains (Id) then F.Held.Element (Id).Holder
      else Registry_Store.Unknown);

   overriding
   function Read_Summary
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content
   is
      Place : constant Executions.Cursor := F.Held.Find (Id);
   begin
      if Executions.Has_Element (Place)
        and then Executions.Element (Place).Has_Summary
      then
         return Registry_Store.Maybe_Content'
           (Found => True, Value => Executions.Element (Place).Summary);
      end if;
      return Registry_Store.Maybe_Content'(Found => False);
   end Read_Summary;

   overriding
   function Read_Name
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content
   is
      Place : constant Executions.Cursor := F.Held.Find (Id);
   begin
      if Executions.Has_Element (Place)
        and then Executions.Element (Place).Has_Name
      then
         return Registry_Store.Maybe_Content'
           (Found => True, Value => Executions.Element (Place).Name);
      end if;
      return Registry_Store.Maybe_Content'(Found => False);
   end Read_Name;

   overriding
   function Read_Waiting
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content
   is
      Place : constant Executions.Cursor := F.Held.Find (Id);
   begin
      if Executions.Has_Element (Place)
        and then Executions.Element (Place).Has_Waiting
      then
         return Registry_Store.Maybe_Content'
           (Found => True, Value => Executions.Element (Place).Waiting);
      end if;
      return Registry_Store.Maybe_Content'(Found => False);
   end Read_Waiting;

   overriding
   function Read_Reply
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content
   is
      Place : constant Executions.Cursor := F.Held.Find (Id);
   begin
      if Executions.Has_Element (Place)
        and then Executions.Element (Place).Has_Reply
      then
         return Registry_Store.Maybe_Content'
           (Found => True, Value => Executions.Element (Place).Reply);
      end if;
      return Registry_Store.Maybe_Content'(Found => False);
   end Read_Reply;

   overriding
   function Read_Pause
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content
   is
      Place : constant Executions.Cursor := F.Held.Find (Id);
   begin
      if Executions.Has_Element (Place)
        and then Executions.Element (Place).Has_Pause
      then
         return Registry_Store.Maybe_Content'
           (Found => True, Value => Executions.Element (Place).Pause);
      end if;
      return Registry_Store.Maybe_Content'(Found => False);
   end Read_Pause;

   overriding
   function Read_Events
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content
   is
      Place : constant Executions.Cursor := F.Held.Find (Id);
   begin
      if Executions.Has_Element (Place)
        and then Executions.Element (Place).Has_Events
      then
         return Registry_Store.Maybe_Content'
           (Found => True, Value => Executions.Element (Place).Events);
      end if;
      return Registry_Store.Maybe_Content'(Found => False);
   end Read_Events;

   overriding
   function Read_Description
     (F : Fake_Registry; Id : String) return Registry_Store.Maybe_Content
   is
      Place : constant Executions.Cursor := F.Held.Find (Id);
   begin
      if Executions.Has_Element (Place)
        and then Executions.Element (Place).Has_Description
      then
         return Registry_Store.Maybe_Content'
           (Found => True, Value => Executions.Element (Place).Description);
      end if;
      return Registry_Store.Maybe_Content'(Found => False);
   end Read_Description;

   overriding
   function Read_Definition
     (F : Fake_Registry; Id, Path : String) return Registry_Store.Maybe_Content
   is
      Place : constant Executions.Cursor := F.Held.Find (Id);
   begin
      if Executions.Has_Element (Place)
        and then Registry_Store.Is_Plain_Path (Path)
      then
         declare
            Item : constant Execution := Executions.Element (Place);
            Held : constant Contents.Cursor := Item.Definitions.Find (Path);
         begin
            if Contents.Has_Element (Held) then
               return Registry_Store.Maybe_Content'
                 (Found => True,
                  Value => To_Unbounded_String (Contents.Element (Held)));
            end if;
         end;
      end if;
      return Registry_Store.Maybe_Content'(Found => False);
   end Read_Definition;

   overriding
   function Read_Patch
     (F : Fake_Registry; Id, Name : String) return Registry_Store.Maybe_Content
   is
      Place : constant Executions.Cursor := F.Held.Find (Id);
   begin
      if Executions.Has_Element (Place)
        and then Registry_Store.Is_Plain_Name (Name) then
         declare
            Item : constant Execution := Executions.Element (Place);
            Held : constant Contents.Cursor := Item.Patches.Find (Name);
         begin
            if Contents.Has_Element (Held) then
               return Registry_Store.Maybe_Content'
                 (Found => True,
                  Value => To_Unbounded_String (Contents.Element (Held)));
            end if;
         end;
      end if;
      return Registry_Store.Maybe_Content'(Found => False);
   end Read_Patch;

   overriding
   function Read_Output
     (F : Fake_Registry; Id, Name : String) return Registry_Store.Maybe_Content
   is
      Place : constant Executions.Cursor := F.Held.Find (Id);
   begin
      if Executions.Has_Element (Place)
        and then Registry_Store.Is_Plain_Name (Name) then
         declare
            Item : constant Execution := Executions.Element (Place);
            Held : constant Contents.Cursor := Item.Outputs.Find (Name);
         begin
            if Contents.Has_Element (Held) then
               return Registry_Store.Maybe_Content'
                 (Found => True,
                  Value => To_Unbounded_String (Contents.Element (Held)));
            end if;
         end;
      end if;
      return Registry_Store.Maybe_Content'(Found => False);
   end Read_Output;

   overriding
   function Patch_Names
     (F : Fake_Registry; Id : String) return Synapse.Core.Text_Lists.Vector
   is
      Result : Synapse.Core.Text_Lists.Vector;
      Place  : constant Executions.Cursor := F.Held.Find (Id);
   begin
      if Executions.Has_Element (Place) then
         declare
            Item : constant Execution := Executions.Element (Place);
         begin
            for Held in Item.Patches.Iterate loop
               Result.Append (To_Unbounded_String (Contents.Key (Held)));
            end loop;
         end;
      end if;
      return Result;
   end Patch_Names;

   overriding
   function Transcript_Path
     (F : Fake_Registry; Id, Name : String) return String
   is
      pragma Unreferenced (F);
   begin
      return "memory:" & Id & "/transcripts/" & Name;
   end Transcript_Path;

   overriding
   function Output_Path
     (F : Fake_Registry; Id, Name : String) return String
   is
      pragma Unreferenced (F);
   begin
      return "memory:" & Id & "/outputs/" & Name;
   end Output_Path;

   overriding
   function Transcript_Names
     (F : Fake_Registry; Id : String) return Synapse.Core.Text_Lists.Vector
   is
      Result : Synapse.Core.Text_Lists.Vector;
      Place  : constant Executions.Cursor := F.Held.Find (Id);
   begin
      if Executions.Has_Element (Place) then
         declare
            Item : constant Execution := Executions.Element (Place);
         begin
            for Held in Item.Transcripts.Iterate loop
               Result.Append (To_Unbounded_String (Contents.Key (Held)));
            end loop;
         end;
      end if;
      return Result;
   end Transcript_Names;

   overriding
   function Last_Write
     (F : Fake_Registry; Id : String) return Registry_Store.Time_Options.Option
   is
      Place : constant Executions.Cursor := F.Held.Find (Id);
   begin
      if Executions.Has_Element (Place)
        and then Executions.Element (Place).Has_Summary
      then
         return Registry_Store.Time_Options.Of_Value
           (Executions.Element (Place).Written);
      end if;
      return Registry_Store.Time_Options.None;
   end Last_Write;

end Synapse.Pipeline.Fake_Registry;
