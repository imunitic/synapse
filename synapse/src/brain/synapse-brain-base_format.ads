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
--  The experiences and the words that only they hold are left out: one that
--  is deleted from its own file must not live on here.
--
--  Numbers are least significant byte first. A text is its length in 32 bits
--  and its bytes, a collection the number of its elements in 32 bits and the
--  elements.

package Synapse.Brain.Base_Format is

   Magic : constant String := "SYNBRAIN";

   --  To be raised when the format changes after a release had it. There is
   --  no conversion: the base is built again from the record and the vault,
   --  which hold everything that is in it.
   Version : constant := 1;

   Header_Size : constant := 24;

   --  A base that may be missing.
   package Base_Options is new Synapse.Core.Options (Base.Base);

   --  A base, or nothing.
   subtype Maybe_Base is Base_Options.Option;

   --  B as the bytes of its file.
   function To_Bytes (B : Base.Base) return String;

   --  The base in Bytes, or nothing when they are of another version, not
   --  whole or changed. It never raises.
   function From_Bytes (Bytes : String) return Maybe_Base;

end Synapse.Brain.Base_Format;
