with Ada.Strings.Unbounded;

with GNAT.OS_Lib;

with Synapse.Ports.Variables;

package body Synapse.Commands.Path_Programs is

   use Ada.Strings.Unbounded;

   function Locate (Env : Environment; Name : String) return String is
      Search : constant Synapse.Ports.Variables.Maybe_Value :=
        Env.Vars.Get ("PATH");
      Exe    : constant String := GNAT.OS_Lib.Get_Executable_Suffix.all;
      --  On Windows a program installed with npm is a .cmd script.
      Suffixes : constant array (1 .. 3) of access constant String :=
        [new String'(Exe), new String'(".cmd"), new String'(".bat")];
      Count    : constant Positive :=
        (if GNAT.OS_Lib.Directory_Separator = '\' then 3 else 1);
   begin
      if not Search.Found then
         return "";
      end if;
      declare
         Dirs  : constant String := To_String (Search.Value);
         Start : Natural         := Dirs'First;
      begin
         for I in Dirs'First .. Dirs'Last + 1 loop
            if I > Dirs'Last or else Dirs (I) = GNAT.OS_Lib.Path_Separator
            then
               if I > Start then
                  for Which in 1 .. Count loop
                     declare
                        Candidate : constant String :=
                          Dirs (Start .. I - 1) & "/" & Name
                          & Suffixes (Which).all;
                     begin
                        if GNAT.OS_Lib.Is_Executable_File (Candidate) then
                           return Candidate;
                        end if;
                     end;
                  end loop;
               end if;
               Start := I + 1;
            end if;
         end loop;
      end;
      return "";
   end Locate;

   function Own_Directory (Env : Environment) return String is
      use type GNAT.OS_Lib.String_Access;

      --  Everything before the last separator, or nothing.
      function Dirname (Path : String) return String is
      begin
         for I in reverse Path'Range loop
            if Path (I) in '/' | '\' then
               return Path (Path'First .. I - 1);
            end if;
         end loop;
         return "";
      end Dirname;

      Argv0 : constant String := To_String (Env.Argv0);
   begin
      if (for some C of Argv0 => C in '/' | '\') then
         return Dirname (Argv0);
      end if;
      declare
         Found : GNAT.OS_Lib.String_Access :=
           GNAT.OS_Lib.Locate_Exec_On_Path (Argv0);
      begin
         if Found = null then
            return "";
         end if;
         return Dir : constant String := Dirname (Found.all) do
            GNAT.OS_Lib.Free (Found);
         end return;
      end;
   end Own_Directory;

end Synapse.Commands.Path_Programs;
