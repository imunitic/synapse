with Ada.Directories;
with Ada.Exceptions;
with Ada.Strings.Unbounded;

with GNAT.OS_Lib;

with Synapse.Adapters.File_Bytes;

package body Synapse.Pipeline.System_Process is

   use Ada.Strings.Unbounded;
   use type GNAT.OS_Lib.String_Access;

   package Bytes renames Synapse.Adapters.File_Bytes;

   --  The most a session may write to one stream.
   Largest_Output : constant := 64 * 1024 * 1024;

   --  How long a program is given to stop after it is asked to, before it
   --  is made to.
   Grace_Seconds : constant := 5;

   --  Runs in the directory in $1 (if any) with standard input from $2,
   --  standard output to $3 (appended to when $7 is `a`, else truncated) and
   --  standard error to $4, as a job of its own
   --  with its own process group. A watcher in a group of its own too asks
   --  the group to stop after $6 seconds, making $5 exist first, and makes it
   --  after a grace period. A shell that cannot give a job a group of its own
   --  stops the program itself. The shell says nothing. Every value reaches
   --  the script as an argument, never as shell text.
   Script : constant String :=
     "dir=$1; in=$2; out=$3; err=$4; mark=$5; limit=$6; mode=$7; shift 7; "
     & "if [ -n ""$dir"" ]; then cd ""$dir"" || exit 127; fi; "
     & "exec 2>/dev/null; set -m; "
     & "if [ ""$mode"" = a ]; then exec 3>>""$out""; "
     & "else exec 3>""$out""; fi; "
     & """$@"" <""$in"" >&3 3>&- 2>""$err"" & pid=$!; exec 3>&-; "
     & "( sleep ""$limit""; : >""$mark""; "
     & "kill -TERM -- ""-$pid"" 2>/dev/null || kill -TERM ""$pid"" "
     & "2>/dev/null; "
     & "sleep" & Natural'Image (Grace_Seconds)
     & "; kill -KILL -- ""-$pid"" 2>/dev/null || kill -KILL ""$pid"" "
     & "2>/dev/null ) & watcher=$!; "
     & "wait ""$pid""; rc=$?; "
     & "kill -TERM -- ""-$watcher"" 2>/dev/null || kill -TERM ""$watcher"" "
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
      end Clean;
   begin
      Remove (Marker);
      if not Found (Program) then
         Clean;
         return Not_Started ("'" & Program & "' was not found");
      end if;
      declare
         Extra  : constant Natural := Natural (Request.Environment.Length);
         Count  : constant Natural := Natural (Request.Arguments.Length);
         Argv   : GNAT.OS_Lib.Argument_List (1 .. 12 + Extra + Count);
         Status : Integer;
         Next   : Positive := 12;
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
         Argv (11) := new String'("env");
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

         Status := GNAT.OS_Lib.Spawn (Shell, Argv (1 .. Next - 1));
         for A of Argv (1 .. Next - 1) loop
            GNAT.OS_Lib.Free (A);
         end loop;

         declare
            Done : Session_Process.Process_Outcome;
         begin
            Done.Started := True;
            Done.Exit_Code := Status;
            Done.Timed_Out := Ada.Directories.Exists (Marker);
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
