with Ada.Strings.Unbounded;

package body Synapse.Pipeline.Fake_Process is

   use Ada.Strings.Unbounded;
   use type Session_Process.Verdict;
   use type Session_Process.Watcher_Access;

   overriding
   function Run
     (P       : in out Fake_Process;
      Request : Session_Process.Process_Request)
      return Session_Process.Process_Outcome
   is
      Taken : constant Natural := Natural (P.Requests.Length);
   begin
      P.Requests.Append (Request);
      if Request.Watch /= null and then Taken < Natural (P.Written.Length) then
         declare
            So_Far : Unbounded_String;
         begin
            for Piece of P.Written (Taken + 1) loop
               Append (So_Far, Piece);
               if Request.Watch.Look (Pid, To_String (Piece))
                 = Session_Process.Stop
               then
                  return
                    (Started => True,
                     Stopped => True,
                     Output  => So_Far,
                     others  => <>);
               end if;
            end loop;
         end;
      end if;
      if Taken < Natural (P.Outcomes.Length) then
         return P.Outcomes (Taken + 1);
      end if;
      return
        (Started => False,
         Problem => To_Unbounded_String ("the fake has nothing to run"),
         others  => <>);
   end Run;

   function Exited
     (Output : String; Code : Integer := 0; Errors : String := "")
      return Session_Process.Process_Outcome is
     (Started   => True,
      Exit_Code => Code,
      Output    => To_Unbounded_String (Output),
      Errors    => To_Unbounded_String (Errors),
      others    => <>);

end Synapse.Pipeline.Fake_Process;
