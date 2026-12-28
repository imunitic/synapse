--  The Library_Loader for the host operating system. The body is chosen by
--  the platform source directory: `dlopen` on POSIX systems, `LoadLibrary` on
--  Windows.

with System;

with Synapse.Ports.Library_Loader;

package Synapse.Adapters.Dynamic_Libraries is

   --  The port this loader implements.
   package Port renames Synapse.Ports.Library_Loader;

   --  The loader of the host operating system.
   type System_Loader is new Port.Loader with null record;

   --  Loads the shared library at Path.
   overriding
   procedure Open
     (L      : in out System_Loader;
      Path   : String;
      Lib    : out Port.Library;
      Status : out Port.Open_Status);

   --  The address of Name in Lib, or the null address.
   overriding
   function Symbol
     (L : System_Loader; Lib : Port.Library; Name : String)
      return System.Address;

   --  The host's file extension for shared libraries.
   overriding
   function Extension (L : System_Loader) return String;

end Synapse.Adapters.Dynamic_Libraries;
