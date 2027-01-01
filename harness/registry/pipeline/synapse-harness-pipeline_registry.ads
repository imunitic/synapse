--  The harnesses of the pipeline program, by hand.

with Synapse.Core.Harnesses;
with Synapse.Pipeline.Activity_Readers;
with Synapse.Pipeline.Efforts;
with Synapse.Pipeline.Harness_Commands;
with Synapse.Pipeline.Interactive_Harnesses;
with Synapse.Pipeline.Model_Lists;

package Synapse.Harness.Pipeline_Registry is

   --  The headless runner of Harness. It lives as long as the program.
   function Headless_For
     (Harness : Synapse.Core.Harnesses.Harness_Kind)
      return not null access constant
        Synapse.Pipeline.Harness_Commands.Headless'Class;

   --  The interactive runner of Harness, or null when that harness cannot run
   --  a step interactively. It lives as long as the program.
   function Interactive_For
     (Harness : Synapse.Core.Harnesses.Harness_Kind)
      return access constant
        Synapse.Pipeline.Interactive_Harnesses.Interactive'Class;

   function Efforts_For
     (Harness : Synapse.Core.Harnesses.Harness_Kind)
      return Synapse.Pipeline.Efforts.Rules'Class;

   --  The reader of the lines Harness writes. It lives as long as the
   --  program.
   function Activity_Reader_For
     (Harness : Synapse.Core.Harnesses.Harness_Kind)
      return not null access constant
        Synapse.Pipeline.Activity_Readers.Reader'Class;

   --  What lists the models of Harness, or null when its program cannot. It
   --  lives as long as the program.
   function Model_Lister_For
     (Harness : Synapse.Core.Harnesses.Harness_Kind)
      return access constant Synapse.Pipeline.Model_Lists.Lister'Class;

end Synapse.Harness.Pipeline_Registry;
