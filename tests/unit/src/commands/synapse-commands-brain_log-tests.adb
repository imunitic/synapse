with Ada.Streams.Stream_IO;
with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Adapters.Work_Dirs;
with Synapse.Brain.Entries;
with Synapse.Brain.Fragments;
with Synapse.Brain.Intentions;
with Synapse.Brain.Store;
with Synapse.Commands.Brain;
with Synapse.Core.JSON;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;
with Synapse.Test_Vault;

package body Synapse.Commands.Brain_Log.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;

   package Entries renames Synapse.Brain.Entries;
   package Fragments renames Synapse.Brain.Fragments;
   package JSON renames Synapse.Core.JSON;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   --  Runs `synapse brain` and gives what it printed.
   function Printed
     (F        : aliased in out Fixture;
      Args     : Lists.Vector;
      Expected : Exit_Code := 0) return String
   is
      Code : Exit_Code;
   begin
      F.Console.Clear;
      Code := Synapse.Commands.Brain.Run (Env (F), Args);
      Assert
        (Code = Expected,
         "the code is" & Code'Image & ": " & F.Console.Out_Text
         & F.Console.Err_Text);
      return F.Console.Out_Text;
   end Printed;

   procedure Check (Got, Expected, What : String) is
   begin
      Assert (Got = Expected, What & ": " & Got);
   end Check;

   procedure Add (F : Fixture; Items : Entries.Entry_Vectors.Vector) is
   begin
      Assert
        (Synapse.Brain.Store.Add
           (Synapse.Adapters.Work_Dirs.Root (F.Vars), Items),
         "the record is written");
   end Add;

   function A_Search
     (At_Time, Topic, Query : String) return Entries.Item is
     (Kind    => Entries.Searched,
      At_Time => +At_Time,
      Topic   => +Topic,
      Query   => +Query,
      others  => <>);

   --  It is ten in the morning of the 5th. The day before, f-1 of the topic
   --  garden was learned; today the session s1 used it after its cue.
   procedure Set_Up (F : in out Fixture; Dir : Scratch) is
      Made  : Fragments.Fragment;
      Cue   : Fragments.Trigger;
      Items : Entries.Entry_Vectors.Vector;
   begin
      Synapse.Test_Vault.Use_Vault (F, Dir);
      F.Clock.Now := +"2026-01-05T10:00:00+01:00";
      Cue.Id := +"t-1";
      Cue.Terms.Append (+"red");
      Cue.Terms.Append (+"rose");
      Made.Id := +"f-1";
      Made.Text := +"Water it.";
      Made.Topic := +"garden";
      Made.Triggers.Append (Cue);
      Items.Append
        (Entries.Item'
           (Kind    => Entries.Fragment_Made,
            At_Time => +"2026-01-04T23:59:59+01:00",
            Made    => Made,
            others  => <>));
      Items.Append
        (Entries.Item'
           (Kind       => Entries.Fired,
            At_Time    => +"2026-01-05T00:00:00+01:00",
            Origin     => +"claude",
            Episode    => +"s1",
            Target     => +"f-1",
            Trigger_Id => +"t-1",
            others     => <>));
      Items.Append
        (Entries.Item'
           (Kind    => Entries.Used,
            At_Time => +"2026-01-05T09:30:00+01:00",
            Origin  => +"claude",
            Episode => +"s1",
            Target  => +"f-1",
            others  => <>));
      Add (F, Items);
   end Set_Up;

   Learned_Line : constant String :=
     "2026-01-04 23:59 garden: learned f-1" & LF;
   Woken_Line   : constant String :=
     "00:00 garden: f-1 came up, woken by 'red rose' [claude:s1]" & LF;
   Used_Line    : constant String :=
     "09:30 garden: used f-1, woken by 'red rose' [claude:s1]" & LF;

   procedure Today_As_Text (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      --  The cue of the use is known only from what is before today.
      Check
        (Printed (F, Args ("log")), Woken_Line & Used_Line, "today");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Today_As_Text;

   procedure As_Json (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      F     : aliased Fixture;
      Items : Entries.Entry_Vectors.Vector;
   begin
      Set_Up (F, Dir);
      Check
        (Printed
           (F,
            Args
              ("log", "--since", "2026-01-05T09:00:00+01:00", "--format",
               "json")),
         "{""at"":""2026-01-05T09:30:00+01:00"",""topic"":""garden"","
         & """harness"":""claude"",""session"":""s1"",""event"":""used"","
         & """id"":""f-1"",""other"":"""",""cue"":""red rose"","
         & """query"":""""}" & LF,
         "a use");

      Items.Append
        (A_Search ("2026-01-05T09:45:00+01:00", "", "two" & LF & "lines"));
      Add (F, Items);
      declare
         Line  : constant String :=
           Printed
             (F,
              Args
                ("log", "--since", "2026-01-05T09:45:00+01:00", "--format",
                 "json"));
         Value : constant JSON.Value := JSON.Parse (Line).Item;
      begin
         Check
           (JSON.As_String (JSON.Member_Value (Value, "event")), "asked",
            "the event of a search");
         Check
           (JSON.As_String (JSON.Member_Value (Value, "query")),
            "two lines", "its query");
         Check
           (JSON.As_String (JSON.Member_Value (Value, "topic")), "",
            "its topic");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end As_Json;

   procedure Since (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Set_Up (F, Dir);
      Check
        (Printed (F, Args ("log", "--since", "2026-01-04")),
         Learned_Line & Woken_Line & Used_Line, "a day");
      Check
        (Printed (F, Args ("log", "--since", "2026-01-05T08:30:00Z")),
         Used_Line, "a time of another offset, which is included");
      Check
        (Printed (F, Args ("log", "--since", "2026-01-05T08:30:01Z")), "",
         "a second later");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Since;

   procedure Of_One_Topic (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      F     : aliased Fixture;
      Items : Entries.Entry_Vectors.Vector;
   begin
      Set_Up (F, Dir);
      Items.Append (A_Search ("2026-01-05T09:40:00+01:00", "house", "roof"));
      Items.Append (A_Search ("2026-01-05T09:41:00+01:00", "", "door"));
      Items.Append (A_Search ("at some time", "house", "wall"));
      Add (F, Items);
      Check
        (Printed (F, Args ("log", "--topic", "house")),
         "09:40 house: asked for 'roof'" & LF,
         "of a topic, without what has no time");
      Check
        (Printed (F, Args ("log", "--since", "2026-01-05T09:40:00+01:00")),
         "09:40 house: asked for 'roof'" & LF
         & "09:41 everywhere: asked for 'door'" & LF,
         "of all");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Of_One_Topic;

   procedure What_Is_Refused (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      procedure Refuse (Args : Lists.Vector) is
      begin
         Check (Printed (F, Args, 2), "", "a usage error prints nothing");
         Assert
           (Ada.Strings.Fixed.Index (F.Console.Err_Text, "usage: ") = 1,
            "but how it is used: " & F.Console.Err_Text);
      end Refuse;
   begin
      Set_Up (F, Dir);
      Refuse (Args ("log", "--since", "yesterday"));
      Refuse (Args ("log", "--since", "2026-13-01"));
      Refuse (Args ("log", "--since", "2026-01-05T09:00"));
      Refuse (Args ("log", "--since"));
      Refuse (Args ("log", "--topic"));
      Refuse (Args ("log", "--topic", "--format", "json"));
      Refuse (Args ("log", "--format", "xml"));
      Refuse (Args ("log", "garden"));

      F.Vars.Set ("SYNAPSE_BRAIN", "off");
      Check (Printed (F, Args ("log"), 1), "", "a brain that is off");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end What_Is_Refused;

   procedure No_Record (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Synapse.Test_Vault.Use_Vault (F, Dir);
      F.Clock.Now := +"2026-01-05T10:00:00Z";
      Check (Printed (F, Args ("log")), "", "without a record");
      Check (F.Console.Err_Text, "", "and no complaint");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end No_Record;

   ---------------------------------------------------------------------------
   --  Following
   ---------------------------------------------------------------------------

   --  What Reader prints when it looks at the record of F, from today on.
   function Seen
     (F : aliased in out Fixture; Reader : in out Follower) return String
   is
      Given : Options;
      Ok    : Boolean;
      Set   : Synapse.Adapters.Brain_Settings.Settings;
   begin
      Read_Options (Env (F), Args ("log", "--follow"), Given, Ok);
      Assert (Ok and then Given.Follow, "--follow is an option");
      F.Console.Clear;
      Look (Reader, Env (F), Given, Set);
      return F.Console.Out_Text;
   end Seen;

   function Record_Of (F : Fixture) return String is
     (Synapse.Brain.Store.Record_Path
        (Synapse.Adapters.Work_Dirs.Root (F.Vars)));

   procedure Only_What_Is_New (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      F      : aliased Fixture;
      Reader : Follower;
      Items  : Entries.Entry_Vectors.Vector;
   begin
      Set_Up (F, Dir);
      Check (Seen (F, Reader), Woken_Line & Used_Line, "the first look");
      Check (Seen (F, Reader), "", "nothing changed");
      Items.Append
        (Entries.Item'
           (Kind    => Entries.Used,
            At_Time => +"2026-01-05T09:50:00+01:00",
            Origin  => +"claude",
            Episode => +"s1",
            Target  => +"f-1",
            others  => <>));
      Add (F, Items);
      Check
        (Seen (F, Reader),
         "09:50 garden: used f-1, woken by 'red rose' [claude:s1]" & LF,
         "the new one, with the cue from before");
      Check (Seen (F, Reader), "", "nothing changed again");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Only_What_Is_New;

   --  Adds Text to the end of the file at Path as it is.
   procedure Append_Raw (Path, Text : String) is
      use Ada.Streams.Stream_IO;
      File : File_Type;
   begin
      Open (File, Append_File, Path);
      String'Write (Stream (File), Text);
      Close (File);
   end Append_Raw;

   procedure A_Line_Without_Its_End (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      F      : aliased Fixture;
      Reader : Follower;
      Line   : constant String :=
        Entries.To_Line
          (A_Search ("2026-01-05T09:40:00+01:00", "house", "roof"));
      Half   : constant Positive := Line'First + Line'Length / 2;
   begin
      Set_Up (F, Dir);
      Check (Seen (F, Reader), Woken_Line & Used_Line, "the first look");
      Append_Raw (Record_Of (F), Line (Line'First .. Half));
      Check (Seen (F, Reader), "", "half a line");
      Append_Raw (Record_Of (F), Line (Half + 1 .. Line'Last) & LF);
      Check
        (Seen (F, Reader), "09:40 house: asked for 'roof'" & LF,
         "the whole line");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Line_Without_Its_End;

   procedure A_Record_Begun_Again (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      F      : aliased Fixture;
      Reader : Follower;
      Items  : Entries.Entry_Vectors.Vector;
   begin
      Set_Up (F, Dir);
      Check (Seen (F, Reader), Woken_Line & Used_Line, "the first look");

      --  Between two looks: only its size tells that it is another one.
      Ada.Directories.Delete_File (Record_Of (F));
      Items.Append (A_Search ("2026-01-05T09:40:00+01:00", "house", "roof"));
      Add (F, Items);
      Check
        (Seen (F, Reader), "09:40 house: asked for 'roof'" & LF,
         "a shorter record");

      --  Seen while it is gone: the next one may then be as long or longer.
      Ada.Directories.Delete_File (Record_Of (F));
      Check (Seen (F, Reader), "", "no record any more");
      Add (F, Items);
      Check
        (Seen (F, Reader), "09:40 house: asked for 'roof'" & LF,
         "a record of the same size");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Record_Begun_Again;

   procedure A_Record_That_Comes_Later (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      F      : aliased Fixture;
      Reader : Follower;
      Items  : Entries.Entry_Vectors.Vector;
   begin
      Synapse.Test_Vault.Use_Vault (F, Dir);
      F.Clock.Now := +"2026-01-05T10:00:00+01:00";
      Check (Seen (F, Reader), "", "no record yet");
      Items.Append (A_Search ("2026-01-05T09:40:00+01:00", "house", "roof"));
      Add (F, Items);
      Check
        (Seen (F, Reader), "09:40 house: asked for 'roof'" & LF,
         "once it is there");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Record_That_Comes_Later;

   procedure Intentions_In_The_Log (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      package Store renames Synapse.Brain.Store;
      Dir    : constant Scratch := Make;
      F      : aliased Fixture;
      Reader : Follower;
      Usual  : Synapse.Adapters.Brain_Settings.Settings;
      First  : Unbounded_String;
      Second : Unbounded_String;
      Third  : Unbounded_String;
      Why    : Unbounded_String;
      Items  : Entries.Entry_Vectors.Vector;

      function Make_One (Matter : String) return Unbounded_String is
         N      : Synapse.Brain.Intentions.Intention;
         Result : Unbounded_String;
      begin
         N.What.Title := +Matter;
         N.What.Text := +("do " & Matter);
         N.What.Topic := +"house";
         N.What.Source := +"episode claude:s1";
         N.Made := +"2026-01-05T09:00:00+01:00";
         Store.Remember_Intention
           (Synapse.Adapters.Work_Dirs.Root (F.Vars), N, Usual, Result, Why);
         Assert (Why = "", To_String (Why));
         return Result;
      end Make_One;

      procedure End_One
        (Id : Unbounded_String; How : Entries.Intention_End;
         Experience : String := "") is
      begin
         Store.Forget_Intention
           (Synapse.Adapters.Work_Dirs.Root (F.Vars), To_String (Id),
            "2026-01-05T09:30:00+01:00", How, Why, Experience);
         Assert (Why = "", To_String (Why));
      end End_One;
   begin
      Synapse.Test_Vault.Use_Vault (F, Dir);
      F.Clock.Now := +"2026-01-05T10:00:00+01:00";
      First := Make_One ("roof");
      Second := Make_One ("door");
      Items.Append
        (Entries.Item'
           (Kind    => Entries.Stopped,
            At_Time => +"2026-01-05T09:15:00+01:00",
            Origin  => +"claude",
            Episode => +"s2",
            Topic   => +"house",
            Target  => First,
            others  => <>));
      Add (F, Items);
      declare
         A : constant String := To_String (First);
         B : constant String := To_String (Second);
      begin
         Check
           (Seen (F, Reader),
            "09:00 house: remembered " & A & " [claude:s1]" & LF
            & "09:00 house: remembered " & B & " [claude:s1]" & LF
            & "09:15 house: " & A & " stopped a command [claude:s2]" & LF,
            "made and stopped");
         End_One (First, Entries.Intention_Done, "e-1");
         End_One (Second, Entries.Intention_Dropped);
         Check
           (Seen (F, Reader),
            "09:30 house: " & A & " is done, kept as e-1" & LF
            & "09:30 house: forgot " & B & LF,
            "followed: done and dropped");
         Third := Make_One ("wall");
         End_One (Third, Entries.Intention_Missed);
         Check
           (Seen (F, Reader),
            "09:00 house: remembered " & To_String (Third)
            & " [claude:s1]" & LF
            & "09:30 house: forgot " & To_String (Third) & LF,
            "missed");
         declare
            Text  : constant String :=
              Printed
                (F,
                 Args
                   ("log", "--since", "2026-01-05T09:30:00+01:00",
                    "--format", "json"));
            Value : constant JSON.Value :=
              JSON.Parse
                (Text
                   (Text'First
                    .. Ada.Strings.Fixed.Index (Text, [1 => LF]) - 1)).Item;

            function Member (Key : String) return String is
              (JSON.As_String (JSON.Member_Value (Value, Key)));
         begin
            Check (Member ("event"), "done", "the event");
            Check (Member ("id"), A, "the intention");
            Check (Member ("other"), "e-1", "the experience");
            Check (Member ("topic"), "house", "its topic");
         end;
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Intentions_In_The_Log;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Commands.Brain_Log");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Today_As_Text'Access, "Without --since it is today, as text");
      Register_Routine (T, As_Json'Access, "As JSON");
      Register_Routine (T, Since'Access, "Since a day and since a time");
      Register_Routine (T, Of_One_Topic'Access, "Of one topic");
      Register_Routine (T, What_Is_Refused'Access, "What is refused");
      Register_Routine (T, No_Record'Access, "No record prints nothing");
      Register_Routine
        (T, Only_What_Is_New'Access, "A second look prints only what is new");
      Register_Routine
        (T, A_Line_Without_Its_End'Access,
         "A line without its end waits for the next look");
      Register_Routine
        (T, A_Record_Begun_Again'Access,
         "A record that was begun again is read from its beginning");
      Register_Routine
        (T, A_Record_That_Comes_Later'Access,
         "A record that comes later is found");
      Register_Routine
        (T, Intentions_In_The_Log'Access, "What happens to intentions");
   end Register_Tests;

end Synapse.Commands.Brain_Log.Tests;
