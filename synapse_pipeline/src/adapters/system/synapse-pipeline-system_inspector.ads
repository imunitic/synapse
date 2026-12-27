with Ada.Strings.Unbounded;

with GNAT.Sockets;

with System;

with Synapse.Core.Text_Lists;

with Synapse.Pipeline.Inspector_Transport;
with Synapse.Pipeline.Socket_Paths;

--  The inspector's transport on the machine the program runs on. On a POSIX
--  system it is a Unix domain socket in the directory of its execution, which
--  only the user can enter: `<work directory>/pipelines/<id>/execution.sock`.
--  When that path is too long for a Unix socket, it is in a short folder
--  only the user can use, `/tmp/synapse-pipeline-<uid>`, instead (see
--  Synapse.Pipeline.Socket_Paths). Where there is nothing to listen with,
--  listening reports that and the run goes on without.

package Synapse.Pipeline.System_Inspector is

   --  The transport over a Unix socket or a Windows named pipe.
   type System_Transport is limited new Inspector_Transport.Transport
   with private;

   --  The path of the socket of the run Id; its folder is made when missing.
   overriding
   function Endpoint_For
     (T : System_Transport; Work_Directory, Id : String) return String;

   --  Binds the socket or makes the pipe at Endpoint.
   overriding
   procedure Listen
     (T         : in out System_Transport;
      Endpoint  : String;
      Listening : out Boolean;
      Reason    : out Ada.Strings.Unbounded.Unbounded_String);

   --  Accepts clients and answers each with H until Stop says to.
   overriding
   procedure Serve
     (T    : in out System_Transport;
      H    : in out Inspector_Transport.Request_Handler'Class;
      Stop : not null access function return Boolean);

   --  Stops listening and removes the endpoint.
   overriding
   procedure Close (T : in out System_Transport);

   --  The ids of the executions that have an endpoint under Work_Directory.
   overriding
   function Ids
     (T : System_Transport; Work_Directory : String)
      return Synapse.Core.Text_Lists.Vector;

   --  Connects to Endpoint, sends Request and reads the answer.
   overriding
   procedure Ask
     (T         : System_Transport;
      Endpoint  : String;
      Request   : String;
      Answered  : out Boolean;
      Answer    : out Ada.Strings.Unbounded.Unbounded_String);

   --  The longest endpoint a Unix socket can be given, with room to spare
   --  under the operating systems' own limits (104 bytes on macOS, 108 on
   --  Linux). Endpoint_For keeps within it; Listen refuses a longer one.
   Max_Endpoint_Length : constant := Socket_Paths.Max_Length;

private

   type System_Transport is limited new Inspector_Transport.Transport with
   record
      Endpoint  : Ada.Strings.Unbounded.Unbounded_String;
      Listening : Boolean := False;
      Server    : GNAT.Sockets.Socket_Type := GNAT.Sockets.No_Socket;

      --  Where Windows listens: the handle of the named pipe, or null.
      Pipe      : System.Address := System.Null_Address;
   end record;

end Synapse.Pipeline.System_Inspector;
