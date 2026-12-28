with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Fake_Registry;
with Synapse.Pipeline.Fake_Terminal;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Permission_Levels;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Session_Process;
with Synapse.Pipeline.Terminal_Process;
with Synapse.Pipeline.Test_Environment;
with Synapse.Pipeline.Waits;

package body Synapse.Pipeline.Commands.Attach.Tests is

   use AUnit.Assertions;
   use Synapse.Pipeline.Test_Environment;
   use Ada.Strings.Unbounded;
   use type Registry_Store.Create_Result;
   use type Synapse.Core.Text_Lists.Vector;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  A terminal that, as the run does, writes `{"done": true}` as the reply
   --  at look Done_At, and keeps the reply it saw at the first look.
   type Replying_Terminal is limited new Fake_Terminal.Fake_Terminal
   with record
      Registry : access Fake_Registry.Fake_Registry;
      Done_At  : Natural := 0;
      Seen     : Unbounded_String;
   end record;

   overriding
   function Look
     (T  : in out Replying_Terminal;
      Id : Terminal_Process.Handle) return Terminal_Process.Progress;

   overriding
   function Look
     (T  : in out Replying_Terminal;
      Id : Terminal_Process.Handle) return Terminal_Process.Progress
   is
      Now : constant Terminal_Process.Progress :=
        Fake_Terminal.Look (Fake_Terminal.Fake_Terminal (T), Id);
   begin
      if T.Looks = 1 then
         declare
            Held : constant Registry_Store.Maybe_Content :=
              T.Registry.Read_Reply ("exec-a");
         begin
            T.Seen :=
              (if Held.Found then Held.Value
               else To_Unbounded_String ("(none)"));
         end;
      end if;
      if T.Looks = T.Done_At then
         Assert
           (T.Registry.Replace_Reply ("exec-a", "{""done"":true}"), "done");
      end if;
      return Now;
   end Look;

   type Setup is limited record
      F        : aliased Fixture;
      Terminal : aliased Replying_Terminal;
   end record;

   function Env (S : aliased in out Setup) return Commands.Environment is
     (Console  => S.F.Base.Console'Access, Vars => S.F.Base.Vars'Access,
      Runner   => S.F.Base.Runner'Access, Clock => S.F.Base.Clock'Access,
      Files    => S.F.Files'Access, Inspector => S.F.Inspector'Access,
      Sessions => S.F.Sessions'Access, Registry => S.F.Registry'Access,
      Terminal => S.Terminal'Access, Trees => S.F.Trees'Access,
      Times => S.F.Times'Access,
      Argv0    => <>);

   --  A work directory that holds the execution exec-a, waiting on Kind
   --  when Waiting is True, for a Claude session sess-1 unless Session is
   --  False, as a scripted step's wait is.
   procedure Set_Up
     (S       : aliased in out Setup;
      Kind    : Waits.Wait_Kind := Waits.Question;
      Waiting : Boolean := True;
      Session : Boolean := True)
   is
   begin
      S.Terminal.Registry := S.F.Registry'Unchecked_Access;
      S.F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Assert (S.F.Registry.Create ("exec-a") = Registry_Store.Created, "made");
      if Waiting then
         declare
            Wait : constant Waits.Wait :=
              (Kind        => Kind,
               Step        => To_Unbounded_String ("Implement"),
               Question    => To_Unbounded_String ("What colour?"),
               Harness     => Harnesses.Claude,
               Permissions => Permission_Levels.Full_Access,
               Session     =>
                 (if Session
                  then Synapse.Core.Optional_Text.Of_Value
                         (To_Unbounded_String ("sess-1"))
                  else Synapse.Core.Optional_Text.None),
               Directory   => To_Unbounded_String ("/repo"),
               Home        => To_Unbounded_String ("/home/me"),
               Day         => To_Unbounded_String ("2026/12/12"),
               others      => <>);
         begin
            Assert
              (S.F.Registry.Replace_Waiting
                 ("exec-a",
                  Synapse.Core.JSON.To_String (Waits.To_JSON (Wait))),
               "waiting");
         end;
      end if;
   end Set_Up;

   --  The reply the registry holds for exec-a, or "(none)".
   function Reply_Of (S : Setup) return String is
      Held : constant Registry_Store.Maybe_Content :=
        S.F.Registry.Read_Reply ("exec-a");
   begin
      return (if Held.Found then To_String (Held.Value) else "(none)");
   end Reply_Of;

   procedure It_Reopens_The_Session_And_Writes_Attached
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S : aliased Setup;
   begin
      Set_Up (S);
      S.Terminal.Done_At := 1;
      Assert (Run (Env (S), Args ("exec-a")) = 0, "it succeeds");
      Assert
        (Natural (S.Terminal.Requests.Length) = 1, "one program is started");
      declare
         Started : constant Session_Process.Process_Request :=
           S.Terminal.Requests.First_Element;
      begin
         Assert
           (To_String (Started.Program) = "claude", "Claude is started");
         Assert
           (Started.Arguments
            = Args ("--resume", "sess-1", "--permission-mode",
                    "bypassPermissions"),
            "the session is reopened with the step's permission mode");
         Assert
           (To_String (Started.Directory) = "/repo",
            "where the session ran");
         Assert
           (To_String (Started.Environment.Last_Element) =
            "SYNAPSE_BRAIN=off",
            "with the brain switched off, as in every session of a step");
      end;
      Assert
        (Ada.Strings.Fixed.Index
           (To_String (S.Terminal.Seen), "{""attached"":") = 1,
         "the reply says attached: " & To_String (S.Terminal.Seen));
   end It_Reopens_The_Session_And_Writes_Attached;

   procedure A_Done_Reply_Stops_The_Harness (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : aliased Setup;
   begin
      Set_Up (S);
      S.Terminal.Done_At := 1;
      Assert (Run (Env (S), Args ("exec-a")) = 0, "exit 0");
      Assert (S.Terminal.Stopped, "the harness is stopped");
      Assert (Reply_Of (S) = "(none)", "the reply is removed");
      Assert
        (S.F.Base.Console.Out_Text
         = "the step gave its result; the run goes on" & LF,
         "it says so: " & S.F.Base.Console.Out_Text);
   end A_Done_Reply_Stops_The_Harness;

   procedure Leaving_The_Harness_Writes_Detached
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S : aliased Setup;
   begin
      Set_Up (S);
      S.Terminal.Ticks.Append
        (Fake_Terminal.Tick'(Ends => True, Code => 0, others => <>));
      Assert (Run (Env (S), Args ("exec-a")) = 0, "exit 0");
      Assert (not S.Terminal.Stopped, "the harness is not stopped");
      Assert
        (Reply_Of (S) = "{""detached"":true}",
         "the reply says detached: " & Reply_Of (S));
      Assert
        (S.F.Base.Console.Out_Text
         = "left the session; the run waits for an answer again" & LF,
         "it says so: " & S.F.Base.Console.Out_Text);
   end Leaving_The_Harness_Writes_Detached;

   procedure A_Harness_That_Cannot_Start_Is_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S : aliased Setup;
   begin
      Set_Up (S);
      S.Terminal.Refusal := To_Unbounded_String ("not found");
      Assert (Run (Env (S), Args ("exec-a")) = 1, "exit 1");
      Assert
        (S.F.Base.Console.Err_Text
         = "error: cannot run Claude: not found" & LF,
         "it says why: " & S.F.Base.Console.Err_Text);
      Assert (Reply_Of (S) = "(none)", "the reply is removed");
   end A_Harness_That_Cannot_Start_Is_An_Error;

   procedure A_Run_That_Does_Not_Wait_Is_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S : aliased Setup;
   begin
      Set_Up (S, Waiting => False);
      Assert (Run (Env (S), Args ("exec-a")) = 1, "exit 1");
      Assert
        (S.F.Base.Console.Err_Text =
         "error: exec-a has no session to open" & LF,
         "it says why: " & S.F.Base.Console.Err_Text);
      Assert (S.Terminal.Requests.Is_Empty, "nothing is started");
      Assert (Reply_Of (S) = "(none)", "and nothing is written");
   end A_Run_That_Does_Not_Wait_Is_An_Error;

   procedure A_Wait_Without_A_Session_Is_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      declare
         S : aliased Setup;
      begin
         Set_Up (S, Session => False);
         Assert (Run (Env (S), Args ("exec-a")) = 1, "scripted: exit 1");
         Assert
           (S.F.Base.Console.Err_Text =
            "error: exec-a has no session to open" & LF,
            "it says why: " & S.F.Base.Console.Err_Text);
         Assert (S.Terminal.Requests.Is_Empty, "nothing is started");
         Assert (Reply_Of (S) = "(none)", "and nothing is written");
      end;
      declare
         S : aliased Setup;
      begin
         Set_Up (S, Kind => Waits.Edge, Session => False);
         Assert (Run (Env (S), Args ("exec-a")) = 1, "edge: exit 1");
         Assert
           (S.F.Base.Console.Err_Text =
            "error: exec-a has no session to open" & LF,
            "it says why: " & S.F.Base.Console.Err_Text);
      end;
   end A_Wait_Without_A_Session_Is_An_Error;

   procedure A_Long_Command_Is_An_Error (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      for Session in Boolean loop
         declare
            S : aliased Setup;
         begin
            Set_Up (S, Kind => Waits.Command, Session => Session);
            Assert (Run (Env (S), Args ("exec-a")) = 1, "exit 1");
            Assert
              (S.F.Base.Console.Err_Text =
               "error: the session is still running; use answer" & LF,
               "it says why: " & S.F.Base.Console.Err_Text);
            Assert (S.Terminal.Requests.Is_Empty, "nothing is started");
            Assert (Reply_Of (S) = "(none)", "and nothing is written");
         end;
      end loop;
   end A_Long_Command_Is_An_Error;

   procedure A_Taken_Wait_Is_An_Error (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : aliased Setup;
   begin
      Set_Up (S);
      Assert
        (S.F.Registry.Replace_Reply ("exec-a", "{""answer"":""Blue""}"),
         "answered");
      Assert (Run (Env (S), Args ("exec-a")) = 1, "exit 1");
      Assert
        (S.F.Base.Console.Err_Text =
         "error: exec-a already has an answer or is attached" & LF,
         "it says why: " & S.F.Base.Console.Err_Text);
      Assert (S.Terminal.Requests.Is_Empty, "nothing is started");
      Assert
        (Reply_Of (S) = "{""answer"":""Blue""}",
         "the answer stays: " & Reply_Of (S));
   end A_Taken_Wait_Is_An_Error;

   procedure A_Second_Attach_Is_An_Error (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : aliased Setup;
   begin
      Set_Up (S);
      Assert
        (S.F.Registry.Replace_Reply ("exec-a", "{""attached"":4242}"),
         "attached");
      Assert (Run (Env (S), Args ("exec-a")) = 1, "exit 1");
      Assert
        (S.F.Base.Console.Err_Text =
         "error: exec-a already has an answer or is attached" & LF,
         "it says why: " & S.F.Base.Console.Err_Text);
      Assert
        (S.Terminal.Requests.Is_Empty,
         "the session is not opened a second time");
   end A_Second_Attach_Is_An_Error;

   procedure Usage_Errors (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : aliased Setup;
   begin
      Set_Up (S);
      Assert (Run (Env (S), Args) = 2, "no id: exit 2");
      Assert
        (S.F.Base.Console.Err_Text =
         Commands.Usage.Synopsis (Commands.Usage.Attach_Help),
         "only the synopsis: " & S.F.Base.Console.Err_Text);
      Assert
        (Run (Env (S), Args ("exec-a", "more")) = 2, "two ids: exit 2");
      Assert (S.Terminal.Requests.Is_Empty, "nothing is started");
   end Usage_Errors;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Commands.Attach");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, It_Reopens_The_Session_And_Writes_Attached'Access,
         "It reopens the step's session and writes attached");
      Register_Routine
        (T, A_Done_Reply_Stops_The_Harness'Access,
         "A done reply stops the harness and removes the reply");
      Register_Routine
        (T, Leaving_The_Harness_Writes_Detached'Access,
         "Leaving the harness writes detached");
      Register_Routine
        (T, A_Harness_That_Cannot_Start_Is_An_Error'Access,
         "A harness that cannot start is an error");
      Register_Routine
        (T, A_Run_That_Does_Not_Wait_Is_An_Error'Access,
         "A run that does not wait is an error");
      Register_Routine
        (T, A_Wait_Without_A_Session_Is_An_Error'Access,
         "A wait without a session is an error");
      Register_Routine
        (T, A_Long_Command_Is_An_Error'Access,
         "A session whose command still runs is an error");
      Register_Routine
        (T, A_Taken_Wait_Is_An_Error'Access,
         "A wait that already has a reply is an error");
      Register_Routine
        (T, A_Second_Attach_Is_An_Error'Access,
         "a second attach is an error");
      Register_Routine (T, Usage_Errors'Access, "Usage errors");
   end Register_Tests;

end Synapse.Pipeline.Commands.Attach.Tests;
