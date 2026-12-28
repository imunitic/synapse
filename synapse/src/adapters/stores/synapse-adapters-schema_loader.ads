with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.Results;
with Synapse.Core.Optional_Text;
with Synapse.Core.JSON;
with Synapse.Core.Language;
with Synapse.Core.Language.Source_Errors;
with Synapse.Core.Schema_Language;
with Synapse.Ports.Variables;

--  Finding the schema a note declares, and the vocabulary files its rules
--  read.

package Synapse.Adapters.Schema_Loader is

   --  Where the content root and the configuration's variables come from.
   subtype Variables is Synapse.Ports.Variables.Variables'Class;

   use type Synapse.Core.Schema_Language.Kind;

   --  A schema document, or the message saying why it did not load.
   package Load_Results is new Synapse.Core.Results
     (Core.JSON.Value, Ada.Strings.Unbounded.Unbounded_String);

   --  What Load_Schema answers.
   subtype Load_Result is Load_Results.Result;

   --  Whether a schema file is the vault's own or ships with the package.
   type Schema_Source is (From_Vault, From_Package);

   --  Where Locate found a schema.
   type Location is record
      Found  : Boolean := False;
      Source : Schema_Source := From_Package;
      Path   : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  Where the schema Schema_Id is: the vault's
   --  `{Vault}/.synapse/schema/{Schema_Id}.synapse` first, then the
   --  package's `$SYNAPSE_CONTENT_ROOT/schema/{Schema_Id}.synapse`. Not
   --  found when neither file is there or Schema_Id is not
   --  Is_Safe_Schema_Id; Path is then the package path when there is a
   --  content root, and empty otherwise.
   function Locate (V : Variables; Vault, Schema_Id : String) return Location;

   --  The schema document of Schema_Id, read by Core.Schema_Language from
   --  the file Locate finds. A vault schema is used as written. A package
   --  schema gets the override at
   --  `{Vault}/.synapse/schema-overrides/{Schema_Id}.synapse` applied when
   --  there is one; the override absent leaves it exactly as shipped. A
   --  vault schema whose id is also a package schema's id is the error
   --  "{id} is a shipped schema; copy it under a kind name of your own" at
   --  its name, and the package schema is not used in its place. The schema
   --  file must hold a Schema and the override file an Override, each with
   --  the id its path gives. Anything wrong with either file is the error,
   --  as `file:line:column: message`; a missing or too large schema file is
   --  `FileNotFound` or `StreamTooLong`. With no content root, vault
   --  schemas still load and only a package schema is `ContentRootMissing`.
   function Load_Schema
     (V : Variables; Vault : String; Schema_Id : String) return Load_Result;

   --  `{Vault}/.synapse/schema-overrides/{Schema_Id}.synapse`: where the
   --  vault's override of the shipped schema Schema_Id is, if it has one.
   function Override_Path (Vault, Schema_Id : String) return String;

   --  Override, which Core.Schema_Language.Read accepted as an override,
   --  applied to the shipped schema of its id. No shipped schema of that id,
   --  or no content root, is the error "no shipped schema {id} for this
   --  override" at the override's name. A shipped file that cannot be read
   --  is an error at its line 1, column 1, and what is wrong in it an error
   --  as Read gives it; both carry the shipped file's path. What Apply finds
   --  wrong is its error, with no file: the caller adds the override's.
   function Apply_Override
     (V : Variables; Override : Synapse.Core.Language.Definition)
      return Synapse.Core.Schema_Language.Read_Results.Result
   with
     Pre =>
       Synapse.Core.Schema_Language.Kind_Of (Override) =
       Synapse.Core.Schema_Language.Override_Kind;

   --  Problems of schema files, in the order found.
   package Problem_Vectors is new Ada.Containers.Vectors
     (Positive, Synapse.Core.Language.Source_Errors.Source_Error,
      Synapse.Core.Language.Source_Errors."=");

   --  What is wrong with the schema files, each with its file, line and
   --  column: every `{kind}/v{n}.synapse` under
   --  `$SYNAPSE_CONTENT_ROOT/schema/`, under `{Vault}/.synapse/schema/` and
   --  under `{Vault}/.synapse/schema-overrides/`. A schema file must hold a
   --  Schema and an override file an Override, each with the id its path
   --  gives, as Load_Schema requires. A vault schema with a package
   --  schema's id is the reserved-id problem at its name. An override is
   --  applied to the shipped schema of its id, and "no shipped schema {id}
   --  for this override" is a problem at its name. Each schema, and each
   --  shipped schema with its override applied, must pass
   --  Note_Schema.Validate_Schema; a failure is a problem at line 1, column
   --  1. A missing folder is no problem, and with no content root the vault
   --  schemas are read and checked, the overrides are read and not applied,
   --  and no id counts as reserved.
   function Check_Files
     (V : Variables; Vault : String) return Problem_Vectors.Vector;

   --  One schema List_Schemas found.
   type Listed_Schema is record
      Id, Path : Ada.Strings.Unbounded.Unbounded_String;
      Source   : Schema_Source := From_Package;
      Reserved : Boolean := False;  --  a vault file with a shipped id
   end record;

   --  The schemas, in listing order.
   package Listed_Vectors is new Ada.Containers.Vectors
     (Positive, Listed_Schema);

   --  Every schema of the vault and of the package, sorted by id and, for
   --  one id, the vault file first. A reserved vault file is listed with
   --  Reserved set: Load_Schema refuses it. No content root lists only the
   --  vault's schemas, and an empty Vault only the package's.
   function List_Schemas
     (V : Variables; Vault : String) return Listed_Vectors.Vector;

   --  A file's text, or none.
   subtype Maybe_Text is Synapse.Core.Optional_Text.Option;

   --  The text of the configuration file Name (`synapse-tag-vocabulary.conf`),
   --  found through the configuration tiers. Nothing when there is none, and
   --  nothing, with a note on standard error, when it cannot be read.
   function Load_Vocabulary (V : Variables; Name : String) return Maybe_Text;

   --  Whether Id is `kind/version` shaped and cannot name a file elsewhere: at
   --  least two `/`-separated segments, each of letters, digits, `-` and `_`.
   function Is_Safe_Schema_Id (Id : String) return Boolean;

end Synapse.Adapters.Schema_Loader;
