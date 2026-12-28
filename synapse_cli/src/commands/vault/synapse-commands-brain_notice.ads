--  How a command that writes the vault tells the brain, so that what a
--  session stores itself is known without a search for changed notes.
package Synapse.Commands.Brain_Notice is

   --  Adds to the record that the note Path was written or deleted, or that
   --  it is now Renamed_To. Call it after the write succeeded. When the brain
   --  is off nothing is recorded. It never prints and never raises: a write
   --  to the vault does not fail because of the brain.
   procedure Note_Changed
     (Env : Environment; Path : String; Renamed_To : String := "");

end Synapse.Commands.Brain_Notice;
