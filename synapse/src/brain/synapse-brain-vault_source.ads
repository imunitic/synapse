with Ada.Strings.Unbounded;

with Synapse.Adapters.Store_Resolve;
with Synapse.Brain.Source;
with Synapse.Core.Projects;
with Synapse.Ports.Variables;

--  The vault as a Source. It is the one unit of the brain that knows what a
--  note's path, its frontmatter and its id look like.
--
--  An item is a note, and its locator is its path under the vault, as
--  `synapse vault-read` takes it. The vault's `Index.md`, files that are not
--  `.md`, and everything in a folder whose name starts with a dot are no
--  items.

package Synapse.Brain.Vault_Source is

   --  The interface that is implemented here.
   package Port renames Synapse.Brain.Source;

   --  A source whose items are the notes of a vault.
   type Vault_Source is limited new Port.Source with private;

   --  Opens the vault that Vars names. Ok is False when none is named or the
   --  vault's settings are invalid; nothing is printed. Every other operation
   --  needs a source that was opened. Vars outlives it.
   procedure Open
     (S    : in out Vault_Source;
      Vars : not null access Ports.Variables.Variables'Class;
      Ok   : out Boolean);

   --  Goes by the modification time of the files, in UTC, so that a note
   --  changed by another program counts too. Since may have any offset; one
   --  that is no time gives every item. A note that was only moved can keep
   --  its time: it is then in Present under its new locator and not in
   --  Changed.
   overriding
   function Changed_Since
     (S : in out Vault_Source; Since : String) return Port.Changes;

   --  The whole note at Locator, its frontmatter included, or nothing.
   overriding
   function Read
     (S : in out Vault_Source; Locator : String) return Port.Maybe_Text;

   --  From the section `## Summary` when the note has one, else from its lead:
   --  what stands between the `# ` heading and the next heading, or before the
   --  first heading when there is no `# `. It is the first paragraph there
   --  that begins with a whole sentence of that length, on one line. Quotes,
   --  lists, tables and code are passed over.
   overriding
   function Opening
     (S : in out Vault_Source; Locator : String; Most : Positive)
      return Port.Maybe_Text;

   --  The ranked search of the vault's store.
   overriding
   function Search
     (S : in out Vault_Source; Query : String; Limit : Positive)
      return Port.Item_Vectors.Vector;

   --  The topic is the note's `project`, else the prefix of its id when
   --  `synapse-projects.conf` has it, else General.
   overriding
   function Describe
     (S : in out Vault_Source; Locator : String) return Port.Maybe_Item;

   --  The id and the ticket numbers in the title are exact, the title is
   --  descriptive. A ticket number is two or more capital letters, a hyphen
   --  and digits, as in `TKT-73`, but not the name of a standard such as
   --  `UTF-8`.
   overriding
   function Names
     (S : in out Vault_Source; Locator : String)
      return Port.Name_Vectors.Vector;

private

   type Vault_Source is limited new Port.Source with record
      Vault    : Ada.Strings.Unbounded.Unbounded_String;
      Stack    : Adapters.Store_Resolve.Stack;
      Projects : Core.Projects.Project_List;
   end record;

end Synapse.Brain.Vault_Source;
