private with Ada.Finalization;

--  A text that grows by appending, held in one block: for a table of a
--  gigabyte built row by row, where an Unbounded_String would be copied out
--  whole before it could be read.

package Synapse.Core.Text_Buffers is

   --  The growing text and its block.
   type Buffer is limited private;

   --  Adds Text at the end. The block grows by half when it is full, so a
   --  buffer of N bytes holds at most about 1,5 N.
   procedure Append (B : in out Buffer; Text : String);

   --  The number of bytes held.
   function Length (B : Buffer) return Natural;

   --  Calls Process with the bytes held, in place and not copied.
   procedure Read
     (B : Buffer; Process : not null access procedure (Text : String));

   --  Empties the buffer and gives its block back.
   procedure Clear (B : in out Buffer);

private

   type Text_Access is access String;

   type Buffer is new Ada.Finalization.Limited_Controlled with record
      Data : Text_Access;
      Last : Natural := 0;
   end record;

   overriding procedure Finalize (B : in out Buffer);

end Synapse.Core.Text_Buffers;
