with Ada.Strings.Unbounded;

function Synapse.Pipeline.Input_Lines
  return Synapse.Core.Optional_Text.Option
is
   use Ada.Strings.Unbounded;

   Line  : Unbounded_String;
   Byte  : Character;
   Got   : Boolean;
   Ended : Boolean := False;
begin
   loop
      Next_Byte (Byte, Got);
      exit when not Got;
      Ended := Byte = ASCII.LF;
      exit when Ended;
      Append (Line, Byte);
   end loop;
   if not Ended and then Length (Line) = 0 then
      return Synapse.Core.Optional_Text.None;
   end if;
   if Length (Line) > 0 and then Element (Line, Length (Line)) = ASCII.CR then
      Delete (Line, Length (Line), Length (Line));
   end if;
   return Synapse.Core.Optional_Text.Of_Value (Line);
end Synapse.Pipeline.Input_Lines;
