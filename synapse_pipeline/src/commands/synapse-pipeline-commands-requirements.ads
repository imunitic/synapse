with Synapse.Pipeline.Exports;

--  What an exported pipeline uses that this machine may lack: the programs
--  of its harnesses and the models it names.

package Synapse.Pipeline.Commands.Requirements is

   --  A warning for each harness of Item whose program is not on PATH, for
   --  each OpenCode model that OpenCode does not list here, and one that
   --  names every model that could not be checked. The last is always there:
   --  it says that skills are not looked for. Each is one line, without
   --  `warning: ` and without a line break.
   --
   --  A model with a `/` in its name is taken for one of OpenCode's, which is
   --  run once to list its models when there is one to look for. Claude and
   --  Codex accept models that their lists do not show, so a model of theirs
   --  is never called missing.
   function Warnings
     (Env : Environment; Item : Exports.Export) return Lists.Vector;

end Synapse.Pipeline.Commands.Requirements;
