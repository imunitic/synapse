with Ada.Finalization;
with Ada.Strings.Unbounded;

with Synapse.Core.Results;
with Synapse.Adapters.Dir_Lock;
with Synapse.Adapters.Disk_Deleter;
with Synapse.Adapters.Disk_Link_Graph;
with Synapse.Adapters.Disk_Renamer;
with Synapse.Adapters.Disk_Store;
with Synapse.Adapters.Git_Capabilities;
with Synapse.Adapters.Git_Store;
with Synapse.Adapters.Only_Note;
with Synapse.Adapters.Schema_Validation_Store;
with Synapse.Adapters.System_Clock;
with Synapse.Adapters.System_Process;
with Synapse.Core.Text_Lists;
with Synapse.Ports.Deleter;
with Synapse.Ports.Link_Graph;
with Synapse.Ports.Renamer;
with Synapse.Ports.Search_Filtered;
with Synapse.Ports.Store;
with Synapse.Ports.Variables;

--  The one place that decides which store a caller gets. The setting
--  SYNAPSE_VAULT_INTEGRATIONS lists, outer to inner, the integrations that
--  wrap the store; today that is `git` alone. Under them is always the
--  schema validation store, which is a correctness boundary and not a
--  choice, and under that the disk store, which is never named. Outermost,
--  when the environment variable SYNAPSE_VAULT_ONLY_NOTE names a note, is the
--  restriction to that note (see Only_Note): the store, the renamer and the
--  deleter then refuse to change any other.

package Synapse.Adapters.Store_Resolve is

   --  The port the built stack presents.
   package Port renames Synapse.Ports.Store;

   --  Eight is more than will ever exist.
   Max_Integrations : constant := 8;

   --  The integration names, or the message saying why the value is refused.
   package Parse_Results is new Synapse.Core.Results
     (Core.Text_Lists.Vector, Ada.Strings.Unbounded.Unbounded_String);

   --  What Parse_Integrations answers.
   subtype Parse_Result is Parse_Results.Result;

   --  The names in a SYNAPSE_VAULT_INTEGRATIONS value, in order. Empty is no
   --  integrations. Refused, with the message to show: `disk` named at all,
   --  an unknown name, a name twice, and more than Max_Integrations.
   function Parse_Integrations (Value : String) return Parse_Result;

   --  Whether Name is among the configured integrations: for a caller that
   --  only needs to know and has no use for the stores. A malformed setting
   --  answers no; reporting it is Resolve's job.
   function Has_Integration
     (Vars : Ports.Variables.Variables'Class; Name : String) return Boolean;

   --  A built store stack. It owns every layer and frees them when it goes
   --  out of scope.
   type Stack is limited private;

   --  Builds the stack for Vault, every node name prefixed by Namespace (empty
   --  addresses a note by its whole path under the vault). Vars outlives the
   --  stack. The disk store gets the stopwords of the configuration, and
   --  `git` the push threshold of the configuration; Spawner, when given, is
   --  how the git store starts a background push. An invalid setting leaves
   --  Valid False and builds nothing, printing `Prog: message` to standard
   --  error unless Prog is empty.
   procedure Resolve
     (S : in out Stack; Vars : not null access Ports.Variables.Variables'Class;
      Vault   :        String; Namespace : String; Prog : String;
      Spawner :    access Git_Store.Pusher_Spawner'Class; Valid : out Boolean);

   --  To be called before a note is read that will be changed: nobody else
   --  changes the vault until the stack goes out of scope, so what is written
   --  is what was read and the change to it. Under `git` it takes the sync
   --  lock and waits for it a few seconds. Busy is True when somebody else
   --  kept it; nothing may be written then. Without `git` it does nothing.
   procedure Hold (S : in out Stack; Vault : String; Busy : out Boolean);

   --  The outermost layer. The stack must be valid.
   function Store (S : in out Stack) return not null access Port.Store'Class;

   --  What to say of a rename or delete that raised Port.Write_Refused.
   function Refusal (S : Stack) return String;

   --  The vault's link graph. Nothing wraps it.
   function Link_Graph
     (S : in out Stack)
      return not null access Ports.Link_Graph.Link_Graph'Class;

   --  Moving a note and fixing the links to it; under `git` it commits.
   function Renamer
     (S : in out Stack) return not null access Ports.Renamer.Renamer'Class;

   --  Removing a note and unlinking the links to it; under `git` it commits.
   function Deleter
     (S : in out Stack) return not null access Ports.Deleter.Deleter'Class;

   --  Ranked search scoped by a path filter. It is the disk store's, whatever
   --  wraps it: no layer changes it.
   function Search_Filtered
     (S      : in out Stack; Query : String;
      Filter :        Ports.Search_Filtered.Path_Filter)
      return Port.Hit_Vectors.Vector;

private

   type Disk_Access is access Disk_Store.Disk_Store;
   type Validation_Access is access Schema_Validation_Store.Validation_Store;
   type Git_Access is access Git_Store.Git_Store;
   type Runner_Access is access System_Process.System_Runner;
   type Clock_Access is access System_Clock.System_Clock;
   type Graph_Access is access Disk_Link_Graph.Disk_Link_Graph;
   type Disk_Renamer_Access is access Disk_Renamer.Disk_Renamer;
   type Disk_Deleter_Access is access Disk_Deleter.Disk_Deleter;
   type Git_Renamer_Access is access Git_Capabilities.Git_Renamer;
   type Git_Deleter_Access is access Git_Capabilities.Git_Deleter;
   type Lock_Access is access Dir_Lock.Lock;

   type Only_Store_Access is access Only_Note.Only_Store;
   type Only_Renamer_Access is access Only_Note.Only_Renamer;
   type Only_Deleter_Access is access Only_Note.Only_Deleter;

   type Stack is limited new Ada.Finalization.Limited_Controlled with record
      Disk        : Disk_Access;
      Validation  : Validation_Access;
      Git         : Git_Access;
      Runner      : Runner_Access;
      Clock       : Clock_Access;
      Graph       : Graph_Access;
      Mover       : Disk_Renamer_Access;
      Remover     : Disk_Deleter_Access;
      Git_Mover   : Git_Renamer_Access;
      Git_Remover : Git_Deleter_Access;

      --  Only with `git`.
      Lock : Lock_Access;

      --  Only with a restriction to one note, which Only names.
      Only         : Ada.Strings.Unbounded.Unbounded_String;
      Only_Store   : Only_Store_Access;
      Only_Mover   : Only_Renamer_Access;
      Only_Remover : Only_Deleter_Access;
   end record;

   overriding procedure Finalize (S : in out Stack);

end Synapse.Adapters.Store_Resolve;
