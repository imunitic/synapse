with Ada.Strings.Unbounded;

with AUnit.Assertions;

package body Synapse.Core.Harnesses.Tests is

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use type Kind_Options.Option;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   procedure Check
     (Kind : Harness_Kind;
      Name, Program, Label, Skills, Hooks : String;
      Can  : Capabilities)
   is
      Got : constant Descriptor := Descriptor_Of (Kind);
   begin
      Assert (To_String (Got.Name) = Name, Name & ": name");
      Assert (To_String (Got.Program) = Program, Name & ": program");
      Assert (To_String (Got.Label) = Label, Name & ": label");
      Assert (To_String (Got.Skills_Folder) = Skills, Name & ": skills");
      Assert (To_String (Got.Hooks_File) = Hooks, Name & ": hooks file");
      Assert (Got.Can.Effort = Can.Effort, Name & ": effort");
      Assert
        (Got.Can.Tool_Allowlist = Can.Tool_Allowlist, Name & ": tool list");
      Assert
        (Got.Can.Caller_Session_Id = Can.Caller_Session_Id,
         Name & ": session id");
      Assert
        (Got.Can.Reports_Failed_Command = Can.Reports_Failed_Command,
         Name & ": failed command");
      Assert
        (Got.Can.Session_End_Event = Can.Session_End_Event,
         Name & ": session end");
      Assert
        (Got.Can.Context_At_Each_Hook_Event = Can.Context_At_Each_Hook_Event,
         Name & ": context");
      Assert (Name_Of (Kind) = Name, Name & ": Name_Of");
      Assert (Program_Of (Kind) = Program, Name & ": Program_Of");
      Assert (Skills_Folder_Of (Kind) = Skills, Name & ": Skills_Folder_Of");
      Assert (Hooks_File_Of (Kind) = Hooks, Name & ": Hooks_File_Of");
   end Check;

   procedure Each_Harness_Has_Its_Descriptor (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Check
        (Claude, "Claude", "claude", "Claude Code", ".claude/skills",
         ".claude/settings.json",
         (Effort                     => True,
          Tool_Allowlist             => True,
          Caller_Session_Id          => True,
          Reports_Failed_Command     => True,
          Session_End_Event          => True,
          Context_At_Each_Hook_Event => True));
      Check
        (Codex, "Codex", "codex", "Codex", ".codex/skills",
         ".codex/hooks.json",
         (Effort                     => True,
          Tool_Allowlist             => False,
          Caller_Session_Id          => False,
          Reports_Failed_Command     => False,
          Session_End_Event          => True,
          Context_At_Each_Hook_Event => True));
      Check
        (Opencode, "Opencode", "opencode", "OpenCode",
         ".config/opencode/skill", ".config/opencode/plugin/synapse.js",
         (Effort                     => True,
          Tool_Allowlist             => False,
          Caller_Session_Id          => False,
          Reports_Failed_Command     => True,
          Session_End_Event          => False,
          Context_At_Each_Hook_Event => False));
   end Each_Harness_Has_Its_Descriptor;

   procedure A_Harness_Is_Found_By_Name_And_By_Program
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      for Kind in Harness_Kind loop
         Assert
           (Find_By_Name (Name_Of (Kind)) = Kind_Options.Of_Value (Kind),
            Name_Of (Kind) & " by name");
         Assert
           (Find_By_Program (Program_Of (Kind))
            = Kind_Options.Of_Value (Kind),
            Program_Of (Kind) & " by program");
      end loop;
      Assert (not Find_By_Name ("claude").Found, "a program is no name");
      Assert (not Find_By_Program ("Claude").Found, "a name is no program");
      Assert (not Find_By_Name ("").Found, "no name");
      Assert (not Find_By_Program ("").Found, "no program");
      Assert (not Find_By_Program ("vim").Found, "another program");
   end A_Harness_Is_Found_By_Name_And_By_Program;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Harnesses");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Each_Harness_Has_Its_Descriptor'Access,
         "Each harness has its descriptor");
      Register_Routine
        (T, A_Harness_Is_Found_By_Name_And_By_Program'Access,
         "A harness is found by name and by program");
   end Register_Tests;

end Synapse.Core.Harnesses.Tests;
