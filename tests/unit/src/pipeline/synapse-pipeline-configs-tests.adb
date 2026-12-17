with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Adapters.Fake_Variables;

package body Synapse.Pipeline.Configs.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Harnesses.Harness_Kind;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   --  The configuration the variables give, which must resolve.
   function Resolved_From
     (V : Synapse.Adapters.Fake_Variables.Fake_Variables) return Config
   is
      R : constant Config_Results.Result := Resolve (V, "/w");
   begin
      Assert
        (Config_Results.Is_Success (R),
         "resolves: "
         & (if Config_Results.Is_Success (R) then ""
            else To_String (Config_Results.Error (R))));
      return Config_Results.Value_Or (R, Config'(others => <>));
   end Resolved_From;

   --  Resolving must fail, saying Message.
   procedure Assert_Fails
     (V : Synapse.Adapters.Fake_Variables.Fake_Variables;
      Message, Label : String)
   is
      R : constant Config_Results.Result := Resolve (V, "/w");
   begin
      Assert (not Config_Results.Is_Success (R), Label & ": fails");
      if not Config_Results.Is_Success (R) then
         Assert
           (Ada.Strings.Fixed.Index
              (To_String (Config_Results.Error (R)), Message) > 0,
            Label & ": says '" & Message & "', says "
            & To_String (Config_Results.Error (R)));
      end if;
   end Assert_Fails;

   procedure Nothing_Set_Gives_The_Defaults (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      V : Synapse.Adapters.Fake_Variables.Fake_Variables;
      C : constant Config := Resolved_From (V);
   begin
      Assert
        (C.Default_Timeout_Seconds = 0 and then C.Step_Ceiling = 0,
         "no time limit and no limit on the steps");
      Assert
        (C.Default_Idle_Seconds = 900
         and then C.Default_Command_Seconds = 7_200,
         "15 minutes of silence, and 2 hours with a running command");
      Assert
        (C.Runner = Process_Runner and then Length (C.Script) = 0
         and then not C.Default_Harness.Found,
         "the process runner, no script, no default harness");
      Assert
        (C.Environment.Is_Empty
         and then To_String (C.Working_Directory) = "/w",
         "nothing captured, and where the caller is");
      Assert
        (C.Changes_File_Limit = 1_000_000,
         "a megabyte of a new file kept in a patch");
   end Nothing_Set_Gives_The_Defaults;

   procedure Every_Variable_Is_Read (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      V : Synapse.Adapters.Fake_Variables.Fake_Variables;
   begin
      V.Set (Timeout_Variable, "45m");
      V.Set (Idle_Variable, "90s");
      V.Set (Command_Variable, "3h");
      V.Set (Ceiling_Variable, "12");
      V.Set (Changes_Variable, "250000");
      V.Set (Runner_Variable, "scripted");
      V.Set (Script_Variable, "/answers.json");
      V.Set (Harnesses.Default_Variable, "Codex");
      V.Set (Vault_Dir_Key, "/vault");
      V.Set (Work_Dir_Key, "/work");
      V.Set (Content_Root_Key, "/content");
      V.Set ("SYNAPSE_SOMETHING_ELSE", "not captured");
      declare
         C : constant Config := Resolved_From (V);
      begin
         Assert
           (C.Default_Timeout_Seconds = 2700 and then C.Step_Ceiling = 12,
            "the limits");
         Assert
           (C.Default_Idle_Seconds = 90
            and then C.Default_Command_Seconds = 10_800,
            "the limits for silence and for a command");
         Assert
           (C.Changes_File_Limit = 250_000,
            "the most of a new file a patch keeps");
         Assert
           (C.Runner = Scripted_Runner
            and then To_String (C.Script) = "/answers.json",
            "the runner and its script");
         Assert
           (C.Default_Harness.Found
            and then C.Default_Harness.Value = Harnesses.Codex,
            "the default harness");
         Assert
           (Natural (C.Environment.Length) = 3
            and then C.Environment.Element (Vault_Dir_Key) = "/vault"
            and then C.Environment.Element (Work_Dir_Key) = "/work"
            and then C.Environment.Element (Content_Root_Key) = "/content",
            "the three settings sessions are given, and no others");
      end;
      V.Set (Vault_Dir_Key, "");
      Assert
        (not Resolved_From (V).Environment.Contains (Vault_Dir_Key),
         "an empty setting is not captured");
   end Every_Variable_Is_Read;

   procedure A_Variable_That_Is_Wrong_Is_Said_To_Be
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      V : Synapse.Adapters.Fake_Variables.Fake_Variables;
   begin
      V.Set (Timeout_Variable, "soon");
      Assert_Fails
        (V, "SYNAPSE_PIPELINE_TIMEOUT is 'soon', which is not a duration",
         "a timeout");
      V.Set (Timeout_Variable, "30m");
      V.Set (Idle_Variable, "0m");
      Assert_Fails
        (V, "SYNAPSE_PIPELINE_IDLE_TIMEOUT is '0m', which is not a duration",
         "no time for silence");
      V.Set (Idle_Variable, "15m");
      V.Set (Command_Variable, "2");
      Assert_Fails
        (V, "SYNAPSE_PIPELINE_COMMAND_TIMEOUT is '2', which is not a duration",
         "a limit for commands without a unit");
      V.Set (Command_Variable, "");
      V.Set (Ceiling_Variable, "0");
      Assert_Fails
        (V, "SYNAPSE_PIPELINE_MAX_STEPS is '0'", "a ceiling of nothing");
      V.Set (Ceiling_Variable, "many");
      Assert_Fails
        (V, "SYNAPSE_PIPELINE_MAX_STEPS is 'many'", "a ceiling in words");
      V.Set (Ceiling_Variable, "50");
      V.Set (Changes_Variable, "-1");
      Assert_Fails
        (V, "SYNAPSE_PIPELINE_CHANGES_FILE_LIMIT is '-1'",
         "a limit that is not a number");
      V.Set (Changes_Variable, "0");
      Assert
        (Resolved_From (V).Changes_File_Limit = 0,
         "nothing of a new file is a limit that can be asked for");
      V.Set (Changes_Variable, "");
      V.Set (Runner_Variable, "fast");
      Assert_Fails
        (V, "which is not 'process' or 'scripted'", "a runner");
      V.Set (Runner_Variable, "scripted");
      Assert_Fails
        (V, "is scripted, but SYNAPSE_PIPELINE_SCRIPT names no file",
         "scripted without a script");
      V.Set (Runner_Variable, "process");
      V.Set (Harnesses.Default_Variable, "Cluade");
      Assert_Fails
        (V, "SYNAPSE_PIPELINE_HARNESS is 'Cluade'", "a default harness");
   end A_Variable_That_Is_Wrong_Is_Said_To_Be;

   procedure The_Work_Directory_Has_A_Default_Under_The_Home
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      V : Synapse.Adapters.Fake_Variables.Fake_Variables;
   begin
      Assert
        (not Resolved_From (V).Environment.Contains (Work_Dir_Key),
         "no home and no variable: no work directory");
      V.Set ("HOME", "/home/u");
      Assert
        (Resolved_From (V).Environment.Element (Work_Dir_Key) =
         "/home/u/.cache/synapse/work",
         "the root under the home, which sessions are given");
      V.Set ("SYNAPSE_WORK_DIR", "/named");
      Assert
        (Resolved_From (V).Environment.Element (Work_Dir_Key) = "/named",
         "a variable is the root when there is one");
   end The_Work_Directory_Has_A_Default_Under_The_Home;

   procedure The_Records_Root_Is_Its_Variable_Else_The_Work_Directory
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      V : Synapse.Adapters.Fake_Variables.Fake_Variables;
   begin
      Assert
        (Length (Resolved_From (V).Records_Root) = 0,
         "neither: no records root");
      V.Set (Work_Dir_Key, "/work");
      declare
         C : constant Config := Resolved_From (V);
      begin
         Assert
           (To_String (C.Records_Root) = "/work",
            "unset: the work directory");
         Assert
           (not C.Environment.Contains (Records_Root_Variable),
            "unset: sessions are not given it");
      end;
      V.Set (Records_Root_Variable, "/records");
      declare
         C : constant Config := Resolved_From (V);
      begin
         Assert (To_String (C.Records_Root) = "/records", "set: its value");
         Assert
           (C.Environment.Element (Records_Root_Variable) = "/records",
            "set: sessions are given it");
         Assert
           (C.Environment.Element (Work_Dir_Key) = "/work",
            "set: the work directory is unchanged");
      end;
   end The_Records_Root_Is_Its_Variable_Else_The_Work_Directory;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Configs");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Nothing_Set_Gives_The_Defaults'Access,
         "Nothing set gives the defaults");
      Register_Routine
        (T, Every_Variable_Is_Read'Access, "Every variable is read");
      Register_Routine
        (T, A_Variable_That_Is_Wrong_Is_Said_To_Be'Access,
         "A variable that is wrong is said to be");
      Register_Routine
        (T, The_Work_Directory_Has_A_Default_Under_The_Home'Access,
         "The work directory has a default under the home");
      Register_Routine
        (T, The_Records_Root_Is_Its_Variable_Else_The_Work_Directory'Access,
         "The records root is its variable, else the work directory");
   end Register_Tests;

end Synapse.Pipeline.Configs.Tests;
