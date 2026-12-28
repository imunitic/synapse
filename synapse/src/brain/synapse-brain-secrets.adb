with Ada.Characters.Handling;
with Ada.Characters.Latin_1;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Core.String_Match;

package body Synapse.Brain.Secrets is

   use Ada.Characters.Handling;
   use Ada.Strings.Fixed;
   use Ada.Strings.Unbounded;
   use Synapse.Core.String_Match;

   Mark : constant String := "[secret]";

   --  The part of a text that is a secret; none when Last < First.
   type Span is record
      First : Positive := 1;
      Last  : Natural := 0;
   end record;

   None : constant Span := (others => <>);

   function Is_Empty (S : Span) return Boolean is (S.Last < S.First);

   function Is_Blank (C : Character) return Boolean is
     (C in ' ' | Ada.Characters.Latin_1.HT);

   function Is_Space (C : Character) return Boolean is
     (C in ' ' | Ada.Characters.Latin_1.HT .. Ada.Characters.Latin_1.CR);

   function Is_Quote (C : Character) return Boolean is
     (C in '"' | ''' | '`');

   --  ASCII only, so that no byte of a UTF-8 character counts as a letter.
   function Is_Letter_Or_Digit (C : Character) return Boolean is
     (C in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9');

   function Is_Token_Char (C : Character) return Boolean is
     (Is_Letter_Or_Digit (C) or else C in '-' | '_' | '.');

   function Stands_At (Text : String; At_Index : Positive; Word : String)
      return Boolean is
     (Starts_With (Text (At_Index .. Text'Last), Word));

   function Starts_A_Word (Text : String; At_Index : Positive) return Boolean
   is (At_Index = Text'First
       or else not Is_Letter_Or_Digit (Text (At_Index - 1)));

   function After_Blanks (Text : String; From : Positive) return Positive is
      I : Positive := From;
   begin
      while I <= Text'Last and then Is_Blank (Text (I)) loop
         I := I + 1;
      end loop;
      return I;
   end After_Blanks;

   --  From First up to white space or a quote.
   function Bare_Word (Text : String; First : Positive) return Span is
      Last : Natural := First - 1;
   begin
      while Last < Text'Last
        and then not Is_Space (Text (Last + 1))
        and then not Is_Quote (Text (Last + 1))
      loop
         Last := Last + 1;
      end loop;
      return (First, Last);
   end Bare_Word;

   --  The characters of an access token from First on, without the full stop
   --  of a sentence that ends with it.
   function Token_Word (Text : String; First : Positive) return Span is
      Last : Natural := First - 1;
   begin
      while Last < Text'Last and then Is_Token_Char (Text (Last + 1)) loop
         Last := Last + 1;
      end loop;
      while Last >= First and then Text (Last) = '.' loop
         Last := Last - 1;
      end loop;
      return (First, Last);
   end Token_Word;

   function Private_Key (Text : String; At_Index : Positive) return Span is
      Dashes     : constant String := "-----";
      Head       : constant String := Dashes & "BEGIN ";
      Tail       : constant String := Dashes & "END ";
      Label_End  : Natural;
      Tail_Start : Natural;
      Tail_End   : Natural;
   begin
      if not Stands_At (Text, At_Index, Head) then
         return None;
      end if;
      Label_End := Index (Text, Dashes, At_Index + Head'Length);
      if Label_End = 0
        or else Index
                  (Text (At_Index .. Label_End - 1), "PRIVATE KEY") = 0
        or else (for some C of Text (At_Index .. Label_End - 1) =>
                   C = Ada.Characters.Latin_1.LF)
      then
         return None;
      end if;
      Tail_Start := Index (Text, Tail, Label_End);
      if Tail_Start = 0 then
         return (At_Index, Text'Last);
      end if;
      Tail_End := Index (Text, Dashes, Tail_Start + Tail'Length);
      return
        (At_Index,
         (if Tail_End = 0 then Text'Last else Tail_End + Dashes'Length - 1));
   end Private_Key;

   --  What stands between the quote at Open and the one that closes it, or
   --  up to the end of the line without one. A quote with more backslashes
   --  before it than the opening one has belongs to the value, so this also
   --  holds for JSON inside a string.
   function Quoted (Text : String; Open : Positive) return Span is

      --  The number of backslashes right before At_Index, from From on.
      function Backslashes (From, At_Index : Positive) return Natural is
         I : Natural := At_Index - 1;
      begin
         while I >= From and then Text (I) = '\' loop
            I := I - 1;
         end loop;
         return At_Index - 1 - I;
      end Backslashes;

      Level : constant Natural := Backslashes (Text'First, Open);
      I     : Positive := Open + 1;
   begin
      while I <= Text'Last and then Text (I) /= Ada.Characters.Latin_1.LF loop
         if Text (I) = Text (Open)
           and then Backslashes (Open + 1, I) <= Level
         then
            return (Open + 1, I - 1 - Backslashes (Open + 1, I));
         end if;
         I := I + 1;
      end loop;
      return (Open + 1, I - 1);
   end Quoted;

   --  The value that starts at Start, quoted or not. A scheme such as
   --  `Bearer` belongs to it together with the word that follows.
   function Value (Text : String; Start : Positive) return Span is
      Open   : Positive := Start;
      Result : Span;
      Next   : Span;
   begin
      while Open <= Text'Last and then Text (Open) = '\' loop
         Open := Open + 1;
      end loop;
      if Open <= Text'Last and then Is_Quote (Text (Open)) then
         Result := Quoted (Text, Open);
      else
         Result := Bare_Word (Text, Start);
         if To_Lower (Text (Result.First .. Result.Last))
           in "bearer" | "basic"
         then
            Next := Bare_Word (Text, After_Blanks (Text, Result.Last + 1));
            if not Is_Empty (Next) then
               Result.Last := Next.Last;
            end if;
         end if;
      end if;
      if not Is_Empty (Result) then
         --  A key block goes on after the end of the line.
         Next := Private_Key (Text, Result.First);
         Result.Last := Natural'Max (Result.Last, Next.Last);
      end if;
      return Result;
   end Value;

   --  The value of a setting whose name ends with the word at At_Index.
   function Named_Value (Text : String; At_Index : Positive) return Span is

      function Name_Length return Natural is

         function Is_Here (Name : String) return Boolean is
           (Text'Last - At_Index >= Name'Length - 1
            and then To_Lower
                       (Text (At_Index .. At_Index + Name'Length - 1))
                     = Name);
      begin
         return
           (if Is_Here ("password") then 8
            elsif Is_Here ("passwd") then 6
            elsif Is_Here ("secret") then 6
            elsif Is_Here ("token") then 5
            elsif Is_Here ("api_key") then 7
            elsif Is_Here ("api-key") then 7
            elsif Is_Here ("apikey") then 6
            elsif Is_Here ("access_key") then 10
            else 0);
      end Name_Length;

      Length : constant Natural := Name_Length;
      I      : Positive := At_Index + Length;
   begin
      if Length = 0 then
         return None;
      end if;
      while I <= Text'Last
        and then (Text (I) = '\' or else Is_Quote (Text (I)))
      loop
         I := I + 1;
      end loop;
      I := After_Blanks (Text, I);
      if I > Text'Last or else Text (I) not in '=' | ':' then
         return None;
      end if;
      --  `:=`, `==` and `=>` as well.
      while I <= Text'Last and then Text (I) in '=' | ':' | '>' loop
         I := I + 1;
      end loop;
      return Value (Text, After_Blanks (Text, I));
   end Named_Value;

   function Credentials (Text : String; At_Index : Positive) return Span is
      Start : Positive;
   begin
      if not Starts_A_Word (Text, At_Index) then
         return None;
      elsif Stands_At (Text, At_Index, "Bearer ") then
         Start := After_Blanks (Text, At_Index + 6);
      elsif Stands_At (Text, At_Index, "Basic ") then
         Start := After_Blanks (Text, At_Index + 5);
      else
         return None;
      end if;
      --  In `Bearer token: x` the secret is x, which the name finds.
      return
        (if Start <= Text'Last and then Is_Empty (Named_Value (Text, Start))
         then Bare_Word (Text, Start)
         else None);
   end Credentials;

   --  `user:password` in `scheme://user:password@host`. A user alone, as in
   --  `ssh://git@host`, is no secret.
   function Url_Login (Text : String; At_Index : Positive) return Span is
      Start : constant Positive := At_Index + 3;
      Sign  : Natural := 0;
      I     : Positive := Start;
   begin
      if not Stands_At (Text, At_Index, "://") then
         return None;
      end if;
      while I <= Text'Last
        and then not Is_Space (Text (I))
        and then not Is_Quote (Text (I))
        and then Text (I) not in '/' | '?' | '#'
      loop
         if Text (I) = '@' then
            Sign := I;
         end if;
         I := I + 1;
      end loop;
      return
        (if Sign > 0 and then Index (Text (Start .. Sign - 1), ":") > 0
         then (Start, Sign - 1)
         else None);
   end Url_Login;

   function Known_Token (Text : String; At_Index : Positive) return Span is

      --  Whether the word goes on after Prefix; the prefix alone is only
      --  talk about such tokens.
      function Has (Prefix : String) return Boolean is
        (Stands_At (Text, At_Index, Prefix)
         and then Token_Word (Text, At_Index).Last
                  >= At_Index + Prefix'Length);

      --  A signature can be empty, so the dots are counted with the last.
      function Is_Web_Token return Boolean is
         Dots : Natural := 0;
      begin
         if not Stands_At (Text, At_Index, "eyJ") then
            return False;
         end if;
         for I in At_Index .. Text'Last loop
            exit when Dots = 2 or else not Is_Token_Char (Text (I));
            if Text (I) = '.' then
               Dots := Dots + 1;
            end if;
         end loop;
         return Dots = 2;
      end Is_Web_Token;
   begin
      return
        (if Starts_A_Word (Text, At_Index)
           and then (Has ("ghp_") or else Has ("gho_")
                     or else Has ("github_pat_") or else Has ("sk-")
                     or else Has ("xoxb-") or else Has ("xoxp-")
                     or else Has ("glpat-") or else Has ("AKIA")
                     or else Is_Web_Token)
         then Token_Word (Text, At_Index)
         else None);
   end Known_Token;

   --  The secret that is recognised at At_Index. It can start later, after
   --  the name or the scheme that gives it away.
   function Secret_At (Text : String; At_Index : Positive) return Span is
      Result : Span := Private_Key (Text, At_Index);
   begin
      if Is_Empty (Result) then
         Result := Url_Login (Text, At_Index);
      end if;
      if Is_Empty (Result) then
         Result := Credentials (Text, At_Index);
      end if;
      if Is_Empty (Result) then
         Result := Named_Value (Text, At_Index);
      end if;
      if Is_Empty (Result) then
         Result := Known_Token (Text, At_Index);
      end if;
      return Result;
   end Secret_At;

   function Redacted (Text : String) return String is
      Result : Unbounded_String;
      Kept   : Positive := Text'First;   --  what is not in Result yet
      I      : Positive := Text'First;
      Found  : Span;
   begin
      while I <= Text'Last loop
         Found := Secret_At (Text, I);
         if Is_Empty (Found) then
            I := I + 1;
         else
            Append (Result, Text (Kept .. Found.First - 1) & Mark);
            Kept := Found.Last + 1;
            I := Kept;
         end if;
      end loop;
      Append (Result, Text (Kept .. Text'Last));
      return To_String (Result);
   end Redacted;

end Synapse.Brain.Secrets;
