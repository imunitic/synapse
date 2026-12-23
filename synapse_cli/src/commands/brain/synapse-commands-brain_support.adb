with Ada.Strings.Fixed;

package body Synapse.Commands.Brain_Support is

   use Ada.Strings.Unbounded;
   use type Synapse.Brain.Agents.Harness_Kind;

   package Agents renames Synapse.Brain.Agents;

   function One_Line (Text : String) return String is
      Result : String := Text;
   begin
      for C of Result loop
         if C < ' ' then
            C := ' ';
         end if;
      end loop;
      return Result;
   end One_Line;

   function Trimmed (Text : String) return String is
      First : Positive := Text'First;
      Last  : Natural  := Text'Last;
   begin
      while First <= Last and then Text (First) <= ' ' loop
         First := First + 1;
      end loop;
      while Last >= First and then Text (Last) <= ' ' loop
         Last := Last - 1;
      end loop;
      return Text (First .. Last);
   end Trimmed;

   procedure Take_Session
     (Text    : String;
      Harness : out Agents.Harness_Kind;
      Session : out Unbounded_String;
      Ok      : out Boolean)
   is
      Colon : constant Natural := Ada.Strings.Fixed.Index (Text, ":");
   begin
      Harness := Agents.Unknown;
      Session := Null_Unbounded_String;
      Ok := False;
      if Colon > 0 and then Colon < Text'Last then
         Harness := Agents.Harness_Of (Text (Text'First .. Colon - 1));
         Session := To_Unbounded_String (Text (Colon + 1 .. Text'Last));
         Ok :=
           Harness /= Agents.Unknown
           and then (for all C of To_String (Session) => C > ' ');
      end if;
   end Take_Session;

end Synapse.Commands.Brain_Support;
