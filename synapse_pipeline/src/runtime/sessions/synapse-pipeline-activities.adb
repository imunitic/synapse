with Ada.Strings.Fixed;

with Synapse.Core.JSON;
with Synapse.Harness.Pipeline_Registry;
with Synapse.Pipeline.Activity_Readers;
with Synapse.Pipeline.Json_Lines;

package body Synapse.Pipeline.Activities is

   use Ada.Strings.Unbounded;

   package JSON renames Synapse.Core.JSON;

   function Reader_For
     (Harness : Harnesses.Harness_Kind)
      return not null access constant Activity_Readers.Reader'Class
   renames Synapse.Harness.Pipeline_Registry.Activity_Reader_For;

   --  Reads one whole line.
   procedure Take_Line (T : in out Tracker; Line : String) is
      Counts : Boolean :=
        (for some C of Line => C not in ' ' | ASCII.HT | ASCII.CR);

      procedure Read (Event : JSON.Value) is
      begin
         Counts := Reader_For (T.Harness).Is_Output (Event);
         Reader_For (T.Harness).Follow (T.Calls_Seen, Event);
      end Read;
   begin
      Json_Lines.For_Each_Line (Line, Read'Access);
      if Counts then
         T.Count := T.Count + 1;
      end if;
   end Take_Line;

   procedure Take (T : in out Tracker; Output : String) is
      Start : Positive := Output'First;
   begin
      loop
         declare
            Stop : constant Natural :=
              (if Start > Output'Last
               then 0
               else
                 Ada.Strings.Fixed.Index
                   (Output (Start .. Output'Last), "" & ASCII.LF));
         begin
            exit when Stop = 0;
            Append (T.Rest, Output (Start .. Stop - 1));
            declare
               Line : constant String := To_String (T.Rest);
            begin
               T.Rest := Null_Unbounded_String;
               Take_Line (T, Line);
            end;
            Start := Stop + 1;
         end;
      end loop;
      Append (T.Rest, Output (Start .. Output'Last));
   end Take;

   function Lines (T : Tracker) return Natural
   is (T.Count);

   function Open_Call (T : Tracker) return Synapse.Core.Optional_Text.Option
   is (T.Calls_Seen.Oldest);

   function Calls (T : Tracker) return Natural
   is (T.Calls_Seen.Begun);

   function Open_Number (T : Tracker) return Natural
   is (T.Calls_Seen.Oldest_Number);

   function Shows_Calls (Harness : Harnesses.Harness_Kind) return Boolean
   is (Reader_For (Harness).Shows_Calls);

end Synapse.Pipeline.Activities;
