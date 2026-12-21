with Ada.Characters.Latin_1;
with Ada.Strings.Fixed;
with Ada.Strings.Maps.Constants;
with Ada.Strings.Unbounded;

with Synapse.Core.JSON.Builders;
with Synapse.Core.Schema_Rules;

package body Synapse.Core.Schema_Summary is

   use Ada.Strings.Unbounded;
   use Synapse.Core.JSON;
   use Synapse.Core.JSON.Builders;

   LF : constant Character := Ada.Characters.Latin_1.LF;

   function "*" (Left : Natural; Right : Character) return String
   renames Ada.Strings.Fixed."*";

   ---------------------------------------------------------------------------
   --  Reading the schema document
   ---------------------------------------------------------------------------

   --  Key's member of the object V, or null when V is no object or lacks it.
   function Get (V : Value; Key : String) return Value is
     (if Kind_Of (V) = JSON_Object and then Has_Member (V, Key)
      then Member_Value (V, Key)
      else Null_Value);

   --  Key's member of V when it is a string, else "".
   function Text (V : Value; Key : String) return String is
     (if Kind_Of (Get (V, Key)) = JSON_String then As_String (Get (V, Key))
      else "");

   --  Key's member of V when it is a boolean, else Default.
   function Flag (V : Value; Key : String; Default : Boolean) return Boolean
   is (if Kind_Of (Get (V, Key)) = JSON_Boolean
       then As_Boolean (Get (V, Key))
       else Default);

   --  Item as words: a string as it is, anything else as JSON.
   function Image (Item : Value) return String is
     (if Kind_Of (Item) = JSON_String then As_String (Item)
      else To_String (Item));

   --  The string S, or null when it is empty.
   function String_Or_Null (S : String) return Value is
     (if S = "" then Null_Value else Make_String (S));

   function Trimmed (N : Long_Long_Integer) return String is
     (Ada.Strings.Fixed.Trim (Long_Long_Integer'Image (N), Ada.Strings.Both));

   --  The fields of Doc, an object of field name to rule.
   function Fields_Of (Doc : Value) return Value is
     (Get (Get (Doc, "frontmatter"), "fields"));

   --  The name of the field whose `role` is Role, or "".
   function Field_With_Role (Doc : Value; Role : String) return String is
      Fields : constant Value := Fields_Of (Doc);
   begin
      if Kind_Of (Fields) /= JSON_Object then
         return "";
      end if;
      for I in 1 .. Length (Fields) loop
         if Text (Member_At (Fields, I), "role") = Role then
            return Member_Key (Fields, I);
         end if;
      end loop;
      return "";
   end Field_With_Role;

   --  A section's title, or its title pattern when it has no title.
   function Section_Name (Section : Value) return String is
     (if Text (Section, "title") /= "" then Text (Section, "title")
      else Text (Section, "title_pattern"));

   --  The name of the first section, children included, whose `role` is
   --  Role, or "".
   function Section_With_Role (Sections : Value; Role : String) return String
   is
   begin
      if Kind_Of (Sections) /= JSON_Array then
         return "";
      end if;
      for I in 1 .. Length (Sections) loop
         declare
            Section : constant Value := Element (Sections, I);
            Inner   : constant String :=
              Section_With_Role (Get (Section, "children"), Role);
         begin
            if Text (Section, "role") = Role then
               return Section_Name (Section);
            elsif Inner /= "" then
               return Inner;
            end if;
         end;
      end loop;
      return "";
   end Section_With_Role;

   function Status_Value (Doc : Value) return Value is
      Field   : constant String := Field_With_Role (Doc, "status");
      Section : constant String :=
        Section_With_Role (Get (Get (Doc, "body"), "sections"), "status");
   begin
      if Field /= "" then
         return
           Make_Object
             ([1 => (Key => To_Unbounded_String ("field"),
                     Item => Make_String (Field))]);
      elsif Section /= "" then
         return
           Make_Object
             ([1 => (Key => To_Unbounded_String ("section"),
                     Item => Make_String (Section))]);
      end if;
      return Null_Value;
   end Status_Value;

   ---------------------------------------------------------------------------
   --  Fields in words
   ---------------------------------------------------------------------------

   --  The type of the field rule F, in words.
   function Type_Words (F : Value) return String is
   begin
      if Text (F, "role") /= "" then
         return Text (F, "role");
      elsif Text (F, "type") = "list" and then Text (F, "items") /= "" then
         return "list of " & Text (F, "items");
      elsif Text (F, "type") /= "" then
         return Text (F, "type");
      end if;
      return "any";
   end Type_Words;

   --  The items of the array Items as words, separated by ", ".
   function Joined (Items : Value) return String is
      Result : Unbounded_String;
   begin
      if Kind_Of (Items) /= JSON_Array then
         return Image (Items);
      end if;
      for I in 1 .. Length (Items) loop
         if I > 1 then
            Append (Result, ", ");
         end if;
         Append (Result, Image (Element (Items, I)));
      end loop;
      return To_String (Result);
   end Joined;

   --  The rules of the field Name with rule F in words, in a fixed order,
   --  with the ones the checks Doc derived from it.
   function Rules_Of (Doc : Value; Name : String; F : Value)
     return Value_Lists.Vector
   is
      Rules   : Value_Lists.Vector;
      Checks  : constant Value := Get (Doc, "checks");
      Derived : constant String := "from field " & Name;

      procedure Say (Words : String) is
      begin
         Rules.Append (Make_String (Words));
      end Say;
   begin
      if Has_Member (F, "enum") then
         Say ("one of " & Joined (Get (F, "enum")));
      end if;
      if Has_Member (F, "const") then
         Say ("always " & Image (Get (F, "const")));
      end if;
      if not Flag (F, "mutable", True) then
         Say ("never changes");
      end if;
      if Kind_Of (Checks) = JSON_Array then
         for I in 1 .. Length (Checks) loop
            if Text (Element (Checks, I), "name") = Derived
              and then Schema_Rules.References_Var
                         (Element (Checks, I), "id_is_unique")
            then
               Say ("unique in the vault");
            end if;
         end loop;
      end if;
      if Has_Member (F, "pattern") then
         Say ("must match " & Image (Get (F, "pattern")));
      end if;
      if Kind_Of (Get (F, "min_length")) = JSON_Integer then
         declare
            N : constant Long_Long_Integer :=
              As_Integer (Get (F, "min_length"));
         begin
            Say ("at least " & Trimmed (N)
                 & (if N = 1 then " character" else " characters"));
         end;
      end if;
      if Kind_Of (Checks) = JSON_Array then
         for I in 1 .. Length (Checks) loop
            if Text (Element (Checks, I), "name") = Derived then
               for Stem of Schema_Rules.Vocabulary_Stems (Element (Checks, I))
               loop
                  Say ("in " & To_String (Stem));
               end loop;
            end if;
         end loop;
      end if;
      if Has_Member (F, "update_on") then
         Say ("updated by " & Joined (Get (F, "update_on")));
      end if;
      return Rules;
   end Rules_Of;

   function Fields_Value (Doc : Value) return Value is
      Fields : constant Value := Fields_Of (Doc);
      Result : Value_Lists.Vector;
   begin
      if Kind_Of (Fields) = JSON_Object then
         for I in 1 .. Length (Fields) loop
            declare
               Name    : constant String := Member_Key (Fields, I);
               F       : constant Value := Member_At (Fields, I);
               Members : Member_Lists.Vector;
            begin
               Add (Members, "name", Make_String (Name));
               Add (Members, "type", Make_String (Type_Words (F)));
               Add (Members, "required",
                    Make_Boolean (Flag (F, "required", False)));
               Add (Members, "rules", To_Array (Rules_Of (Doc, Name, F)));
               Add (Members, "description",
                    String_Or_Null (Text (F, "description")));
               Result.Append (To_Object (Members));
            end;
         end loop;
      end if;
      return To_Array (Result);
   end Fields_Value;

   ---------------------------------------------------------------------------
   --  Sections, checks and lints
   ---------------------------------------------------------------------------

   --  Each section of Sections, then its children, with Parent's name.
   procedure Add_Sections
     (Result : in out Value_Lists.Vector; Sections : Value; Parent : String)
   is
   begin
      if Kind_Of (Sections) /= JSON_Array then
         return;
      end if;
      for I in 1 .. Length (Sections) loop
         declare
            Section : constant Value := Element (Sections, I);
            Members : Member_Lists.Vector;
         begin
            Add (Members, "title", String_Or_Null (Text (Section, "title")));
            Add (Members, "title_pattern",
                 String_Or_Null (Text (Section, "title_pattern")));
            Add (Members, "level",
                 (if Kind_Of (Get (Section, "level")) = JSON_Integer
                  then Get (Section, "level")
                  else Make_Integer (2)));
            Add (Members, "required",
                 Make_Boolean (Flag (Section, "required", True)));
            Add (Members, "repeatable",
                 Make_Boolean (Flag (Section, "repeatable", False)));
            Add (Members, "parent", String_Or_Null (Parent));
            Result.Append (To_Object (Members));
            Add_Sections
              (Result, Get (Section, "children"), Section_Name (Section));
         end;
      end loop;
   end Add_Sections;

   function Sections_Value (Doc : Value) return Value is
      Result : Value_Lists.Vector;
   begin
      Add_Sections (Result, Get (Get (Doc, "body"), "sections"), "");
      return To_Array (Result);
   end Sections_Value;

   --  The entries of Doc's Key (`checks` or `lints`) by name and message,
   --  with the severity when With_Severity.
   function Entries_Value
     (Doc : Value; Key : String; With_Severity : Boolean) return Value
   is
      List   : constant Value := Get (Doc, Key);
      Result : Value_Lists.Vector;
   begin
      if Kind_Of (List) = JSON_Array then
         for I in 1 .. Length (List) loop
            declare
               Item    : constant Value := Element (List, I);
               Members : Member_Lists.Vector;
            begin
               Add (Members, "name", String_Or_Null (Text (Item, "name")));
               Add (Members, "message",
                    String_Or_Null (Text (Item, "message")));
               if With_Severity then
                  Add (Members, "severity",
                       String_Or_Null (Text (Item, "severity")));
               end if;
               Result.Append (To_Object (Members));
            end;
         end loop;
      end if;
      return To_Array (Result);
   end Entries_Value;

   function Summary_JSON (Doc : Value) return Value is
      Members : Member_Lists.Vector;
   begin
      Add (Members, "id", String_Or_Null (Text (Doc, "id")));
      Add (Members, "fields", Fields_Value (Doc));
      Add (Members, "sections", Sections_Value (Doc));
      Add (Members, "checks", Entries_Value (Doc, "checks", False));
      Add (Members, "lints", Entries_Value (Doc, "lints", True));
      Add (Members, "id_field",
           String_Or_Null (Field_With_Role (Doc, "id")));
      Add (Members, "status", Status_Value (Doc));
      return To_Object (Members);
   end Summary_JSON;

   ---------------------------------------------------------------------------
   --  Summary_Text
   ---------------------------------------------------------------------------

   function Summary_Text (Doc : Value) return String is
      Summary : constant Value := Summary_JSON (Doc);
      Result  : Unbounded_String;

      procedure Line (S : String) is
      begin
         Append (Result, S & LF);
      end Line;

      --  A heading line, then one line per entry of Summary's Key, or none.
      procedure List
        (Key, Heading : String; Entry_Line : access function
                                  (Item : Value) return String)
      is
         Items : constant Value := Get (Summary, Key);
      begin
         if Length (Items) = 0 then
            return;
         end if;
         Line ("");
         Line (Heading);
         for I in 1 .. Length (Items) loop
            Line ("  " & Entry_Line (Element (Items, I)));
         end loop;
      end List;

      function Field_Line (F : Value) return String is
         Rules : constant Value := Get (F, "rules");
         Head  : constant String :=
           Text (F, "name") & ": " & Text (F, "type")
           & (if Flag (F, "required", False) then ", required"
              else ", optional");
         Tail  : constant String :=
           (if Length (Rules) = 0 then "" else "; " & Joined (Rules));
      begin
         return
           Head & Tail
           & (if Text (F, "description") = "" then ""
              else LF & "    " & Text (F, "description"));
      end Field_Line;

      function Section_Line (S : Value) return String is
         Marks : constant String :=
           (if Kind_Of (Get (S, "level")) = JSON_Integer
            then Natural (As_Integer (Get (S, "level"))) * '#'
            else "##");
         Title : constant String :=
           (if Text (S, "title") /= "" then Text (S, "title")
            else "a title matching " & Text (S, "title_pattern"));
      begin
         return
           Marks & " " & Title & ": "
           & (if Flag (S, "required", True) then "required" else "optional")
           & (if Flag (S, "repeatable", False) then ", repeatable" else "")
           & (if Text (S, "parent") = "" then ""
              else ", under " & Text (S, "parent"));
      end Section_Line;

      function Check_Line (C : Value) return String is
        (Text (C, "name")
         & (if Text (C, "severity") = "" then ""
            else " (" & Text (C, "severity") & ")")
         & (if Text (C, "message") = "" then ""
            else ": " & Text (C, "message")));

      Status : constant Value := Get (Summary, "status");
   begin
      Line (Text (Summary, "id"));
      List ("fields", "Fields", Field_Line'Access);
      List ("sections", "Sections", Section_Line'Access);
      List ("checks", "Checks", Check_Line'Access);
      List ("lints", "Lints", Check_Line'Access);
      Line ("");
      Line ("Id: "
            & (if Text (Summary, "id_field") = "" then "none"
               else "the field " & Text (Summary, "id_field")));
      Line ("Status: "
            & (if Text (Status, "field") /= ""
               then "the field " & Text (Status, "field")
               elsif Text (Status, "section") /= ""
               then "the section " & Text (Status, "section")
               else "none"));
      return To_String (Result);
   end Summary_Text;

   ---------------------------------------------------------------------------
   --  Skeleton
   ---------------------------------------------------------------------------

   --  Whether S can stand in YAML without quotes: a letter or digit first,
   --  then letters, digits, `_`, `-`, `.` and `/`, and no word YAML reads
   --  as something other than a string.
   function Plain (S : String) return Boolean is
   begin
      if S = ""
        or else S (S'First) not in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9'
      then
         return False;
      end if;
      for C of S loop
         if C not in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '-' | '.'
                   | '/'
         then
            return False;
         end if;
      end loop;
      declare
         Lower : constant String :=
           Ada.Strings.Fixed.Translate
             (S, Ada.Strings.Maps.Constants.Lower_Case_Map);
      begin
         return
           Lower not in "true" | "false" | "null" | "yes" | "no" | "on"
                      | "off"
           and then (for some C of S => C not in '0' .. '9' | '.' | '-');
      end;
   end Plain;

   --  Item as a YAML scalar: a string plain or in double quotes, anything
   --  else as JSON, which YAML reads the same.
   function Scalar (Item : Value) return String is
   begin
      if Kind_Of (Item) /= JSON_String then
         return To_String (Item);
      elsif Plain (As_String (Item)) then
         return As_String (Item);
      end if;
      return To_String (Item);  --  JSON's quoted string is valid YAML
   end Scalar;

   --  The required sections of Sections and their required children, as
   --  headings, each followed by a blank line.
   procedure Add_Headings (Result : in out Unbounded_String; Sections : Value)
   is
   begin
      if Kind_Of (Sections) /= JSON_Array then
         return;
      end if;
      for I in 1 .. Length (Sections) loop
         declare
            Section : constant Value := Element (Sections, I);
            Level   : constant Natural :=
              (if Kind_Of (Get (Section, "level")) = JSON_Integer
               then Natural (As_Integer (Get (Section, "level")))
               else 2);
         begin
            if Flag (Section, "required", True)
              and then Text (Section, "title") /= ""
            then
               Append
                 (Result,
                  String'(Level * '#') & " " & Text (Section, "title") & LF
                  & LF);
               Add_Headings (Result, Get (Section, "children"));
            end if;
         end;
      end loop;
   end Add_Headings;

   function Skeleton (Doc : Value) return String is
      Fields    : constant Value := Fields_Of (Doc);
      Body_Rule : constant Value := Get (Doc, "body");
      Preambles : constant Value := Get (Body_Rule, "preamble");
      Result    : Unbounded_String := To_Unbounded_String ("---" & LF);
      Markers   : Unbounded_String;
   begin
      if Kind_Of (Fields) = JSON_Object then
         for I in 1 .. Length (Fields) loop
            declare
               Name : constant String := Member_Key (Fields, I);
               F    : constant Value := Member_At (Fields, I);
               Enum : constant Value := Get (F, "enum");
            begin
               if Flag (F, "required", False) then
                  Append (Result, Name & ":");
                  if Name = "schema" then
                     Append (Result, " " & Scalar (Get (Doc, "id")));
                  elsif Has_Member (F, "const") then
                     Append (Result, " " & Scalar (Get (F, "const")));
                  elsif Kind_Of (Enum) = JSON_Array and then Length (Enum) > 0
                  then
                     Append (Result, " " & Scalar (Element (Enum, 1)));
                  end if;
                  Append (Result, LF);
               end if;
            end;
         end loop;
      end if;
      Append (Result, "---" & LF & LF);

      if Has_Member (Body_Rule, "h1") then
         Append (Result, "# " & LF & LF);
      end if;
      if Kind_Of (Preambles) = JSON_Array then
         for I in 1 .. Length (Preambles) loop
            if Flag (Element (Preambles, I), "required", True)
              and then Text (Element (Preambles, I), "marker") /= ""
            then
               Append (Markers, Text (Element (Preambles, I), "marker") & LF);
            end if;
         end loop;
      end if;
      if Length (Markers) > 0 then
         Append (Result, Markers & LF);
      end if;
      Add_Headings (Result, Get (Body_Rule, "sections"));
      --  One line feed at the end, not a blank line.
      return Slice (Result, 1, Length (Result) - 1);
   end Skeleton;

end Synapse.Core.Schema_Summary;
