with Synapse.Core.Optional_Text;

--  One line of an input that is read a byte at a time, so that nothing past
--  the line's end is taken from it.

generic
   --  Waits for the next byte of the input; Got is False at its end.
   with procedure Next_Byte (Byte : out Character; Got : out Boolean);

--  The line without its line end, which is a line feed with or without a
--  carriage return before it. Bytes the input ends after are a line; nothing
--  when the input ends with none.
function Synapse.Pipeline.Input_Lines
  return Synapse.Core.Optional_Text.Option;
