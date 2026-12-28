with Ada.Characters.Latin_1;
with Ada.Strings.Unbounded;

with Synapse.Core.Unicode.Transforms;

package body Synapse.Brain.Sameness is

   use Ada.Strings.Unbounded;

   function Is_White (C : Character) return Boolean is
     (C in ' ' | Ada.Characters.Latin_1.HT .. Ada.Characters.Latin_1.CR);

   --  What is taken from both ends of a word.
   function Is_Bracket (C : Character) return Boolean is
     (C in '"' | ''' | '`' | '(' | ')' | '[' | ']' | '{' | '}');

   --  What is taken from the end of a word only: `.env` is not `env`.
   function Is_Stop (C : Character) return Boolean is
     (C in '.' | ',' | ';' | ':' | '!' | '?');

   --  Whether Word can go without a change of what is said. None of these
   --  words negates or limits, so "not", "no", "never", "only", "just", "was"
   --  and "were" are left out on purpose. One that is missing here only means
   --  that something is not joined.
   function Is_Filler (Word : String) return Boolean is
     (Word in "a" | "an" | "the" | "is" | "are" | "am" | "be" | "been"
         | "being" | "this" | "that" | "these" | "those" | "there" | "also"
         | "too" | "very" | "really" | "quite" | "please" | "so");

   --  Word without the punctuation around it and in one case, or Word itself
   --  when it is only punctuation.
   function Bare (Word : String) return String is
      First : Positive := Word'First;
      Last  : Natural := Word'Last;
   begin
      while First <= Last and then Is_Bracket (Word (First)) loop
         First := First + 1;
      end loop;
      while Last >= First
        and then (Is_Bracket (Word (Last)) or else Is_Stop (Word (Last)))
      loop
         Last := Last - 1;
      end loop;
      if First > Last then
         return Word;
      elsif Word (First) = '-' then
         return Word (First .. Last);
      end if;
      return Core.Unicode.Transforms.Normalize_Key (Word (First .. Last));
   end Bare;

   function Key_Of (Text : String) return String is
      Result : Unbounded_String;
      First  : Positive := Text'First;
      Next   : Positive;
   begin
      while First <= Text'Last loop
         Next := First;
         while Next <= Text'Last and then not Is_White (Text (Next)) loop
            Next := Next + 1;
         end loop;
         declare
            Word : constant String := Bare (Text (First .. Next - 1));
         begin
            if Word /= "" and then not Is_Filler (Word) then
               if Result /= "" then
                  Append (Result, ' ');
               end if;
               Append (Result, Word);
            end if;
         end;
         First := Next + 1;
      end loop;
      return To_String (Result);
   end Key_Of;

end Synapse.Brain.Sameness;
