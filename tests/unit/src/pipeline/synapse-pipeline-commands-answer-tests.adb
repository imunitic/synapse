with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Pipeline.Commands.Usage;
with Synapse.Pipeline.Registry_Store;
with Synapse.Pipeline.Test_Environment;
with Synapse.Pipeline.Waits;

package body Synapse.Pipeline.Commands.Answer.Tests is

   use AUnit.Assertions;
   use Synapse.Pipeline.Test_Environment;
   use Ada.Strings.Unbounded;
   use type Registry_Store.Create_Result;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  A work directory that holds the execution exec-a, waiting on Kind when
   --  Waiting is True.
   procedure Set_Up
     (F       : in out Fixture;
      Kind    : Waits.Wait_Kind := Waits.Question;
      Waiting : Boolean := True)
   is
   begin
      F.Base.Vars.Set ("SYNAPSE_WORK_DIR", "/work");
      Assert (F.Registry.Create ("exec-a") = Registry_Store.Created, "made");
      if Waiting then
         declare
            Wait : constant Waits.Wait :=
              (Kind     => Kind,
               Step     => To_Unbounded_String ("Implement"),
               Question => To_Unbounded_String ("What colour?"),
               others   => <>);
         begin
            Assert
              (F.Registry.Replace_Waiting
                 ("exec-a",
                  Synapse.Core.JSON.To_String (Waits.To_JSON (Wait))),
               "waiting");
         end;
      end if;
   end Set_Up;

   --  The reply the registry holds for exec-a, or "(none)".
   function Reply_Of (F : Fixture) return String is
      Held : constant Registry_Store.Maybe_Content :=
        F.Registry.Read_Reply ("exec-a");
   begin
      return (if Held.Found then To_String (Held.Value) else "(none)");
   end Reply_Of;

   procedure A_Text_Answers_A_Question (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Assert (Run (Env (F), Args ("exec-a", "Blue")) = 0, "it succeeds");
      Assert
        (Reply_Of (F) = "{""answer"":""Blue""}",
         "the reply is the answer: " & Reply_Of (F));
      Assert
        (F.Base.Console.Out_Text = "answered exec-a; the step goes on" & LF
         and then F.Base.Console.Err_Text = "",
         "it says so: " & F.Base.Console.Out_Text & F.Base.Console.Err_Text);
   end A_Text_Answers_A_Question;

   procedure Take_Takes_An_Edge (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Kind => Waits.Edge);
      Assert (Run (Env (F), Args ("exec-a", "--take")) = 0, "it succeeds");
      Assert
        (Reply_Of (F) = "{""take"":true}",
         "the reply takes the edge: " & Reply_Of (F));
      Assert
        (F.Base.Console.Out_Text = "answered exec-a; the step goes on" & LF,
         "it says so: " & F.Base.Console.Out_Text);
   end Take_Takes_An_Edge;

   procedure A_Long_Command_Takes_Both (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Check (Given, Expected : String) is
         F : aliased Fixture;
      begin
         Set_Up (F, Kind => Waits.Command);
         Assert (Run (Env (F), Args ("exec-a", Given)) = 0, "it succeeds");
         Assert (Reply_Of (F) = Expected, "the reply: " & Reply_Of (F));
         Assert
           (F.Base.Console.Out_Text
            = "answered exec-a; the step goes on" & LF,
            "it says so: " & F.Base.Console.Out_Text);
      end Check;
   begin
      Check ("--take", "{""take"":true}");
      Check ("run one test", "{""answer"":""run one test""}");
   end A_Long_Command_Takes_Both;

   procedure Text_After_Dashes_Is_Always_Text (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Kind => Waits.Edge);
      Assert
        (Run (Env (F), Args ("exec-a", "--", "--take")) = 0, "it succeeds");
      Assert
        (Reply_Of (F) = "{""answer"":""--take""}",
         "--take after -- is instructions, not a take: " & Reply_Of (F));
   end Text_After_Dashes_Is_Always_Text;

   procedure By_Says_Who_Answers (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      --  Answers an edge with Given and checks the reply that is written.
      procedure Check (Given : Lists.Vector; Expected : String) is
         F : aliased Fixture;
      begin
         Set_Up (F, Kind => Waits.Edge);
         Assert
           (Run (Env (F), Given) = 0,
            "it succeeds: " & F.Base.Console.Err_Text);
         Assert
           (Reply_Of (F) = Expected,
            "expected " & Expected & ", got " & Reply_Of (F));
         Assert
           (F.Base.Console.Out_Text = "answered exec-a; the step goes on" & LF,
            "it says so: " & F.Base.Console.Out_Text);
      end Check;
   begin
      Check
        (Args ("exec-a", "--by", "claude", "Blue"),
         "{""answer"":""Blue"",""by"":""claude""}");
      Check
        (Args ("exec-a", "--by", "claude", "--take"),
         "{""take"":true,""by"":""claude""}");
      Check
        (Args ("exec-a", "--by", "claude", "--", "--take"),
         "{""answer"":""--take"",""by"":""claude""}");
      Check
        (Args ("exec-a", "--by", "claude", "--", "--by"),
         "{""answer"":""--by"",""by"":""claude""}");
      Check (Args ("exec-a", "--", "--by"), "{""answer"":""--by""}");
   end By_Says_Who_Answers;

   procedure A_Misplaced_Or_Bad_By_Is_A_Usage_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;

      procedure Refused (Given : Lists.Vector; What : String) is
      begin
         Assert (Run (Env (F), Given) = 2, What & ": exit 2");
         Assert (Reply_Of (F) = "(none)", What & ": nothing is written");
      end Refused;
   begin
      Set_Up (F, Kind => Waits.Edge);
      Refused (Args ("exec-a", "--by"), "no name and no answer");
      Refused (Args ("exec-a", "--by", "claude"), "no answer");
      Refused (Args ("exec-a", "--by", "--take"), "no name before --take");
      Refused (Args ("exec-a", "--by", "--", "Blue"), "no name before --");
      Refused (Args ("exec-a", "--by", "claude", "--by"), "--by twice");
      Refused
        (Args ("exec-a", "Blue", "--by", "claude"), "--by after the text");
      Refused
        (Args ("exec-a", "--take", "--by", "claude"), "--by after --take");
      Refused (Args ("exec-a", "--by", "claude", ""), "an empty text");
      F.Base.Console.Clear;
      Refused (Args ("exec-a", "--by", "  ", "Blue"), "a name of spaces");
      Assert
        (F.Base.Console.Err_Text =
         "error: the name after --by must be one line of 1 to 120 "
         & "characters, not only spaces" & LF
         & Commands.Usage.Synopsis (Commands.Usage.Answer_Help),
         "it says why: " & F.Base.Console.Err_Text);
      Refused (Args ("exec-a", "--by", "", "Blue"), "an empty name");
      Refused
        (Args ("exec-a", "--by", "a" & LF & "b", "Blue"),
         "a name of two lines");
   end A_Misplaced_Or_Bad_By_Is_A_Usage_Error;

   procedure A_Run_That_Does_Not_Wait_Is_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Waiting => False);
      Assert (Run (Env (F), Args ("exec-a", "Blue")) = 1, "exit 1");
      Assert
        (F.Base.Console.Err_Text =
         "error: exec-a is not waiting for an answer" & LF,
         "it says why: " & F.Base.Console.Err_Text);
      Assert (Reply_Of (F) = "(none)", "and nothing is written");
      Assert
        (Run (Env (F), Args ("exec-z", "Blue")) = 1,
         "an execution that is not there waits for nothing either");
   end A_Run_That_Does_Not_Wait_Is_An_Error;

   procedure Take_On_A_Question_Is_An_Error (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Assert (Run (Env (F), Args ("exec-a", "--take")) = 1, "exit 1");
      Assert
        (F.Base.Console.Err_Text =
         "error: exec-a waits for an answer to a question; --take is only "
         & "for an edge, a command that runs long or more steps" & LF,
         "it says why: " & F.Base.Console.Err_Text);
      Assert (Reply_Of (F) = "(none)", "and nothing is written");
   end Take_On_A_Question_Is_An_Error;

   procedure More_Steps_Are_Only_Taken (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F, Kind => Waits.Steps);
      Assert (Run (Env (F), Args ("exec-a", "go on")) = 1, "a text: exit 1");
      Assert
        (F.Base.Console.Err_Text =
         "error: exec-a asks whether it may take more steps; only --take "
         & "allows them" & LF,
         "it says why: " & F.Base.Console.Err_Text);
      Assert (Reply_Of (F) = "(none)", "and nothing is written");
      Assert (Run (Env (F), Args ("exec-a", "--take")) = 0, "--take: exit 0");
      Assert (Reply_Of (F) = "{""take"":true}", "it is: " & Reply_Of (F));
   end More_Steps_Are_Only_Taken;

   procedure A_Second_Answer_Is_An_Error (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Assert (Run (Env (F), Args ("exec-a", "Blue")) = 0, "first");
      F.Base.Console.Clear;
      Assert (Run (Env (F), Args ("exec-a", "Red")) = 1, "second: exit 1");
      Assert
        (F.Base.Console.Err_Text =
         "error: exec-a already has an answer or is attached" & LF,
         "it says why: " & F.Base.Console.Err_Text);
      Assert
        (Reply_Of (F) = "{""answer"":""Blue""}",
         "the first answer stays: " & Reply_Of (F));
   end A_Second_Answer_Is_An_Error;

   procedure An_Attached_Run_Is_An_Error (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Assert
        (F.Registry.Replace_Reply ("exec-a", "{""attached"":4242}"),
         "attached");
      Assert (Run (Env (F), Args ("exec-a", "Blue")) = 1, "exit 1");
      Assert
        (F.Base.Console.Err_Text =
         "error: exec-a already has an answer or is attached" & LF,
         "it says why: " & F.Base.Console.Err_Text);
   end An_Attached_Run_Is_An_Error;

   procedure Usage_Errors (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Assert (Run (Env (F), Args ("exec-a", "")) = 2, "empty text: exit 2");
      Assert
        (Run (Env (F), Args ("exec-a", "Blue", "--take")) = 2,
         "text and --take: exit 2");
      Assert
        (Run (Env (F), Args ("exec-a", "--take", "Blue")) = 2,
         "--take and text: exit 2");
      Assert (Run (Env (F), Args ("exec-a")) = 2, "no answer: exit 2");
      Assert
        (Run (Env (F), Args ("exec-a", "-x", "Blue")) = 2,
         "two words without --: exit 2");
      Assert (Reply_Of (F) = "(none)", "and nothing is written");
   end Usage_Errors;

   procedure No_Arguments_Print_Only_The_Synopsis
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Set_Up (F);
      Assert (Run (Env (F), Args) = 2, "exit 2");
      Assert
        (F.Base.Console.Err_Text =
         "usage: synapse-pipeline answer <execution-id> [--by <name>] [--] "
         & "<text> | --take" & LF,
         "only the synopsis: " & F.Base.Console.Err_Text);
      Assert
        (Commands.Usage.Synopsis (Commands.Usage.Answer_Help)
         = F.Base.Console.Err_Text,
         "which is the first line of the help");
   end No_Arguments_Print_Only_The_Synopsis;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Commands.Answer");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Text_Answers_A_Question'Access, "A text answers a question");
      Register_Routine (T, Take_Takes_An_Edge'Access, "--take takes an edge");
      Register_Routine
        (T, A_Long_Command_Takes_Both'Access,
         "--take and a text both answer for a long command");
      Register_Routine
        (T, Text_After_Dashes_Is_Always_Text'Access,
         "text after -- is always text");
      Register_Routine
        (T, By_Says_Who_Answers'Access, "--by says who answers");
      Register_Routine
        (T, A_Misplaced_Or_Bad_By_Is_A_Usage_Error'Access,
         "A misplaced --by or a bad name is a usage error");
      Register_Routine
        (T, A_Run_That_Does_Not_Wait_Is_An_Error'Access,
         "A run that does not wait is an error");
      Register_Routine
        (T, More_Steps_Are_Only_Taken'Access,
         "A run that asks for more steps takes --take and no text");
      Register_Routine
        (T, Take_On_A_Question_Is_An_Error'Access,
         "--take on a question is an error");
      Register_Routine
        (T, A_Second_Answer_Is_An_Error'Access,
         "A second answer is an error");
      Register_Routine
        (T, An_Attached_Run_Is_An_Error'Access,
         "An attached run is an error");
      Register_Routine (T, Usage_Errors'Access, "Usage errors");
      Register_Routine
        (T, No_Arguments_Print_Only_The_Synopsis'Access,
         "No arguments print only the synopsis");
   end Register_Tests;

end Synapse.Pipeline.Commands.Answer.Tests;
