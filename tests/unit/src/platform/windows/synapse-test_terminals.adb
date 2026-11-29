package body Synapse.Test_Terminals is

   function Available return Boolean is (False);

   procedure Open_Pipe (Reader, Writer : out Integer) is
   begin
      raise Program_Error with "no pipe for the tests on Windows";
   end Open_Pipe;

   procedure Open_Terminal
     (Master, Slave : out Integer;
      Path          : out Ada.Strings.Unbounded.Unbounded_String) is
   begin
      raise Program_Error with "no pseudo-terminal on Windows";
   end Open_Terminal;

end Synapse.Test_Terminals;
