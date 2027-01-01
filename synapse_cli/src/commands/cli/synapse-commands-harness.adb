with Ada.Characters.Handling;
with Ada.Directories;
with Ada.Exceptions;
with Ada.IO_Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with GNAT.OS_Lib;

with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.Installations;
with Synapse.Commands.Cli_Args;
with Synapse.Commands.Path_Programs;
with Synapse.Core.Harnesses;
with Synapse.Core.JSON;
with Synapse.Harness.Registry;
with Synapse.Ports.Installer;
with Synapse.Ports.Variables;

package body Synapse.Commands.Harness is

   use Ada.Strings.Unbounded;

   package Installations renames Synapse.Adapters.Installations;
   package Port renames Synapse.Ports.Installer;

   package Harnesses renames Synapse.Core.Harnesses;
   package JSON renames Synapse.Core.JSON;

   LF : constant Character := Character'Val (10);

   Prog : constant String := "synapse-harness";

   Usage_Text : constant String :=
     "usage: synapse harness list [--json]" & LF
     & "       synapse harness session <name> --dir <folder> [--json]" & LF;

   Help_Text : constant String :=
     Usage_Text & LF
     & "list shows each harness, where its program is and whether Synapse"
     & LF
     & "is installed in it." & LF & LF
     & "session makes, in <folder>, what one session of a harness needs to"
     & LF
     & "have Synapse without installing it, and prints how to start it." & LF
     & "<name> is claude, codex or opencode. A harness that has Synapse" & LF
     & "installed is started as it is. The folders made inside <folder> are"
     & LF
     & "emptied and made again on each run; nothing of the harness's own" & LF
     & "configuration is written, and a <folder> that would put them in one"
     & LF
     & "is refused." & LF & LF
     & "Environment:" & LF
     & "  SYNAPSE_CONTENT_ROOT  the folder that holds skills/ and" & LF
     & "                        harness/; the folder above this program's"
     & LF
     & "                        own when not set" & LF;

   --  What is found of one harness.
   type State is record
      Path      : Unbounded_String;
      Installed : Boolean := False;
      Hook      : Unbounded_String;
   end record;

   function State_Of
     (Env : Environment; Home : String; Kind : Harnesses.Harness_Kind)
      return State
   is
      Installer  : constant Synapse.Ports.Installer.Installer'Class :=
        Synapse.Harness.Registry.Installer_For (Kind);
      Result     : State;
      Unreadable : Unbounded_String;
      Again      : Unbounded_String;
   begin
      Result.Path :=
        To_Unbounded_String
          (Path_Programs.Locate (Env, Harnesses.Program_Of (Kind)));
      Installer.Inspect (Home, Result.Installed, Unreadable);
      Installer.Find_Hook_Program (Home, Result.Hook, Again);
      if Length (Unreadable) = 0 then
         Unreadable := Again;
      end if;
      if Length (Unreadable) > 0 then
         Complain
           (Env,
            Prog & ": could not read " & To_String (Unreadable) & LF);
      end if;
      return Result;
   end State_Of;

   function Text_Or_Null (Text : Unbounded_String) return JSON.Value is
     (if Length (Text) = 0 then JSON.Null_Value
      else JSON.Make_String (To_String (Text)));

   function Json_Of
     (Kind : Harnesses.Harness_Kind; Found : State) return JSON.Value
   is
      function Key (Name : String) return Unbounded_String renames
        To_Unbounded_String;
   begin
      return
        JSON.Make_Object
          ([(Key ("name"), JSON.Make_String (Harnesses.Name_Of (Kind))),
            (Key ("label"), JSON.Make_String (Harnesses.Label_Of (Kind))),
            (Key ("program"),
             JSON.Make_String (Harnesses.Program_Of (Kind))),
            (Key ("path"), Text_Or_Null (Found.Path)),
            (Key ("installed"), JSON.Make_Boolean (Found.Installed)),
            (Key ("hook"), Text_Or_Null (Found.Hook))]);
   end Json_Of;

   function Text_Of
     (Kind : Harnesses.Harness_Kind; Found : State) return String is
   begin
      return
        Harnesses.Label_Of (Kind) & " (" & Harnesses.Program_Of (Kind) & ")"
        & LF & "  program: "
        & (if Length (Found.Path) = 0 then "not on PATH"
           else To_String (Found.Path))
        & LF & "  Synapse: "
        & (if not Found.Installed then "not installed"
           elsif Length (Found.Hook) = 0
           then "installed, but no hook program is named"
           else "installed, hooks run " & To_String (Found.Hook))
        & LF;
   end Text_Of;

   function Run_List (Env : Environment; As_Json : Boolean) return Exit_Code
   is
      Home  : constant Synapse.Ports.Variables.Maybe_Value :=
        Env.Vars.Get ("HOME");
      Items : JSON.Value_Array
        (1 .. Harnesses.Harness_Kind'Pos (Harnesses.Harness_Kind'Last) + 1);
      Text  : Unbounded_String;
   begin
      if not Home.Found then
         Complain
           (Env, Prog & ": there is no home directory to look in" & LF);
         return 1;
      end if;
      for Kind in Harnesses.Harness_Kind loop
         declare
            Found : constant State :=
              State_Of (Env, To_String (Home.Value), Kind);
         begin
            Items (Harnesses.Harness_Kind'Pos (Kind) + 1) :=
              Json_Of (Kind, Found);
            Append (Text, Text_Of (Kind, Found));
         end;
      end loop;
      if As_Json then
         Say
           (Env,
            JSON.To_String
              (JSON.Make_Object
                 ([(To_Unbounded_String ("format"),
                    JSON.Make_String ("synapse-harnesses/v1")),
                   (To_Unbounded_String ("harnesses"),
                    JSON.Make_Array (Items))])) & LF);
      else
         Say (Env, To_String (Text));
      end if;
      return 0;
   end Run_List;

   function Is_Content_Root (Path : String) return Boolean is
     (Path /= ""
      and then Installations.Is_Directory (Path & "/skills")
      and then Installations.Is_Directory (Path & "/harness"));

   --  The folder of what is shipped, as a full path, or "".
   function Content_Root (Env : Environment) return String is
      Named : constant Synapse.Ports.Variables.Maybe_Value :=
        Env.Vars.Get ("SYNAPSE_CONTENT_ROOT");
      Own   : constant String := Path_Programs.Own_Directory (Env);
   begin
      if Named.Found and then Is_Content_Root (To_String (Named.Value)) then
         return Ada.Directories.Full_Name (To_String (Named.Value));
      elsif Own /= "" and then Is_Content_Root (Own & "/..") then
         return Ada.Directories.Full_Name (Own & "/..");
      end if;
      return "";
   end Content_Root;

   --  The hook program, on PATH or beside this one, as a full path with `/`
   --  between its parts, or "".
   function Hook_Program (Env : Environment) return String is
      On_Path : constant String :=
        Path_Programs.Locate (Env, Installations.Hook_Name);
      Own     : constant String := Path_Programs.Own_Directory (Env);
      Beside  : constant String :=
        Own & "/" & Installations.Hook_Name
        & GNAT.OS_Lib.Get_Executable_Suffix.all;
      Found   : constant String :=
        (if On_Path /= "" then On_Path
         elsif Own /= "" and then Installations.Is_File (Beside) then Beside
         else "");
   begin
      if Found = "" then
         return "";
      end if;
      return Result : String := Ada.Directories.Full_Name (Found) do
         --  The command runs through a shell that may read `\` as an escape.
         for C of Result loop
            if C = '\' then
               C := '/';
            end if;
         end loop;
      end return;
   end Hook_Program;

   --  Whether Folder is, or is in, the configuration folder of a harness,
   --  with symbolic links followed. Case is ignored, as the file system may.
   function In_A_Configuration
     (Env : Environment; Home, Folder : String) return Boolean
   is
      XDG : constant Synapse.Ports.Variables.Maybe_Value :=
        Env.Vars.Get ("XDG_CONFIG_HOME");

      function Whole (Path : String) return String is
        (Ada.Characters.Handling.To_Lower
           (GNAT.OS_Lib.Normalize_Pathname (Path))
         & GNAT.OS_Lib.Directory_Separator);

      Target : constant String := Whole (Folder);

      function Holds (Own : String) return Boolean is
         Start : constant String := Whole (Own);
      begin
         return Ada.Strings.Fixed.Head (Target, Start'Length) = Start;
      end Holds;
   begin
      for Kind in Harnesses.Harness_Kind loop
         if Holds
              (Ada.Directories.Containing_Directory
                 (Home & "/" & Harnesses.Skills_Folder_Of (Kind)))
           or else
             (XDG.Found and then Length (XDG.Value) > 0
              and then Holds
                (To_String (XDG.Value) & "/" & Harnesses.Program_Of (Kind)))
         then
            return True;
         end if;
      end loop;
      return False;
   end In_A_Configuration;

   procedure Print_Session
     (Env     : Environment;
      Kind    : Harnesses.Harness_Kind;
      Made    : Port.Session_Setup;
      Loaded  : Boolean;
      As_Json : Boolean)
   is
      function Key (Name : String) return Unbounded_String renames
        To_Unbounded_String;

      Program : constant String := Harnesses.Program_Of (Kind);
      Note    : constant String := To_String (Made.Note);
      Args    : JSON.Value_Array (1 .. Natural (Made.Args.Length));
      Vars    : JSON.Member_Array (1 .. Natural (Made.Env.Length));
      Line    : Unbounded_String;
   begin
      for I in Args'Range loop
         Args (I) := JSON.Make_String (To_String (Made.Args (I)));
      end loop;
      for I in Vars'Range loop
         Vars (I) :=
           (Key  => Made.Env (I).Name,
            Item => JSON.Make_String (To_String (Made.Env (I).Value)));
      end loop;
      if As_Json then
         Say
           (Env,
            JSON.To_String
              (JSON.Make_Object
                 ([(Key ("format"),
                    JSON.Make_String ("synapse-harness-session/v1")),
                   (Key ("command"), JSON.Make_String (Program)),
                   (Key ("args"), JSON.Make_Array (Args)),
                   (Key ("env"), JSON.Make_Object (Vars)),
                   (Key ("loaded"), JSON.Make_Boolean (Loaded)),
                   (Key ("note"), JSON.Make_String (Note))])) & LF);
         return;
      end if;
      for Item of Made.Env loop
         Append
           (Line,
            To_String (Item.Name) & "="
            & Installations.Shell_Word (To_String (Item.Value)) & " ");
      end loop;
      Append (Line, Program);
      for Arg of Made.Args loop
         Append (Line, " " & Installations.Shell_Word (To_String (Arg)));
      end loop;
      Say (Env, To_String (Line) & LF);
      if Note /= "" then
         Say (Env, Note & LF);
      end if;
   end Print_Session;

   function Run_Session
     (Env     : Environment;
      Kind    : Harnesses.Harness_Kind;
      Folder  : String;
      As_Json : Boolean) return Exit_Code
   is
      Installer  : constant Port.Installer'Class :=
        Synapse.Harness.Registry.Installer_For (Kind);
      Home       : constant Synapse.Ports.Variables.Maybe_Value :=
        Env.Vars.Get ("HOME");
      Made       : Port.Session_Setup;
      Installed  : Boolean;
      Unreadable : Unbounded_String;
   begin
      if not Home.Found or else Length (Home.Value) = 0 then
         Complain
           (Env, Prog & ": there is no home directory to look in" & LF);
         return 1;
      end if;
      Installer.Inspect (To_String (Home.Value), Installed, Unreadable);
      if Length (Unreadable) > 0 then
         Complain
           (Env,
            Prog & ": could not read " & To_String (Unreadable) & LF);
      end if;
      if Installed then
         Print_Session (Env, Kind, Made, Loaded => False, As_Json => As_Json);
         return 0;
      end if;
      declare
         Root : constant String := Content_Root (Env);
         Hook : constant String := Hook_Program (Env);
         Own  : Unbounded_String;
      begin
         if Root = "" then
            Made.Note :=
              To_Unbounded_String
                ("The Synapse content was not found, so this is "
                 & Harnesses.Label_Of (Kind) & " as it is.");
            Print_Session
              (Env, Kind, Made, Loaded => False, As_Json => As_Json);
            return 0;
         end if;
         if In_A_Configuration
              (Env, To_String (Home.Value),
               Folder & "/" & Harnesses.Program_Of (Kind))
         then
            Complain
              (Env,
               Prog & ": " & Folder & "/" & Harnesses.Program_Of (Kind)
               & " is in the configuration of a harness; name another folder"
               & LF);
            return 1;
         end if;
         Ada.Directories.Create_Path
           (Folder & "/" & Harnesses.Program_Of (Kind));
         Installer.Set_Up_Session
           (From =>
              (Home   => Home.Value,
               Root   => To_Unbounded_String (Root),
               Hook   => To_Unbounded_String (Hook),
               Folder =>
                 To_Unbounded_String
                   (Ada.Directories.Compose
                      (Ada.Directories.Full_Name (Folder),
                       Harnesses.Program_Of (Kind)))),
            Made => Made);
         Made.Env.Append
           (Port.Setting'
              (Name  => To_Unbounded_String ("SYNAPSE_CONTENT_ROOT"),
               Value => To_Unbounded_String (Root)));
         Own := Made.Note;
         if Hook = "" then
            Made.Note :=
              To_Unbounded_String
                ("Its hooks are not loaded: " & Installations.Hook_Name
                 & " was not found.");
            if Length (Own) > 0 then
               Append (Made.Note, " " & To_String (Own));
            end if;
         end if;
         Print_Session (Env, Kind, Made, Loaded => True, As_Json => As_Json);
         return 0;
      end;
   exception
      when Failure : Port.Failed =>
         Complain
           (Env,
            Prog & ": " & Ada.Exceptions.Exception_Message (Failure) & LF);
         return 1;
      when Problem : Synapse.Adapters.File_Bytes.Too_Large
         | Ada.IO_Exceptions.Name_Error | Ada.IO_Exceptions.Use_Error
         | Ada.IO_Exceptions.Status_Error | Ada.IO_Exceptions.Data_Error
         | Ada.IO_Exceptions.Device_Error =>
         Complain
           (Env, Prog & ": a file could not be read or written: "
            & Ada.Exceptions.Exception_Message (Problem) & LF);
         return 1;
   end Run_Session;

   --  `session <name> --dir <folder> [--json]`, the flags in any order.
   function Run_Session_Args
     (Env : Environment; Args : Lists.Vector) return Exit_Code
   is
      Count   : constant Natural := Natural (Args.Length);
      Index   : Positive := 3;
      Folder  : Unbounded_String;
      As_Json : Boolean := False;
      Found   : Boolean;
   begin
      if Count < 2 then
         return Usage_Error (Env, Usage_Text);
      end if;
      declare
         Name : constant String := To_String (Args (2));
         Kind : Harnesses.Kind_Options.Option :=
           Harnesses.Find_By_Program (Name);
      begin
         if not Kind.Found then
            Kind := Harnesses.Find_By_Name (Name);
         end if;
         if not Kind.Found then
            return Usage_Error (Env, Usage_Text);
         end if;
         while Index <= Count loop
            if To_String (Args (Index)) = "--json" then
               As_Json := True;
               Index := Index + 1;
            elsif To_String (Args (Index)) = "--dir" then
               Cli_Args.Take_Value (Args, Index, Folder, Found);
               if not Found then
                  return Usage_Error (Env, Usage_Text);
               end if;
               Index := Index + 1;
            else
               return Usage_Error (Env, Usage_Text);
            end if;
         end loop;
         if Length (Folder) = 0 then
            return Usage_Error (Env, Usage_Text);
         end if;
         return Run_Session (Env, Kind.Value, To_String (Folder), As_Json);
      end;
   end Run_Session_Args;

   function Run (Env : Environment; Args : Lists.Vector) return Exit_Code is
      Count : constant Natural := Natural (Args.Length);
   begin
      if Count >= 1 and then Cli_Args.Is_Help (To_String (Args (1))) then
         Complain (Env, Help_Text);
         return 0;
      elsif Count >= 1 and then To_String (Args (1)) = "session" then
         if Count = 2 and then Cli_Args.Is_Help (To_String (Args (2))) then
            Complain (Env, Help_Text);
            return 0;
         end if;
         return Run_Session_Args (Env, Args);
      elsif Count >= 1 and then To_String (Args (1)) = "list" then
         if Count = 1 then
            return Run_List (Env, As_Json => False);
         elsif Count = 2 and then To_String (Args (2)) = "--json" then
            return Run_List (Env, As_Json => True);
         end if;
      end if;
      return Usage_Error (Env, Usage_Text);
   end Run;

end Synapse.Commands.Harness;
