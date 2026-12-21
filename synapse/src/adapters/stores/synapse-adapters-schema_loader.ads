with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Results;
with Synapse.Core.Optional_Text;
with Synapse.Core.JSON;
with Synapse.Core.Language.Source_Errors;
with Synapse.Ports.Variables;

--  Finding the schema a note declares, and the vocabulary files its rules
--  read.

package Synapse.Adapters.Schema_Loader is

   subtype Variables is Synapse.Ports.Variables.Variables'Class;

   package Load_Results is new Synapse.Core.Results
     (Core.JSON.Value, Ada.Strings.Unbounded.Unbounded_String);

   subtype Load_Result is Load_Results.Result;

   --  The schema document of
   --  `$SYNAPSE_CONTENT_ROOT/schema/{Schema_Id}.synapse`, read by
   --  Core.Schema_Language, with the override at
   --  `{Vault}/.synapse/schema-overrides/{Schema_Id}.synapse` applied when
   --  there is one. The override absent leaves the schema exactly as shipped.
   --  The schema file must hold a Schema and the override file an Override,
   --  each with the id its path gives. Anything wrong with either file is
   --  the error, as `file:line:column: message`; a missing or too large
   --  schema file is `FileNotFound` or `StreamTooLong`, and no content root
   --  `ContentRootMissing`.
   function Load_Schema
     (V : Variables; Vault : String; Schema_Id : String) return Load_Result;

   package Problem_Vectors is new Ada.Containers.Vectors
     (Positive, Synapse.Core.Language.Source_Errors.Source_Error,
      Synapse.Core.Language.Source_Errors."=");

   --  What is wrong with the schema files, each with its file, line and
   --  column: every `{kind}/v{n}.synapse` under
   --  `$SYNAPSE_CONTENT_ROOT/schema/` and under
   --  `{Vault}/.synapse/schema-overrides/`. A schema file must hold a Schema
   --  and an override file an Override, each with the id its path gives,
   --  as Load_Schema requires. An override is applied to the shipped schema
   --  of its id, and "no shipped schema {id} for this override" is a
   --  problem at its name. Each schema, and each shipped
   --  schema with its override applied, must pass
   --  Note_Schema.Validate_Schema; a failure is a problem at line 1, column
   --  1. A missing folder is no problem, and with no content root only the
   --  overrides are read, and not applied.
   function Check_Files
     (V : Variables; Vault : String) return Problem_Vectors.Vector;

   subtype Maybe_Text is Synapse.Core.Optional_Text.Option;

   --  The text of the configuration file Name (`synapse-tag-vocabulary.conf`),
   --  found through the configuration tiers. Nothing when there is none, and
   --  nothing, with a note on standard error, when it cannot be read.
   function Load_Vocabulary (V : Variables; Name : String) return Maybe_Text;

   --  Whether Id is `kind/version` shaped and cannot name a file elsewhere: at
   --  least two `/`-separated segments, each of letters, digits, `-` and `_`.
   function Is_Safe_Schema_Id (Id : String) return Boolean;

end Synapse.Adapters.Schema_Loader;
