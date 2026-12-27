with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Results;
with Synapse.Pipeline.Exports;
with Synapse.Pipeline.File_System;
with Synapse.Pipeline.Namespaces;

--  What importing an export would do to the definitions that are here. This
--  only compares and writes nothing, so a person can see the whole of it
--  before anything changes.

package Synapse.Pipeline.Imports is

   use Ada.Strings.Unbounded;

   --  New_Here: no definition has the name. Same: the file of the definition
   --  with that name has exactly the same bytes. Different: it has others,
   --  so it may also be a definition of another kind.
   type State is (New_Here, Same, Different);

   --  One definition of an export and what importing it would do.
   type Planned is record
      Definition : Exports.Item;
      State      : Imports.State;

      --  The definition's file here, which a replacement overwrites, or for
      --  a new one the file it will be written to.
      File       : Unbounded_String;

      --  What File holds now; empty when New_Here.
      Here       : Unbounded_String;
   end record;

   --  The plan, in the export's order.
   package Planned_Vectors is new Ada.Containers.Vectors (Positive, Planned);

   --  The plan, or why nothing can be imported.
   package Plan_Results is new Synapse.Core.Results
     (Planned_Vectors.Vector, Unbounded_String);

   --  Each definition of Item, in its order, compared with Defs, the
   --  definitions loaded here; or why nothing can be imported:
   --  Config_Directory, where new definitions go, is empty; a name of the
   --  export failed to load here, which replacing one file may not settle; a
   --  definition's file here can no longer be read; or a new definition's
   --  file exists all the same, as one whose name differs only in case does
   --  on macOS and Windows.
   function Make_Plan
     (Files            : File_System.File_System'Class;
      Defs             : Namespaces.Namespace;
      Config_Directory : String;
      Item             : Exports.Export) return Plan_Results.Result;

end Synapse.Pipeline.Imports;
