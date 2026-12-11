with Ada.Characters.Handling;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with Ada.Strings.Unbounded;

with Synapse.Core.JSON;

package body Synapse.Pipeline.Commands.Questions is

   use Ada.Strings.Unbounded;

   package JSON renames Synapse.Core.JSON;

   LF  : constant Character := Character'Val (10);
   Tab : constant Character := Character'Val (9);

   --  The blanks trimmed around an answer.
   Blanks : constant Ada.Strings.Maps.Character_Set :=
     Ada.Strings.Maps.To_Set (' ' & Tab & Character'Val (13));

   --  N as text, without the leading space.
   function Image (N : Natural) return String is
     (Ada.Strings.Fixed.Trim (Natural'Image (N), Ada.Strings.Left));

   --  Item, which is UTF-8, with a `?` for every control character but a line
   --  feed and a tab: those below the space, delete, and the ones from U+0080
   --  to U+009F, which UTF-8 writes as C2 and a byte from 80 to 9F.
   function Shown (Item : String) return String is
      Result : Unbounded_String;
      I      : Positive := Item'First;
   begin
      while I <= Item'Last loop
         declare
            Code : constant Natural := Character'Pos (Item (I));
         begin
            if Code = 16#C2# and then I < Item'Last
              and then Character'Pos (Item (I + 1)) in 16#80# .. 16#9F#
            then
               Append (Result, '?');
               I := I + 1;
            elsif (Code < 32 and then Item (I) not in LF | Tab)
              or else Code = 127
            then
               Append (Result, '?');
            else
               Append (Result, Item (I));
            end if;
         end;
         I := I + 1;
      end loop;
      return To_String (Result);
   end Shown;

   function Text (Run : States.State) return String is
      function Part (Key : String) return JSON.Value is
        (JSON.Member_Value (Run.Previous_Output, Key));
      Edge   : constant String :=
        To_String (Run.Asked.From) & " -> " & To_String (Run.Asked.To);
      Result : constant String :=
        "outcome: " & Shown (JSON.As_String (Part ("outcome"))) & LF
        & "summary: " & Shown (JSON.As_String (Part ("summary"))) & LF
        & "data: " & Shown (JSON.To_String (Part ("data"))) & LF;
   begin
      if Run.Asked.Ask then
         return
           "Step " & To_String (Run.Current_Step)
           & " ended and would take the edge " & Edge & "." & LF & Result
           & "Press Enter to take it, or type instructions for the agent: ";
      end if;
      return
        "Step " & To_String (Run.Current_Step) & " asks to take the edge "
        & Edge & " once more: extension " & Image (Run.Asked.Extension)
        & " of " & Image (Run.Asked.Max_Extensions) & "." & LF & Result
        & "Take it? [y/N] ";
   end Text;

   function Ask (Env : Environment; Question : String) return Boolean is
   begin
      loop
         Env.Terminal.Ready_For_Answer;
         Complain (Env, Question);
         declare
            Line : constant Synapse.Core.Optional_Text.Option :=
              Env.Terminal.Read_Line;
         begin
            if not Line.Found then
               --  Nothing typed ended the question's line.
               Complain (Env, [1 => LF]);
               return False;
            end if;
            declare
               Word : constant String :=
                 Ada.Characters.Handling.To_Lower
                   (Ada.Strings.Fixed.Trim
                      (To_String (Line.Value), Blanks, Blanks));
            begin
               if Word in "y" | "yes" then
                  return True;
               elsif Word in "" | "n" | "no" then
                  return False;
               end if;
            end;
         end;
      end loop;
   end Ask;

   function Read_Instructions
     (Env : Environment; Question : String)
      return Synapse.Core.Optional_Text.Option
   is
   begin
      Env.Terminal.Ready_For_Answer;
      Complain (Env, Question);
      declare
         Line : constant Synapse.Core.Optional_Text.Option :=
           Env.Terminal.Read_Line;
      begin
         if not Line.Found then
            --  Nothing typed ended the question's line.
            Complain (Env, [1 => LF]);
            return Synapse.Core.Optional_Text.None;
         end if;
         declare
            Typed : constant String :=
              Ada.Strings.Fixed.Trim (To_String (Line.Value), Blanks, Blanks);
         begin
            if Typed = "" then
               return Synapse.Core.Optional_Text.None;
            end if;
            return Synapse.Core.Optional_Text.Of_Value
              (To_Unbounded_String (Typed));
         end;
      end;
   end Read_Instructions;

end Synapse.Pipeline.Commands.Questions;
