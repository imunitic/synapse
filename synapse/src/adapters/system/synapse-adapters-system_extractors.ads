with Ada.Containers.Vectors;
with Ada.Finalization;

with Synapse.Adapters.Tree_Sitter.Extractor;
with Synapse.Ports.Docstring_Pairs;
with Synapse.Ports.Extractor;
with Synapse.Ports.Extractor_Factory;
with Synapse.Ports.Library_Loader;
with Synapse.Ports.Process_Runner;

--  The extractor of the `synapse` program: tree-sitter grammars, prepared on
--  first use with the runner and loaded with the loader.
package Synapse.Adapters.System_Extractors is

   --  A factory of tree-sitter extractors.
   type System_Extractors
     (Run    : not null access Synapse.Ports.Process_Runner.Runner'Class;
      Loader : not null access Synapse.Ports.Library_Loader.Loader'Class)
   is
     limited new Ada.Finalization.Limited_Controlled and
       Synapse.Ports.Extractor_Factory.Factory with private;

   --  The factory's tagging extractor, configured with S.
   overriding function Locating
     (F : in out System_Extractors;
      S :        Synapse.Ports.Extractor_Factory.Settings)
      return not null access Synapse.Ports.Extractor.Locating_Extractor'Class;

   --  The docstring pairs of Source, found with the grammar of Extension.
   overriding function Find_Pairs
     (F : in out System_Extractors;
      S : Synapse.Ports.Extractor_Factory.Settings; Extension, Source : String)
      return Synapse.Ports.Docstring_Pairs.Finding;

   --  A tagger of its own for each index, made the first time it is asked
   --  for and kept until the factory finishes.
   overriding function Worker
     (F : in out System_Extractors;
      S :        Synapse.Ports.Extractor_Factory.Settings; Index : Positive)
      return not null access Synapse.Ports.Extractor.Locating_Extractor'Class;

   --  Frees the taggers made for Worker.
   overriding procedure Finalize (F : in out System_Extractors);

   --  Tag by script and not by grammar, as `Tagging_Extractor.Script` says,
   --  for the extractors this factory hands out from now on.
   procedure Script (F : in out System_Extractors);

private

   type Tagging_Access is
     access Synapse.Adapters.Tree_Sitter.Extractor.Tagging_Extractor;

   package Worker_Vectors is new Ada.Containers.Vectors
     (Positive, Tagging_Access);

   type System_Extractors
     (Run    : not null access Synapse.Ports.Process_Runner.Runner'Class;
      Loader : not null access Synapse.Ports.Library_Loader.Loader'Class)
   is
   limited new Ada.Finalization.Limited_Controlled and
     Synapse.Ports.Extractor_Factory.Factory with record
      Tagging : aliased Synapse.Adapters.Tree_Sitter.Extractor
        .Tagging_Extractor
        (Run, Loader);
      Workers : Worker_Vectors.Vector;
      Scripted : Boolean := False;
   end record;

end Synapse.Adapters.System_Extractors;
