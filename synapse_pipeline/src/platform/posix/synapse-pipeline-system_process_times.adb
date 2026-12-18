with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;

with GNAT.OS_Lib;

with Synapse.Adapters.File_Bytes;

package body Synapse.Pipeline.System_Process_Times is

   package Bytes renames Synapse.Adapters.File_Bytes;

   --  The most `ps` may write.
   Largest_Output : constant := 16 * 1024 * 1024;

   Spaces : constant Ada.Strings.Maps.Character_Set :=
     Ada.Strings.Maps.To_Set (" " & ASCII.HT);

   --  Writes each process to the file in $1: its id, its parent's, how long
   --  it has been there and the processor time it has used. The shell sends
   --  the output to the file, since GNAT.OS_Lib would do it by changing this
   --  program's own standard output for a moment. LC_ALL makes the decimal
   --  point a point.
   Script : constant String :=
     "LC_ALL=C exec ps -A -o pid=,ppid=,etime=,time= >""$1"" 2>/dev/null";

   --  The length Text says, `[[days-]hours:]minutes:seconds`, whose seconds
   --  may have decimals.
   function Length_In (Text : String) return Duration is
      Dash  : constant Natural := Ada.Strings.Fixed.Index (Text, "-");
      First : Positive := (if Dash = 0 then Text'First else Dash + 1);
      Total : Duration :=
        (if Dash = 0
         then 0.0
         else Duration (24 * Natural'Value (Text (Text'First .. Dash - 1))));
   begin
      loop
         declare
            Colon : constant Natural :=
              Ada.Strings.Fixed.Index (Text (First .. Text'Last), ":");
         begin
            exit when Colon = 0;
            Total :=
              (Total + Duration (Natural'Value (Text (First .. Colon - 1))))
              * 60;
            First := Colon + 1;
         end;
      end loop;
      return Total + Duration'Value (Text (First .. Text'Last));
   end Length_In;

   --  Adds the process Line tells of to Every, unless it is cut or is none.
   procedure Read_Line
     (Line : String; Every : in out Process_Times.Process_Vectors.Vector)
   is
      Next : Positive := Line'First;

      function Field return String is
         First : Positive;
         Last  : Natural;
      begin
         Ada.Strings.Fixed.Find_Token
           (Line (Next .. Line'Last), Spaces, Ada.Strings.Outside, First,
            Last);
         Next := Last + 1;
         return Line (First .. Last);
      end Field;

      Item : Process_Times.Process_Info;
   begin
      Item.Pid := Natural'Value (Field);
      Item.Parent := Natural'Value (Field);
      Item.Age := Length_In (Field);
      Item.Used := Length_In (Field);
      Every.Append (Item);
   exception
      when Constraint_Error =>
         null;
   end Read_Line;

   overriding
   function Below
     (R : in out System_Reader; Pid : Positive)
      return Process_Times.Process_Vectors.Vector
   is
      pragma Unreferenced (R);
      Path   : constant String := Bytes.Temp_File;
      Every  : Process_Times.Process_Vectors.Vector;
      Argv   : GNAT.OS_Lib.Argument_List :=
        [new String'("-c"),
         new String'(Script),
         new String'("sh"),
         new String'(Path)];
      Status : Integer;
   begin
      Status := GNAT.OS_Lib.Spawn ("/bin/sh", Argv);
      for Item of Argv loop
         GNAT.OS_Lib.Free (Item);
      end loop;
      declare
         Text  : constant String :=
           (if Status = 0 then Bytes.Read (Path, Largest_Output) else "");
         First : Positive := Text'First;
      begin
         Ada.Directories.Delete_File (Path);
         for I in Text'Range loop
            if Text (I) = ASCII.LF then
               Read_Line (Text (First .. I - 1), Every);
               First := I + 1;
            end if;
         end loop;
      end;
      return Process_Times.Descendants (Every, Pid);
   exception
      when others =>
         return Process_Times.Process_Vectors.Empty_Vector;
   end Below;

end Synapse.Pipeline.System_Process_Times;
