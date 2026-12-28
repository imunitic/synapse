with Ada.Characters.Latin_1;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Core.String_Match;

package body Synapse.Brain.Agents.Situations is

   use Ada.Strings.Unbounded;
   use Synapse.Core.String_Match;

   LF : constant Character := Ada.Characters.Latin_1.LF;

   --  The words of Text between blanks.
   function Split (Text : String) return Core.Text_Lists.Vector is
      Result : Core.Text_Lists.Vector;
      Start  : Positive := Text'First;
   begin
      for I in Text'First .. Text'Last + 1 loop
         if I > Text'Last or else Text (I) = ' ' then
            if I > Start then
               Result.Append (To_Unbounded_String (Text (Start .. I - 1)));
            end if;
            Start := I + 1;
         end if;
      end loop;
      return Result;
   end Split;

   --  Whether one command, given as its words, is one of Own, or with Known
   --  one that is known not to be taken back.
   function Is_Final
     (Words, Own : Core.Text_Lists.Vector; Known : Boolean := True)
      return Boolean is

      Next : Positive := 1;   --  the first word not looked at yet

      function At_End return Boolean is (Next > Natural (Words.Length));

      function Word return String is (To_String (Words (Next)));

      function Is_Option return Boolean is (Starts_With (Word, "-"));

      --  Goes past what can stand before the name of a program.
      procedure Skip_To_Program is
      begin
         while not At_End
           and then (Is_Option
                     or else Ada.Strings.Fixed.Index (Word, "=") > 0
                     or else Word in "sudo" | "env" | "time" | "nohup"
                       | "command" | "exec" | "xargs" | "if" | "then"
                       | "else" | "do" | "while" | "{" | "!")
         loop
            Next := Next + 1;
         end loop;
      end Skip_To_Program;

      --  Whether the option takes the word after it as its value; of those
      --  that stand before a subcommand.
      function Takes_Value (Option : String) return Boolean is
        (Option in "-C" | "-c" | "--git-dir" | "--work-tree"
           | "-n" | "--namespace" | "--context" | "--kube-context"
           | "--kubeconfig" | "--as" | "--kube-as-user" | "-s" | "--server"
           | "--token" | "-R" | "--repo" | "--prefix");

      --  The next word that is no option, or "".
      function Subcommand return String is
      begin
         while not At_End and then Is_Option loop
            Next := Next + (if Takes_Value (Word) then 2 else 1);
         end loop;
         if At_End then
            return "";
         end if;
         Next := Next + 1;
         return To_String (Words (Next - 1));
      end Subcommand;

      function Has_Option (Option : String) return Boolean is
        (for some I in Next .. Natural (Words.Length) => Words (I) = Option);

      function Git return Boolean is
         Name : constant String := Subcommand;
      begin
         return
           Name in "push" | "clean" | "rebase"
           or else (Name = "reset" and then Has_Option ("--hard"))
           or else (Name = "branch" and then Has_Option ("-D"))
           or else (Name = "worktree" and then Subcommand = "remove");
      end Git;

      function Gh return Boolean is
         Name : constant String := Subcommand;
      begin
         return
           Name = "release"
           or else (Name = "pr" and then Subcommand = "merge");
      end Gh;

      --  Whether the command is Named, one of Own. Next is behind the
      --  program, and is there again afterwards.
      function Is_Named (Program, Named : String) return Boolean is
         Wanted : constant Core.Text_Lists.Vector := Split (Named);
         First  : constant Positive := Next;
         Result : Boolean :=
           not Wanted.Is_Empty and then Wanted (1) = Program;
      begin
         for I in 2 .. Natural (Wanted.Length) loop
            exit when not Result;
            Result :=
              (if Starts_With (To_String (Wanted (I)), "-")
               then (for some J in First .. Natural (Words.Length) =>
                       Words (J) = Wanted (I))
               else Subcommand = To_String (Wanted (I)));
         end loop;
         Next := First;
         return Result;
      end Is_Named;

   begin
      Skip_To_Program;
      if At_End then
         return False;
      end if;
      declare
         Path    : constant String := Word;
         Slash   : constant Natural :=
           Ada.Strings.Fixed.Index (Path, "/", Ada.Strings.Backward);
         Program : constant String :=
           (if Slash = 0 then Path else Path (Slash + 1 .. Path'Last));
      begin
         Next := Next + 1;
         if (for some Named of Own => Is_Named (Program, To_String (Named)))
         then
            return True;
         elsif not Known then
            return False;
         end if;
         return
           (if Program = "rm" then True
            elsif Program = "git" then Git
            elsif Program = "gh" then Gh
            elsif Program in "oc" | "kubectl"
            then Subcommand in "delete" | "apply" | "patch" | "scale"
                   | "rollout"
            elsif Program = "helm"
            then Subcommand in "install" | "upgrade" | "uninstall"
                   | "rollback"
            elsif Program = "npm" then Subcommand = "publish"
            elsif Program = "synapse"
            then Subcommand in "vault-delete" | "vault-rename"
            else False);
      end;
   end Is_Final;

   --  The quote that closes the one at Open, or 0.
   function Closing (Text : String; Open : Positive) return Natural is
      I : Positive := Open + 1;
   begin
      while I <= Text'Last loop
         if Text (I) = Text (Open) then
            return I;
         end if;
         --  Between single quotes a backslash is a character like any other.
         I := I + (if Text (I) = '\' and then Text (Open) = '"' then 2 else 1);
      end loop;
      return 0;
   end Closing;

   function Commands_In (Text : String) return Command_Vectors.Vector is
      Result  : Command_Vectors.Vector;
      Words   : Core.Text_Lists.Vector;   --  of the command at I
      Word    : Unbounded_String;
      In_Word : Boolean := False;
      I       : Positive := Text'First;
      Close   : Natural;

      procedure Add (Part : String) is
      begin
         Append (Word, Part);
         In_Word := True;
      end Add;

      procedure End_Word is
      begin
         if In_Word then
            Words.Append (Word);
            Word := Null_Unbounded_String;
            In_Word := False;
         end if;
      end End_Word;

      procedure End_Command is
      begin
         End_Word;
         if not Words.Is_Empty then
            Result.Append (Words);
            Words.Clear;
         end if;
      end End_Command;

   begin
      while I <= Text'Last loop
         case Text (I) is
            when ' ' | Ada.Characters.Latin_1.HT | Ada.Characters.Latin_1.CR
            =>
               End_Word;

            when ';' | '&' | '|' | '(' | ')' | LF =>
               End_Command;

            when '\' =>
               I := I + 1;
               if I <= Text'Last then
                  if Text (I) = LF then
                     End_Word;
                  else
                     Add ([Text (I)]);
                  end if;
               end if;

            when '"' | ''' =>
               Close := Closing (Text, I);
               if Close = 0 then
                  Add ([Text (I)]);
               else
                  Add (Text (I + 1 .. Close - 1));
                  I := Close;
               end if;

            when '#' =>
               if In_Word then
                  Add ("#");
               else
                  while I < Text'Last and then Text (I + 1) /= LF loop
                     I := I + 1;
                  end loop;
               end if;

            when others =>
               Add ([Text (I)]);
         end case;
         I := I + 1;
      end loop;
      End_Command;
      return Result;
   end Commands_In;

   function Synapse_Calls (Text : String) return Command_Vectors.Vector is
      Result : Command_Vectors.Vector;
      Call   : Core.Text_Lists.Vector;

      function Is_Synapse (Word : String) return Boolean is
        (Word = "synapse"
         or else Ada.Strings.Fixed.Tail (Word, 8) = "/synapse");
   begin
      for Words of Commands_In (Text) loop
         for I in 1 .. Words.Last_Index - 1 loop
            if Is_Synapse (To_String (Words (I))) then
               Call.Clear;
               for J in I + 1 .. Words.Last_Index loop
                  Call.Append (Words (J));
               end loop;
               Result.Append (Call);
            end if;
         end loop;
      end loop;
      return Result;
   end Synapse_Calls;

   function Calls_Brain (Text : String) return Boolean is
     (for some Call of Synapse_Calls (Text) => Call (1) = "brain");

   function Note_Of (Call : Core.Text_Lists.Vector) return String is
      Given : constant String :=
        (if Natural (Call.Length) < 2 then "" else To_String (Call (2)));
   begin
      return
        (if Starts_With (Given, "-")
           or else Ada.Strings.Fixed.Index (Given, "$") > 0
         then ""
         else Given);
   end Note_Of;

   function Is_Irreversible
     (Command : String;
      Own     : Core.Text_Lists.Vector := Core.Text_Lists.Vectors.Empty_Vector)
      return Boolean is
     (for some Words of Commands_In (Command) => Is_Final (Words, Own));

   function Runs (Command, Named : String) return Boolean is
      Wanted : constant Core.Text_Lists.Vector :=
        [To_Unbounded_String (Named)];
   begin
      return
        (for some Words of Commands_In (Command) =>
           Is_Final (Words, Wanted, Known => False));
   end Runs;

end Synapse.Brain.Agents.Situations;
