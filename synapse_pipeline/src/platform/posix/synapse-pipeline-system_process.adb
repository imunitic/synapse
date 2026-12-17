with Ada.Directories;
with Ada.Exceptions;
with Ada.Strings.Unbounded;

with GNAT.OS_Lib;

with Synapse.Adapters.File_Bytes;
with Synapse.Pipeline.Output_Readers;

package body Synapse.Pipeline.System_Process is

   use Ada.Strings.Unbounded;
   use type GNAT.OS_Lib.String_Access;
   use type Session_Process.Verdict;
   use type Session_Process.Watcher_Access;

   package Bytes renames Synapse.Adapters.File_Bytes;

   --  The most a session may write to one stream.
   Largest_Output : constant := 64 * 1024 * 1024;

   --  How long a program is given to stop after it is asked to, before it
   --  is made to.
   Grace_Seconds : constant := 5;

   --  How long there is between two looks of a watcher.
   Look_Interval : constant Duration := 1.0;

   --  What the script writes to its mark when a watcher had the program
   --  stopped.
   Stop_Mark : constant String := "stop";

   --  Runs in the directory in $1 (if any) with standard input from $2,
   --  standard output to $3 (appended to when $7 is `a`, else truncated) and
   --  standard error to $4, as a job of its own
   --  with its own process group. The program's process id goes to $8, if
   --  any. A guard in a group of its own too asks the group to stop after $6
   --  seconds, or when the file $9, if any, is there, and makes it after a
   --  grace period. It writes which of the two it was to $5 first. With $9 it
   --  looks once a second. A shell that cannot give a job a group of its own
   --  stops the program itself. The shell says nothing. Every value reaches
   --  the script as an argument, never as shell text.
   Script : constant String :=
     "dir=$1; in=$2; out=$3; err=$4; mark=$5; limit=$6; mode=$7; "
     & "pidfile=$8; stop=$9; shift 9; "
     & "if [ -n ""$dir"" ]; then cd ""$dir"" || exit 127; fi; "
     & "exec 2>/dev/null; set -m; "
     & "if [ ""$mode"" = a ]; then exec 3>>""$out""; "
     & "else exec 3>""$out""; fi; "
     & """$@"" <""$in"" >&3 3>&- 2>""$err"" & pid=$!; exec 3>&-; "
     & "if [ -n ""$pidfile"" ]; then echo ""$pid"" >""$pidfile""; fi; "
     & "( why=limit; if [ -n ""$stop"" ]; then n=0; "
     & "while [ ""$n"" -lt ""$limit"" ]; do "
     & "if [ -e ""$stop"" ]; then why=" & Stop_Mark & "; break; fi; "
     & "sleep 1; n=$((n + 1)); done; "
     & "else sleep ""$limit""; fi; echo ""$why"" >""$mark""; "
     & "kill -TERM -- ""-$pid"" 2>/dev/null || kill -TERM ""$pid"" "
     & "2>/dev/null; "
     & "sleep" & Natural'Image (Grace_Seconds)
     & "; kill -KILL -- ""-$pid"" 2>/dev/null || kill -KILL ""$pid"" "
     & "2>/dev/null ) & guard=$!; "
     & "wait ""$pid""; rc=$?; "
     & "kill -TERM -- ""-$guard"" 2>/dev/null || kill -TERM ""$guard"" "
     & "2>/dev/null; exit $rc";

   --  The shell that runs the script. Job control, which gives the program
   --  a process group to be stopped as a whole, works in bash without a
   --  terminal but not in every `sh`: where /bin/sh is dash, only bash will
   --  do.
   function Shell return String is
      Found_Bash : GNAT.OS_Lib.String_Access :=
        GNAT.OS_Lib.Locate_Exec_On_Path ("bash");
   begin
      if Found_Bash = null then
         return "/bin/sh";
      end if;
      return Path : constant String := Found_Bash.all do
         GNAT.OS_Lib.Free (Found_Bash);
      end return;
   end Shell;

   function Image (Item : Positive) return String is
      Text : constant String := Positive'Image (Item);
   begin
      return Text (Text'First + 1 .. Text'Last);
   end Image;

   procedure Remove (Path : String) is
   begin
      if Ada.Directories.Exists (Path) then
         Ada.Directories.Delete_File (Path);
      end if;
   exception
      when others =>
         null;
   end Remove;

   function Found (Program : String) return Boolean is
      Resolved : GNAT.OS_Lib.String_Access;
   begin
      for C of Program loop
         if C = '/' then
            return GNAT.OS_Lib.Is_Executable_File (Program);
         end if;
      end loop;
      Resolved := GNAT.OS_Lib.Locate_Exec_On_Path (Program);
      if Resolved = null then
         return False;
      end if;
      GNAT.OS_Lib.Free (Resolved);
      return True;
   end Found;

   function Not_Started (Why : String) return Session_Process.Process_Outcome
   is (Started => False, Problem => To_Unbounded_String (Why), others => <>);

   --  How many bytes the file at Path holds, 0 when there is none.
   function Size_Of (Path : String) return Natural is
     (if Ada.Directories.Exists (Path)
      then Natural (Ada.Directories.Size (Path)) else 0);

   --  Text without its first Skipped bytes.
   function After (Text : String; Skipped : Natural) return String is
     (if Skipped >= Text'Length then ""
      else Text (Text'First + Skipped .. Text'Last));

   --  The process id the script wrote to the file at Path, 0 while it has
   --  not written all of it.
   function Pid_In (Path : String) return Natural is
   begin
      declare
         Text : constant String := Bytes.Read (Path, 100);
      begin
         if Text'Length < 2 or else Text (Text'Last) /= Character'Val (10)
         then
            return 0;
         end if;
         return Natural'Value (Text (Text'First .. Text'Last - 1));
      end;
   exception
      when others =>
         return 0;
   end Pid_In;

   --  Runs the shell with Arguments to its end, while Watcher looks at the
   --  program from another task: its process id is in Pid_Path, its output
   --  behind Reader. Creates Stop_Path when the watcher says Stop.
   procedure Spawn_Watched
     (Arguments : GNAT.OS_Lib.Argument_List;
      Watcher   : in out Session_Process.Watcher'Class;
      Reader    : in out Output_Readers.Output_Reader;
      Pid_Path  : String;
      Stop_Path : String;
      Status    : out Integer)
   is
      Said : Session_Process.Verdict := Session_Process.Go_On;

      --  Before the process id is known the output file may still hold what an
      --  earlier program wrote, so it is not read.
      procedure Look_Once (At_End : Boolean) is
         Pid : constant Natural := Pid_In (Pid_Path);
      begin
         if Pid > 0 then
            Reader.Show (Watcher, Pid, Said, Only_New => At_End);
         elsif not At_End then
            Said := Watcher.Look (0, "");
         end if;
      exception
         when others =>
            Said := Session_Process.Go_On;
      end Look_Once;
   begin
      declare
         protected Ended is
            procedure Set;
            entry Wait;
         private
            Over : Boolean := False;
         end Ended;

         protected body Ended is
            procedure Set is
            begin
               Over := True;
            end Set;

            entry Wait when Over is
            begin
               null;
            end Wait;
         end Ended;

         task Looker;

         task body Looker is
         begin
            loop
               select
                  Ended.Wait;
                  exit;
               or
                  delay Look_Interval;
               end select;
               Look_Once (At_End => False);
               if Said = Session_Process.Stop then
                  Bytes.Write (Stop_Path, "");
                  exit;
               end if;
            end loop;
         exception
            when others =>
               null;
         end Looker;
      begin
         Status := GNAT.OS_Lib.Spawn (Shell, Arguments);
         Ended.Set;
      exception
         when others =>
            Ended.Set;
            raise;
      end;
      if Said = Session_Process.Go_On then
         Look_Once (At_End => True);
      end if;
   end Spawn_Watched;

   overriding
   function Run
     (P       : in out System_Process;
      Request : Session_Process.Process_Request)
      return Session_Process.Process_Outcome
   is
      pragma Unreferenced (P);
      Program : constant String := To_String (Request.Program);
      Input   : constant String :=
        Bytes.Temp_File (To_String (Request.Standard_Input));
      Kept    : constant Boolean := Length (Request.Output_Path) > 0;
      Output  : constant String :=
        (if Kept then To_String (Request.Output_Path) else Bytes.Temp_File);
      Errors  : constant String := Bytes.Temp_File;
      Marker  : constant String := Bytes.Temp_File;
      Watched : constant Boolean := Request.Watch /= null;
      Pid     : constant String := (if Watched then Bytes.Temp_File else "");
      Stop    : constant String := (if Watched then Bytes.Temp_File else "");
      Append  : constant Boolean := Kept and then Request.Append_Output;
      --  What the file held before this program, left out of the outcome.
      Before  : constant Natural := (if Append then Size_Of (Output) else 0);

      procedure Clean is
      begin
         Remove (Input);
         if not Kept then
            Remove (Output);
         end if;
         Remove (Errors);
         Remove (Marker);
         if Watched then
            Remove (Pid);
            Remove (Stop);
         end if;
      end Clean;
   begin
      Remove (Marker);
      if Watched then
         Remove (Stop);
      end if;
      if not Found (Program) then
         Clean;
         return Not_Started ("'" & Program & "' was not found");
      end if;
      declare
         Extra  : constant Natural := Natural (Request.Environment.Length);
         Count  : constant Natural := Natural (Request.Arguments.Length);
         Argv   : GNAT.OS_Lib.Argument_List (1 .. 14 + Extra + Count);
         Status : Integer;
         Next   : Positive := 14;
      begin
         Argv (1) := new String'("-c");
         Argv (2) := new String'(Script);
         Argv (3) := new String'("sh");
         Argv (4) := new String'(To_String (Request.Directory));
         Argv (5) := new String'(Input);
         Argv (6) := new String'(Output);
         Argv (7) := new String'(Errors);
         Argv (8) := new String'(Marker);
         Argv (9) := new String'(Image (Request.Timeout_Seconds));
         Argv (10) := new String'(if Append then "a" else "w");
         Argv (11) := new String'(Pid);
         Argv (12) := new String'(Stop);
         Argv (13) := new String'("env");
         for Entry_Text of Request.Environment loop
            Argv (Next) := new String'(To_String (Entry_Text));
            Next := Next + 1;
         end loop;
         Argv (Next) := new String'(Program);
         Next := Next + 1;
         for Arg of Request.Arguments loop
            Argv (Next) := new String'(To_String (Arg));
            Next := Next + 1;
         end loop;

         if Watched then
            declare
               Reader : Output_Readers.Output_Reader :=
                 Output_Readers.Reading (Output, Before);
            begin
               Spawn_Watched
                 (Argv (1 .. Next - 1), Request.Watch.all, Reader, Pid, Stop,
                  Status);
            end;
         else
            Status := GNAT.OS_Lib.Spawn (Shell, Argv (1 .. Next - 1));
         end if;
         for A of Argv (1 .. Next - 1) loop
            GNAT.OS_Lib.Free (A);
         end loop;

         declare
            Done : Session_Process.Process_Outcome;
         begin
            Done.Started := True;
            Done.Exit_Code := Status;
            if Ada.Directories.Exists (Marker) then
               Done.Stopped :=
                 Bytes.Read (Marker, 100) = Stop_Mark & Character'Val (10);
               Done.Timed_Out := not Done.Stopped;
            end if;
            Done.Output :=
              To_Unbounded_String
                (After (Bytes.Read (Output, Before + Largest_Output), Before));
            Done.Errors :=
              To_Unbounded_String (Bytes.Read (Errors, Largest_Output));
            Clean;
            return Done;
         end;
      end;
   exception
      when Bytes.Too_Large =>
         --  A transcript past the limit cannot be read back: do not keep
         --  it, unless it holds earlier output this run appended to.
         if not Append then
            Remove (Output);
         end if;
         Clean;
         return Not_Started (Program & " wrote too much output");
      when E : others =>
         Clean;
         return Not_Started (Ada.Exceptions.Exception_Message (E));
   end Run;

end Synapse.Pipeline.System_Process;
