with Ada.Characters.Latin_1;

with Synapse.Core.UTF8;

package body Synapse.Brain.Texts is

   package Latin_1 renames Ada.Characters.Latin_1;

   --  In UTF-8 a character outside ASCII is one Leading_Byte and then its
   --  Following_Bytes.
   subtype Following_Byte is
     Character range Character'Val (16#80#) .. Character'Val (16#BF#);
   subtype Leading_Byte is
     Character range Character'Val (16#C0#) .. Character'Last;

   --  The code points of the quotation marks outside ASCII that can close.
   --  The left ones do so in German.
   Left_Single_Quote  : constant := 16#2018#;
   Right_Single_Quote : constant := 16#2019#;
   Left_Double_Quote  : constant := 16#201C#;
   Right_Double_Quote : constant := 16#201D#;
   Right_Guillemet    : constant := 16#00BB#;

   function Is_White (C : Character) return Boolean is
     (C in ' ' | Latin_1.HT | Latin_1.LF | Latin_1.CR);

   --  How many bytes the closing mark at the beginning of Text has, or 0 when
   --  there is none.
   function Closing_Length (Text : String) return Natural is
      Mark  : Natural;
      Bytes : Positive;
   begin
      if Text = "" then
         return 0;
      elsif Text (Text'First) in '"' | ''' | ')' | ']' | '}' | '`' | '*' then
         return 1;
      end if;
      Core.UTF8.Decode_Lenient (Text, Text'First, Mark, Bytes);
      return
        (if Mark in Left_Single_Quote | Right_Single_Quote | Left_Double_Quote
                  | Right_Double_Quote | Right_Guillemet
         then Bytes
         else 0);
   end Closing_Length;

   --  Whether Word, which ends with a dot, is a number or made of single
   --  letters with dots.
   function Is_Shortening (Word : String) return Boolean is
      Letters : Natural := 0;
   begin
      if (for all C of Word (Word'First .. Word'Last - 1) => C in '0' .. '9')
      then
         return Word'Length > 1;
      end if;
      for C of Word loop
         if C = '.' then
            if Letters /= 1 then
               return False;
            end if;
            Letters := 0;
         elsif C in 'a' .. 'z' | 'A' .. 'Z' | Leading_Byte then
            Letters := Letters + 1;
         elsif C not in Following_Byte then
            return False;
         end if;
      end loop;
      return True;
   end Is_Shortening;

   --  The word of Text that ends at Last, without what opens before it.
   function Word_Up_To (Text : String; Last : Positive) return String is
      First : Positive := Last;
   begin
      while First > Text'First and then not Is_White (Text (First - 1)) loop
         First := First - 1;
      end loop;
      while First < Last
        and then Text (First) in '"' | ''' | '(' | '[' | '{' | '`' | '*'
      loop
         First := First + 1;
      end loop;
      return Text (First .. Last);
   end Word_Up_To;

   function Shortened (Text : String; Most : Positive) return String is
      Last : Natural;
   begin
      if Text'Length <= Most then
         return Text;
      end if;
      Last := Text'First + Most - 1;
      while Last >= Text'First
        and then Text (Last + 1) in Following_Byte
      loop
         Last := Last - 1;
      end loop;
      return Text (Text'First .. Last);
   end Shortened;

   function First_Sentences (Text : String; Most : Positive) return String is
      Result : Natural := Text'First - 1;
      Stop   : Natural;
      Next   : Positive;
   begin
      for I in Text'Range loop
         exit when I - Text'First >= Most;
         if Text (I) in '.' | '!' | '?' then
            Stop := I;
            while Closing_Length (Text (Stop + 1 .. Text'Last)) > 0 loop
               Stop := Stop + Closing_Length (Text (Stop + 1 .. Text'Last));
            end loop;
            exit when Stop - Text'First >= Most;
            Next := Stop + 1;
            while Next <= Text'Last and then Is_White (Text (Next)) loop
               Next := Next + 1;
            end loop;
            if Next > Text'Last
              or else
                (Next > Stop + 1
                 and then Text (Next) not in 'a' .. 'z'
                 and then
                   (Text (I) /= '.'
                    or else not Is_Shortening (Word_Up_To (Text, I))))
            then
               Result := Stop;
            end if;
         end if;
      end loop;
      return Text (Text'First .. Result);
   end First_Sentences;

end Synapse.Brain.Texts;
