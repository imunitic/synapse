with Ada.Containers.Vectors;

with Synapse.Core.Vault_Views;
with Synapse.Ports.Variables;

--  The views and reports a vault can use: the `.synapse` files directly in
--  `<vault>/.synapse/views/` and `<vault>/.synapse/reports/`, then those in
--  `$SYNAPSE_CONTENT_ROOT/views/` and `$SYNAPSE_CONTENT_ROOT/reports/`, the
--  ones shipped with Synapse. They are read as plain files: the Store port
--  lists only `.md` notes and skips dot folders.
--
--  A file is named after the definition it holds (`<Id>.synapse`); a view
--  lives in `views/` and a report in `reports/`. A vault definition replaces
--  a shipped one of the same kind and id. Two vault files with one id, view
--  or report, are a problem for both, and neither is used; the same holds
--  for two shipped files. A missing folder is no problem. A file that cannot
--  be read, parsed or checked is a problem with its file, line and column,
--  and does not stop the others; a vault file that fails still hides the
--  shipped definition it would replace, so a broken override is never run
--  in its place. Reports are resolved against the final set of views, and a
--  report naming a view that is not there is a problem too.

package Synapse.Adapters.View_Loader is

   --  The views and reports being loaded.
   package Vault_Views renames Synapse.Core.Vault_Views;

   --  Problems of view and report files.
   package Problem_Vectors is new Ada.Containers.Vectors
     (Positive, Vault_Views.Source_Errors.Source_Error,
      Vault_Views.Source_Errors."=");

   --  What Load found.
   type Loaded is record
      --  The vault's, then the shipped ones not replaced, each in the
      --  order of their file names.
      Views    : Vault_Views.View_Vectors.Vector;
      Reports  : Vault_Views.Report_Vectors.Vector;
      --  Each names its file.
      Problems : Problem_Vectors.Vector;
   end record;

   Extension : constant String := ".synapse";

   --  The views and reports of the vault at the folder Vault and those
   --  shipped under `$SYNAPSE_CONTENT_ROOT`, which may be unset.
   function Load
     (Vars : in out Synapse.Ports.Variables.Variables'Class; Vault : String)
      return Loaded;

end Synapse.Adapters.View_Loader;
