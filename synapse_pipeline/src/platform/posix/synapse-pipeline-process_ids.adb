with Interfaces.C;

with GNAT.OS_Lib;

package body Synapse.Pipeline.Process_Ids is

   use type Interfaces.C.int;

   --  The errno of a signal to a process this program may not signal.
   EPERM : constant := 1;

   function Getpid return Interfaces.C.int
   with Import, Convention => C, External_Name => "getpid";

   function Kill
     (Pid, Signal : Interfaces.C.int) return Interfaces.C.int
   with Import, Convention => C, External_Name => "kill";

   function Current return Positive
   is (Positive (Getpid));

   --  Signal 0 checks the process without signalling it.
   function Is_Alive (Pid : Positive) return Boolean
   is (Kill (Interfaces.C.int (Pid), 0) = 0
       or else GNAT.OS_Lib.Errno = EPERM);

end Synapse.Pipeline.Process_Ids;
