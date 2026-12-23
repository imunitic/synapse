with Synapse.Brain.Base;
with Synapse.Core.Options;

--  The base as the bytes of its file.
--
--    0    `SYNBRAIN`
--    8    the version, 32 bits
--    12   CRC-32 of everything after the header, 32 bits
--    16   how many bytes come after the header, 64 bits
--    24   the members of the base in their order, the table of words last,
--         sorted by the hash of the word
--
--  Numbers are least significant byte first. A text is its length in 32 bits
--  and its bytes, a collection the number of its elements in 32 bits and the
--  elements.

package Synapse.Brain.Base_Format is

   Magic : constant String := "SYNBRAIN";

   --  To be raised with every change of the format. There is no conversion:
   --  the base is built again.
   Version : constant := 1;

   Header_Size : constant := 24;

   package Base_Options is new Synapse.Core.Options (Base.Base);

   subtype Maybe_Base is Base_Options.Option;

   function To_Bytes (B : Base.Base) return String;

   --  The base in Bytes, or nothing when they are of another version, not
   --  whole or changed. It never raises.
   function From_Bytes (Bytes : String) return Maybe_Base;

end Synapse.Brain.Base_Format;
