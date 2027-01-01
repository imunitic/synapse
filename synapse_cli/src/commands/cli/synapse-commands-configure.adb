with Ada.Directories;
with Ada.Exceptions;
with Ada.Strings.Unbounded;
with Ada.Text_IO;

with GNAT.OS_Lib;

with Synapse.Adapters.Conf_Files;
with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.Installations;
with Synapse.Commands.Cli_Args;
with Synapse.Commands.Path_Programs;
with Synapse.Core.Harnesses;
with Synapse.Harness.Registry;
with Synapse.Ports.Installer;

package body Synapse.Commands.Configure is

   package Harnesses renames Synapse.Core.Harnesses;

   use Ada.Strings.Unbounded;

   package Conf_Files renames Synapse.Adapters.Conf_Files;
   package File_Bytes renames Synapse.Adapters.File_Bytes;
   package Installations renames Synapse.Adapters.Installations;
   package Installer renames Synapse.Ports.Installer;

   LF : constant Character := Character'Val (10);

   Usage_Text : constant String :=
     "usage: synapse configure <claude|codex|opencode>" & LF;

   Help_Text : constant String :=
     Usage_Text & LF
     & "Installs Synapse for a harness: its skills, and its hooks, which run the"
     & LF
     & "synapse-hook beside this program. A hooks file that holds more than "
     & "Synapse's" & LF
     & "own is merged into, and a copy is kept beside it as .bak. A synapse.conf "
     & "is" & LF
     & "made from its template when there is none." & LF & LF
     & "For claude and opencode, the files that the .synapse-managed.json of the"
     & LF
     & "harness's command folder names are removed, with that file." & LF & LF
     & "Environment:" & LF
     & "  SYNAPSE_CONTENT_ROOT  the folder that holds skills/, harness/ and" & LF
     & "                        synapse.conf.template; the folder above this "
     & "program's" & LF
     & "                        own when not set" & LF;

   Prog : constant String := "synapse-configure: ";

   --  Raised with the sentence that says what went wrong.
   Failed : exception renames Installer.Failed;

   Hook_Name : constant String := Installations.Hook_Name;

   On_Windows : constant Boolean := GNAT.OS_Lib.Directory_Separator = '\';

   Exe : constant String := (if On_Windows then ".exe" else "");

   subtype Source is Installer.Install_Source;

   function Root_Of (S : Source) return String is (To_String (S.Root));

   --  A `synapse.conf` from its template when none of its places has one.
   procedure Bootstrap_Conf (Env : Environment; From : Source) is
      Where    : constant String :=
        Conf_Files.Resolve_Write_Path (Env.Vars.all, Conf_Files.Primary_Name);
      Template : constant String :=
        Root_Of (From) & "/synapse.conf.template";
   begin
      if Installations.Is_File (Where) then
         return;
      end if;
      if not Installations.Is_File (Template) then
         raise Failed with Template & " is missing";
      end if;
      Installations.Write_Text
        (Where, Installations.Read_Text (Template));
      Say
        (Env,
         "wrote " & Where & " -- edit SYNAPSE_VAULT_DIR in it before your "
         & "next session" & LF);
   end Bootstrap_Conf;

   --  Where what is installed comes from and goes to; raises Failed with the
   --  sentence that says why when it cannot be found.
   function Locate (Env : Environment) return Source is
      Home    : constant Synapse.Ports.Variables.Maybe_Value :=
        Env.Vars.Get ("HOME");
      Content : constant Synapse.Ports.Variables.Maybe_Value :=
        Env.Vars.Get ("SYNAPSE_CONTENT_ROOT");
      Own     : constant String := Path_Programs.Own_Directory (Env);
      Result  : Source;
   begin
      if not Home.Found or else Length (Home.Value) = 0 then
         raise Failed with "there is no home directory to install into";
      end if;
      Result.Home := Home.Value;

      if Content.Found and then Length (Content.Value) > 0 then
         Result.Root := Content.Value;
      elsif Own /= "" then
         Result.Root := To_Unbounded_String (Own & "/..");
      end if;
      if Length (Result.Root) = 0
        or else not Installations.Is_Directory (Root_Of (Result) & "/skills")
      then
         raise Failed with
           "SYNAPSE_CONTENT_ROOT must name the folder that holds skills/";
      end if;

      if Own = ""
        or else not Installations.Is_File (Own & "/" & Hook_Name & Exe)
      then
         raise Failed with
           Hook_Name & Exe & " was not found beside this program"
           & (if Own = "" then "" else " (" & Own & ")");
      end if;
      --  `/` between the parts on Windows: the command runs through whichever
      --  shell the harness uses, and a shell that reads `\` as an escape
      --  would lose every one of them, while every Windows API accepts `/`.
      declare
         Hook : String := Own & "/" & Hook_Name & Exe;
      begin
         for C of Hook loop
            if C = '\' then
               C := '/';
            end if;
         end loop;
         Result.Hook := To_Unbounded_String (Hook);
      end;
      return Result;
   end Locate;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
   begin
      if Natural (Args.Length) = 1
        and then Cli_Args.Is_Help (To_String (Args.First_Element))
      then
         Say (Env, Help_Text);
         return 0;
      end if;
      if Natural (Args.Length) /= 1
        or else not Harnesses.Find_By_Program
                      (To_String (Args.First_Element)).Found
      then
         return Usage_Error (Env, Usage_Text);
      end if;
      declare
         Harness : constant Harnesses.Harness_Kind :=
           Harnesses.Find_By_Program (To_String (Args.First_Element)).Value;
         From    : constant Source := Locate (Env);
      begin
         Bootstrap_Conf (Env, From);
         Synapse.Harness.Registry.Installer_For (Harness).Install
           (From, Env.Console.all);
         return 0;
      end;
   exception
      when Failure : Failed =>
         Complain (Env, Prog & Ada.Exceptions.Exception_Message (Failure) & LF);
         return 1;
      when Conf_Files.No_Home =>
         Complain
           (Env, Prog & "there is no home directory to install into" & LF);
         return 1;
      when Problem : File_Bytes.Too_Large | Ada.Directories.Name_Error
         | Ada.Directories.Use_Error | Ada.Directories.Status_Error
         | Ada.Text_IO.Data_Error | Ada.Text_IO.Use_Error
         | Ada.Text_IO.Name_Error =>
         Complain
           (Env, Prog & "a file could not be read or written: "
            & Ada.Exceptions.Exception_Message (Problem) & LF);
         return 1;
   end Run;

end Synapse.Commands.Configure;
