with AUnit.Assertions;

with Synapse.Adapters.Fake_Clock;
with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Contexts;
with Synapse.Pipeline.Fake_Files;
with Synapse.Pipeline.Fake_Registry;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Inspection;
with Synapse.Pipeline.Resolved;
with Synapse.Pipeline.States;

package body Synapse.Pipeline.Record_Escalations.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Escalations.Reply_Kind;
   use type Inspection.Attention_State;
   use type Inspection.Wait_Kind;
   use type Registry_Store.Create_Result;

   package JSON renames Synapse.Core.JSON;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   Id : constant String := "exec-1";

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

   ---------------------------------------------------------------------------
   --  A registry that holds the next replies a person writes: each time the
   --  run removes the reply, the next one is there.
   ---------------------------------------------------------------------------

   type Scripted_Registry is limited new Fake_Registry.Fake_Registry with
   record
      Next         : Fake_Registry.Texts.Vector;

      --  What the run last wrote as what it waits for.
      Last_Waiting : Unbounded_String;
   end record;

   overriding
   function Replace_Waiting
     (F : in out Scripted_Registry; Id, Content : String) return Boolean;

   overriding
   function Remove_Reply
     (F : in out Scripted_Registry; Id : String) return Boolean;

   overriding
   function Replace_Waiting
     (F : in out Scripted_Registry; Id, Content : String) return Boolean is
   begin
      F.Last_Waiting := To_Unbounded_String (Content);
      return Fake_Registry.Fake_Registry (F).Replace_Waiting (Id, Content);
   end Replace_Waiting;

   overriding
   function Remove_Reply
     (F : in out Scripted_Registry; Id : String) return Boolean
   is
      Removed : constant Boolean :=
        Fake_Registry.Fake_Registry (F).Remove_Reply (Id);
   begin
      if not F.Next.Is_Empty then
         declare
            Written : constant Boolean :=
              F.Replace_Reply (Id, F.Next.First_Element);
            pragma Unreferenced (Written);
         begin
            F.Next.Delete_First;
         end;
      end if;
      return Removed;
   end Remove_Reply;

   ---------------------------------------------------------------------------
   --  Files whose Claude transcript gains a turn after it was first read, as
   --  a session a person works in does.
   ---------------------------------------------------------------------------

   Transcript : constant String :=
     "/home/u/.claude/projects/-work-tree/u-1.jsonl";

   function Asked (Words : String) return String is
     (J ("{'type':'user','isSidechain':false,"
         & "'message':{'role':'user','content':'" & Words & "'}}") & LF);

   function Said (Id, Words : String) return String is
     (J ("{'type':'assistant','isSidechain':false,'message':{'id':'" & Id
         & "','role':'assistant','content':[{'type':'text','text':'" & Words
         & "'}],'stop_reason':'end_turn'}}") & LF);

   One_Turn  : constant String := Asked ("go") & Said ("m1", "First.");
   Two_Turns : constant String :=
     One_Turn & Asked ("more") & Said ("m2", "Second.");

   --  How often the transcript was read; the first read sees one turn.
   Reads : Natural := 0;

   type Growing_Files is limited new Fake_Files.Fake_Files with null record;

   overriding
   function Read_All
     (F : Growing_Files; Path : String) return File_System.Maybe_Content;

   overriding
   function Read_All
     (F : Growing_Files; Path : String) return File_System.Maybe_Content is
   begin
      if Path /= Transcript then
         return Fake_Files.Fake_Files (F).Read_All (Path);
      end if;
      Reads := Reads + 1;
      return
        (Found => True,
         Value =>
           To_Unbounded_String (if Reads = 1 then One_Turn else Two_Turns));
   end Read_All;

   ---------------------------------------------------------------------------
   --  Files whose transcript, when read, finds the person gone: the attach
   --  has written `{"detached": true}` to Leaving_Store.
   ---------------------------------------------------------------------------

   Leaving_Store : access Scripted_Registry;

   type Leaving_Files is limited new Fake_Files.Fake_Files with null record;

   overriding
   function Read_All
     (F : Leaving_Files; Path : String) return File_System.Maybe_Content;

   overriding
   function Read_All
     (F : Leaving_Files; Path : String) return File_System.Maybe_Content is
   begin
      if Path = Transcript and then Leaving_Store /= null then
         declare
            Written : constant Boolean :=
              Fake_Registry.Fake_Registry (Leaving_Store.all).Replace_Reply
                (Id, J ("{'detached':true}"));
            pragma Unreferenced (Written);
         begin
            null;
         end;
      end if;
      return Fake_Files.Fake_Files (F).Read_All (Path);
   end Read_All;

   --  A terminal that is gone, whatever its pid.
   function Gone (Pid : Positive) return Boolean is (False);

   ---------------------------------------------------------------------------

   function Initial_State return States.State is
      Pipeline : Resolved.Pipeline;
   begin
      Pipeline.Name := To_Unbounded_String ("P");
      Pipeline.Steps.Append
        (Resolved.Step'
           (Name => To_Unbounded_String ("Build"),
            Harness => Harnesses.Claude, others => <>));
      return States.Initial (Pipeline, JSON.Null_Value);
   end Initial_State;

   function Wait_Of (Kind : Waits.Wait_Kind) return Waits.Wait is
     ((Kind      => Kind,
       Step      => To_Unbounded_String ("Build"),
       Question  => To_Unbounded_String ("Which branch?"),
       Harness   => Harnesses.Claude,
       Session   =>
         Synapse.Core.Optional_Text.Option'
           (Found => True, Value => To_Unbounded_String ("u-1")),
       Directory => To_Unbounded_String ("/work/tree"),
       Home      => To_Unbounded_String ("/home/u"),
       Day       => To_Unbounded_String ("2026/12/12"),
       others    => <>));

   --  The kinds of the run's events, each followed by a bar.
   function Kinds (Context : in out Contexts.Execution_Context) return String
   is
      Text : Unbounded_String;
   begin
      for Item of Context.Current.Events loop
         Append (Text, Item.Kind & "|");
      end loop;
      return To_String (Text);
   end Kinds;

   function Has_Reply
     (Store : Fake_Registry.Fake_Registry'Class) return Boolean
   is (Store.Read_Reply (Id).Found);

   function Has_Waiting
     (Store : Fake_Registry.Fake_Registry'Class) return Boolean
   is (Store.Read_Waiting (Id).Found);

   function Reply_Text
     (Store : Fake_Registry.Fake_Registry'Class) return String
   is (To_String (Store.Read_Reply (Id).Value));

   ---------------------------------------------------------------------------

   procedure A_Reply_Written_While_Waiting_Is_The_Answer
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Scripted_Registry;
      Files    : aliased Fake_Files.Fake_Files;
      Clock    : aliased Synapse.Adapters.Fake_Clock.Fake_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      E        : Record_Escalation
        (Recorder'Access, Store'Access, Files'Access, null, Clock'Access);
   begin
      Clock.Now := To_Unbounded_String ("2026-12-12T10:00:00+01:00");
      Assert (Store.Create (Id) = Registry_Store.Created, "made");
      Recorder.Start (Id, True, JSON.Null_Value, Initial_State);
      E.Id := To_Unbounded_String (Id);
      E.Poll := 0.0;
      Store.Next.Append (J ("{'answer':'use main'}"));
      declare
         Got : constant Escalations.Reply := E.Ask (Wait_Of (Waits.Question));
      begin
         Assert
           (Got.Kind = Escalations.Answered
            and then To_String (Got.Text) = "use main",
            "the reply is the answer");
      end;
      Assert
        (not Has_Reply (Store) and then not Has_Waiting (Store),
         "both files are gone");
      Assert
        (Kinds (Context) = "session.waiting|session.answered|",
         "the run waited, then was answered: " & Kinds (Context));
      declare
         Waited : constant Inspection.Event :=
           Context.Current.Events.First_Element;
         Answer : constant Inspection.Event :=
           Context.Current.Events.Last_Element;
      begin
         Assert
           (JSON.As_String (JSON.Member_Value (Waited.Detail, "kind"))
            = "question"
            and then JSON.As_String
                       (JSON.Member_Value (Waited.Detail, "reason"))
                     = "Which branch?",
            "the wait is of a question, with the question as its reason");
         Assert
           (JSON.As_String (JSON.Member_Value (Answer.Detail, "answer"))
            = "use main",
            "the answer is recorded");
      end;
      Assert
        (Context.Current.Attention.State = Inspection.Running,
         "and the run works again");
   end A_Reply_Written_While_Waiting_Is_The_Answer;

   procedure An_Old_Reply_Does_Not_Answer_A_New_Wait
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Scripted_Registry;
      Files    : aliased Fake_Files.Fake_Files;
      Clock    : aliased Synapse.Adapters.Fake_Clock.Fake_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      E        : Record_Escalation
        (Recorder'Access, Store'Access, Files'Access, null, Clock'Access);
   begin
      Assert (Store.Create (Id) = Registry_Store.Created, "made");
      Recorder.Start (Id, True, JSON.Null_Value, Initial_State);
      E.Id := To_Unbounded_String (Id);
      E.Poll := 0.0;
      Assert (Store.Replace_Reply (Id, J ("{'answer':'old'}")), "old reply");
      Store.Next.Append (J ("{'answer':'new'}"));
      declare
         Got : constant Escalations.Reply := E.Ask (Wait_Of (Waits.Question));
      begin
         Assert
           (Got.Kind = Escalations.Answered
            and then To_String (Got.Text) = "new",
            "the reply left before the wait is removed, not taken: "
            & To_String (Got.Text));
      end;
   end An_Old_Reply_Does_Not_Answer_A_New_Wait;

   procedure The_Attention_Says_What_The_Run_Waits_For
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Scripted_Registry;
      Files    : aliased Fake_Files.Fake_Files;
      Clock    : aliased Synapse.Adapters.Fake_Clock.Fake_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      E        : Record_Escalation
        (Recorder'Access, Store'Access, Files'Access, null, Clock'Access);
   begin
      Clock.Now := To_Unbounded_String ("2026-12-12T10:00:00+01:00");
      Assert (Store.Create (Id) = Registry_Store.Created, "made");
      Recorder.Start (Id, True, JSON.Null_Value, Initial_State);
      E.Id := To_Unbounded_String (Id);
      E.Poll := 0.0;
      E.Wait_Limit := 0.0;
      declare
         Got : constant Escalations.Reply := E.Ask (Wait_Of (Waits.Edge));
         pragma Unreferenced (Got);
      begin
         null;
      end;
      declare
         Written : constant JSON.Parse_Result :=
           JSON.Parse (To_String (Store.Last_Waiting));
      begin
         Assert
           (Written.Ok
            and then JSON.As_String (JSON.Member_Value (Written.Item, "kind"))
                     = "edge"
            and then JSON.As_String (JSON.Member_Value (Written.Item, "since"))
                     = "2026-12-12T10:00:00+01:00"
            and then JSON.As_String
                       (JSON.Member_Value (Written.Item, "session")) = "u-1",
            "waiting.json held the wait, since the clock's time: "
            & To_String (Store.Last_Waiting));
      end;
      Assert
        (Context.Current.Attention.State = Inspection.Waiting
         and then Context.Current.Attention.Kind = Inspection.Edge
         and then To_String (Context.Current.Attention.Reason)
                  = "Which branch?",
         "the attention says the run waits on an edge, with its question");
   end The_Attention_Says_What_The_Run_Waits_For;

   procedure A_Take_On_An_Edge_Wait_Takes_It (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Scripted_Registry;
      Files    : aliased Fake_Files.Fake_Files;
      Clock    : aliased Synapse.Adapters.Fake_Clock.Fake_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      E        : Record_Escalation
        (Recorder'Access, Store'Access, Files'Access, null, Clock'Access);
   begin
      Assert (Store.Create (Id) = Registry_Store.Created, "made");
      Recorder.Start (Id, True, JSON.Null_Value, Initial_State);
      E.Id := To_Unbounded_String (Id);
      E.Poll := 0.0;
      Store.Next.Append (J ("{'take':true}"));
      Assert
        (E.Ask (Wait_Of (Waits.Edge)).Kind = Escalations.Took,
         "a take on an edge wait takes the edge");
      Assert
        (not Has_Reply (Store) and then not Has_Waiting (Store),
         "both files are gone");
   end A_Take_On_An_Edge_Wait_Takes_It;

   procedure Who_Gave_A_Reply_Is_Recorded_And_Told
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      --  Waits as Kind, is given Reply, and checks the detail of the event
      --  and By, "" for none.
      procedure Check
        (Kind : Waits.Wait_Kind; Reply, Detail : String; By : String)
      is
         Context  : aliased Contexts.Execution_Context;
         Store    : aliased Scripted_Registry;
         Files    : aliased Fake_Files.Fake_Files;
         Clock    : aliased Synapse.Adapters.Fake_Clock.Fake_Clock;
         Recorder : aliased Recorders.Recorder
           (Context'Access, Store'Access, Clock'Access);
         E        : Record_Escalation
           (Recorder'Access, Store'Access, Files'Access, null, Clock'Access);
      begin
         Assert (Store.Create (Id) = Registry_Store.Created, "made");
         Recorder.Start (Id, True, JSON.Null_Value, Initial_State);
         E.Id := To_Unbounded_String (Id);
         E.Poll := 0.0;
         Store.Next.Append (J (Reply));
         declare
            Got : constant Escalations.Reply := E.Ask (Wait_Of (Kind));
         begin
            Assert
              (Got.By.Found = (By /= "")
               and then (if Got.By.Found
                         then To_String (Got.By.Value) = By),
               "the runner is told who gave " & Reply);
         end;
         declare
            Event : constant Inspection.Event :=
              Context.Current.Events.Last_Element;
         begin
            Assert
              (To_String (Event.Kind) = "session.answered"
               and then JSON.To_String (Event.Detail) = J (Detail),
               "the event holds " & Detail & ", got "
               & JSON.To_String (Event.Detail));
         end;
      end Check;
   begin
      Check
        (Waits.Question, "{'answer':'main','by':'claude'}",
         "{'answer':'main','by':'claude'}", "claude");
      Check
        (Waits.Question, "{'answer':'main'}", "{'answer':'main'}", "");
      Check
        (Waits.Edge, "{'answer':'fix it','by':'claude'}",
         "{'answer':'fix it','by':'claude'}", "claude");
      Check
        (Waits.Edge, "{'take':true,'by':'claude'}",
         "{'take':true,'by':'claude'}", "claude");
      Check (Waits.Edge, "{'take':true}", "{'take':true}", "");
   end Who_Gave_A_Reply_Is_Recorded_And_Told;

   procedure A_Take_On_A_Question_Wait_Is_Ignored
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Scripted_Registry;
      Files    : aliased Fake_Files.Fake_Files;
      Clock    : aliased Synapse.Adapters.Fake_Clock.Fake_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      E        : Record_Escalation
        (Recorder'Access, Store'Access, Files'Access, null, Clock'Access);
   begin
      Assert (Store.Create (Id) = Registry_Store.Created, "made");
      Recorder.Start (Id, True, JSON.Null_Value, Initial_State);
      E.Id := To_Unbounded_String (Id);
      E.Poll := 0.0;
      Store.Next.Append (J ("{'take':true}"));
      Store.Next.Append (J ("{'answer':'main'}"));
      Assert
        (E.Ask (Wait_Of (Waits.Question)).Kind = Escalations.Answered,
         "a take on a question is removed and the answer after it is taken");
   end A_Take_On_A_Question_Wait_Is_Ignored;

   procedure A_Wait_Limit_Passed_Is_Unanswered (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Scripted_Registry;
      Files    : aliased Fake_Files.Fake_Files;
      Clock    : aliased Synapse.Adapters.Fake_Clock.Fake_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      E        : Record_Escalation
        (Recorder'Access, Store'Access, Files'Access, null, Clock'Access);
   begin
      Assert (Store.Create (Id) = Registry_Store.Created, "made");
      Recorder.Start (Id, True, JSON.Null_Value, Initial_State);
      E.Id := To_Unbounded_String (Id);
      E.Poll := 0.0;
      E.Wait_Limit := 0.0;
      Assert
        (E.Ask (Wait_Of (Waits.Question)).Kind = Escalations.Unanswered,
         "with no reply within a wait limit of 0 the question is unanswered");
      Assert
        (not Has_Waiting (Store) and then not Has_Reply (Store),
         "and both files are gone");
   end A_Wait_Limit_Passed_Is_Unanswered;

   procedure An_Attached_Turn_Is_Final (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Scripted_Registry;
      Files    : aliased Growing_Files;
      Clock    : aliased Synapse.Adapters.Fake_Clock.Fake_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      E        : Record_Escalation
        (Recorder'Access, Store'Access, Files'Access, null, Clock'Access);
   begin
      Reads := 0;
      Files.Add_File (Transcript, One_Turn);
      Assert (Store.Create (Id) = Registry_Store.Created, "made");
      Recorder.Start (Id, True, JSON.Null_Value, Initial_State);
      E.Id := To_Unbounded_String (Id);
      E.Poll := 0.0;
      Store.Next.Append (J ("{'attached':42}"));
      declare
         Got : constant Escalations.Reply := E.Ask (Wait_Of (Waits.Question));
      begin
         Assert
           (Got.Kind = Escalations.Final
            and then To_String (Got.Said) = "Second.",
            "the turn ended after the attach is the final message");
      end;
      Assert
        (Kinds (Context) = "session.waiting|session.attached|",
         "the attach is recorded: " & Kinds (Context));
      Assert
        (JSON.As_Integer
           (JSON.Member_Value (Context.Current.Events.Last_Element.Detail,
                               "pid")) = 42,
         "with the attached terminal's pid");
      Assert
        (Has_Waiting (Store)
         and then Reply_Text (Store) = J ("{'attached':42}"),
         "both files stay while attached, so a second answer or attach is "
         & "refused");

      E.Not_A_Result ("not an envelope");
      Assert
        (Context.Current.Attention.State = Inspection.Waiting
         and then To_String (Context.Current.Attention.Reason)
                  = "not an envelope",
         "a turn that is not the result says why in the attention");

      E.Result_Taken;
      Assert
        (Reply_Text (Store) = J ("{'done':true}"),
         "a result taken tells the attach to let go");
      Assert (not Has_Waiting (Store), "and the wait is over");
      Assert
        (Context.Current.Attention.State = Inspection.Running,
         "and the run works again");
   end An_Attached_Turn_Is_Final;

   procedure A_Detach_Goes_Back_To_Waiting (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Scripted_Registry;
      Files    : aliased Leaving_Files;
      Clock    : aliased Synapse.Adapters.Fake_Clock.Fake_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      E        : Record_Escalation
        (Recorder'Access, Store'Access, Files'Access, null, Clock'Access);
   begin
      Files.Add_File (Transcript, One_Turn);
      Assert (Store.Create (Id) = Registry_Store.Created, "made");
      Recorder.Start (Id, True, JSON.Null_Value, Initial_State);
      E.Id := To_Unbounded_String (Id);
      E.Poll := 0.0;
      Store.Next.Append (J ("{'attached':42}"));
      Store.Next.Append (J ("{'answer':'main'}"));
      Leaving_Store := Store'Unchecked_Access;
      declare
         Got : constant Escalations.Reply := E.Ask (Wait_Of (Waits.Question));
      begin
         Leaving_Store := null;
         Assert
           (Got.Kind = Escalations.Answered
            and then To_String (Got.Text) = "main",
            "after the detach the answer is taken");
      end;
      Assert
        (Kinds (Context)
         = "session.waiting|session.attached|session.detached|"
           & "session.answered|",
         "attach, detach and answer are recorded: " & Kinds (Context));
   end A_Detach_Goes_Back_To_Waiting;

   procedure A_Terminal_That_Is_Gone_Detaches (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Scripted_Registry;
      Files    : aliased Fake_Files.Fake_Files;
      Clock    : aliased Synapse.Adapters.Fake_Clock.Fake_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      E        : Record_Escalation
        (Recorder'Access, Store'Access, Files'Access, null, Clock'Access);
   begin
      Files.Add_File (Transcript, One_Turn);
      Assert (Store.Create (Id) = Registry_Store.Created, "made");
      Recorder.Start (Id, True, JSON.Null_Value, Initial_State);
      E.Id := To_Unbounded_String (Id);
      E.Poll := 0.0;
      E.Alive := Gone'Access;
      Store.Next.Append (J ("{'attached':42}"));
      Store.Next.Append (J ("{'answer':'main'}"));
      declare
         Got : constant Escalations.Reply := E.Ask (Wait_Of (Waits.Question));
      begin
         Assert
           (Got.Kind = Escalations.Answered
            and then To_String (Got.Text) = "main",
            "a killed attach does not hold the run: the answer after it is "
            & "taken");
      end;
      Assert
        (Kinds (Context)
         = "session.waiting|session.attached|session.detached|"
           & "session.answered|",
         "the terminal that is gone counts as a detach: " & Kinds (Context));
   end A_Terminal_That_Is_Gone_Detaches;

   ---------------------------------------------------------------------------

   procedure A_Resumed_Wait_Takes_What_Was_Left_For_It
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      --  A resumed wait as Kind finds Left. Used says whether that ends it;
      --  otherwise the next reply, an answer, does. A wait after it is a new
      --  one, which takes no reply that was there before.
      procedure Check (Kind : Waits.Wait_Kind; Left : String; Used : Boolean)
      is
         Context  : aliased Contexts.Execution_Context;
         Store    : aliased Scripted_Registry;
         Files    : aliased Fake_Files.Fake_Files;
         Clock    : aliased Synapse.Adapters.Fake_Clock.Fake_Clock;
         Recorder : aliased Recorders.Recorder
           (Context'Access, Store'Access, Clock'Access);
         E        : Record_Escalation
           (Recorder'Access, Store'Access, Files'Access, null, Clock'Access);

         function Is_Next (Got : Escalations.Reply) return Boolean is
           (Got.Kind = Escalations.Answered
            and then To_String (Got.Text) = "next");
      begin
         Assert (Store.Create (Id) = Registry_Store.Created, "made");
         Recorder.Start (Id, True, JSON.Null_Value, Initial_State);
         E.Id := To_Unbounded_String (Id);
         E.Poll := 0.0;
         E.Resuming := True;
         Assert (Store.Replace_Reply (Id, J (Left)), "left: " & Left);
         if not Used then
            Store.Next.Append (J ("{'answer':'next'}"));
         end if;
         Assert
           (Is_Next (E.Ask (Wait_Of (Kind))) = not Used,
            (if Used then "it is taken: " else "it is removed: ") & Left);
         Assert (not Has_Reply (Store), "and is gone: " & Left);

         Assert (Store.Replace_Reply (Id, J ("{'answer':'old'}")), "old");
         Store.Next.Append (J ("{'answer':'next'}"));
         Assert
           (Is_Next (E.Ask (Wait_Of (Kind))), "only the first is resumed");
      end Check;
   begin
      Check (Waits.Question, "{'answer':'use main'}", Used => True);
      Check (Waits.Edge, "{'answer':'fix it'}", Used => True);
      Check (Waits.Edge, "{'take':true}", Used => True);
      Check (Waits.Question, "{'take':true}", Used => False);
      Check (Waits.Question, "{'attached':42}", Used => False);
      Check (Waits.Question, "{'detached':true}", Used => False);
      Check (Waits.Question, "{'done':true}", Used => False);
   end A_Resumed_Wait_Takes_What_Was_Left_For_It;

   procedure A_Wait_Can_Be_Put_Without_Waiting (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Scripted_Registry;
      Files    : aliased Fake_Files.Fake_Files;
      Clock    : aliased Synapse.Adapters.Fake_Clock.Fake_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      E        : Record_Escalation
        (Recorder'Access, Store'Access, Files'Access, null, Clock'Access);
   begin
      Assert (Store.Create (Id) = Registry_Store.Created, "made");
      Recorder.Start (Id, True, JSON.Null_Value, Initial_State);
      E.Id := To_Unbounded_String (Id);
      E.Put (Wait_Of (Waits.Command));
      Assert
        (Has_Waiting (Store)
         and then Context.Current.Attention.State = Inspection.Waiting
         and then Context.Current.Attention.Kind = Inspection.Command,
         "the run says that it waits, and for what");
      Assert
        (E.Reply_So_Far.Kind = Escalations.Not_Yet
         and then E.Reply_So_Far.Kind = Escalations.Not_Yet,
         "nobody has said anything yet, however often it is asked");
      Assert (Has_Waiting (Store), "and the wait goes on");

      Assert (Store.Replace_Reply (Id, J ("{'answer':'stop it'}")), "reply");
      declare
         Got : constant Escalations.Reply := E.Reply_So_Far;
      begin
         Assert
           (Got.Kind = Escalations.Answered
            and then To_String (Got.Text) = "stop it",
            "then the reply is there");
      end;
      Assert
        (not Has_Reply (Store) and then not Has_Waiting (Store)
         and then Context.Current.Attention.State = Inspection.Running,
         "and the wait is over");
      Assert
        (Kinds (Context) = "session.waiting|session.answered|",
         "it is recorded as any wait: " & Kinds (Context));
   end A_Wait_Can_Be_Put_Without_Waiting;

   procedure A_Wait_Can_Be_Withdrawn (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Scripted_Registry;
      Files    : aliased Fake_Files.Fake_Files;
      Clock    : aliased Synapse.Adapters.Fake_Clock.Fake_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      E        : Record_Escalation
        (Recorder'Access, Store'Access, Files'Access, null, Clock'Access);
   begin
      Assert (Store.Create (Id) = Registry_Store.Created, "made");
      Recorder.Start (Id, True, JSON.Null_Value, Initial_State);
      E.Id := To_Unbounded_String (Id);
      E.Put (Wait_Of (Waits.Command));
      Assert (Store.Replace_Reply (Id, J ("{'take':true}")), "a late reply");
      E.Withdraw;
      Assert
        (not Has_Reply (Store) and then not Has_Waiting (Store),
         "both files are gone, an unread reply too");
      Assert
        (Context.Current.Attention.State = Inspection.Running,
         "the run works again");
      Assert
        (Kinds (Context) = "session.waiting|session.withdrawn|"
         and then To_String (Context.Current.Events.Last_Element.Step)
                  = "Build",
         "and the event says so, with the step: " & Kinds (Context));

      E.Put (Wait_Of (Waits.Command));
      Assert
        (Has_Waiting (Store)
         and then E.Reply_So_Far.Kind = Escalations.Not_Yet,
         "another wait can follow, without the old reply");
   end A_Wait_Can_Be_Withdrawn;

   procedure Each_Kind_Of_Wait_Takes_Its_Replies
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      --  What a wait of the kind Kind comes to once Reply is there. One it
      --  does not take comes to Not_Yet, is removed and leaves the wait.
      procedure Check
        (Kind : Waits.Wait_Kind;
         Reply : String;
         Expected : Escalations.Reply_Kind)
      is
         Context  : aliased Contexts.Execution_Context;
         Store    : aliased Scripted_Registry;
         Files    : aliased Fake_Files.Fake_Files;
         Clock    : aliased Synapse.Adapters.Fake_Clock.Fake_Clock;
         Recorder : aliased Recorders.Recorder
           (Context'Access, Store'Access, Clock'Access);
         E        : Record_Escalation
           (Recorder'Access, Store'Access, Files'Access, null, Clock'Access);
         What     : constant String := Kind'Image & " given " & Reply;
      begin
         Assert (Store.Create (Id) = Registry_Store.Created, "made");
         Recorder.Start (Id, True, JSON.Null_Value, Initial_State);
         E.Id := To_Unbounded_String (Id);
         E.Put (Wait_Of (Kind));
         Assert (Store.Replace_Reply (Id, J (Reply)), "written");
         declare
            Got : constant Escalations.Reply := E.Reply_So_Far;
         begin
            Assert
              (Got.Kind = Expected, What & " comes to " & Got.Kind'Image);
         end;
         Assert (not Has_Reply (Store), "the reply is gone: " & What);
         Assert
           (Has_Waiting (Store) = (Expected = Escalations.Not_Yet),
            "the wait goes on only without a reply it takes: " & What);
         Assert
           (Kinds (Context)
            = (if Expected = Escalations.Not_Yet then "session.waiting|"
               else "session.waiting|session.answered|"),
            "and only such a reply is recorded: " & What);
      end Check;

      Answer : constant String := "{'answer':'go on'}";
      Take   : constant String := "{'take':true}";
   begin
      Check (Waits.Question, Answer, Escalations.Answered);
      Check (Waits.Question, Take, Escalations.Not_Yet);
      Check (Waits.Edge, Answer, Escalations.Answered);
      Check (Waits.Edge, Take, Escalations.Took);
      Check (Waits.Command, Answer, Escalations.Answered);
      Check (Waits.Command, Take, Escalations.Took);
      Check (Waits.Command, "{'attached':42}", Escalations.Not_Yet);
      Check (Waits.Steps, Answer, Escalations.Not_Yet);
      Check (Waits.Steps, Take, Escalations.Took);
      Check (Waits.Steps, "{'attached':42}", Escalations.Not_Yet);
   end Each_Kind_Of_Wait_Takes_Its_Replies;

   procedure A_Wait_That_Was_Put_Has_The_Wait_Limit
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Context  : aliased Contexts.Execution_Context;
      Store    : aliased Scripted_Registry;
      Files    : aliased Fake_Files.Fake_Files;
      Clock    : aliased Synapse.Adapters.Fake_Clock.Fake_Clock;
      Recorder : aliased Recorders.Recorder
        (Context'Access, Store'Access, Clock'Access);
      E        : Record_Escalation
        (Recorder'Access, Store'Access, Files'Access, null, Clock'Access);
   begin
      Assert (Store.Create (Id) = Registry_Store.Created, "made");
      Recorder.Start (Id, True, JSON.Null_Value, Initial_State);
      E.Id := To_Unbounded_String (Id);
      E.Wait_Limit := 3_600.0;
      E.Put (Wait_Of (Waits.Command));
      Assert
        (E.Reply_So_Far.Kind = Escalations.Not_Yet, "within the limit");
      E.Wait_Limit := 0.0;
      Assert
        (E.Reply_So_Far.Kind = Escalations.Unanswered, "and after it");
      Assert
        (not Has_Waiting (Store) and then not Has_Reply (Store),
         "both files are gone");
   end A_Wait_That_Was_Put_Has_The_Wait_Limit;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
     (AUnit.Format ("Synapse.Pipeline.Record_Escalations"));

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Reply_Written_While_Waiting_Is_The_Answer'Access,
         "a reply written while waiting is the answer");
      Register_Routine
        (T, An_Old_Reply_Does_Not_Answer_A_New_Wait'Access,
         "an old reply does not answer a new wait");
      Register_Routine
        (T, The_Attention_Says_What_The_Run_Waits_For'Access,
         "the attention says what the run waits for");
      Register_Routine
        (T, A_Take_On_An_Edge_Wait_Takes_It'Access,
         "a take on an edge wait takes it");
      Register_Routine
        (T, Who_Gave_A_Reply_Is_Recorded_And_Told'Access,
         "Who gave a reply is recorded and told");
      Register_Routine
        (T, A_Take_On_A_Question_Wait_Is_Ignored'Access,
         "a take on a question wait is ignored");
      Register_Routine
        (T, A_Wait_Limit_Passed_Is_Unanswered'Access,
         "a wait limit passed is unanswered");
      Register_Routine
        (T, An_Attached_Turn_Is_Final'Access,
         "an attached turn is final");
      Register_Routine
        (T, A_Detach_Goes_Back_To_Waiting'Access,
         "a detach goes back to waiting");
      Register_Routine
        (T, A_Terminal_That_Is_Gone_Detaches'Access,
         "a terminal that is gone detaches");
      Register_Routine
        (T, A_Resumed_Wait_Takes_What_Was_Left_For_It'Access,
         "A resumed wait takes what was left for it");
      Register_Routine
        (T, A_Wait_Can_Be_Put_Without_Waiting'Access,
         "A wait can be put without waiting for its reply");
      Register_Routine
        (T, A_Wait_Can_Be_Withdrawn'Access, "A wait can be withdrawn");
      Register_Routine
        (T, Each_Kind_Of_Wait_Takes_Its_Replies'Access,
         "Each kind of wait takes its replies and no other");
      Register_Routine
        (T, A_Wait_That_Was_Put_Has_The_Wait_Limit'Access,
         "A wait that was put has the wait limit");
   end Register_Tests;

end Synapse.Pipeline.Record_Escalations.Tests;
