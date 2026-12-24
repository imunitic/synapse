with Ada.Calendar.Formatting;
with Ada.Containers;
with Ada.Directories;
with Ada.IO_Exceptions;
with Ada.Strings.Fixed;

with Synapse.Adapters.Conf_Files;
with Synapse.Adapters.Projects;
with Synapse.Brain.Texts;
with Synapse.Core.Node_Path;
with Synapse.Core.Node_Query;
with Synapse.Core.Note_Model;
with Synapse.Core.Note_Text;
with Synapse.Core.Prose;

package body Synapse.Brain.Vault_Source is

   use Ada.Strings.Unbounded;
   use type Ada.Containers.Count_Type;

   package Note_Model renames Synapse.Core.Note_Model;

   Index_Note : constant String := "Index.md";

   function Is_Item (Locator : String) return Boolean is
     (Core.Node_Path.Is_Safe (Locator)
      and then Locator'Length > 3
      and then Locator (Locator'Last - 2 .. Locator'Last) = ".md"
      and then Locator /= Index_Note
      and then Locator (Locator'First) /= '.'
      and then Ada.Strings.Fixed.Index (Locator, "/.") = 0);

   --  When the note was last changed, or "" when it is gone.
   function Change_Time (S : Vault_Source; Locator : String) return String is
   begin
      declare
         Stamp : String :=
           Ada.Calendar.Formatting.Image
             (Ada.Directories.Modification_Time
                (To_String (S.Vault) & "/" & Locator),
              Time_Zone => 0);
      begin
         Stamp (Stamp'First + 10) := 'T';
         return Stamp & "Z";
      end;
   exception
      when Ada.IO_Exceptions.Name_Error =>
         return "";
   end Change_Time;

   --  A frontmatter field that is one string or number, or "".
   function Field (Note, Name : String) return String is
      Found : constant Note_Model.Lookup :=
        Note_Model.Lookup_Field (Note, Name);
   begin
      if not Found.Found then
         return "";
      end if;
      case Found.Value.Kind is
         when Note_Model.String_Field  =>
            return To_String (Found.Value.Text);

         when Note_Model.Integer_Field =>
            return
              Ada.Strings.Fixed.Trim
                (Found.Value.Number'Image, Ada.Strings.Left);

         when others                   =>
            return "";
      end case;
   end Field;

   function Id_Of (Note : String) return String is
      Note_Id : constant String := Field (Note, "note_id");
   begin
      return (if Note_Id /= "" then Note_Id else Field (Note, "task_id"));
   end Id_Of;

   function Title_Of (Note, Locator : String) return String is
      Title : constant String              := Field (Note, "title");
      Stem  : constant Core.Note_Text.Span :=
        Core.Note_Text.Filename_Stem (Locator);
   begin
      return
        (if Title /= "" then Title
         else
           Locator
             (Locator'First + Stem.First .. Locator'First + Stem.Stop - 1));
   end Title_Of;

   function Link_To (Note : String) return String is
      Result : Unbounded_String := To_Unbounded_String ("synapse://note/");
   begin
      for C of Note loop
         if C = ' ' then
            Append (Result, "%20");
         else
            Append (Result, C);
         end if;
      end loop;
      return To_String (Result);
   end Link_To;

   function Topic_Of
     (S : Vault_Source; Note, Id : String) return String
   is
      Named  : constant String  := Field (Note, "project");
      Hyphen : constant Natural :=
        Ada.Strings.Fixed.Index (Id, "-", Ada.Strings.Backward);
   begin
      if Named /= "" then
         return Named;
      end if;
      if Hyphen > 0 then
         for P of S.Projects loop
            if P.Prefix = Id (Id'First .. Hyphen - 1) then
               return To_String (P.Prefix);
            end if;
         end loop;
      end if;
      return General;
   end Topic_Of;

   procedure Open
     (S    : in out Vault_Source;
      Vars : not null access Ports.Variables.Variables'Class;
      Ok   : out Boolean)
   is
      Dir : constant Adapters.Conf_Files.Maybe_Path :=
        Adapters.Conf_Files.Vault_Dir (Vars.all);
   begin
      Ok := False;
      if Dir.Found then
         S.Vault    := Dir.Value;
         S.Projects := Adapters.Projects.Known (Vars.all);
         Adapters.Store_Resolve.Resolve
           (S.Stack, Vars, To_String (Dir.Value), Namespace => "", Prog => "",
            Spawner => null, Valid => Ok);
      end if;
   end Open;

   overriding
   function Changed_Since
     (S : in out Vault_Source; Since : String) return Port.Changes
   is
      Result : Port.Changes;
      Timed  : Boolean;
      Start  : Long_Long_Integer;

      function Is_Later (Stamp : String) return Boolean is
         Valid   : Boolean;
         Seconds : Long_Long_Integer;
      begin
         Core.Note_Text.Parse_Instant_Seconds (Stamp, Valid, Seconds);
         return not Timed or else (Valid and then Seconds >= Start);
      end Is_Later;
   begin
      Core.Note_Text.Parse_Instant_Seconds (Since, Timed, Start);
      for Node of Adapters.Store_Resolve.Store (S.Stack).List loop
         declare
            Locator : constant String := To_String (Node);
            Stamp   : constant String :=
              (if Is_Item (Locator) then Change_Time (S, Locator) else "");
         begin
            if Stamp /= "" then
               Result.Present.Include (Locator);
               if Is_Later (Stamp) then
                  declare
                     It : constant Port.Maybe_Item := S.Describe (Locator);
                  begin
                     if It.Found then
                        Result.Changed.Append (It.Value);
                     else
                        Result.Present.Exclude (Locator);
                     end if;
                  end;
               end if;
            end if;
         end;
      end loop;
      return Result;
   end Changed_Since;

   overriding
   function Read
     (S : in out Vault_Source; Locator : String) return Port.Maybe_Text is
     (if Is_Item (Locator)
      then Adapters.Store_Resolve.Store (S.Stack).Read (Locator)
      else (Found => False));

   --  The first sentences of a note without its frontmatter, or "".
   function Opening_Of (Text : String; Most : Positive) return String is

      --  Where a line stands. Preamble is before the first heading.
      type Part is (Preamble, Lead, Summary, Rest);

      Seen     : array (Part) of Boolean :=
        [Preamble => True, others => False];
      Found    : array (Part) of Unbounded_String;
      Now      : Part := Preamble;
      Run      : Unbounded_String;
      In_Fence : Boolean := False;

      procedure End_Run is
      begin
         if Found (Now) = "" then
            Found (Now) :=
              To_Unbounded_String
                (Texts.First_Sentences (To_String (Run), Most));
         end if;
         Run := Null_Unbounded_String;
      end End_Run;

      procedure Enter (Heading : String) is
         Level : constant Natural := Core.Note_Text.Heading_Level (Heading);
      begin
         if Level = 0 or else (Now = Summary and then Level > 2) then
            return;
         end if;
         declare
            Title : constant Core.Note_Text.Span :=
              Core.Note_Text.Heading_Title (Heading, Level);
         begin
            if Level = 1 and then not Seen (Lead) then
               Now := Lead;
            elsif Level = 2
              and then not Seen (Summary)
              and then
                Heading
                  (Heading'First + Title.First
                   .. Heading'First + Title.Stop - 1)
                = "Summary"
            then
               Now := Summary;
            else
               Now := Rest;
            end if;
         end;
         Seen (Now) := True;
      end Enter;

      procedure Take (Line : String) is
         use all type Core.Prose.Line_Kind;
         Kind : constant Core.Prose.Line_Kind :=
           Core.Prose.Kind_Of_Line (Line);
      begin
         if Kind = Paragraph_Line and then not In_Fence then
            if Run /= "" then
               Append (Run, " ");
            end if;
            Append (Run, Ada.Strings.Fixed.Trim (Line, Ada.Strings.Right));
            return;
         end if;
         End_Run;
         if Kind = Fence then
            In_Fence := not In_Fence;
         elsif Kind = Heading and then not In_Fence then
            Enter (Line);
         end if;
      end Take;

      LF    : constant String := [1 => Character'Val (10)];
      CR    : constant Character := Character'Val (13);
      First : Positive := Text'First;
      Stop  : Natural;
   begin
      while First <= Text'Last loop
         Stop := Ada.Strings.Fixed.Index (Text, LF, First);
         if Stop = 0 then
            Stop := Text'Last + 1;
         end if;
         Take
           (if Stop > First and then Text (Stop - 1) = CR
            then Text (First .. Stop - 2)
            else Text (First .. Stop - 1));
         First := Stop + 1;
      end loop;
      End_Run;
      return
        To_String
          (Found
             (if Seen (Summary) then Summary
              elsif Seen (Lead) then Lead
              else Preamble));
   end Opening_Of;

   overriding
   function Opening
     (S : in out Vault_Source; Locator : String; Most : Positive)
      return Port.Maybe_Text
   is
      Note  : constant Port.Maybe_Text := S.Read (Locator);
      First : constant String          :=
        (if Note.Found
         then
           Opening_Of
             (Core.Node_Query.Body_After_Frontmatter (To_String (Note.Value)),
              Most)
         else "");
   begin
      return
        (if First = "" then (Found => False)
         else (Found => True, Value => To_Unbounded_String (First)));
   end Opening;

   overriding
   function Search
     (S : in out Vault_Source; Query : String; Limit : Positive)
      return Port.Item_Vectors.Vector
   is
      Result : Port.Item_Vectors.Vector;
   begin
      for Hit of Adapters.Store_Resolve.Store (S.Stack).Search (Query) loop
         exit when Result.Length = Ada.Containers.Count_Type (Limit);
         declare
            It : constant Port.Maybe_Item :=
              S.Describe (To_String (Hit.Node));
         begin
            if It.Found then
               Result.Append (It.Value);
            end if;
         end;
      end loop;
      return Result;
   end Search;

   overriding
   function Describe
     (S : in out Vault_Source; Locator : String) return Port.Maybe_Item
   is
      Found : constant Port.Maybe_Text := S.Read (Locator);
      Stamp : constant String          :=
        (if Found.Found then Change_Time (S, Locator) else "");
   begin
      if Stamp = "" then
         return (Found => False);
      end if;
      declare
         Note : constant String := To_String (Found.Value);
         Id   : constant String := Id_Of (Note);
      begin
         return
           (Found => True,
            Value =>
              (Id      => To_Unbounded_String (Id),
               Title   => To_Unbounded_String (Title_Of (Note, Locator)),
               Link    =>
                 To_Unbounded_String
                   (Link_To (if Id /= "" then Id else Locator)),
               Topic   => To_Unbounded_String (Topic_Of (S, Note, Id)),
               Locator => To_Unbounded_String (Locator),
               Changed => To_Unbounded_String (Stamp)));
      end;
   end Describe;

   --  Adds the ticket numbers in Title to Names, each once.
   procedure Add_Tickets
     (Title : String; Names : in out Port.Name_Vectors.Vector)
   is
      subtype Capital is Character range 'A' .. 'Z';
      subtype Digit is Character range '0' .. '9';

      --  Part of a word, the bytes of a letter outside ASCII included.
      function In_Word (C : Character) return Boolean is
        (C in Capital | Digit | 'a' .. 'z'
         or else C >= Character'Val (16#80#));

      function Is_Standard (Letters : String) return Boolean is
        (Letters in "UTF" | "SHA" | "ISO" | "RFC");

      First : Positive := Title'First;
      Last  : Natural;
      Stop  : Natural;
   begin
      while First <= Title'Last loop
         --  First .. Last is a run of capitals, Last + 2 .. Stop the digits.
         Last := First - 1;
         while Last < Title'Last and then Title (Last + 1) in Capital loop
            Last := Last + 1;
         end loop;
         Stop := Last + 1;
         if Last > First
           and then
             (First = Title'First or else not In_Word (Title (First - 1)))
           and then Last < Title'Last
           and then Title (Last + 1) = '-'
         then
            while Stop < Title'Last and then Title (Stop + 1) in Digit loop
               Stop := Stop + 1;
            end loop;
            if Stop > Last + 1
              and then
                (Stop = Title'Last or else not In_Word (Title (Stop + 1)))
              and then not Is_Standard (Title (First .. Last))
            then
               declare
                  Ticket : constant Port.Name :=
                    (Port.Exact, To_Unbounded_String (Title (First .. Stop)));
               begin
                  if not Names.Contains (Ticket) then
                     Names.Append (Ticket);
                  end if;
               end;
            end if;
         end if;
         First := Stop + 1;
      end loop;
   end Add_Tickets;

   overriding
   function Names
     (S : in out Vault_Source; Locator : String)
      return Port.Name_Vectors.Vector
   is
      It     : constant Port.Maybe_Item := S.Describe (Locator);
      Result : Port.Name_Vectors.Vector;
   begin
      if It.Found then
         if It.Value.Id /= "" then
            Result.Append (Port.Name'(Port.Exact, It.Value.Id));
         end if;
         Add_Tickets (To_String (It.Value.Title), Result);
         Result.Append (Port.Name'(Port.Descriptive, It.Value.Title));
      end if;
      return Result;
   end Names;

end Synapse.Brain.Vault_Source;
