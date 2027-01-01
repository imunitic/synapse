with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Harness.Pipeline_Registry;
with Synapse.Pipeline.Activity_Readers;
with Synapse.Pipeline.Json_Lines;

package body Synapse.Pipeline.Last_Actions is

   use Ada.Strings.Unbounded;

   function Reader_For
     (Harness : Harnesses.Harness_Kind)
      return not null access constant Activity_Readers.Reader'Class
   renames Synapse.Harness.Pipeline_Registry.Activity_Reader_For;

   --  Text on one line: every control character is a space.
   function One_Line (Text : String) return String is
      Result : String := Text;
   begin
      for C of Result loop
         if Character'Pos (C) < 32 or else Character'Pos (C) = 127 then
            C := ' ';
         end if;
      end loop;
      return Ada.Strings.Fixed.Trim (Result, Ada.Strings.Both);
   end One_Line;

   --  Text cut to Most characters, not inside a UTF-8 character.
   function Cut (Text : String) return String is
      Last : Natural;
   begin
      if Text'Length <= Most then
         return Text;
      end if;
      Last := Text'First + Most - 4;
      --  A byte 2#10xx_xxxx# continues a character.
      while Last >= Text'First
        and then Character'Pos (Text (Last + 1)) in 16#80# .. 16#BF#
      loop
         Last := Last - 1;
      end loop;
      return Text (Text'First .. Last) & "...";
   end Cut;

   function Short_Line (Text : String) return String
   is (Cut (One_Line (Text)));

   function Of_Call
     (Harness : Harnesses.Harness_Kind; Call : JSON.Value) return String
   is (Short_Line (Reader_For (Harness).Action (Call)));

   function Of_Transcript
     (Harness : Harnesses.Harness_Kind; Text : String) return String
   is
      Last : Unbounded_String;

      procedure Note (Call : JSON.Value) is
         Action : constant String := Of_Call (Harness, Call);
      begin
         if Action /= "" then
            Last := To_Unbounded_String (Action);
         end if;
      end Note;

      procedure Read (Event : JSON.Value) is
      begin
         Reader_For (Harness).For_Each_Call (Event, Note'Access);
      end Read;
   begin
      Json_Lines.For_Each_Line (Text, Read'Access);
      return To_String (Last);
   end Of_Transcript;

end Synapse.Pipeline.Last_Actions;
