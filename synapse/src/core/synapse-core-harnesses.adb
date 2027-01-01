package body Synapse.Core.Harnesses is

   use Ada.Strings.Unbounded;

   function "+" (Text : String) return Unbounded_String
     renames To_Unbounded_String;

   function Descriptor_Of (Kind : Harness_Kind) return Descriptor is
   begin
      case Kind is
         when Claude =>
            return
              (Name          => +"Claude",
               Program       => +"claude",
               Label         => +"Claude Code",
               Skills_Folder => +".claude/skills",
               Hooks_File    => +".claude/settings.json",
               Can           =>
                 (Effort                     => True,
                  Tool_Allowlist             => True,
                  Caller_Session_Id          => True,
                  Reports_Failed_Command     => True,
                  Session_End_Event          => True,
                  Context_At_Each_Hook_Event => True));

         when Codex =>
            return
              (Name          => +"Codex",
               Program       => +"codex",
               Label         => +"Codex",
               Skills_Folder => +".codex/skills",
               Hooks_File    => +".codex/hooks.json",
               Can           =>
                 (Effort                     => True,
                  Tool_Allowlist             => False,
                  Caller_Session_Id          => False,
                  Reports_Failed_Command     => False,
                  Session_End_Event          => True,
                  Context_At_Each_Hook_Event => True));

         when Opencode =>
            return
              (Name          => +"Opencode",
               Program       => +"opencode",
               Label         => +"OpenCode",
               Skills_Folder => +".config/opencode/skill",
               Hooks_File    => +".config/opencode/plugin/synapse.js",
               Can           =>
                 (Effort                     => True,
                  Tool_Allowlist             => False,
                  Caller_Session_Id          => False,
                  Reports_Failed_Command     => True,
                  Session_End_Event          => False,
                  Context_At_Each_Hook_Event => False));
      end case;
   end Descriptor_Of;

   function Name_Of (Kind : Harness_Kind) return String is
     (To_String (Descriptor_Of (Kind).Name));

   function Program_Of (Kind : Harness_Kind) return String is
     (To_String (Descriptor_Of (Kind).Program));

   function Label_Of (Kind : Harness_Kind) return String is
     (To_String (Descriptor_Of (Kind).Label));

   function Skills_Folder_Of (Kind : Harness_Kind) return String is
     (To_String (Descriptor_Of (Kind).Skills_Folder));

   function Hooks_File_Of (Kind : Harness_Kind) return String is
     (To_String (Descriptor_Of (Kind).Hooks_File));

   function Find_By_Name (Name : String) return Kind_Options.Option is
   begin
      for Kind in Harness_Kind loop
         if Name = Name_Of (Kind) then
            return Kind_Options.Of_Value (Kind);
         end if;
      end loop;
      return Kind_Options.None;
   end Find_By_Name;

   function Find_By_Program (Program : String) return Kind_Options.Option is
   begin
      for Kind in Harness_Kind loop
         if Program = Program_Of (Kind) then
            return Kind_Options.Of_Value (Kind);
         end if;
      end loop;
      return Kind_Options.None;
   end Find_By_Program;

end Synapse.Core.Harnesses;
