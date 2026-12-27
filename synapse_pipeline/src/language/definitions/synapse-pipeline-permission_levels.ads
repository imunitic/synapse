with Synapse.Core.Optional_Text;
with Synapse.Core.Options;

--  How much a step's session may do. A closed set: a name in a definition is
--  checked against it, and each harness adapter says what a level means for
--  that harness.
--
--    Read_Only        edit no file of the repository it works in, which the
--                     engine checks, and run what it needs
--    Workspace_Write  change files in the working directory
--    Full_Access      everything the user running the pipeline can do

package Synapse.Pipeline.Permission_Levels is

   --  What a step's session may do, from least to most.
   type Level is (Read_Only, Workspace_Write, Full_Access);

   --  A level or none.
   package Level_Options is new Synapse.Core.Options (Level);

   --  The level of a step that names none.
   Default : constant Level := Workspace_Write;

   --  The name as a definition writes it, such as `Read_Only`.
   function Name_Of (Item : Level) return String is
     (case Item is
        when Read_Only       => "Read_Only",
        when Workspace_Write => "Workspace_Write",
        when Full_Access     => "Full_Access");

   --  The level a name stands for, or nothing. Names are exact.
   function Find (Name : String) return Level_Options.Option;

   --  Every name, for saying what was expected.
   function Names return String;

   --  The level a step's Permissions name, or nothing when the step names
   --  none, or a name that is no level.
   function Of_Permissions
     (Permissions : Synapse.Core.Optional_Text.Option)
      return Level_Options.Option;

end Synapse.Pipeline.Permission_Levels;
