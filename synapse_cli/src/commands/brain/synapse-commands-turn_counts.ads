--  How many turns a session had, in small files in the state directory of a
--  home. The stop hook counts, and `synapse brain remember --stand` begins
--  one of the counts again.

package Synapse.Commands.Turn_Counts is

   --  All turns of a session, those since the last check-in, and those
   --  since the stand of its topic was last written.
   type Counter is (Total, Since, Stand);

   --  The folder of the counts.
   function State_Dir (Home : String) return String is
     (Home & "/.claude/state");

   --  `<Home>/.claude/state/synapse-stop-nudge-<counter>-<Sid>`.
   function Path (Home, Sid : String; Which : Counter) return String is
     (State_Dir (Home) & "/synapse-stop-nudge-" &
      (case Which is
         when Total => "total",
         when Since => "since",
         when Stand => "stand") &
      "-" & Sid);

   --  0 when there is none or it cannot be read, which is said on standard
   --  error.
   function Read (Env : Environment; Path : String) return Natural;

   --  Through a temporary file and a rename: a process killed mid-write
   --  leaves the old count and not a truncated one.
   procedure Write (Env : Environment; Path : String; Value : Natural);

   --  Begins the count of Stand for the session Sid again. Nothing when it
   --  has not begun, or without a home.
   procedure Restart_Stand (Env : Environment; Sid : String);

end Synapse.Commands.Turn_Counts;
