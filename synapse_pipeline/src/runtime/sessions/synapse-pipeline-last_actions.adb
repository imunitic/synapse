with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Pipeline.Json_Lines;

package body Synapse.Pipeline.Last_Actions is

   use Ada.Strings.Unbounded;

   use type JSON.Kind;

   function Text_Member (Item : JSON.Value; Key : String) return String
   renames Json_Lines.Text_Member;

   function Object_Member (Item : JSON.Value; Key : String) return JSON.Value
   renames Json_Lines.Object_Member;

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

   --  The command a shell runs, for a command Codex runs through one:
   --  `/bin/zsh -lc "ls -la"` is `ls -la`.
   function Unwrapped (Command : String) return String is
      Space : constant Natural := Ada.Strings.Fixed.Index (Command, " ");
   begin
      if Space = 0 then
         return Command;
      end if;
      declare
         Program : constant String := Command (Command'First .. Space - 1);
         Rest    : constant String := Command (Space + 1 .. Command'Last);
      begin
         if not (Ada.Strings.Fixed.Tail (Program, 2) = "sh")
           or else not (Ada.Strings.Fixed.Head (Rest, 4) = "-lc "
                        or else Ada.Strings.Fixed.Head (Rest, 3) = "-c ")
         then
            return Command;
         end if;
         declare
            Inner : constant String :=
              Rest (Ada.Strings.Fixed.Index (Rest, " ") + 1 .. Rest'Last);
         begin
            if Inner'Length > 1
              and then Inner (Inner'First) in '"' | '''
              and then Inner (Inner'Last) = Inner (Inner'First)
            then
               return Inner (Inner'First + 1 .. Inner'Last - 1);
            end if;
            return Inner;
         end;
      end;
   end Unwrapped;

   --  The action of the tool Name, given the command and the file it was
   --  called with, and whether it is a tool that runs, edits or reads.
   function Action_Of
     (Name, Command, Path : String; Runs, Edits, Reads : Boolean)
      return String is
   begin
      if Runs and then Command /= "" then
         return "running " & Command;
      elsif Edits and then Path /= "" then
         return "editing " & Path;
      elsif Reads and then Path /= "" then
         return "reading " & Path;
      end if;
      return Name;
   end Action_Of;

   function Either (First, Second : String) return String is
     (if First /= "" then First else Second);

   --  The action of Block, a block of one of Claude's messages.
   function Claude_Call (Block : JSON.Value) return String is
      Name  : constant String := Text_Member (Block, "name");
      Input : constant JSON.Value := Object_Member (Block, "input");
   begin
      if Text_Member (Block, "type") /= "tool_use" or else Name = "" then
         return "";
      end if;
      return
        Action_Of
          (Name    => Name,
           Command => Text_Member (Input, "command"),
           Path    => Text_Member (Input, "file_path"),
           Runs    => Name = "Bash",
           Edits   => Name in "Edit" | "Write",
           Reads   => Name = "Read");
   end Claude_Call;

   --  The action of Item, an item of Codex.
   function Codex_Call (Item : JSON.Value) return String is
      What    : constant String := Text_Member (Item, "type");
      Command : constant String := Text_Member (Item, "command");
      Changes : constant JSON.Value := Object_Member (Item, "changes");
   begin
      if What = "command_execution" and then Command /= "" then
         return "running " & Unwrapped (Command);
      elsif What = "file_change"
        and then JSON.Kind_Of (Changes) = JSON.JSON_Array
        and then JSON.Length (Changes) > 0
        and then Text_Member (JSON.Element (Changes, 1), "path") /= ""
      then
         return
           "editing " & Text_Member (JSON.Element (Changes, 1), "path");
      end if;
      return "";
   end Codex_Call;

   --  The action of Part, the part of one of OpenCode's `tool_use` lines.
   function Opencode_Call (Part : JSON.Value) return String is
      Name  : constant String := Text_Member (Part, "tool");
      Input : constant JSON.Value :=
        Object_Member (Object_Member (Part, "state"), "input");
   begin
      return
        Action_Of
          (Name    => Name,
           Command => Text_Member (Input, "command"),
           Path    =>
             Either
               (Text_Member (Input, "filePath"), Text_Member (Input, "path")),
           Runs    => Name in "bash" | "shell",
           Edits   => Name in "edit" | "write" | "patch",
           Reads   => Name = "read");
   end Opencode_Call;

   function Short_Line (Text : String) return String
   is (Cut (One_Line (Text)));

   function Of_Call
     (Harness : Harnesses.Harness_Kind; Call : JSON.Value) return String
   is (Short_Line
         (case Harness is
            when Harnesses.Claude   => Claude_Call (Call),
            when Harnesses.Codex    => Codex_Call (Call),
            when Harnesses.Opencode => Opencode_Call (Call)));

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
         Kind : constant String := Text_Member (Event, "type");
      begin
         case Harness is
            when Harnesses.Claude   =>
               if Kind = "assistant" then
                  declare
                     Content : constant JSON.Value :=
                       Object_Member
                         (Object_Member (Event, "message"), "content");
                  begin
                     if JSON.Kind_Of (Content) = JSON.JSON_Array then
                        for I in 1 .. JSON.Length (Content) loop
                           Note (JSON.Element (Content, I));
                        end loop;
                     end if;
                  end;
               end if;

            when Harnesses.Codex    =>
               if Kind in "item.started" | "item.completed" then
                  Note (Object_Member (Event, "item"));
               end if;

            when Harnesses.Opencode =>
               if Kind = "tool_use" then
                  Note (Object_Member (Event, "part"));
               end if;
         end case;
      end Read;
   begin
      Json_Lines.For_Each_Line (Text, Read'Access);
      return To_String (Last);
   end Of_Transcript;

end Synapse.Pipeline.Last_Actions;
