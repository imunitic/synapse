with Ada.Strings.Unbounded;

with Synapse.Adapters.Dir_Lock;
with Synapse.Ports.Deleter;
with Synapse.Ports.Process_Runner;
with Synapse.Ports.Renamer;

--  The capabilities that change the vault, under version control. Each does
--  what the capability it wraps does, then commits: at once when the caller
--  holds the sync lock, which is Lock, else under it, or not at all when
--  another holder has it: the change is already on disk and the next commit or
--  the pusher sweeps it up. Neither checks whether a
--  push is due: a rename or delete between two writes is pushed once either
--  side's commit count crosses the threshold.

package Synapse.Adapters.Git_Capabilities is

   --  A renamer that commits what the renamer it wraps changed.
   type Git_Renamer is limited new Ports.Renamer.Renamer with private;

   --  A renamer over Inner for the vault at Vault, running git with Runner.
   function Create
     (Inner  : not null access Ports.Renamer.Renamer'Class;
      Runner : not null access Ports.Process_Runner.Runner'Class;
      Vault  : String;
      Lock   : access constant Dir_Lock.Lock := null) return Git_Renamer;

   --  Renames through Inner, then commits.
   overriding
   procedure Rename (R : in out Git_Renamer; Old_Path, New_Path : String);

   --  A deleter that commits what the deleter it wraps changed.
   type Git_Deleter is limited new Ports.Deleter.Deleter with private;

   --  A deleter over Inner for the vault at Vault, running git with Runner.
   function Create
     (Inner  : not null access Ports.Deleter.Deleter'Class;
      Runner : not null access Ports.Process_Runner.Runner'Class;
      Vault  : String;
      Lock   : access constant Dir_Lock.Lock := null) return Git_Deleter;

   --  Deletes through Inner, then commits.
   overriding
   procedure Delete (D : in out Git_Deleter; Path : String);

private

   type Git_Renamer is limited new Ports.Renamer.Renamer with record
      Inner  : not null access Ports.Renamer.Renamer'Class;
      Runner : not null access Ports.Process_Runner.Runner'Class;
      Vault  : Ada.Strings.Unbounded.Unbounded_String;
      Lock   : access constant Dir_Lock.Lock;
   end record;

   type Git_Deleter is limited new Ports.Deleter.Deleter with record
      Inner  : not null access Ports.Deleter.Deleter'Class;
      Runner : not null access Ports.Process_Runner.Runner'Class;
      Vault  : Ada.Strings.Unbounded.Unbounded_String;
      Lock   : access constant Dir_Lock.Lock;
   end record;

end Synapse.Adapters.Git_Capabilities;
