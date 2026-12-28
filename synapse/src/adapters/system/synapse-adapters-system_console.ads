with Synapse.Ports.Console;

--  The process's own standard streams, written and read as raw bytes.

package Synapse.Adapters.System_Console is

   --  A console over the standard streams of the process.
   type System_Console is
   limited new Synapse.Ports.Console.Console with null record;

   --  Writes Text to standard output.
   overriding procedure Write_Out (C : in out System_Console; Text : String);

   --  Writes Text to standard error.
   overriding procedure Write_Err (C : in out System_Console; Text : String);

   --  All of standard input, to its end.
   overriding function Read_Stdin (C : in out System_Console) return String;

end Synapse.Adapters.System_Console;
