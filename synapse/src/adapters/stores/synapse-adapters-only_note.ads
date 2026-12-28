with Ada.Strings.Unbounded;

with Synapse.Core.Text_Lists;
with Synapse.Ports.Deleter;
with Synapse.Ports.Renamer;
with Synapse.Ports.Store;

--  The restriction of a vault to one note that may be changed: a store, a
--  renamer and a deleter that refuse to change any other and pass the rest to
--  what they wrap. Reading, listing and searching are the inner store's own.
--  Paths are compared exactly, so another spelling of the same file is
--  refused.

package Synapse.Adapters.Only_Note is

   --  The port the restricted store implements and wraps.
   package Port renames Synapse.Ports.Store;

   --  The environment variable that names the one note.
   Variable : constant String := "SYNAPSE_VAULT_ONLY_NOTE";

   --  The status of a write refused because it is of another note.
   Forbidden : constant := 403;

   --  What a refusal says, naming the one note Only that may be written.
   function Refusal (Only : String) return String is
     ("only " & Only & " may be written (" & Variable & ")");

   --  A store that lets only one note be written.
   type Only_Store is limited new Port.Store with private;

   --  A store over Inner that lets only Only be written.
   function Create
     (Inner : not null access Port.Store'Class; Only : String)
      return Only_Store;

   --  The inner store's content of Node.
   overriding
   function Read
     (S : in out Only_Store; Node : String) return Port.Maybe_Text;

   --  A write of another note is not accepted: status Forbidden, the refusal
   --  as the body, and nothing reaches the inner store.
   overriding
   function Write
     (S : in out Only_Store; Node, Content : String) return Port.Write_Result;

   --  The inner store's nodes.
   overriding
   function List (S : in out Only_Store) return Core.Text_Lists.Vector;

   --  The inner store's hits for Query.
   overriding
   function Search
     (S : in out Only_Store; Query : String) return Port.Hit_Vectors.Vector;

   --  A renamer that moves only one note.
   type Only_Renamer is limited new Ports.Renamer.Renamer with private;

   --  Vault is the vault directory the inner renamer works in.
   function Create
     (Inner       : not null access Ports.Renamer.Renamer'Class;
      Vault, Only : String) return Only_Renamer;

   --  Raises Port.Write_Refused unless Old_Path is the one note and New_Path
   --  holds no other one. The links to it are rewritten wherever they are.
   overriding
   procedure Rename (R : in out Only_Renamer; Old_Path, New_Path : String);

   --  A deleter that removes only one note.
   type Only_Deleter is limited new Ports.Deleter.Deleter with private;

   --  A deleter over Inner that removes only Only.
   function Create
     (Inner : not null access Ports.Deleter.Deleter'Class; Only : String)
      return Only_Deleter;

   --  Raises Port.Write_Refused unless Path is the one note. The links to it
   --  are unlinked wherever they are.
   overriding
   procedure Delete (D : in out Only_Deleter; Path : String);

private

   type Only_Store is limited new Port.Store with record
      Inner : not null access Port.Store'Class;
      Only  : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   type Only_Renamer is limited new Ports.Renamer.Renamer with record
      Inner : not null access Ports.Renamer.Renamer'Class;
      Vault : Ada.Strings.Unbounded.Unbounded_String;
      Only  : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   type Only_Deleter is limited new Ports.Deleter.Deleter with record
      Inner : not null access Ports.Deleter.Deleter'Class;
      Only  : Ada.Strings.Unbounded.Unbounded_String;
   end record;

end Synapse.Adapters.Only_Note;
