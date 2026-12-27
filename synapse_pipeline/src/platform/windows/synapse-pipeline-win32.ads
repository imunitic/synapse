with Interfaces.C;
with System;
with System.Storage_Elements;

--  The parts of the Windows API the pipeline's Windows adapters call, in one
--  place. Every name is Windows's own, spelled the way Ada reads best; every
--  function is imported as it is declared in the Windows headers.

package Synapse.Pipeline.Win32 is

   --  The C types of the interface.
   package C renames Interfaces.C;

   --  A 32-bit unsigned integer.
   subtype DWORD is C.unsigned_long;

   --  A Windows truth value; zero is false.
   subtype BOOL is C.int;

   --  A handle to a Windows object.
   subtype HANDLE is System.Address;

   Invalid_Handle : constant HANDLE :=
     System.Storage_Elements.To_Address
       (System.Storage_Elements.Integer_Address'Last);

   --  The wide string the Windows API takes for Text, ended by a nul.
   function Wide (Text : String) return C.wchar_array;

   --  The text of a wide string that ends at its first nul.
   function Narrow (Text : C.wchar_array) return String;

   ---------------------------------------------------------------------------
   --  Constants
   ---------------------------------------------------------------------------

   Generic_Read          : constant DWORD := 16#8000_0000#;
   Generic_Write         : constant DWORD := 16#4000_0000#;
   Open_Existing         : constant DWORD := 3;
   Create_Always         : constant DWORD := 2;
   Open_Always           : constant DWORD := 4;
   File_Flag_Overlapped  : constant DWORD := 16#4000_0000#;
   File_Attribute_Normal : constant DWORD := 16#80#;
   File_Share_Read       : constant DWORD := 1;
   File_Share_Write      : constant DWORD := 2;

   Pipe_Access_Duplex    : constant DWORD := 3;
   Pipe_Wait             : constant DWORD := 0;
   Pipe_Reject_Remote    : constant DWORD := 8;

   Wait_Object_0         : constant DWORD := 0;
   Wait_Timeout          : constant DWORD := 16#102#;
   Infinite              : constant DWORD := 16#FFFF_FFFF#;

   Create_Suspended          : constant DWORD := 16#4#;
   Create_Unicode_Environment : constant DWORD := 16#400#;
   Create_No_Window          : constant DWORD := 16#800_0000#;
   Startf_Use_Std_Handles    : constant DWORD := 16#100#;

   Job_Object_Extended_Limit_Information : constant C.int := 9;
   Job_Object_Limit_Kill_On_Job_Close    : constant DWORD := 16#2000#;

   Error_Sharing_Violation : constant DWORD := 32;
   Error_Broken_Pipe     : constant DWORD := 109;
   Error_Pipe_Busy       : constant DWORD := 231;
   Error_Pipe_Connected  : constant DWORD := 535;
   Error_Io_Pending      : constant DWORD := 997;
   Error_Operation_Aborted : constant DWORD := 995;

   ---------------------------------------------------------------------------
   --  Types
   ---------------------------------------------------------------------------

   --  The state of an asynchronous operation on a file or pipe.
   type OVERLAPPED is record
      Internal      : C.size_t := 0;
      Internal_High : C.size_t := 0;
      Offset        : DWORD := 0;
      Offset_High   : DWORD := 0;
      Event         : HANDLE := System.Null_Address;
   end record
   with Convention => C;

   --  Who may use a new object and whether children inherit its handle.
   type SECURITY_ATTRIBUTES is record
      Length              : DWORD := 0;
      Security_Descriptor : System.Address := System.Null_Address;
      Inherit_Handle      : BOOL := 0;
   end record
   with Convention => C;

   --  How a new process is started.
   type STARTUPINFOW is record
      Size            : DWORD := 0;
      Reserved        : System.Address := System.Null_Address;
      Desktop         : System.Address := System.Null_Address;
      Title           : System.Address := System.Null_Address;
      X               : DWORD := 0;
      Y               : DWORD := 0;
      X_Size          : DWORD := 0;
      Y_Size          : DWORD := 0;
      X_Count_Chars   : DWORD := 0;
      Y_Count_Chars   : DWORD := 0;
      Fill_Attribute  : DWORD := 0;
      Flags           : DWORD := 0;
      Show_Window     : C.unsigned_short := 0;
      Reserved_2_Size : C.unsigned_short := 0;
      Reserved_2      : System.Address := System.Null_Address;
      Std_Input       : HANDLE := System.Null_Address;
      Std_Output      : HANDLE := System.Null_Address;
      Std_Error       : HANDLE := System.Null_Address;
   end record
   with Convention => C;

   --  The handles and ids of a new process.
   type PROCESS_INFORMATION is record
      Process    : HANDLE := System.Null_Address;
      Thread     : HANDLE := System.Null_Address;
      Process_Id : DWORD := 0;
      Thread_Id  : DWORD := 0;
   end record
   with Convention => C;

   --  The six counters of IO_COUNTERS.
   type Counter_Array is array (1 .. 6) of C.unsigned_long_long
   with Convention => C;

   --  JOBOBJECT_EXTENDED_LIMIT_INFORMATION, of which only the flags matter.
   type JOBOBJECT_EXTENDED_LIMIT_INFORMATION is record
      Per_Process_User_Time : C.long_long := 0;
      Per_Job_User_Time     : C.long_long := 0;
      Limit_Flags           : DWORD := 0;
      Minimum_Working_Set   : C.size_t := 0;
      Maximum_Working_Set   : C.size_t := 0;
      Active_Process_Limit  : DWORD := 0;
      Affinity              : C.size_t := 0;
      Priority_Class        : DWORD := 0;
      Scheduling_Class      : DWORD := 0;
      Io_Counters           : Counter_Array := [others => 0];
      Process_Memory_Limit  : C.size_t := 0;
      Job_Memory_Limit      : C.size_t := 0;
      Peak_Process_Memory   : C.size_t := 0;
      Peak_Job_Memory       : C.size_t := 0;
   end record
   with Convention => C;

   --  A time in 100-nanosecond steps since 1601, in two halves.
   type FILETIME is record
      Low  : DWORD := 0;
      High : DWORD := 0;
   end record
   with Convention => C;

   --  One file of a directory search.
   type WIN32_FIND_DATAW is record
      Attributes     : DWORD := 0;
      Created        : FILETIME;
      Accessed       : FILETIME;
      Written        : FILETIME;
      Size_High      : DWORD := 0;
      Size_Low       : DWORD := 0;
      Reserved_0     : DWORD := 0;
      Reserved_1     : DWORD := 0;
      File_Name      : C.wchar_array (0 .. 259) := [others => C.wide_nul];
      Alternate_Name : C.wchar_array (0 .. 13) := [others => C.wide_nul];
   end record
   with Convention => C;

   --  PROCESSENTRY32W: one process of a snapshot.
   type PROCESSENTRY32W is record
      Size              : DWORD := 0;
      Usage             : DWORD := 0;
      Process_Id        : DWORD := 0;
      Default_Heap      : C.size_t := 0;
      Module_Id         : DWORD := 0;
      Threads           : DWORD := 0;
      Parent_Process_Id : DWORD := 0;
      Base_Priority     : C.long := 0;
      Flags             : DWORD := 0;
      Exe_File          : C.wchar_array (0 .. 259) := [others => C.wide_nul];
   end record
   with Convention => C;

   ---------------------------------------------------------------------------
   --  Functions
   ---------------------------------------------------------------------------

   --  The error of the last failed call of this thread.
   function Get_Last_Error return DWORD
   with Import, Convention => Stdcall, External_Name => "GetLastError";

   --  Closes a handle.
   function Close_Handle (Item : HANDLE) return BOOL
   with Import, Convention => Stdcall, External_Name => "CloseHandle";

   --  Makes an event object.
   function Create_Event
     (Attributes   : System.Address;
      Manual_Reset : BOOL;
      Initial      : BOOL;
      Name         : System.Address) return HANDLE
   with Import, Convention => Stdcall, External_Name => "CreateEventW";

   --  Puts an event in the unsignalled state.
   function Reset_Event (Item : HANDLE) return BOOL
   with Import, Convention => Stdcall, External_Name => "ResetEvent";

   --  Waits until Item is signalled or the time is over.
   function Wait_For_Single_Object
     (Item : HANDLE; Milliseconds : DWORD) return DWORD
   with Import, Convention => Stdcall, External_Name => "WaitForSingleObject";

   --  Makes one end of a named pipe.
   function Create_Named_Pipe
     (Name          : C.wchar_array;
      Open_Mode     : DWORD;
      Pipe_Mode     : DWORD;
      Max_Instances : DWORD;
      Out_Size      : DWORD;
      In_Size       : DWORD;
      Default_Wait  : DWORD;
      Security      : System.Address) return HANDLE
   with Import, Convention => Stdcall, External_Name => "CreateNamedPipeW";

   --  Waits for a client of a named pipe.
   function Connect_Named_Pipe
     (Pipe : HANDLE; Overlapped : System.Address) return BOOL
   with Import, Convention => Stdcall, External_Name => "ConnectNamedPipe";

   --  Drops the client of a named pipe.
   function Disconnect_Named_Pipe (Pipe : HANDLE) return BOOL
   with Import, Convention => Stdcall, External_Name => "DisconnectNamedPipe";

   --  Waits until a named pipe can be opened.
   function Wait_Named_Pipe
     (Name : C.wchar_array; Milliseconds : DWORD) return BOOL
   with Import, Convention => Stdcall, External_Name => "WaitNamedPipeW";

   --  Opens or makes a file or pipe.
   function Create_File
     (Name        : C.wchar_array;
      Access_Mode : DWORD;
      Share_Mode  : DWORD;
      Security    : System.Address;
      Creation    : DWORD;
      Flags       : DWORD;
      Template    : HANDLE) return HANDLE
   with Import, Convention => Stdcall, External_Name => "CreateFileW";

   --  Reads from a file or pipe.
   function Read_File
     (File       : HANDLE;
      Buffer     : System.Address;
      Size       : DWORD;
      Done       : System.Address;
      Overlapped : System.Address) return BOOL
   with Import, Convention => Stdcall, External_Name => "ReadFile";

   --  Writes to a file or pipe.
   function Write_File
     (File       : HANDLE;
      Buffer     : System.Address;
      Size       : DWORD;
      Done       : System.Address;
      Overlapped : System.Address) return BOOL
   with Import, Convention => Stdcall, External_Name => "WriteFile";

   --  The result of an asynchronous operation.
   function Get_Overlapped_Result
     (File       : HANDLE;
      Overlapped : System.Address;
      Transferred : System.Address;
      Wait       : BOOL) return BOOL
   with Import, Convention => Stdcall, External_Name => "GetOverlappedResult";

   --  Cancels the pending operations on a file.
   function Cancel_Io_Ex
     (File : HANDLE; Overlapped : System.Address) return BOOL
   with Import, Convention => Stdcall, External_Name => "CancelIoEx";

   --  The environment block of this process.
   function Get_Environment_Strings return System.Address
   with Import, Convention => Stdcall,
        External_Name => "GetEnvironmentStringsW";

   --  Frees a block Get_Environment_Strings returned.
   function Free_Environment_Strings (Block : System.Address) return BOOL
   with Import, Convention => Stdcall,
        External_Name => "FreeEnvironmentStringsW";

   --  Starts a process.
   function Create_Process
     (Application  : System.Address;
      Command_Line : System.Address;
      Process_Attributes : System.Address;
      Thread_Attributes  : System.Address;
      Inherit_Handles    : BOOL;
      Flags              : DWORD;
      Environment        : System.Address;
      Directory          : System.Address;
      Startup            : System.Address;
      Information        : System.Address) return BOOL
   with Import, Convention => Stdcall, External_Name => "CreateProcessW";

   --  Makes a job object, which holds processes together.
   function Create_Job_Object
     (Attributes : System.Address; Name : System.Address) return HANDLE
   with Import, Convention => Stdcall, External_Name => "CreateJobObjectW";

   --  Sets the limits of a job object.
   function Set_Information_Job_Object
     (Job    : HANDLE;
      Class  : C.int;
      Info   : System.Address;
      Length : DWORD) return BOOL
   with Import, Convention => Stdcall,
        External_Name => "SetInformationJobObject";

   --  Puts a process into a job object.
   function Assign_Process_To_Job_Object
     (Job : HANDLE; Process : HANDLE) return BOOL
   with Import, Convention => Stdcall,
        External_Name => "AssignProcessToJobObject";

   --  Ends every process of a job object.
   function Terminate_Job_Object
     (Job : HANDLE; Exit_Code : C.unsigned) return BOOL
   with Import, Convention => Stdcall, External_Name => "TerminateJobObject";

   --  Ends a process.
   function Terminate_Process
     (Process : HANDLE; Exit_Code : C.unsigned) return BOOL
   with Import, Convention => Stdcall, External_Name => "TerminateProcess";

   --  Lets a suspended thread run.
   function Resume_Thread (Thread : HANDLE) return DWORD
   with Import, Convention => Stdcall, External_Name => "ResumeThread";

   --  The exit code of a process.
   function Get_Exit_Code_Process
     (Process : HANDLE; Code : System.Address) return BOOL
   with Import, Convention => Stdcall, External_Name => "GetExitCodeProcess";

   --  The process id of this program.
   function Get_Current_Process_Id return DWORD
   with Import, Convention => Stdcall,
        External_Name => "GetCurrentProcessId";

   Synchronize          : constant DWORD := 16#0010_0000#;

   --  A console output mode: ANSI escape codes are read, not printed.
   Enable_Virtual_Terminal_Processing : constant DWORD := 16#0004#;
   Error_Access_Denied  : constant DWORD := 5;

   --  Opens a process by its id.
   function Open_Process
     (Access_Mask : DWORD; Inherit : BOOL; Process_Id : DWORD) return HANDLE
   with Import, Convention => Stdcall, External_Name => "OpenProcess";

   Process_Query_Limited_Information : constant DWORD := 16#1000#;

   --  What a snapshot holds: every process.
   Th32cs_Snap_Process : constant DWORD := 16#2#;

   --  Takes a snapshot of the system.
   function Create_Toolhelp32_Snapshot
     (Flags : DWORD; Process_Id : DWORD) return HANDLE
   with Import, Convention => Stdcall,
        External_Name => "CreateToolhelp32Snapshot";

   --  The first process of a snapshot.
   function Process32_First
     (Snapshot : HANDLE; Item : System.Address) return BOOL
   with Import, Convention => Stdcall, External_Name => "Process32FirstW";

   --  The next process of a snapshot.
   function Process32_Next
     (Snapshot : HANDLE; Item : System.Address) return BOOL
   with Import, Convention => Stdcall, External_Name => "Process32NextW";

   --  Each address is that of a FILETIME; Kernel and User are lengths.
   function Get_Process_Times
     (Process : HANDLE;
      Created : System.Address;
      Ended   : System.Address;
      Kernel  : System.Address;
      User    : System.Address) return BOOL
   with Import, Convention => Stdcall, External_Name => "GetProcessTimes";

   --  The current time.
   procedure Get_System_Time_As_File_Time (Item : System.Address)
   with Import, Convention => Stdcall,
        External_Name => "GetSystemTimeAsFileTime";

   Std_Input_Handle  : constant DWORD := 16#FFFF_FFF6#;
   Std_Output_Handle : constant DWORD := 16#FFFF_FFF5#;
   Std_Error_Handle  : constant DWORD := 16#FFFF_FFF4#;

   --  The handle of standard input, output or error.
   function Get_Std_Handle (Which : DWORD) return HANDLE
   with Import, Convention => Stdcall, External_Name => "GetStdHandle";

   --  The mode of a console.
   function Get_Console_Mode
     (Console : HANDLE; Mode : System.Address) return BOOL
   with Import, Convention => Stdcall, External_Name => "GetConsoleMode";

   --  Sets the mode of a console.
   function Set_Console_Mode (Console : HANDLE; Mode : DWORD) return BOOL
   with Import, Convention => Stdcall, External_Name => "SetConsoleMode";

   --  Drops the input not yet read from a console.
   function Flush_Console_Input_Buffer (Console : HANDLE) return BOOL
   with Import, Convention => Stdcall,
        External_Name => "FlushConsoleInputBuffer";

   --  Starts a directory search.
   function Find_First_File
     (Pattern : C.wchar_array; Data : System.Address) return HANDLE
   with Import, Convention => Stdcall, External_Name => "FindFirstFileW";

   --  The next file of a directory search.
   function Find_Next_File
     (Search : HANDLE; Data : System.Address) return BOOL
   with Import, Convention => Stdcall, External_Name => "FindNextFileW";

   --  Ends a directory search.
   function Find_Close (Search : HANDLE) return BOOL
   with Import, Convention => Stdcall, External_Name => "FindClose";

end Synapse.Pipeline.Win32;
