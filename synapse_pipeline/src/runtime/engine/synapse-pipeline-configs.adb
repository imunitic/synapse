with Synapse.Adapters.Conf_Files;
with Synapse.Adapters.Work_Dirs;
with Synapse.Pipeline.Durations;

package body Synapse.Pipeline.Configs is

   use Ada.Strings.Unbounded;
   function Setting
     (V : Synapse.Ports.Variables.Variables'Class; Name : String) return String
   is
      Found : constant Synapse.Ports.Variables.Maybe_Value := V.Get (Name);
   begin
      return (if Found.Found then To_String (Found.Value) else "");
   end Setting;

   --  A positive whole number written in decimal, or 0.
   function Positive_Of (Text : String) return Natural is
      Value : Natural := 0;
   begin
      if Text'Length = 0 or else Text'Length > 9 then
         return 0;
      end if;
      for C of Text loop
         if C not in '0' .. '9' then
            return 0;
         end if;
         Value := Value * 10 + (Character'Pos (C) - Character'Pos ('0'));
      end loop;
      return Value;
   end Positive_Of;

   function Resolve
     (V : Synapse.Ports.Variables.Variables'Class; Working_Directory : String)
      return Config_Results.Result
   is
      Result : Config;

      function Fail (Message : String) return Config_Results.Result is
        (Config_Results.Failure (To_Unbounded_String (Message)));

      Duration_Variables : constant array (1 .. 3) of Unbounded_String :=
        [To_Unbounded_String (Timeout_Variable),
         To_Unbounded_String (Idle_Variable),
         To_Unbounded_String (Command_Variable)];

      --  The seconds the variable Name gives; 0 when it is not set or is not
      --  a duration.
      function Seconds_Of (Name : String) return Durations.Timeout_Seconds is
        (Durations.Seconds (Setting (V, Name)));

      --  Gives sessions the setting Key has, from the variable or else the
      --  configuration files.
      procedure Capture (Key : String) is
         Found : constant Synapse.Adapters.Conf_Files.Maybe_Path :=
           Synapse.Adapters.Conf_Files.Resolve (V, Key);
      begin
         if Found.Found and then Length (Found.Value) > 0 then
            Result.Environment.Include (Key, To_String (Found.Value));
         end if;
      end Capture;

      --  Sets the records root, and gives sessions the records variable when
      --  it is set.
      procedure Capture_Records (Work_Root : String) is
         Text : constant String := Setting (V, Records_Root_Variable);
      begin
         if Text /= "" then
            Result.Environment.Include (Records_Root_Variable, Text);
            Result.Records_Root := To_Unbounded_String (Text);
         else
            Result.Records_Root := To_Unbounded_String (Work_Root);
         end if;
      end Capture_Records;
   begin
      Result.Working_Directory := To_Unbounded_String (Working_Directory);

      declare
         Default : constant Harnesses.Default_Results.Result :=
           Harnesses.Default (V);
      begin
         if not Harnesses.Default_Results.Is_Success (Default) then
            return Config_Results.Failure
              (Harnesses.Default_Results.Error (Default));
         end if;
         Result.Default_Harness := Harnesses.Default_Results.Value (Default);
      end;

      for Name of Duration_Variables loop
         if Setting (V, To_String (Name)) /= ""
           and then Seconds_Of (To_String (Name)) = 0
         then
            return Fail
              (To_String (Name) & " is '" & Setting (V, To_String (Name))
               & "', which is not a duration such as 30m");
         end if;
      end loop;
      Result.Default_Timeout_Seconds := Seconds_Of (Timeout_Variable);
      if Seconds_Of (Idle_Variable) > 0 then
         Result.Default_Idle_Seconds := Seconds_Of (Idle_Variable);
      end if;
      if Seconds_Of (Command_Variable) > 0 then
         Result.Default_Command_Seconds := Seconds_Of (Command_Variable);
      end if;

      declare
         Text : constant String := Setting (V, Ceiling_Variable);
      begin
         if Text /= "" then
            if Positive_Of (Text) = 0 then
               return Fail
                 (Ceiling_Variable & " is '" & Text
                  & "', which is not a whole number above zero");
            end if;
            Result.Step_Ceiling := Positive_Of (Text);
         end if;
      end;

      declare
         Text : constant String := Setting (V, Changes_Variable);
      begin
         if Text /= "" then
            if Text /= "0" and then Positive_Of (Text) = 0 then
               return Fail
                 (Changes_Variable & " is '" & Text
                  & "', which is not a whole number of bytes");
            end if;
            Result.Changes_File_Limit := Positive_Of (Text);
         end if;
      end;

      declare
         Text   : constant String := Setting (V, Runner_Variable);
         Script : constant String := Setting (V, Script_Variable);
      begin
         if Text = "" or else Text = "process" then
            Result.Runner := Process_Runner;
         elsif Text = "scripted" then
            Result.Runner := Scripted_Runner;
            if Script = "" then
               return Fail
                 (Runner_Variable & " is scripted, but " & Script_Variable
                  & " names no file");
            end if;
         else
            return Fail
              (Runner_Variable & " is '" & Text
               & "', which is not 'process' or 'scripted'");
         end if;
         Result.Script := To_Unbounded_String (Script);
      end;

      Capture (Vault_Dir_Key);
      declare
         Root : constant String := Synapse.Adapters.Work_Dirs.Root (V);
      begin
         if Root /= "" then
            Result.Environment.Include (Work_Dir_Key, Root);
         end if;
         Capture_Records (Root);
      end;
      Capture (Content_Root_Key);
      return Config_Results.Success (Result);
   end Resolve;

end Synapse.Pipeline.Configs;
