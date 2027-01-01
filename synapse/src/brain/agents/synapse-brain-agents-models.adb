with Ada.Characters.Handling;
with Ada.Directories;
with Ada.Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;

with Synapse.Brain.Agents.Model_Callers;
with Synapse.Brain.Texts;
with Synapse.Harness.Registry;

package body Synapse.Brain.Agents.Models is

   use Ada.Strings.Unbounded;

   package Fixed renames Ada.Strings.Fixed;

   LF : constant Character := Character'Val (10);

   Blanks : constant Ada.Strings.Maps.Character_Set :=
     Ada.Strings.Maps.To_Set
       (" " & LF & Character'Val (13) & Character'Val (9));

   Fence : constant String := "```";

   --  The most bytes of a message.
   Largest_Message : constant := 400;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   function Trimmed (Text : String) return String is
     (Fixed.Trim (Text, Blanks, Blanks));

   ---------------------------------------------------------------------------
   --  The answers
   ---------------------------------------------------------------------------

   --  Whether a message says that a quota or a rate limit was reached. The
   --  same words as in Synapse.Pipeline.Harness_Commands.
   function Is_Quota_Message (Text : String) return Boolean is
      Seen : constant String := Ada.Characters.Handling.To_Lower (Text);

      function Has (Part : String) return Boolean is
        (Fixed.Index (Seen, Part) > 0);
   begin
      return
        Has ("usage limit") or else Has ("hit your limit")
        or else Has ("rate limit") or else Has ("rate_limit")
        or else Has ("limit reached") or else Has ("quota")
        or else Has ("too many requests");
   end Is_Quota_Message;

   --  Text without the code fence round all of it.
   function Without_Fence (Text : String) return String is
      Whole      : constant String := Trimmed (Text);
      First_Line : constant Natural := Fixed.Index (Whole, [1 => LF]);
   begin
      if First_Line = 0
        or else Fixed.Head (Whole, Fence'Length) /= Fence
        or else Fixed.Tail (Whole, Fence'Length) /= Fence
        or else First_Line > Whole'Last - Fence'Length
      then
         return Whole;
      end if;
      return
        Trimmed (Whole (First_Line + 1 .. Whole'Last - Fence'Length));
   end Without_Fence;

   --  Text in a length for a message.
   function Brief (Text : String) return String is
      Whole : constant String := Trimmed (Text);
   begin
      return
        (if Whole'Length <= Largest_Message then Whole
         else Texts.Shortened (Whole, Largest_Message) & "...");
   end Brief;

   function Reply_Of
     (Harness      : Asked_Harness;
      Prompt_Bytes : Natural;
      Ended        : Process_Runner.Result) return Reply
   is
      Output : constant String := To_String (Ended.Output);
      Got    : constant Model_Callers.Said :=
        Synapse.Harness.Registry.Caller_For (Harness.Value).Read (Output);
      Answer : constant String := Without_Fence (To_String (Got.Answer));
      Tokens : constant Natural :=
        (if Got.Reported then Got.Tokens
         else Prompt_Bytes / 4 + Length (Got.Answer) / 4);
      Name   : constant String := Image (Harness);
      Errors : constant String := To_String (Ended.Errors);
   begin
      if not Got.Failed
        and then Process_Runner.Succeeded (Ended)
        and then Answer /= ""
      then
         return
           (Succeeded => True, Tokens => Tokens, Answer => +Answer);
      end if;

      declare
         Why : constant String :=
           (if Got.Problem /= "" then To_String (Got.Problem)
            elsif Trimmed (Errors) /= "" then Errors
            elsif Process_Runner.Succeeded (Ended) then "no answer"
            else "exit code" & Ended.Exit_Code'Image);
      begin
         return
           (Succeeded    => False,
            Tokens       => Tokens,
            Out_Of_Quota => Got.Refused or else Is_Quota_Message (Why),
            Message      => +(Name & ": " & Brief (Why)));
      end;
   end Reply_Of;

   ---------------------------------------------------------------------------
   --  Asking
   ---------------------------------------------------------------------------

   function Failure (Message : String) return Reply is
     (Succeeded => False, Message => +Message, others => <>);

   function Ask
     (Runner  : in out Process_Runner.Runner'Class;
      Root    : String;
      Harness : Asked_Harness;
      Prompt  : String) return Reply
   is
      Folder     : constant String := Work_Folder (Root);
      Of_Harness : constant Model_Callers.Caller'Class :=
        Synapse.Harness.Registry.Caller_For (Harness.Value);

      function Ended
        (Made : Model_Callers.Call) return Process_Runner.Result is
        (Runner.Run
           (To_String (Made.Program), Made.Arguments,
            (Cwd       => +Folder,
             Has_Stdin => Made.Input /= "",
             Stdin     => Made.Input)));
   begin
      if Prompt'Length > Largest_Prompt then
         return Failure ("the prompt is too long");
      elsif Root = "" then
         return Failure ("there is no folder for the brain");
      end if;

      Ada.Directories.Create_Path (Folder);
      declare
         First  : constant Model_Callers.Maybe_Call :=
           Of_Harness.First_Command;

         --  Empty and successful without a first command.
         Listed : constant Process_Runner.Result :=
           (if First.Found then Ended (First.Made) else (others => <>));

         Question : constant Model_Callers.Maybe_Call :=
           (if Process_Runner.Succeeded (Listed)
            then Of_Harness.Command_For (Prompt, To_String (Listed.Output))
            else (Found => False));
      begin
         return
           (if Question.Found
            then Reply_Of (Harness, Prompt'Length, Ended (Question.Made))
            else
              Failure
                (Image (Harness) & ": " & Of_Harness.First_Command_Problem
                 & (if Listed.Errors = "" then ""
                    else ": " & Brief (To_String (Listed.Errors)))));
      end;
   exception
      when Error : others =>
         return
           Failure
             (Image (Harness) & ": "
              & Brief (Ada.Exceptions.Exception_Message (Error)));
   end Ask;

end Synapse.Brain.Agents.Models;
