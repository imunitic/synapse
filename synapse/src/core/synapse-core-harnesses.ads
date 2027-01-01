with Ada.Strings.Unbounded;

with Synapse.Core.Options;

--  The agent programs Synapse supports: one closed enumeration, and what is
--  declared about each.

package Synapse.Core.Harnesses with Preelaborate is

   type Harness_Kind is (Claude, Codex, Opencode);

   --  A harness or none.
   package Kind_Options is new Synapse.Core.Options (Harness_Kind);

   --  What a harness can do.
   type Capabilities is record
      --  A step can ask it for an effort.
      Effort : Boolean;

      --  A session of it can be held to a list of tools.
      Tool_Allowlist : Boolean;

      --  The caller can choose the id of a new session.
      Caller_Session_Id : Boolean;

      --  Its hooks say that a command failed.
      Reports_Failed_Command : Boolean;

      --  It has a hook event for the end of a session.
      Session_End_Event : Boolean;

      --  What a hook says reaches the agent at the event that ran it.
      Context_At_Each_Hook_Event : Boolean;
   end record;

   type Descriptor is record
      --  As a pipeline definition writes it, such as `Claude`.
      Name : Ada.Strings.Unbounded.Unbounded_String;

      --  The program that is run, which is also what `--harness` takes.
      Program : Ada.Strings.Unbounded.Unbounded_String;

      --  As it is shown to a person.
      Label : Ada.Strings.Unbounded.Unbounded_String;

      --  Both under the home directory. The hooks file is the file Synapse's
      --  hooks are registered in, or the plugin that calls them.
      Skills_Folder : Ada.Strings.Unbounded.Unbounded_String;
      Hooks_File    : Ada.Strings.Unbounded.Unbounded_String;

      Can : Capabilities;
   end record;

   function Descriptor_Of (Kind : Harness_Kind) return Descriptor;

   function Name_Of (Kind : Harness_Kind) return String;
   function Program_Of (Kind : Harness_Kind) return String;
   function Label_Of (Kind : Harness_Kind) return String;

   --  Relative to the home directory.
   function Skills_Folder_Of (Kind : Harness_Kind) return String;
   function Hooks_File_Of (Kind : Harness_Kind) return String;

   --  The harness of that name, or nothing. Names are exact.
   function Find_By_Name (Name : String) return Kind_Options.Option;

   --  The harness that program is, or nothing. Programs are exact.
   function Find_By_Program (Program : String) return Kind_Options.Option;

end Synapse.Core.Harnesses;
