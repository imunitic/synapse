with Ada.Strings.Unbounded;

--  Descriptors for the tests of reading a terminal: a pipe and a
--  pseudo-terminal. The body is chosen per platform; where Available is
--  False the others are not to be called. Descriptors are closed with
--  GNAT.OS_Lib.Close.

package Synapse.Test_Terminals is

   function Available return Boolean;

   procedure Open_Pipe (Reader, Writer : out Integer);

   --  A pseudo-terminal: what is written to Master is what a person types on
   --  the terminal, which is open as Slave and named Path.
   procedure Open_Terminal
     (Master, Slave : out Integer;
      Path          : out Ada.Strings.Unbounded.Unbounded_String);

end Synapse.Test_Terminals;
