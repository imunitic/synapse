--  The harnesses of the core program, by hand.

with Synapse.Brain.Agents.Model_Callers;
with Synapse.Brain.Agents.Transcript_Readers;
with Synapse.Core.Harnesses;
with Synapse.Ports.Hook_Dialect;
with Synapse.Ports.Installer;

package Synapse.Harness.Registry is

   --  The dialect of Harness. Without one, a dialect that reads the shapes of
   --  every harness, for a hook that is registered without `--harness`.
   function Dialect_For
     (Harness : Synapse.Core.Harnesses.Kind_Options.Option)
      return Synapse.Ports.Hook_Dialect.Dialect'Class;

   function Installer_For
     (Harness : Synapse.Core.Harnesses.Harness_Kind)
      return Synapse.Ports.Installer.Installer'Class;

   function Reader_For
     (Harness : Synapse.Core.Harnesses.Harness_Kind)
      return Synapse.Brain.Agents.Transcript_Readers.Reader'Class;

   function Caller_For
     (Harness : Synapse.Core.Harnesses.Harness_Kind)
      return Synapse.Brain.Agents.Model_Callers.Caller'Class;

end Synapse.Harness.Registry;
