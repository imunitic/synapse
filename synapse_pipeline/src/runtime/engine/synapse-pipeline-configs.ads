with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Strings.Unbounded;

with Synapse.Core.Results;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Patches;
with Synapse.Pipeline.Resolved;
with Synapse.Ports.Variables;

--  What a run is configured with, settled once before its first session and
--  then plain data: the environment its sessions are given, the limits, which
--  runner runs them, and the harness used when a step names none. Every step
--  of a run is given the same configuration, so what changes afterwards, in a
--  variable, a configuration file or the vault directory, reaches no run that
--  has begun.

package Synapse.Pipeline.Configs is

   --  The variables a configuration is read from.
   Timeout_Variable : constant String := "SYNAPSE_PIPELINE_TIMEOUT";
   Idle_Variable    : constant String := "SYNAPSE_PIPELINE_IDLE_TIMEOUT";
   Command_Variable : constant String := "SYNAPSE_PIPELINE_COMMAND_TIMEOUT";
   Ceiling_Variable : constant String := "SYNAPSE_PIPELINE_MAX_STEPS";
   Runner_Variable  : constant String := "SYNAPSE_PIPELINE_RUNNER";
   Script_Variable  : constant String := "SYNAPSE_PIPELINE_SCRIPT";
   Changes_Variable : constant String :=
     "SYNAPSE_PIPELINE_CHANGES_FILE_LIMIT";

   --  The root runs are recorded under and read back from, when it is not the
   --  work directory. It is passed on to sessions, so a pipeline a step starts
   --  records in the same place.
   Records_Root_Variable : constant String := "SYNAPSE_PIPELINE_WORK_DIR";

   --  Synapse's own settings that a session is given, so that it works in the
   --  same vault and work directory as the run that started it. Each is the
   --  variable of that name or else the setting the configuration files give;
   --  the work directory is the root of Synapse.Adapters.Work_Dirs, which has a
   --  default, so it is given whenever there is a home directory.
   Vault_Dir_Key     : constant String := "SYNAPSE_VAULT_DIR";
   Work_Dir_Key      : constant String := "SYNAPSE_WORK_DIR";
   Content_Root_Key  : constant String := "SYNAPSE_CONTENT_ROOT";

   --  What answers the sessions of a run: a harness process or a script.
   type Runner_Kind is (Process_Runner, Scripted_Runner);

   --  Environment variables, value by name.
   package Environment_Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, String);

   Default_Idle_Timeout    : constant := 15 * 60;
   Default_Command_Timeout : constant := 2 * 60 * 60;

   --  The settings of one run.
   type Config is record
      --  The variables sessions are started with, by name.
      Environment             : Environment_Maps.Map;

      --  How long a session may take when its step does not say; 0 for no
      --  limit.
      Default_Timeout_Seconds : Natural := 0;

      --  How long a session may be silent when its step does not say: with no
      --  command running, and with one.
      Default_Idle_Seconds    : Positive := Default_Idle_Timeout;
      Default_Command_Seconds : Positive := Default_Command_Timeout;

      --  How many steps a run may take in all, when its pipeline does not
      --  say; 0 for no limit.
      Step_Ceiling            : Natural := 0;

      Runner                  : Runner_Kind := Process_Runner;

      --  The file a scripted runner reads its answers from.
      Script                  : Ada.Strings.Unbounded.Unbounded_String;

      --  The harness for a step that has none of its own.
      Default_Harness         : Harnesses.Kind_Options.Option;

      --  The directory the run registry lives under: the records variable,
      --  else the work directory. Empty when there is neither.
      Records_Root            : Ada.Strings.Unbounded.Unbounded_String;

      --  Where sessions run.
      Working_Directory       : Ada.Strings.Unbounded.Unbounded_String;

      --  The most bytes of a new file that a session's patch keeps: past it
      --  the patch holds only the file's path and number of lines.
      Changes_File_Limit      : Natural := Patches.Default_Largest;
   end record;

   --  A configuration, or what is wrong with the variables.
   package Config_Results is new Synapse.Core.Results
     (Config, Ada.Strings.Unbounded.Unbounded_String);

   --  How many steps a run of Pipeline may take: its Max_Steps, else the
   --  configuration's; 0 for no limit.
   function Ceiling_Of
     (Settings : Config; Pipeline : Resolved.Pipeline) return Natural is
     (if Pipeline.Max_Steps > 0 then Pipeline.Max_Steps
      else Settings.Step_Ceiling);

   --  The configuration the variables give, or what is wrong with them. The
   --  three timeouts are durations such as `30m`, the ceiling a positive whole
   --  number, the runner `process` or `scripted`, and a scripted runner needs
   --  a script. Working_Directory is where the caller is.
   function Resolve
     (V : Synapse.Ports.Variables.Variables'Class; Working_Directory : String)
      return Config_Results.Result;

end Synapse.Pipeline.Configs;
