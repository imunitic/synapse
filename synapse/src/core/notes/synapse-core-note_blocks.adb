with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

with Synapse.Core.JSON.Builders;
with Synapse.Core.Note_Model;
with Synapse.Core.Note_Text;
with Synapse.Core.Prose;
with Synapse.Core.Text_Lists;
with Synapse.Core.Wikilinks;

package body Synapse.Core.Note_Blocks is

   use Ada.Strings.Unbounded;
   use type Prose.Line_Kind;

   LF : constant Character := Character'Val (10);
   CR : constant Character := Character'Val (13);
   HT : constant Character := Character'Val (9);

   package Line_Vectors is new
     Ada.Containers.Vectors (Positive, Unbounded_String);

   type Block_Kind is
     (Paragraph, Heading, Quote, Table_Row, Code, List_Item, Task_Item);

   function Kind_Name (Kind : Block_Kind) return String
   is (case Kind is
         when Paragraph => "paragraph",
         when Heading   => "heading",
         when Quote     => "quote",
         when Table_Row => "table_row",
         when Code      => "code",
         when List_Item => "list_item",
         when Task_Item => "task_item");

   type Block is record
      Kind    : Block_Kind;
      Text    : Unbounded_String;
      First   : Positive;  --  index of its first line in the body
      Last    : Positive;  --  index of its last non-blank line
      Section : Unbounded_String;
      Depth   : Natural := 0;
      Checked : Boolean := False;
   end record;

   package Block_Vectors is new Ada.Containers.Vectors (Positive, Block);

   type Section is record
      Path  : Unbounded_String;
      Line  : Positive;  --  index of its heading line in the body
      First : Positive;  --  index of its first content line
      Last  : Natural;   --  index of its last content line
   end record;

   package Section_Vectors is new Ada.Containers.Vectors (Positive, Section);

   ---------------------------------------------------------------------------
   --  Lines
   ---------------------------------------------------------------------------

   --  The lines of Text split at line feeds, each without a trailing CR.
   function Split_Lines (Text : String) return Line_Vectors.Vector is
      Result : Line_Vectors.Vector;
      Start  : Positive := Text'First;
   begin
      for I in Text'First .. Text'Last + 1 loop
         if I > Text'Last or else Text (I) = LF then
            declare
               Raw : constant String := Text (Start .. I - 1);
            begin
               Result.Append
                 (To_Unbounded_String
                    (if Raw'Length > 0 and then Raw (Raw'Last) = CR
                     then Raw (Raw'First .. Raw'Last - 1)
                     else Raw));
            end;
            Start := I + 1;
         end if;
      end loop;
      return Result;
   end Split_Lines;

   --  How many characters of indentation (spaces and tabs) Line starts with.
   function Indent_Length (Line : String) return Natural is
      Count : Natural := 0;
   begin
      for C of Line loop
         exit when C not in ' ' | HT;
         Count := Count + 1;
      end loop;
      return Count;
   end Indent_Length;

   --  The depth of an indentation: 1 for every 2 spaces or 1 tab.
   function Depth_Of (Line : String) return Natural is
      Spaces : Natural := 0;
      Tabs   : Natural := 0;
   begin
      for C of Line loop
         if C = ' ' then
            Spaces := Spaces + 1;
         elsif C = HT then
            Tabs := Tabs + 1;
         else
            exit;
         end if;
      end loop;
      return Tabs + Spaces / 2;
   end Depth_Of;

   --  Line without its indentation.
   function Unindented (Line : String) return String
   is (Line (Line'First + Indent_Length (Line) .. Line'Last));

   --  Whether Line, its indentation set aside, starts with a list marker.
   function Is_Marker_Line (Line : String) return Boolean
   is (Prose.Kind_Of_Line (Unindented (Line)) = Prose.List_Item);

   --  The length of the list marker that starts Item: `- `, `* `, `+ `, or
   --  digits, `.` or `)` and a space. Item starts with one.
   function Marker_Length (Item : String) return Positive is
      I : Positive := Item'First;
   begin
      if Item (Item'First) in '-' | '*' | '+' then
         return 2;
      end if;
      while Item (I) in '0' .. '9' loop
         I := I + 1;
      end loop;
      return I - Item'First + 2;
   end Marker_Length;

   function Has_Prefix (S, Prefix : String) return Boolean
   is (S'Length >= Prefix'Length
       and then S (S'First .. S'First + Prefix'Length - 1) = Prefix);

   --  S without leading and trailing spaces, tabs, CRs and line feeds.
   function Trim (S : String) return String is
      First : Natural := S'First;
      Last  : Natural := S'Last;
   begin
      while First <= Last and then S (First) in ' ' | HT | CR | LF loop
         First := First + 1;
      end loop;
      while Last >= First and then S (Last) in ' ' | HT | CR | LF loop
         Last := Last - 1;
      end loop;
      return S (First .. Last);
   end Trim;

   ---------------------------------------------------------------------------
   --  Parsing
   ---------------------------------------------------------------------------

   procedure Parse
     (Body_Text : String;
      Lines     : out Line_Vectors.Vector;
      Blocks    : out Block_Vectors.Vector;
      Sections  : out Section_Vectors.Vector)
   is
      --  The headings below the H1 that the current line is under.
      type Open_Heading is record
         Level : Positive;
         Title : Unbounded_String;
      end record;
      package Heading_Stacks is new
        Ada.Containers.Vectors (Positive, Open_Heading);
      Stack : Heading_Stacks.Vector;

      Current_Section : Unbounded_String;
      Section_Open    : Boolean := False;
      I               : Positive := 1;
      N               : Natural;

      function Line_At (Index : Positive) return String
      is (To_String (Lines (Index)));

      function Kind_At (Index : Positive) return Prose.Line_Kind
      is (Prose.Kind_Of_Line (Line_At (Index)));

      procedure Add (Item : Block) is
      begin
         Blocks.Append (Item);
      end Add;

      procedure Close_Section (Before : Positive) is
      begin
         if Section_Open then
            Sections (Sections.Last_Index).Last := Before - 1;
            Section_Open := False;
         end if;
      end Close_Section;

      procedure On_Heading (Level : Positive; Title : String) is
         Path : Unbounded_String;
      begin
         Close_Section (I);
         if Level = 1 then
            Stack.Clear;
            Current_Section := Null_Unbounded_String;
         else
            while not Stack.Is_Empty
              and then Stack.Last_Element.Level >= Level
            loop
               Stack.Delete_Last;
            end loop;
            Stack.Append (Open_Heading'(Level, To_Unbounded_String (Title)));
            for K in 1 .. Natural (Stack.Length) loop
               if K > 1 then
                  Append (Path, "::");
               end if;
               Append (Path, Stack (K).Title);
            end loop;
            Current_Section := Path;
            Sections.Append
              (Section'(Path => Path, Line => I, First => I + 1, Last => I));
            Section_Open := True;
         end if;
         Add
           ((Kind    => Heading,
             Text    => To_Unbounded_String (Title),
             First   => I,
             Last    => I,
             Section => Current_Section,
             others  => <>));
      end On_Heading;

      --  A list or task item from line I, at column zero or indented.
      procedure On_List_Item is
         Raw    : constant String := Line_At (I);
         Item   : constant String := Unindented (Raw);
         Rest   : constant String :=
           Item (Item'First + Marker_Length (Item) .. Item'Last);
         Is_Task : constant Boolean :=
           Item (Item'First) in '-' | '*' | '+'
           and then (Has_Prefix (Rest, "[ ] ")
                     or else Has_Prefix (Rest, "[x] ")
                     or else Has_Prefix (Rest, "[X] "));
         Text   : Unbounded_String :=
           To_Unbounded_String
             (if Is_Task then Rest (Rest'First + 4 .. Rest'Last) else Rest);
         Last   : Positive := I;
         J      : Positive := I + 1;
      begin
         while J <= N loop
            declare
               Kind : constant Prose.Line_Kind := Kind_At (J);
            begin
               if Kind = Prose.Blank then
                  null;
               elsif Kind = Prose.Indented
                 and then not Is_Marker_Line (Line_At (J))
               then
                  Append (Text, " ");
                  Append (Text, Unindented (Line_At (J)));
                  Last := J;
               else
                  exit;
               end if;
            end;
            J := J + 1;
         end loop;
         Add
           ((Kind    => (if Is_Task then Task_Item else List_Item),
             Text    => Text,
             First   => I,
             Last    => Last,
             Section => Current_Section,
             Depth   => Depth_Of (Raw),
             Checked => Is_Task and then Rest (Rest'First + 1) /= ' '));
         I := Last + 1;
      end On_List_Item;

      --  A run of consecutive lines of Kind from line I, joined with one
      --  space; a quote line without its `>` and one space after it.
      procedure On_Run (Kind : Prose.Line_Kind; Result : Block_Kind) is
         Text : Unbounded_String;
         J    : Positive := I;
      begin
         while J <= N and then Kind_At (J) = Kind loop
            declare
               Line : constant String := Line_At (J);
               Part : constant String :=
                 (if Result = Quote
                  then (if Has_Prefix (Line, "> ")
                        then Line (Line'First + 2 .. Line'Last)
                        else Line (Line'First + 1 .. Line'Last))
                  else Line);
            begin
               if J > I then
                  Append (Text, " ");
               end if;
               Append (Text, Part);
            end;
            J := J + 1;
         end loop;
         Add
           ((Kind    => Result,
             Text    => Text,
             First   => I,
             Last    => J - 1,
             Section => Current_Section,
             others  => <>));
         I := J;
      end On_Run;

      --  Fenced code from the fence at line I to its closing fence, or to
      --  the end of the body.
      procedure On_Code is
         Text : Unbounded_String;
         J    : Positive := I + 1;
         Last : Positive := I;
      begin
         while J <= N and then Kind_At (J) /= Prose.Fence loop
            if J > I + 1 then
               Append (Text, LF);
            end if;
            Append (Text, Lines (J));
            if Kind_At (J) /= Prose.Blank then
               Last := J;
            end if;
            J := J + 1;
         end loop;
         if J <= N then
            Last := J;
         end if;
         Add
           ((Kind    => Code,
             Text    => Text,
             First   => I,
             Last    => Last,
             Section => Current_Section,
             others  => <>));
         I := J + 1;
      end On_Code;
   begin
      Lines := Split_Lines (Body_Text);
      Blocks.Clear;
      Sections.Clear;
      N := Natural (Lines.Length);

      while I <= N loop
         case Kind_At (I) is
            when Prose.Blank =>
               I := I + 1;

            when Prose.Fence =>
               On_Code;

            when Prose.Heading =>
               declare
                  Line  : constant String := Line_At (I);
                  Level : constant Natural := Note_Text.Heading_Level (Line);
               begin
                  if Level > 0 then
                     declare
                        Title : constant Note_Text.Span :=
                          Note_Text.Heading_Title (Line, Level);
                     begin
                        On_Heading
                          (Level,
                           Line (Line'First + Title.First
                                 .. Line'First + Title.Stop - 1));
                     end;
                  end if;
               end;
               I := I + 1;

            when Prose.Quote =>
               On_Run (Prose.Quote, Quote);

            when Prose.Table_Row =>
               Add
                 ((Kind    => Table_Row,
                   Text    => Lines (I),
                   First   => I,
                   Last    => I,
                   Section => Current_Section,
                   others  => <>));
               I := I + 1;

            when Prose.List_Item =>
               On_List_Item;

            when Prose.Indented =>
               if Is_Marker_Line (Line_At (I)) then
                  On_List_Item;
               else
                  I := I + 1;
               end if;

            when Prose.Paragraph_Line =>
               On_Run (Prose.Paragraph_Line, Paragraph);
         end case;
      end loop;
      Close_Section (N + 1);
   end Parse;

   ---------------------------------------------------------------------------
   --  JSON
   ---------------------------------------------------------------------------

   function JSON_String (S : String) return JSON.Value
   is (JSON.Make_String (Note_Model.Lossy (S)));

   --  The runs of characters of Text that are not a space, tab or line feed.
   function Word_Count (Text : String) return Natural is
      Count   : Natural := 0;
      In_Word : Boolean := False;
   begin
      for C of Text loop
         if C in ' ' | HT | LF then
            In_Word := False;
         elsif not In_Word then
            In_Word := True;
            Count := Count + 1;
         end if;
      end loop;
      return Count;
   end Word_Count;

   --  The normalized targets of the wikilinks of Raw, each once, in order.
   function Links_JSON (Raw : String) return JSON.Value is
      Seen  : Text_Lists.Vector;
      Items : JSON.Builders.Value_Lists.Vector;
   begin
      for Target of Wikilinks.Extract (Raw) loop
         declare
            Name : constant String :=
              Wikilinks.Normalize_Target (To_String (Target));
         begin
            if Name'Length > 0
              and then not Seen.Contains (To_Unbounded_String (Name))
            then
               Seen.Append (To_Unbounded_String (Name));
               Items.Append (JSON_String (Name));
            end if;
         end;
      end loop;
      return JSON.Builders.To_Array (Items);
   end Links_JSON;

   --  Lines First .. Last joined with line feeds.
   function Joined
     (Lines : Line_Vectors.Vector; First, Last : Natural) return String
   is
      Result : Unbounded_String;
   begin
      for K in First .. Last loop
         if K > First then
            Append (Result, LF);
         end if;
         Append (Result, Lines (K));
      end loop;
      return To_String (Result);
   end Joined;

   function Line_Number (First_Line, Index : Positive) return JSON.Value
   is (JSON.Make_Integer (Long_Long_Integer (First_Line + Index - 1)));

   function Blocks_JSON
     (Body_Text : String; First_Line : Positive) return JSON.Value
   is
      Lines    : Line_Vectors.Vector;
      Blocks   : Block_Vectors.Vector;
      Sections : Section_Vectors.Vector;
      Items    : JSON.Builders.Value_Lists.Vector;
   begin
      Parse (Body_Text, Lines, Blocks, Sections);
      for B of Blocks loop
         declare
            use JSON.Builders;
            Members : Member_Lists.Vector;
            Text    : constant String := To_String (B.Text);
         begin
            Add (Members, "kind", JSON_String (Kind_Name (B.Kind)));
            Add (Members, "text", JSON_String (Text));
            Add (Members, "line", Line_Number (First_Line, B.First));
            Add (Members, "lines",
                 JSON.Make_Integer (Long_Long_Integer (B.Last - B.First + 1)));
            Add (Members, "section", JSON_String (To_String (B.Section)));
            Add (Members, "words",
                 JSON.Make_Integer (Long_Long_Integer (Word_Count (Text))));
            Add (Members, "links",
                 Links_JSON (Joined (Lines, B.First, B.Last)));
            if B.Kind in List_Item | Task_Item then
               Add (Members, "depth",
                    JSON.Make_Integer (Long_Long_Integer (B.Depth)));
            end if;
            if B.Kind = Task_Item then
               Add (Members, "checked", JSON.Make_Boolean (B.Checked));
            end if;
            Items.Append (To_Object (Members));
         end;
      end loop;
      return JSON.Builders.To_Array (Items);
   end Blocks_JSON;

   function Sections_JSON
     (Body_Text : String; First_Line : Positive) return JSON.Value
   is
      Lines    : Line_Vectors.Vector;
      Blocks   : Block_Vectors.Vector;
      Sections : Section_Vectors.Vector;
      Seen     : Text_Lists.Vector;
      Members  : JSON.Builders.Member_Lists.Vector;
   begin
      Parse (Body_Text, Lines, Blocks, Sections);
      for S of Sections loop
         if not Seen.Contains (S.Path) then
            Seen.Append (S.Path);
            declare
               use JSON.Builders;
               Fields : Member_Lists.Vector;
               Text   : constant String :=
                 Trim (Joined (Lines, S.First, S.Last));
            begin
               Add (Fields, "text", JSON_String (Text));
               Add (Fields, "line", Line_Number (First_Line, S.Line));
               Add (Fields, "words",
                    JSON.Make_Integer (Long_Long_Integer (Word_Count (Text))));
               Add (Fields, "links", Links_JSON (Text));
               Add (Members, To_String (S.Path), To_Object (Fields));
            end;
         end if;
      end loop;
      return JSON.Builders.To_Object (Members);
   end Sections_JSON;

end Synapse.Core.Note_Blocks;
