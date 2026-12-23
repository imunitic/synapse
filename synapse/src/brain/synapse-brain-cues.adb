with Ada.Characters.Latin_1;
with Ada.Strings.Unbounded;

with Synapse.Core.Unicode.Transforms;

package body Synapse.Brain.Cues is

   use Ada.Strings.Unbounded;

   Head_Length : constant := 64 * 1024;
   Tail_Length : constant := 16 * 1024;

   function Is_Separator (C : Character) return Boolean is
     (C in ' ' | Ada.Characters.Latin_1.HT .. Ada.Characters.Latin_1.CR
         | '"' | ''' | '`' | '(' | ')' | '[' | ']' | '{' | '}'
         | ';' | '|' | '&' | '<' | '>' | ',' | '=');

   function Is_Mark (C : Character) return Boolean is
     (C in '-' | '_' | '/' | '.' | '@');

   procedure Add_Words (Words : in out Core.Text_Lists.Vector; Text : String)
   is
      First : Positive := Text'First;
      Next  : Positive;
      Last  : Natural;
   begin
      while First <= Text'Last loop
         Next := First;
         while Next <= Text'Last and then not Is_Separator (Text (Next)) loop
            Next := Next + 1;
         end loop;
         Last := Next - 1;
         while Last >= First and then Text (Last) in '.' | ':' | '!' | '?' loop
            Last := Last - 1;
         end loop;
         if Last >= First then
            Words.Append
              (To_Unbounded_String
                 (Core.Unicode.Transforms.Normalize_Key
                    (Text (First .. Last))));
         end if;
         First := Next + 1;
      end loop;
   end Add_Words;

   function Words_Of (Text : String) return Core.Text_Lists.Vector is
      Result     : Core.Text_Lists.Vector;
      Head_Last  : Natural;
      Tail_First : Positive;
   begin
      if Text'Length <= Head_Length + Tail_Length then
         Add_Words (Result, Text);
         return Result;
      end if;
      Head_Last := Text'First + Head_Length - 1;
      while Head_Last >= Text'First
        and then not Is_Separator (Text (Head_Last + 1))
      loop
         Head_Last := Head_Last - 1;
      end loop;
      Tail_First := Text'Last - Tail_Length + 1;
      while Tail_First <= Text'Last
        and then not Is_Separator (Text (Tail_First - 1))
      loop
         Tail_First := Tail_First + 1;
      end loop;
      Add_Words (Result, Text (Text'First .. Head_Last));
      Add_Words (Result, Text (Tail_First .. Text'Last));
      return Result;
   end Words_Of;

   function Is_Marked (Word : String) return Boolean is
     (((for some C of Word => C in '0' .. '9')
       and then (for some C of Word => C in 'a' .. 'z' | 'A' .. 'Z'))
      or else
        (for some I in Word'Range =>
           Is_Mark (Word (I))
           and then (for some C of Word (Word'First .. I - 1) =>
                       not Is_Mark (C))
           and then (for some C of Word (I + 1 .. Word'Last) =>
                       not Is_Mark (C))));

   function Occurs
     (Term : String; Words : Core.Text_Lists.Vector) return Boolean
   is
      Wanted : constant Core.Text_Lists.Vector := Words_Of (Term);
      Length : constant Natural := Natural (Wanted.Length);
   begin
      return
        Length > 0
        and then
          (for some Start in 1 .. Natural (Words.Length) - Length + 1 =>
             (for all I in 1 .. Length =>
                Words (Start + I - 1) = Wanted (I)));
   end Occurs;

end Synapse.Brain.Cues;
