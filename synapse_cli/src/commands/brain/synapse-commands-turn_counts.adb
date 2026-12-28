with Ada.Directories;

with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.Replace_File;
with Synapse.Core.Decimal_Image;

package body Synapse.Commands.Turn_Counts is

   use Ada.Strings.Unbounded;

   package Image renames Synapse.Core.Decimal_Image;

   LF : constant Character := Character'Val (10);

   function Read (Env : Environment; Path : String) return Natural is
   begin
      if not Ada.Directories.Exists (Path) then
         return 0;
      end if;
      declare
         Text  : constant String := Adapters.File_Bytes.Read (Path, 64);
         First : Natural         := Text'First;
         Last  : Natural         := Text'Last;
      begin
         while First <= Last
           and then Text (First) in ' ' | ASCII.HT | ASCII.CR | LF
         loop
            First := First + 1;
         end loop;
         while Last >= First
           and then Text (Last) in ' ' | ASCII.HT | ASCII.CR | LF
         loop
            Last := Last - 1;
         end loop;
         return Natural'Value (Text (First .. Last));
      exception
         when Constraint_Error =>
            Complain
              (Env,
               "synapse-hook: corrupt stop-nudge counter, restarting from 0 ("
               & Path & ")" & LF);
            return 0;
      end;
   exception
      when others =>
         Complain
           (Env,
            "synapse-hook: unreadable stop-nudge counter, restarting from 0 ("
            & Path & ")" & LF);
         return 0;
   end Read;

   procedure Write (Env : Environment; Path : String; Value : Natural) is
      Tmp : constant String := Path & ".tmp";
   begin
      Adapters.File_Bytes.Write (Tmp, Image.Image (Value) & LF);
      Adapters.Replace_File.Replace (Tmp, Path);
   exception
      when others =>
         Complain
           (Env,
            "synapse-hook: could not write the stop-nudge counter, it may " &
            "not fire on schedule (" & Path & ")" & LF);
   end Write;

   procedure Restart_Stand (Env : Environment; Sid : String) is
      Home : constant Ports.Variables.Maybe_Value := Env.Vars.Get ("HOME");
   begin
      if Home.Found then
         declare
            Where : constant String :=
              Path (To_String (Home.Value), Sid, Stand);
         begin
            if Ada.Directories.Exists (Where) then
               Write (Env, Where, 0);
            end if;
         end;
      end if;
   exception
      when Ada.Directories.Name_Error =>
         --  Sid cannot be part of a file name, so nothing was counted.
         null;
   end Restart_Stand;

end Synapse.Commands.Turn_Counts;
