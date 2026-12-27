private with System.Storage_Elements;

--  An exclusive lock on a file that says whether the program that took it is
--  still there. The operating system lets go of it when that program ends,
--  however it ends, and a program it started does not inherit it.

package Synapse.Pipeline.File_Locks is

   --  A lock that was taken, or none.
   type Lock is private;

   No_Lock : constant Lock;

   --  In_Use when someone else has the lock, or looks at it at this moment.
   type Take_Result is (Locked, In_Use, Failed);

   --  Takes the lock on the file at Path, which is made when there is none,
   --  without waiting for it. Item is No_Lock unless it was taken.
   procedure Take (Path : String; Item : out Lock; Result : out Take_Result);

   --  Lets go of the lock Item; No_Lock is left as it is.
   procedure Let_Go (Item : in out Lock);

   --  Whether a lock is taken.
   type Lock_State is (Locked, Free, Unknown);

   --  Whether someone has the lock on the file at Path, this program
   --  included. Unknown when there is no such file or it cannot be asked.
   function State_Of (Path : String) return Lock_State;

private

   --  Handle is the file descriptor or the Windows handle of the open file.
   type Lock is record
      Taken  : Boolean := False;
      Handle : System.Storage_Elements.Integer_Address := 0;
   end record;

   No_Lock : constant Lock := (others => <>);

end Synapse.Pipeline.File_Locks;
