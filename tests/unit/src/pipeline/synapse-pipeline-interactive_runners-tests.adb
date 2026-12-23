with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Fake_Files;
with Synapse.Pipeline.Fake_Process;
with Synapse.Pipeline.Fake_Registry;
with Synapse.Pipeline.Fake_Terminal;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Resolved;
with Synapse.Ports.Variables;

package body Synapse.Pipeline.Interactive_Runners.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Failures.Failure_Kind;
   use type Registry_Store.Create_Result;

   package JSON renames Synapse.Core.JSON;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   function J (Text : String) return String is
      Result : String := Text;
   begin
      for C of Result loop
         if C = ''' then
            C := '"';
         end if;
      end loop;
      return Result;
   end J;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   --  Remembers what it was told, in order.
   type Recording_Observer is limited new Attention_Observer with record
      Told : Unbounded_String;
   end record;

   overriding
   procedure Waiting
     (O : in out Recording_Observer; Step, Reason : String);

   overriding
   procedure Resumed (O : in out Recording_Observer; Step : String);

   overriding
   procedure Waiting
     (O : in out Recording_Observer; Step, Reason : String) is
   begin
      Append (O.Told, "waiting " & Step & ": " & Reason & ";");
   end Waiting;

   overriding
   procedure Resumed (O : in out Recording_Observer; Step : String) is
   begin
      Append (O.Told, "resumed " & Step & ";");
   end Resumed;

   ---------------------------------------------------------------------------
   --  Records of Claude's transcript, as the harness adapter reads them
   ---------------------------------------------------------------------------

   Transcript : constant String :=
     "/home/u/.claude/projects/-work-tree/u-1.jsonl";

   function Asked (Words : String) return String is
     (J ("{'type':'user','isSidechain':false,"
         & "'message':{'role':'user','content':'" & Words & "'}}") & LF);

   function Said (Id, Words, Stop : String) return String is
     (J ("{'type':'assistant','isSidechain':false,'message':{'id':'" & Id
         & "','role':'assistant','content':[{'type':'text','text':'" & Words
         & "'}],'stop_reason':'" & Stop & "'}}") & LF);

   --  An answer that is a result: the words are the JSON, quoted for JSON.
   function Result_Said (Id, Outcome : String) return String is
     (Said (Id,
            "{\""outcome\"":\""" & Outcome
            & "\"",\""summary\"":\""did it\"",\""data\"":{}}",
            "end_turn"));

   --  A finished turn whose message is Words, whatever they hold.
   function Answered (Id, Words : String) return String is
     (J ("{'type':'assistant','isSidechain':false,'message':{'id':'" & Id
         & "','role':'assistant','content':[{'type':'text','text':")
      & JSON.To_String (JSON.Make_String (Words))
      & J ("}],'stop_reason':'end_turn'}}") & LF);

   function Tick (Path, Text : String; Ends : Boolean := False)
      return Fake_Terminal.Tick is
     (Path => To_Unbounded_String (Path), Text => To_Unbounded_String (Text),
      Ends => Ends, Code => 0);

   function Step_Of
     (Harness : Harnesses.Harness_Kind := Harnesses.Claude)
      return Resolved.Step
   is
      Result : Resolved.Step;
   begin
      Result.Name := To_Unbounded_String ("Develop");
      Result.Harness := Harness;
      Result.Assignment :=
        (Present => True,
         Text => To_Unbounded_String ("Implement the feature."));
      return Result;
   end Step_Of;

   function Request_Of
     (Step : Resolved.Step; Seconds : Natural := 90)
      return Sessions.Session_Request
   is
      Result : Sessions.Session_Request;
   begin
      Result.Step := Step;
      Result.Settings.Working_Directory := To_Unbounded_String ("/work/tree");
      Result.Initial_Input := JSON.Null_Value;
      Result.Previous_Output := JSON.Null_Value;
      Result.Timeout_Seconds := Seconds;
      return Result;
   end Request_Of;

   --  A HOME and a USERPROFILE, either of which may be unset.
   type Two_Variables is limited new Synapse.Ports.Variables.Variables
   with record
      Home    : Unbounded_String;
      Profile : Unbounded_String;
   end record;

   overriding
   function Get (V : Two_Variables; Name : String)
      return Synapse.Ports.Variables.Maybe_Value is
     (if Name = "HOME" and then Length (V.Home) > 0
      then Synapse.Core.Optional_Text.Of_Value (V.Home)
      elsif Name = "USERPROFILE" and then Length (V.Profile) > 0
      then Synapse.Core.Optional_Text.Of_Value (V.Profile)
      else Synapse.Core.Optional_Text.None);

   procedure The_Home_Directory_Is_HOME_Or_USERPROFILE
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Both   : constant Two_Variables :=
        (Home    => To_Unbounded_String ("/home/u"),
         Profile => To_Unbounded_String ("C:\Users\u"));
      Only   : constant Two_Variables :=
        (Home    => Null_Unbounded_String,
         Profile => To_Unbounded_String ("C:\Users\u"));
      Nobody : constant Two_Variables := (others => Null_Unbounded_String);
   begin
      Assert (To_String (Home_Of (Both)) = "/home/u", "HOME comes first");
      Assert
        (To_String (Home_Of (Only)) = "C:\Users\u",
         "USERPROFILE where Windows has no HOME");
      Assert (Length (Home_Of (Nobody)) = 0, "and nothing when neither is set");
   end The_Home_Directory_Is_HOME_Or_USERPROFILE;

   --  The pieces a runner is made of.
   type World is limited record
      Files    : aliased Fake_Files.Fake_Files;
      Process  : aliased Fake_Process.Fake_Process;
      Registry : aliased Fake_Registry.Fake_Registry;
      Observer : aliased Recording_Observer;
   end record;

   ---------------------------------------------------------------------------

   procedure A_Valid_Result_Ends_The_Session_And_Stops_The_Harness
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W        : World;
      Terminal : aliased Fake_Terminal.Fake_Terminal;
      Runner   : Interactive_Runner
        (W.Process'Access, Terminal'Access, W.Files'Access,
         W.Registry'Access);
   begin
      Terminal.Files := W.Files'Unchecked_Access;
      Runner.Home := To_Unbounded_String ("/home/u");
      Runner.Session_Id := To_Unbounded_String ("u-1");
      Runner.Poll := 0.0;
      Runner.Observer := W.Observer'Unchecked_Access;
      Terminal.Ticks.Append
        (Tick
           (Transcript, Asked ("go") & Said ("m1", "Working.", "tool_use")));
      Terminal.Ticks.Append (Tick (Transcript, Result_Said ("m2", "Done")));
      declare
         Got  : constant Sessions.Session_Result :=
           Runner.Run_Session (Request_Of (Step_Of));
         Args : constant String :=
           (if Terminal.Requests.Is_Empty then ""
            else To_String (Terminal.Requests.First_Element.Arguments (1)));
      begin
         Assert (Got.Succeeded, "the session succeeded");
         Assert
           (To_String (Got.Result.Outcome) = "Done",
            "with the outcome the agent gave");
         Assert (Terminal.Stopped, "and the harness was stopped");
         Assert (Length (W.Observer.Told) = 0, "nobody was waited for");
         Assert
           (Natural (Terminal.Requests.Length) = 1
            and then To_String (Terminal.Requests.First_Element.Program) =
                     "claude"
            and then To_String (Terminal.Requests.First_Element.Directory) =
                     "/work/tree"
            and then Args = "--session-id",
            "claude was started in the working directory with the session id");
      end;
   end A_Valid_Result_Ends_The_Session_And_Stops_The_Harness;

   procedure A_Prompt_Definition_Is_Sent_As_Its_Text
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W        : World;
      Terminal : aliased Fake_Terminal.Fake_Terminal;
      Runner   : Interactive_Runner
        (W.Process'Access, Terminal'Access, W.Files'Access,
         W.Registry'Access);
      Step     : Resolved.Step := Step_Of;
   begin
      --  What resolution leaves of `Prompt => Review_Code`: the text of the
      --  Prompt definition.
      Step.Assignment :=
        (Present => True,
         Text => To_Unbounded_String ("Review it carefully."));
      Terminal.Files := W.Files'Unchecked_Access;
      Runner.Home := To_Unbounded_String ("/home/u");
      Runner.Session_Id := To_Unbounded_String ("u-1");
      Runner.Poll := 0.0;
      Terminal.Ticks.Append (Tick (Transcript, Result_Said ("m1", "Done")));
      declare
         Got  : constant Sessions.Session_Result :=
           Runner.Run_Session (Request_Of (Step));
         Args : Unbounded_String;
      begin
         Assert (Got.Succeeded, "the session succeeded");
         if not Terminal.Requests.Is_Empty then
            for A of Terminal.Requests.First_Element.Arguments loop
               Append (Args, To_String (A) & " ");
            end loop;
         end if;
         Assert
           (Has (To_String (Args), "Review it carefully."),
            "the prompt's text is the first message: " & To_String (Args));
         Assert
           (not Has (To_String (Args), "--add-dir"),
            "and no directory is added");
      end;
   end A_Prompt_Definition_Is_Sent_As_Its_Text;

   procedure A_Turn_Without_A_Result_Is_Waiting_For_The_Person
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W        : World;
      Terminal : aliased Fake_Terminal.Fake_Terminal;
      Runner   : Interactive_Runner
        (W.Process'Access, Terminal'Access, W.Files'Access,
         W.Registry'Access);
   begin
      Terminal.Files := W.Files'Unchecked_Access;
      Runner.Home := To_Unbounded_String ("/home/u");
      Runner.Session_Id := To_Unbounded_String ("u-1");
      Runner.Poll := 0.0;
      Runner.Observer := W.Observer'Unchecked_Access;
      Terminal.Ticks.Append
        (Tick
           (Transcript,
            Asked ("go") & Said ("m1", "Which one?", "end_turn")));
      Terminal.Ticks.Append (Tick ("", ""));
      Terminal.Ticks.Append (Tick (Transcript, Asked ("the blue one")));
      Terminal.Ticks.Append (Tick (Transcript, Result_Said ("m2", "Done")));
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Request_Of (Step_Of));
      begin
         Assert (Got.Succeeded, "the session went on and succeeded");
         Assert
           (To_String (W.Observer.Told) =
            "waiting Develop: Which one?;resumed Develop;",
            "it was waiting once, however long, and then working again: "
            & To_String (W.Observer.Told));
      end;
   end A_Turn_Without_A_Result_Is_Waiting_For_The_Person;

   procedure A_Result_After_Waiting_Ends_The_Waiting
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W        : World;
      Terminal : aliased Fake_Terminal.Fake_Terminal;
      Runner   : Interactive_Runner
        (W.Process'Access, Terminal'Access, W.Files'Access,
         W.Registry'Access);
   begin
      Terminal.Files := W.Files'Unchecked_Access;
      Runner.Home := To_Unbounded_String ("/home/u");
      Runner.Session_Id := To_Unbounded_String ("u-1");
      Runner.Poll := 0.0;
      Runner.Observer := W.Observer'Unchecked_Access;
      Terminal.Ticks.Append
        (Tick
           (Transcript,
            Asked ("go") & Said ("m1", "Which one?", "end_turn")));
      Terminal.Ticks.Append
        (Tick (Transcript, Asked ("blue") & Result_Said ("m2", "Done")));
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Request_Of (Step_Of));
      begin
         Assert (Got.Succeeded, "the session succeeded");
         Assert
           (To_String (W.Observer.Told) =
            "waiting Develop: Which one?;resumed Develop;",
            "the person's answer and the result came between two looks, "
            & "and the waiting still ended: " & To_String (W.Observer.Told));
      end;
   end A_Result_After_Waiting_Ends_The_Waiting;

   procedure A_Harness_That_Ends_Without_A_Result_Fails
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W        : World;
      Terminal : aliased Fake_Terminal.Fake_Terminal;
      Runner   : Interactive_Runner
        (W.Process'Access, Terminal'Access, W.Files'Access,
         W.Registry'Access);
   begin
      Terminal.Files := W.Files'Unchecked_Access;
      Runner.Home := To_Unbounded_String ("/home/u");
      Runner.Session_Id := To_Unbounded_String ("u-1");
      Runner.Poll := 0.0;
      Terminal.Ticks.Append
        (Tick
           (Transcript, Asked ("go") & Said ("m1", "Working.", "tool_use")));
      Terminal.Ticks.Append (Tick ("", "", Ends => True));
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Request_Of (Step_Of));
      begin
         Assert
           (not Got.Succeeded
            and then Got.Failure.Kind = Failures.Execution_Error
            and then Has (To_String (Got.Failure.Message), "ended without a"),
            "it is an execution error that says so");
         Assert
           (To_String (Got.Failure.Step) = "Develop", "in the step");
      end;
   end A_Harness_That_Ends_Without_A_Result_Fails;

   procedure A_Session_Past_Its_Limit_Is_Stopped (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W        : World;
      Terminal : aliased Fake_Terminal.Fake_Terminal;
      Runner   : Interactive_Runner
        (W.Process'Access, Terminal'Access, W.Files'Access,
         W.Registry'Access);
   begin
      Terminal.Files := W.Files'Unchecked_Access;
      Runner.Home := To_Unbounded_String ("/home/u");
      Runner.Session_Id := To_Unbounded_String ("u-1");
      Runner.Poll := 0.2;
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Request_Of (Step_Of, Seconds => 1));
      begin
         Assert
           (not Got.Succeeded
            and then Has (To_String (Got.Failure.Message), "timed out after"),
            "it timed out");
         Assert (Terminal.Stopped, "and the harness was stopped");
      end;
   end A_Session_Past_Its_Limit_Is_Stopped;

   procedure A_Session_Without_A_Limit_Goes_On (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W        : World;
      Terminal : aliased Fake_Terminal.Fake_Terminal;
      Runner   : Interactive_Runner
        (W.Process'Access, Terminal'Access, W.Files'Access,
         W.Registry'Access);
      Request  : Sessions.Session_Request := Request_Of (Step_Of, 0);
   begin
      --  Neither is a limit for a session in a terminal.
      Request.Idle_Seconds := 1;
      Request.Command_Seconds := 1;
      Terminal.Files := W.Files'Unchecked_Access;
      Runner.Home := To_Unbounded_String ("/home/u");
      Runner.Session_Id := To_Unbounded_String ("u-1");
      Runner.Poll := 0.6;
      Terminal.Ticks.Append (Tick ("", ""));
      Terminal.Ticks.Append (Tick ("", ""));
      Terminal.Ticks.Append (Tick (Transcript, Result_Said ("m1", "Done")));
      Assert
        (Runner.Run_Session (Request).Succeeded,
         "a silence of more than a second does not end it");
   end A_Session_Without_A_Limit_Goes_On;

   type Ending_Kind is (Succeeds, Ends_Without_Result, Times_Out);

   --  A session of Claude whose transcript is longer than the tail that is
   --  watched for the result. Returns what was saved as the step's
   --  transcript, and sets Whole to the file as the harness wrote it.
   function Saved_Transcript_Of_Long_Session
     (Ending : Ending_Kind; Whole : out Unbounded_String;
      Whole_Unreadable : Boolean := False) return String
   is
      W        : World;
      Terminal : aliased Fake_Terminal.Fake_Terminal;
      Runner   : Interactive_Runner
        (W.Process'Access, Terminal'Access, W.Files'Access,
         W.Registry'Access);
      Request  : Sessions.Session_Request := Request_Of (Step_Of, 1);
      Filler   : constant String := [1 .. 1024 * 1024 + 4096 => 'x'];
   begin
      Assert (W.Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Request.Execution_Id := To_Unbounded_String ("exec-1");
      Terminal.Files := W.Files'Unchecked_Access;
      Runner.Home := To_Unbounded_String ("/home/u");
      Runner.Session_Id := To_Unbounded_String ("u-1");
      Runner.Poll := (if Ending = Times_Out then 0.2 else 0.0);
      if Whole_Unreadable then
         W.Files.Unreadable_Whole.Include (Transcript);
      end if;
      Terminal.Ticks.Append
        (Tick (Transcript, Asked ("go") & Said ("m1", Filler, "tool_use")));
      case Ending is
         when Succeeds =>
            Terminal.Ticks.Append
              (Tick (Transcript, Result_Said ("m2", "Done")));
         when Ends_Without_Result =>
            Terminal.Ticks.Append (Tick ("", "", Ends => True));
         when Times_Out =>
            null;
      end case;
      declare
         Got : constant Sessions.Session_Result := Runner.Run_Session (Request);
      begin
         Assert (Got.Succeeded = (Ending = Succeeds), "the session's outcome");
         Assert (Got.Transcript.Found, "a transcript was kept");
      end;
      Whole := To_Unbounded_String (W.Files.Files.Element (Transcript));
      return W.Registry.Held.Element ("exec-1").Transcripts.First_Element;
   end Saved_Transcript_Of_Long_Session;

   --  What the record holds of the transcript, write by write, while a
   --  session of Claude goes on and when it ends as Ending says.
   procedure A_Running_Session_Keeps_Its_Transcript_In_The_Record
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      First  : constant String :=
        Asked ("go") & Said ("m1", "One.", "tool_use");
      Second : constant String := Said ("m2", "Two.", "tool_use");
      Last   : constant String := Result_Said ("m3", "Done");
   begin
      for Ending in Ending_Kind loop
         declare
            W        : World;
            Terminal : aliased Fake_Terminal.Fake_Terminal;
            Runner   : Interactive_Runner
              (W.Process'Access, Terminal'Access, W.Files'Access,
               W.Registry'Access);
            Request  : Sessions.Session_Request := Request_Of (Step_Of, 1);
            Whole    : Unbounded_String :=
              To_Unbounded_String (First & Second);
         begin
            Assert
              (W.Registry.Create ("exec-1") = Registry_Store.Created, "made");
            Request.Execution_Id := To_Unbounded_String ("exec-1");
            Terminal.Files := W.Files'Unchecked_Access;
            Runner.Home := To_Unbounded_String ("/home/u");
            Runner.Session_Id := To_Unbounded_String ("u-1");
            Runner.Poll := (if Ending = Times_Out then 0.2 else 0.0);
            Terminal.Ticks.Append (Tick (Transcript, First));
            Terminal.Ticks.Append (Tick (Transcript, Second));
            case Ending is
               when Succeeds =>
                  Terminal.Ticks.Append (Tick (Transcript, Last));
                  Append (Whole, Last);
               when Ends_Without_Result =>
                  Terminal.Ticks.Append (Tick ("", "", Ends => True));
               when Times_Out =>
                  null;
            end case;
            declare
               Got    : constant Sessions.Session_Result :=
                 Runner.Run_Session (Request);
               Writes : Fake_Registry.Texts.Vector renames
                 W.Registry.Transcript_Writes;
               Name   : constant String := Ending_Kind'Image (Ending);
            begin
               Assert
                 (Got.Succeeded = (Ending = Succeeds), Name & ": outcome");
               Assert
                 (Got.Transcript.Found, Name & ": a transcript was kept");
               Assert
                 (Natural (Writes.Length) >= 4,
                  Name & ": the record was written to");
               Assert (Writes (1) = "", Name & ": it starts empty");
               Assert
                 (Writes (2) = First,
                  Name & ": then holds what the first look read");
               Assert
                 (Writes (3) = First & Second,
                  Name & ": and grows with the session");
               Assert
                 (Writes (Writes.Last_Index) = To_String (Whole),
                  Name & ": it ends as the whole transcript");
            end;
         end;
      end loop;
   end A_Running_Session_Keeps_Its_Transcript_In_The_Record;

   --  A record that refuses the writes made while the session goes on does
   --  not change how the step ends, and the final save is still made.
   procedure A_Record_That_Refuses_Writes_Does_Not_Change_The_Step
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      First    : constant String :=
        Asked ("go") & Said ("m1", "Working.", "tool_use");
      Last     : constant String := Result_Said ("m2", "Done");
      W        : World;
      Terminal : aliased Fake_Terminal.Fake_Terminal;
      Runner   : Interactive_Runner
        (W.Process'Access, Terminal'Access, W.Files'Access,
         W.Registry'Access);
      Request  : Sessions.Session_Request := Request_Of (Step_Of, 1);
   begin
      Assert (W.Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Request.Execution_Id := To_Unbounded_String ("exec-1");
      Terminal.Files := W.Files'Unchecked_Access;
      Runner.Home := To_Unbounded_String ("/home/u");
      Runner.Session_Id := To_Unbounded_String ("u-1");
      Runner.Poll := 0.0;
      Terminal.Ticks.Append (Tick (Transcript, First));
      Terminal.Ticks.Append (Tick (Transcript, Last));
      --  The start of the file and the two polls that read text.
      W.Registry.Fail (Fake_Registry.Transcript_Op, 3);
      declare
         Got    : constant Sessions.Session_Result :=
           Runner.Run_Session (Request);
         Writes : Fake_Registry.Texts.Vector renames
           W.Registry.Transcript_Writes;
      begin
         Assert (Got.Succeeded, "the step succeeded");
         Assert
           (To_String (Got.Result.Outcome) = "Done",
            "with the outcome the agent gave");
         Assert (Got.Transcript.Found, "the final save was made");
         Assert
           (Natural (Writes.Length) = 1
            and then Writes (1) = First & Last,
            "it is the only write the record accepted");
      end;
   end A_Record_That_Refuses_Writes_Does_Not_Change_The_Step;

   procedure A_Long_Transcript_Is_Saved_Whole (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Whole : Unbounded_String;
   begin
      for Ending in Ending_Kind loop
         declare
            Saved : constant String :=
              Saved_Transcript_Of_Long_Session (Ending, Whole);
         begin
            Assert
              (Length (Whole) > 1024 * 1024,
               Ending_Kind'Image (Ending) & ": the transcript is long");
            Assert
              (Saved = To_String (Whole),
               Ending_Kind'Image (Ending) & ": the saved transcript is whole");
            Assert
              (Saved (Saved'First .. Saved'First + Asked ("go")'Length - 1) =
               Asked ("go"),
               Ending_Kind'Image (Ending) & ": it begins with the first line");
         end;
      end loop;
   end A_Long_Transcript_Is_Saved_Whole;

   procedure The_Last_Tail_Is_Kept_When_The_Whole_Cannot_Be_Read
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Whole : Unbounded_String;
   begin
      for Ending in Ending_Kind loop
         declare
            Saved : constant String :=
              Saved_Transcript_Of_Long_Session
                (Ending, Whole, Whole_Unreadable => True);
         begin
            Assert
              (Saved'Length = 1024 * 1024,
               Ending_Kind'Image (Ending) & ": the last tail read is kept");
            Assert
              (Saved = To_String (Whole)
                         (Length (Whole) - 1024 * 1024 + 1 .. Length (Whole)),
               Ending_Kind'Image (Ending) & ": it is the end of the file");
         end;
      end loop;
   end The_Last_Tail_Is_Kept_When_The_Whole_Cannot_Be_Read;

   procedure A_Harness_That_Cannot_Be_Started_Fails
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W        : World;
      Terminal : aliased Fake_Terminal.Fake_Terminal;
      Runner   : Interactive_Runner
        (W.Process'Access, Terminal'Access, W.Files'Access,
         W.Registry'Access);
   begin
      Terminal.Files := W.Files'Unchecked_Access;
      Terminal.Refusal := To_Unbounded_String ("'claude' was not found");
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Request_Of (Step_Of));
      begin
         Assert
           (not Got.Succeeded
            and then To_String (Got.Failure.Message) =
                     "cannot run Claude: 'claude' was not found",
            "it says which harness and why");
      end;
   end A_Harness_That_Cannot_Be_Started_Fails;

   procedure The_Transcript_Of_OpenCode_Is_The_Output_Of_A_Command
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W        : World;
      Terminal : aliased Fake_Terminal.Fake_Terminal;
      Runner   : Interactive_Runner
        (W.Process'Access, Terminal'Access, W.Files'Access,
         W.Registry'Access);

      function Export (Messages : String) return String is
        (J ("{'info':{},'messages':[" & Messages & "]}"));

      Asked_It : constant String :=
        J ("{'type':'user','text':'go','files':[]}");
      Answer   : constant String :=
        J ("{'type':'assistant','content':[{'type':'text','text':"
           & "'{\""outcome\"":\""Done\"",\""summary\"":\""s\"","
           & "\""data\"":{}}'}]}");
      Idle     : constant String :=
        J ("{'type':'idle','outcome':'succeeded'}");
      Request  : Sessions.Session_Request :=
        Request_Of (Step_Of (Harnesses.Opencode));
   begin
      Terminal.Files := W.Files'Unchecked_Access;
      Runner.Session_Id := To_Unbounded_String ("x1");
      Runner.Poll := 0.0;
      Request.Execution_Id := To_Unbounded_String ("exec-1");
      Assert (W.Registry.Create ("exec-1") = Registry_Store.Created, "made");
      W.Process.Outcomes.Append (Fake_Process.Exited (Export ("")));
      W.Process.Outcomes.Append (Fake_Process.Exited ("", Code => 1));
      W.Process.Outcomes.Append (Fake_Process.Exited (Export (Asked_It)));
      W.Process.Outcomes.Append
        (Fake_Process.Exited (Export (Asked_It & "," & Answer & "," & Idle)));
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Request);
      begin
         Assert (Got.Succeeded, "the session succeeded");
         Assert
           (W.Registry.Held.Element ("exec-1").Transcripts.First_Element =
            Export (Asked_It & "," & Answer & "," & Idle),
            "the saved transcript is the final export");
         Assert
           (Natural (W.Process.Requests.Length) = 4,
            "each look ran a command");
         declare
            Writes : Fake_Registry.Texts.Vector renames
              W.Registry.Transcript_Writes;
         begin
            Assert (Writes (1) = "", "the record starts empty");
            Assert
              (Writes (2) = Export (""),
               "then holds the export of the first look");
            Assert
              (Writes (3) = Export (Asked_It),
               "a look whose command failed left the record as it was");
            Assert
              (Writes (Writes.Last_Index) =
                 Export (Asked_It & "," & Answer & "," & Idle),
               "and it ends as the final export");
         end;
         declare
            First : constant Session_Process.Process_Request :=
              W.Process.Requests (1);
         begin
            Assert
              (To_String (First.Program) = "opencode"
               and then Has (To_String (First.Arguments (2)), "export"),
               "`opencode session export`");
         end;
         Assert (Terminal.Stopped, "and the harness was stopped");
      end;
   end The_Transcript_Of_OpenCode_Is_The_Output_Of_A_Command;

   ---------------------------------------------------------------------------
   --  Refused results
   ---------------------------------------------------------------------------

   function Parsed (Text : String) return JSON.Value is
      Result : constant JSON.Parse_Result := JSON.Parse (J (Text));
   begin
      Assert (Result.Ok, "the sample is JSON: " & Text);
      return Result.Item;
   end Parsed;

   --  A step that may end with Done or Blocked and declares one field of
   --  data, which it requires.
   function Declaring_Step return Resolved.Step is
      Result : Resolved.Step := Step_Of;
   begin
      Result.Outcomes :=
        Parsed ("{'Done':'All done.','Blocked':'Stuck.'}");
      Result.Data :=
        Parsed
          ("{'fields':{'item':{'type':'string','required':true,"
           & "'description':'The item.'}}}");
      return Result;
   end Declaring_Step;

   Corrected : constant String :=
     "{'outcome':'Done','summary':'corrected','data':{'item':'x'}}";

   --  What the observer is told in a session of Declaring_Step whose agent
   --  ends a turn with Refused and, once the person has answered, with a
   --  corrected result. Asserts that the session comes to the corrected one.
   function Told_Of_Refusal (Refused : String) return String is
      W        : World;
      Terminal : aliased Fake_Terminal.Fake_Terminal;
      Runner   : Interactive_Runner
        (W.Process'Access, Terminal'Access, W.Files'Access,
         W.Registry'Access);
   begin
      Terminal.Files := W.Files'Unchecked_Access;
      Runner.Home := To_Unbounded_String ("/home/u");
      Runner.Session_Id := To_Unbounded_String ("u-1");
      Runner.Poll := 0.0;
      Runner.Observer := W.Observer'Unchecked_Access;
      Terminal.Ticks.Append
        (Tick (Transcript, Asked ("go") & Answered ("m1", Refused)));
      Terminal.Ticks.Append (Tick ("", ""));
      Terminal.Ticks.Append (Tick (Transcript, Asked ("correct it")));
      Terminal.Ticks.Append
        (Tick (Transcript, Answered ("m2", J (Corrected))));
      declare
         Got : constant Sessions.Session_Result :=
           Runner.Run_Session (Request_Of (Declaring_Step));
      begin
         Assert
           (Got.Succeeded
            and then To_String (Got.Result.Summary) = "corrected",
            "the session came to the corrected result: "
            & To_String (W.Observer.Told));
         Assert (Terminal.Looks = 4, "after the harness was left running");
         return To_String (W.Observer.Told);
      end;
   end Told_Of_Refusal;

   --  What the observer is told of one refusal for Problems, then corrected.
   function Refusal (Problems : String) return String is
     ("waiting Develop: the result was refused: " & Problems
      & ";resumed Develop;");

   Undeclared_Outcome : constant String :=
     "{'outcome':'Approved','summary':'first','data':{'item':'x'}}";

   Undeclared_Outcome_Problem : constant String :=
     "the outcome 'Approved' is not one this step declares: Done, Blocked";

   procedure An_Undeclared_Outcome_Keeps_The_Session_Open
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Told : constant String := Told_Of_Refusal (J (Undeclared_Outcome));
   begin
      Assert (Told = Refusal (Undeclared_Outcome_Problem), "told: " & Told);
   end An_Undeclared_Outcome_Keeps_The_Session_Open;

   procedure Every_Data_Problem_Is_Named (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Told : constant String :=
        Told_Of_Refusal
          (J ("{'outcome':'Done','summary':'first','data':{'extra':1}}"));
   begin
      Assert
        (Has (Told, "waiting Develop: the result was refused: ")
         and then Has (Told, "data.item: required field is missing")
         and then Has (Told, "; ")
         and then Has (Told, "data.extra"),
         "told: " & Told);
   end Every_Data_Problem_Is_Named;

   procedure A_Member_Beside_Data_Is_Refused_By_Name
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Told : constant String :=
        Told_Of_Refusal
          (J ("{'outcome':'Done','summary':'first','data':{},'item':'x'}"));
   begin
      Assert
        (Told =
           Refusal
             ("result: 'item' is not allowed; a result has outcome, summary "
              & "and data, and nothing else"),
         "told: " & Told);
   end A_Member_Beside_Data_Is_Refused_By_Name;

   procedure Broken_JSON_Is_Refused_As_Not_JSON
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Told : constant String :=
        Told_Of_Refusal (LF & J ("{'outcome':'Done',"));
   begin
      Assert
        (Has (Told, "waiting Develop: the result was refused: "
                    & "result: not JSON: "),
         "told: " & Told);
   end Broken_JSON_Is_Refused_As_Not_JSON;

   procedure A_Fenced_Refused_Result_Is_Refused_Too
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Told : constant String :=
        Told_Of_Refusal
          ("```json" & LF & LF & J (Undeclared_Outcome) & LF & "```");
   begin
      Assert (Told = Refusal (Undeclared_Outcome_Problem), "told: " & Told);
   end A_Fenced_Refused_Result_Is_Refused_Too;

   procedure A_Long_Refusal_Is_Not_Cut (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Long : constant String (1 .. 400) := [others => 'a'];
      Told : constant String :=
        Told_Of_Refusal
          (J ("{'outcome':'Done','summary':'first','data':{'item':'x','"
              & Long & "':1,'last':2}}"));
   begin
      Assert
        (Has (Told, "data." & Long) and then Has (Told, "data.last"),
         "the last problem is named: " & Told);
   end A_Long_Refusal_Is_Not_Cut;

   ---------------------------------------------------------------------------
   --  Continued sessions
   ---------------------------------------------------------------------------

   Heading : constant String :=
     "Your previous attempt ended with this result. A person has looked at "
     & "it and gives you these instructions:";

   --  The request that continues Step with Instructions after its last
   --  result, which ended Blocked.
   function Instructed
     (Step : Resolved.Step; Instructions : String)
      return Sessions.Session_Request
   is
      Result : Sessions.Session_Request := Request_Of (Step);
   begin
      Result.Instructions :=
        Synapse.Core.Optional_Text.Of_Value
          (To_Unbounded_String (Instructions));
      Result.Last_Result :=
        Parsed ("{'outcome':'Blocked','summary':'did it','data':{}}");
      return Result;
   end Instructed;

   --  Readies Terminal for the next session, which does what Ticks say.
   procedure Next_Session (Terminal : in out Fake_Terminal.Fake_Terminal) is
   begin
      Terminal.Stopped := False;
      Terminal.Looks := 0;
      Terminal.Ticks.Clear;
   end Next_Session;

   function Arguments_Of (Request : Session_Process.Process_Request)
      return String
   is
      Result : Unbounded_String;
   begin
      for A of Request.Arguments loop
         Append (Result, To_String (A) & " ");
      end loop;
      return To_String (Result);
   end Arguments_Of;

   procedure Instructions_Reopen_The_Session_Of_The_Visit
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W        : World;
      Terminal : aliased Fake_Terminal.Fake_Terminal;
      Runner   : Interactive_Runner
        (W.Process'Access, Terminal'Access, W.Files'Access,
         W.Registry'Access);
      First    : constant String :=
        Asked ("go") & Result_Said ("m1", "Blocked");
      Second   : constant String :=
        Asked ("use the branch") & Result_Said ("m2", "Done");
      Request  : Sessions.Session_Request :=
        Instructed (Step_Of, "use the branch");
      Opening  : Sessions.Session_Request := Request_Of (Step_Of);
   begin
      Assert (W.Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Opening.Execution_Id := To_Unbounded_String ("exec-1");
      Request.Execution_Id := To_Unbounded_String ("exec-1");
      Opening.Settings.Environment.Insert ("SYNAPSE_BRAIN", "on");
      Request.Settings.Environment.Insert ("SYNAPSE_BRAIN", "on");
      Terminal.Files := W.Files'Unchecked_Access;
      Runner.Home := To_Unbounded_String ("/home/u");
      Runner.Session_Id := To_Unbounded_String ("u-1");
      Runner.Poll := 0.0;
      Terminal.Ticks.Append (Tick (Transcript, First));
      Assert
        (To_String (Runner.Run_Session (Opening).Result.Outcome) = "Blocked",
         "the first session ended Blocked");

      Next_Session (Terminal);
      --  The first look sees the old result still last in the transcript.
      Terminal.Ticks.Append (Tick ("", ""));
      Terminal.Ticks.Append (Tick (Transcript, Asked ("use the branch")));
      Terminal.Ticks.Append (Tick (Transcript, Result_Said ("m2", "Done")));
      declare
         Got     : constant Sessions.Session_Result :=
           Runner.Run_Session (Request);
         Started : constant Session_Process.Process_Request :=
           Terminal.Requests.Last_Element;
      begin
         Assert
           (Natural (Terminal.Requests.Length) = 2
            and then To_String (Started.Program) = "claude"
            and then To_String (Started.Arguments (1)) = "--resume"
            and then To_String (Started.Arguments (2)) = "u-1"
            and then To_String (Started.Arguments.Last_Element) =
                     "use the branch",
            "claude reopened the same session with the instructions: "
            & Arguments_Of (Started));
         Assert
           ((for all Asked of Terminal.Requests =>
               To_String (Asked.Environment.Last_Element) =
               "SYNAPSE_BRAIN=off"),
            "both had the brain switched off last, over the configured value");
         Assert
           (Got.Succeeded and then To_String (Got.Result.Outcome) = "Done",
            "the old result was not taken; the new one was");
         Assert (Terminal.Looks = 3, "it came at the third look");
         Assert
           (W.Registry.Held.Element ("exec-1").Transcripts.First_Element =
            First & Second,
            "the kept transcript holds both sessions");
      end;
   end Instructions_Reopen_The_Session_Of_The_Visit;

   --  A session that reads images writes a transcript larger than the main
   --  thread's stack, which is 8 MiB. It is kept whole when the session ends
   --  and when it is reopened.
   procedure A_Transcript_Larger_Than_The_Stack_Is_Kept
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W        : World;
      Terminal : aliased Fake_Terminal.Fake_Terminal;
      Runner   : Interactive_Runner
        (W.Process'Access, Terminal'Access, W.Files'Access,
         W.Registry'Access);
      Request  : Sessions.Session_Request :=
        Instructed (Step_Of, "use the branch");
      Opening  : Sessions.Session_Request := Request_Of (Step_Of);
      Whole    : Unbounded_String := To_Unbounded_String (Asked ("go"));

      function Is_Kept return Boolean is
        (Whole = W.Registry.Held.Element ("exec-1").Transcripts
                   .First_Element);
   begin
      --  Twelve lines of 1 MiB, then the result.
      for I in 1 .. 12 loop
         Append (Whole, (1024 * 1024) * 'x');
         Append (Whole, LF);
      end loop;
      Append (Whole, Result_Said ("m1", "Blocked"));

      Assert (W.Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Opening.Execution_Id := To_Unbounded_String ("exec-1");
      Request.Execution_Id := To_Unbounded_String ("exec-1");
      Terminal.Files := W.Files'Unchecked_Access;
      Runner.Home := To_Unbounded_String ("/home/u");
      Runner.Session_Id := To_Unbounded_String ("u-1");
      Runner.Poll := 0.0;
      Terminal.Ticks.Append
        (Fake_Terminal.Tick'
           (Path => To_Unbounded_String (Transcript), Text => Whole,
            Ends => False, Code => 0));
      Assert
        (To_String (Runner.Run_Session (Opening).Result.Outcome) = "Blocked",
         "the first session ended Blocked");
      Assert (Is_Kept, "its transcript is kept whole");

      Next_Session (Terminal);
      Terminal.Ticks.Append (Tick (Transcript, Asked ("use the branch")));
      Terminal.Ticks.Append (Tick (Transcript, Result_Said ("m2", "Done")));
      Append (Whole, Asked ("use the branch") & Result_Said ("m2", "Done"));
      Assert
        (To_String (Runner.Run_Session (Request).Result.Outcome) = "Done",
         "the reopened session came to the new result");
      Assert (Is_Kept, "the kept transcript holds both sessions");
   end A_Transcript_Larger_Than_The_Stack_Is_Kept;

   procedure A_Session_That_Cannot_Be_Reopened_Starts_Anew
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      W        : World;
      Terminal : aliased Fake_Terminal.Fake_Terminal;
      Runner   : Interactive_Runner
        (W.Process'Access, Terminal'Access, W.Files'Access,
         W.Registry'Access);

      function Export (Messages : String) return String is
        (J ("{'info':{},'messages':[" & Messages & "]}"));

      function Answer (Outcome : String) return String is
        (J ("{'type':'assistant','content':[{'type':'text','text':"
            & "'{\""outcome\"":\""" & Outcome & "\"",\""summary\"":"
            & "\""s\"",\""data\"":{}}'}]}"));

      Asked_It : constant String :=
        J ("{'type':'user','text':'go','files':[]}");
      Idle     : constant String :=
        J ("{'type':'idle','outcome':'succeeded'}");
      Step     : constant Resolved.Step := Step_Of (Harnesses.Opencode);
      Opening  : Sessions.Session_Request := Request_Of (Step);
      Request  : Sessions.Session_Request :=
        Instructed (Step, "use the branch");
      First    : constant String :=
        Export (Asked_It & "," & Answer ("Blocked") & "," & Idle);
      Second   : constant String :=
        Export (Asked_It & "," & Answer ("Done") & "," & Idle);
   begin
      Assert (W.Registry.Create ("exec-1") = Registry_Store.Created, "made");
      Opening.Execution_Id := To_Unbounded_String ("exec-1");
      Request.Execution_Id := To_Unbounded_String ("exec-1");
      Terminal.Files := W.Files'Unchecked_Access;
      Runner.Session_Id := To_Unbounded_String ("x1");
      Runner.Poll := 0.0;
      W.Process.Outcomes.Append (Fake_Process.Exited (First));
      Assert
        (To_String (Runner.Run_Session (Opening).Result.Outcome) = "Blocked",
         "the first session ended Blocked");

      Next_Session (Terminal);
      W.Process.Outcomes.Append (Fake_Process.Exited (Second));
      declare
         Got     : constant Sessions.Session_Result :=
           Runner.Run_Session (Request);
         Started : constant String :=
           Arguments_Of (Terminal.Requests.Last_Element);
         Exports : Fake_Process.Request_Vectors.Vector renames
           W.Process.Requests;
      begin
         Assert
           (Natural (Terminal.Requests.Length) = 2
            and then To_String (Terminal.Requests.Last_Element.Program) =
                     "opencode",
            "a new session of OpenCode was started");
         Assert
           (Has (Started, Heading) and then Has (Started, "use the branch"),
            "its prompt holds the heading and the instructions: " & Started);
         Assert
           (Natural (Exports.Length) = 2
            and then Arguments_Of (Exports (1)) /= Arguments_Of (Exports (2)),
            "under a new id");
         Assert
           (Got.Succeeded and then To_String (Got.Result.Outcome) = "Done",
            "it came to the new result");
         Assert
           (W.Registry.Held.Element ("exec-1").Transcripts.First_Element =
            First & Second,
            "the kept transcript holds the earlier session, then the new one");
      end;
   end A_Session_That_Cannot_Be_Reopened_Starts_Anew;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Interactive_Runners");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, The_Home_Directory_Is_HOME_Or_USERPROFILE'Access,
         "The home directory is HOME or USERPROFILE");
      Register_Routine
        (T, A_Valid_Result_Ends_The_Session_And_Stops_The_Harness'Access,
         "A valid result ends the session and stops the harness");
      Register_Routine
        (T, A_Prompt_Definition_Is_Sent_As_Its_Text'Access,
         "A step whose prompt came from a Prompt definition is sent that "
         & "text");
      Register_Routine
        (T, A_Turn_Without_A_Result_Is_Waiting_For_The_Person'Access,
         "A turn without a result is waiting for the person");
      Register_Routine
        (T, A_Result_After_Waiting_Ends_The_Waiting'Access,
         "A result after waiting ends the waiting");
      Register_Routine
        (T, An_Undeclared_Outcome_Keeps_The_Session_Open'Access,
         "An undeclared outcome keeps the session open until it is "
         & "corrected");
      Register_Routine
        (T, Every_Data_Problem_Is_Named'Access,
         "A refused result names every problem with its data");
      Register_Routine
        (T, A_Member_Beside_Data_Is_Refused_By_Name'Access,
         "A member beside data is refused by name");
      Register_Routine
        (T, Broken_JSON_Is_Refused_As_Not_JSON'Access,
         "Broken JSON that starts with a brace is refused as not JSON");
      Register_Routine
        (T, A_Fenced_Refused_Result_Is_Refused_Too'Access,
         "A fenced refused result is refused too");
      Register_Routine
        (T, A_Long_Refusal_Is_Not_Cut'Access,
         "The reason for a refusal is not cut short");
      Register_Routine
        (T, A_Harness_That_Ends_Without_A_Result_Fails'Access,
         "A harness that ends without a result fails");
      Register_Routine
        (T, A_Session_Past_Its_Limit_Is_Stopped'Access,
         "A session past its limit is stopped");
      Register_Routine
        (T, A_Session_Without_A_Limit_Goes_On'Access,
         "A session without a limit goes on");
      Register_Routine
        (T, A_Long_Transcript_Is_Saved_Whole'Access,
         "A long transcript is saved whole");
      Register_Routine
        (T, The_Last_Tail_Is_Kept_When_The_Whole_Cannot_Be_Read'Access,
         "The last tail is kept when the whole cannot be read");
      Register_Routine
        (T, A_Harness_That_Cannot_Be_Started_Fails'Access,
         "A harness that cannot be started fails");
      Register_Routine
        (T, A_Running_Session_Keeps_Its_Transcript_In_The_Record'Access,
         "A running session keeps its transcript in the record");
      Register_Routine
        (T, A_Record_That_Refuses_Writes_Does_Not_Change_The_Step'Access,
         "A record that refuses writes does not change the step");
      Register_Routine
        (T, The_Transcript_Of_OpenCode_Is_The_Output_Of_A_Command'Access,
         "The transcript of OpenCode is the output of a command");
      Register_Routine
        (T, Instructions_Reopen_The_Session_Of_The_Visit'Access,
         "Instructions reopen the session of the visit");
      Register_Routine
        (T, A_Transcript_Larger_Than_The_Stack_Is_Kept'Access,
         "A transcript larger than the stack is kept");
      Register_Routine
        (T, A_Session_That_Cannot_Be_Reopened_Starts_Anew'Access,
         "A session that cannot be reopened starts anew");
   end Register_Tests;

end Synapse.Pipeline.Interactive_Runners.Tests;
