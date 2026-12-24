with Ada.Characters.Handling;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with Ada.Strings.Unbounded;

with Synapse.Core.JSON.Builders;
with Synapse.Core.Language.Terms;
with Synapse.Core.Optional_Text;
with Synapse.Core.Patterns;
with Synapse.Core.Text_Lists;

package body Synapse.Core.Schema_Language is

   use Ada.Strings.Unbounded;

   package Parser renames Synapse.Core.Language.Parser;
   package JSON renames Synapse.Core.JSON;

   use type Language.Value_Kind;
   use type JSON.Kind;

   package Error_Options renames Source_Errors.Error_Options;

   type Part_Kind is
     (Field_Part, Heading_Part, Preamble_Part, Lead_Part, Checklist_Part,
      Section_Part, Check_Part, Lint_Part);

   --  The word that opens a part of Kind.
   function Word (Kind : Part_Kind) return String is
     (case Kind is
        when Field_Part     => "Field",
        when Heading_Part   => "Heading",
        when Preamble_Part  => "Preamble",
        when Lead_Part      => "Lead",
        when Checklist_Part => "Checklist",
        when Section_Part   => "Section",
        when Check_Part     => "Check",
        when Lint_Part      => "Lint");

   --  What a part of Kind is called in messages.
   function Noun (Kind : Part_Kind) return String is
     (case Kind is
        when Field_Part     => "the field",
        when Heading_Part   => "the heading",
        when Preamble_Part  => "the preamble",
        when Lead_Part      => "the lead",
        when Checklist_Part => "the checklist",
        when Section_Part   => "the section",
        when Check_Part     => "the check",
        when Lint_Part      => "the lint");

   function Schema_Grammar return Parser.Grammar is
      Result : Parser.Grammar;
      Parts  : Parser.Text_Vectors.Vector;
   begin
      for Kind in Part_Kind loop
         Parts.Append (To_Unbounded_String (Word (Kind)));
      end loop;
      Result.Kinds.Append
        (Parser.Kind_Rule'(Keyword    => To_Unbounded_String ("Schema"),
                           Has_Body   => True,
                           Item_Kinds => Parts));
      Result.Kinds.Append
        (Parser.Kind_Rule'(Keyword    => To_Unbounded_String ("Override"),
                           Has_Body   => True,
                           Item_Kinds => Parts));
      Result.Item_Noun := To_Unbounded_String ("part");
      Result.Allows_Chains := False;
      Result.Reserved.Append (To_Unbounded_String ("Schema"));
      Result.Reserved.Append (To_Unbounded_String ("Override"));
      return Result;
   end Schema_Grammar;

   Grammar : constant Parser.Grammar := Schema_Grammar;

   function Part_Of (Item : Language.Item) return Part_Kind is
      Text : constant String := To_String (Item.Kind.Name);
   begin
      for Kind in Part_Kind loop
         if Word (Kind) = Text then
            return Kind;
         end if;
      end loop;
      --  The grammar lets no other word open a part.
      raise Program_Error with "unknown part kind " & Text;
   end Part_Of;

   function Kind_Of (Def : Language.Definition) return Kind is
     (if To_String (Def.Keyword.Name) = "Schema" then Schema_Kind
      else Override_Kind);

   --  What a value must be.
   type Shape is
     (No_Shape, Boolean_Shape, Integer_Shape, String_Shape, Name_Shape,
      Type_Shape, Create_Shape, Severity_Shape, Array_Shape,
      String_Array_Shape, Object_Shape, Patterns_Shape);

   --  What the attribute Name of a part of Kind takes; No_Shape when a part
   --  of Kind has no such attribute.
   function Shape_Of (Kind : Part_Kind; Name : String) return Shape is
   begin
      case Kind is
         when Field_Part =>
            return
              (if Name in "Type" | "Items" then Type_Shape
               elsif Name in "Required" | "Fixed" | "Unique"
               then Boolean_Shape
               elsif Name = "Min_Length" then Integer_Shape
               elsif Name in "Const" | "Pattern" | "In_Vocabulary"
                 | "Description"
               then String_Shape
               elsif Name = "Enum" then Array_Shape
               elsif Name = "Update_On" then String_Array_Shape
               else No_Shape);
         when Heading_Part =>
            return
              (if Name = "Equals" then String_Shape
               elsif Name = "Required" then Boolean_Shape
               else No_Shape);
         when Preamble_Part =>
            return
              (if Name in "Marker" | "Pattern" then String_Shape
               elsif Name = "Required" then Boolean_Shape
               else No_Shape);
         when Lead_Part =>
            return (if Name = "Required" then Boolean_Shape else No_Shape);
         when Checklist_Part =>
            return
              (if Name in "Required" | "Nested_Items" then Boolean_Shape
               elsif Name = "Min_Items" then Integer_Shape
               elsif Name = "Allowed_Children" then String_Array_Shape
               else No_Shape);
         when Section_Part =>
            return
              (if Name in "Title" | "Title_Pattern" then String_Shape
               elsif Name in "Level" | "Max_Occurs" then Integer_Shape
               elsif Name in "Required" | "Non_Empty" | "Repeatable"
               then Boolean_Shape
               elsif Name = "Enum" then String_Array_Shape
               elsif Name in "Under" | "Type" then Name_Shape
               else No_Shape);
         when Check_Part =>
            return
              (if Name = "Fails_When" then Patterns_Shape
               elsif Name in "Rule" | "When" | "Where" then Object_Shape
               elsif Name in "Message" | "For_Each" then String_Shape
               elsif Name = "On" then Create_Shape
               else No_Shape);
         when Lint_Part =>
            return
              (if Name = "Fails_When" then Patterns_Shape
               elsif Name in "Rule" | "When" | "Where" then Object_Shape
               elsif Name in "Message" | "For_Each" then String_Shape
               elsif Name = "Severity" then Severity_Shape
               else No_Shape);
      end case;
   end Shape_Of;

   --  What Shape is called after "takes".
   function Wanted (What : Shape) return String is
     (case What is
        when No_Shape           => "nothing",
        when Boolean_Shape      => "True or False",
        when Integer_Shape      => "an integer",
        when String_Shape       => "a string",
        when Name_Shape         => "a name",
        when Type_Shape         =>
          "String, Integer, Boolean, Timestamp, List, Id or Status",
        when Create_Shape       => "Create",
        when Severity_Shape     => "Ignore, Warn or Error",
        when Array_Shape        => "a JSON array",
        when String_Array_Shape => "a JSON array of strings",
        when Object_Shape       => "a JSON object",
        when Patterns_Shape     => "a list of patterns");

   --  What a value is, after "not".
   function Given (Item : Language.Value) return String is
     (case Item.Kind is
        when Language.Name_Value    => "'" & To_String (Item.Name) & "'",
        when Language.String_Value  => "a string",
        when Language.Integer_Value => "an integer",
        when Language.JSON_Value    =>
          (case JSON.Kind_Of (Item.Json) is
             when JSON.JSON_Array  => "a JSON array",
             when JSON.JSON_Object => "a JSON object",
             when others           => "a JSON value"),
        when Language.Pattern_Value => "a list of patterns");

   --  Whether Item is what What says.
   function Fits (Item : Language.Value; What : Shape) return Boolean is
      Name : constant String :=
        (if Item.Kind = Language.Name_Value then To_String (Item.Name)
         else "");
   begin
      case What is
         when No_Shape =>
            return False;
         when Boolean_Shape =>
            return Item.Kind = Language.Name_Value
              and then Name in "True" | "False";
         when Integer_Shape =>
            return Item.Kind = Language.Integer_Value;
         when String_Shape =>
            return Item.Kind = Language.String_Value;
         when Name_Shape =>
            return Item.Kind = Language.Name_Value;
         when Type_Shape =>
            return Item.Kind = Language.Name_Value
              and then Name in "String" | "Integer" | "Boolean"
                | "Timestamp" | "List" | "Id" | "Status";
         when Create_Shape =>
            return Item.Kind = Language.Name_Value and then Name = "Create";
         when Severity_Shape =>
            return Item.Kind = Language.Name_Value
              and then Name in "Ignore" | "Warn" | "Error";
         when Array_Shape =>
            return Item.Kind = Language.JSON_Value
              and then JSON.Kind_Of (Item.Json) = JSON.JSON_Array;
         when String_Array_Shape =>
            return Item.Kind = Language.JSON_Value
              and then JSON.Is_String_List (Item.Json);
         when Object_Shape =>
            return Item.Kind = Language.JSON_Value
              and then JSON.Kind_Of (Item.Json) = JSON.JSON_Object;
         when Patterns_Shape =>
            return Item.Kind = Language.Pattern_Value;
      end case;
   end Fits;

   function At_Reference
     (Where : Language.Reference; Message : String)
      return Error_Options.Option
   is (Error_Options.Of_Value
         (Source_Errors.Make (Message, Where.Line, Where.Column)));

   function At_Value
     (Item : Language.Attribute; Message : String)
      return Error_Options.Option
   is (Error_Options.Of_Value
         (Source_Errors.Make (Message, Item.Item.Line, Item.Item.Column)));

   function Find
     (Items : Language.Attribute_Vectors.Vector; Name : String)
      return Natural
   is
   begin
      for I in Items.First_Index .. Items.Last_Index loop
         if To_String (Items (I).Name.Name) = Name then
            return I;
         end if;
      end loop;
      return 0;
   end Find;

   --  What Part lacks of the attributes its kind needs in a schema, the
   --  first one, as it stands after "needs", or "".
   function Missing (Part : Language.Item) return String is
      function Lacks (Name : String) return Boolean is
        (Find (Part.Attributes, Name) = 0);
   begin
      case Part_Of (Part) is
         when Field_Part =>
            return (if Lacks ("Type") then "'Type'" else "");
         when Preamble_Part =>
            return (if Lacks ("Marker") then "'Marker'" else "");
         when Check_Part | Lint_Part =>
            return
              (if Lacks ("Fails_When") and then Lacks ("Rule")
               then "'Fails_When' or 'Rule'"
               elsif Part_Of (Part) = Check_Part and then Lacks ("Message")
               then "'Message'"
               else "");
         when Heading_Part | Lead_Part | Checklist_Part | Section_Part =>
            return "";
      end case;
   end Missing;

   --  The first problem with the attribute list Items of what Owner_Noun
   --  names, or none: each attribute must be one Shape_For knows, given once
   --  and of the shape it gives.
   generic
      with function Shape_For (Name : String) return Shape;
   function Check_Attributes
     (Items : Language.Attribute_Vectors.Vector; Owner_Noun : String)
      return Error_Options.Option;

   function Check_Attributes
     (Items : Language.Attribute_Vectors.Vector; Owner_Noun : String)
      return Error_Options.Option
   is
   begin
      for I in Items.First_Index .. Items.Last_Index loop
         declare
            Item : constant Language.Attribute := Items (I);
            Name : constant String := To_String (Item.Name.Name);
            What : constant Shape := Shape_For (Name);
         begin
            if What = No_Shape then
               return At_Reference
                 (Item.Name,
                  "'" & Name & "' is not an attribute of " & Owner_Noun);
            end if;
            for J in Items.First_Index .. I - 1 loop
               if Items (J).Name.Name = Item.Name.Name then
                  return At_Reference
                    (Item.Name, "'" & Name & "' is given twice");
               end if;
            end loop;
            if not Fits (Item.Item, What) then
               if What = String_Array_Shape
                 and then Item.Item.Kind = Language.JSON_Value
                 and then JSON.Kind_Of (Item.Item.Json) = JSON.JSON_Array
               then
                  return At_Value
                    (Item,
                     "'" & Name & "' takes " & Wanted (What)
                     & ", and this one holds something else");
               end if;
               return At_Value
                 (Item,
                  "'" & Name & "' takes " & Wanted (What) & ", not "
                  & Given (Item.Item));
            end if;
         end;
      end loop;
      return Error_Options.None;
   end Check_Attributes;

   --  The error at the word `Where` when Part has `Where` and no
   --  `For_Each`, or none.
   function Check_Where (Part : Language.Item) return Error_Options.Option
   is
      At_Where : constant Natural := Find (Part.Attributes, "Where");
   begin
      if At_Where > 0 and then Find (Part.Attributes, "For_Each") = 0 then
         return At_Reference
           (Part.Attributes (At_Where).Name, "'Where' needs 'For_Each'");
      end if;
      return Error_Options.None;
   end Check_Where;

   --  Whether Name is one of the attributes that say a rule in JsonLogic,
   --  whose place `Fails_When` takes.
   function Is_Logic_Attribute (Name : String) return Boolean is
     (Name in "Rule" | "When" | "For_Each" | "Where");

   --  The patterns of Part's `Fails_When`, which it must have.
   function Patterns_Of
     (Part : Language.Item) return Patterns.Rule_Results.Result
   is (Patterns.Read
         (Part.Attributes (Find (Part.Attributes, "Fails_When")).Item.Terms,
          Patterns.Note_Rule));

   --  What is wrong with the variables in Part's `Message`, or none. Only a
   --  part with `Fails_When` has variables.
   function Message_Problem
     (Part : Language.Item) return Optional_Text.Option
   is
      At_Message : constant Natural := Find (Part.Attributes, "Message");
   begin
      if At_Message = 0 or else Find (Part.Attributes, "Fails_When") = 0 then
         return Optional_Text.None;
      end if;
      return Patterns.Message_Problem
        (Patterns.Rule_Results.Value (Patterns_Of (Part)),
         To_String (Part.Attributes (At_Message).Item.Text));
   end Message_Problem;

   --  The first problem with Part's `Fails_When`, or none: an attribute of a
   --  JsonLogic rule beside it, a pattern that is wrong, or a `Message` with
   --  a variable the patterns do not have.
   function Check_Patterns
     (Part : Language.Item) return Error_Options.Option is
   begin
      if Find (Part.Attributes, "Fails_When") = 0 then
         return Error_Options.None;
      end if;
      for Attribute of Part.Attributes loop
         declare
            Name : constant String := To_String (Attribute.Name.Name);
         begin
            if Is_Logic_Attribute (Name) then
               return At_Reference
                 (Attribute.Name,
                  "'" & Name & "' cannot stand beside 'Fails_When'");
            end if;
         end;
      end loop;
      declare
         Rule : constant Patterns.Rule_Results.Result := Patterns_Of (Part);
      begin
         if not Patterns.Rule_Results.Is_Success (Rule) then
            return Error_Options.Of_Value
              (Patterns.Rule_Results.Error (Rule));
         end if;
      end;
      declare
         Problem : constant Optional_Text.Option := Message_Problem (Part);
      begin
         if Problem.Found then
            return At_Value
              (Part.Attributes (Find (Part.Attributes, "Message")),
               To_String (Problem.Value));
         end if;
      end;
      return Error_Options.None;
   end Check_Patterns;

   --  The names of the fields among Parts.
   function Field_Names
     (Parts : Language.Item_Vectors.Vector) return Text_Lists.Vector
   is
      Result : Text_Lists.Vector;
   begin
      for Part of Parts loop
         if Part_Of (Part) = Field_Part then
            Result.Append (Part.Name.Name);
         end if;
      end loop;
      return Result;
   end Field_Names;

   --  The error at the first property in Part's `Fails_When` that is not in
   --  Fields, or none.
   function Check_Properties
     (Part : Language.Item; Fields : Text_Lists.Vector)
      return Error_Options.Option
   is (if Find (Part.Attributes, "Fails_When") = 0 then Error_Options.None
       else Patterns.Undeclared
         (Patterns.Rule_Results.Value (Patterns_Of (Part)), Fields));

   --  "Id" or "Status" when Part is a Field or Section of that type, else "".
   --  Only for a part whose attributes Check_Attributes accepted.
   function Role_Of (Part : Language.Item) return String is
      At_Type : constant Natural := Find (Part.Attributes, "Type");
   begin
      if At_Type = 0
        or else Part_Of (Part) not in Field_Part | Section_Part
      then
         return "";
      end if;
      declare
         Name : constant String :=
           To_String (Part.Attributes (At_Type).Item.Name);
      begin
         return (if Name in "Id" | "Status" then Name else "");
      end;
   end Role_Of;

   --  The error at the value when the section Part has a Type other than
   --  Status, or none.
   function Check_Section_Type
     (Part : Language.Item) return Error_Options.Option
   is
      At_Type : constant Natural := Find (Part.Attributes, "Type");
   begin
      if Part_Of (Part) = Section_Part
        and then At_Type > 0
        and then To_String (Part.Attributes (At_Type).Item.Name) /= "Status"
      then
         return At_Value
           (Part.Attributes (At_Type),
            "a section's Type can only be Status");
      end if;
      return Error_Options.None;
   end Check_Section_Type;

   --  The first problem with the types Id and Status on the whole part Part,
   --  or none: a section's Type can only be Status, `Type => Status` needs
   --  `Enum` (at the part's name), and `Type => Id` already implies
   --  `Pattern`, `Unique` and `Fixed` (at the one given).
   function Check_Type_Rules
     (Part : Language.Item) return Error_Options.Option
   is
      Problem : constant Error_Options.Option := Check_Section_Type (Part);
      Role    : constant String := Role_Of (Part);
   begin
      if Problem.Found then
         return Problem;
      end if;
      if Role = "Status" and then Find (Part.Attributes, "Enum") = 0 then
         return At_Reference (Part.Name, "Type => Status needs Enum");
      end if;
      if Role = "Id" then
         for Attribute of Part.Attributes loop
            declare
               Name : constant String := To_String (Attribute.Name.Name);
            begin
               if Name in "Pattern" | "Unique" | "Fixed" then
                  return At_Reference
                    (Attribute.Name,
                     "'" & Name & "' is implied by Type => Id");
               end if;
            end;
         end loop;
      end if;
      return Error_Options.None;
   end Check_Type_Rules;

   --  The error at Part's name when another part of Parts than the one at
   --  Skip has Part's type Id or Status, or none. Read passes the parts
   --  above Part, Apply all the others.
   function Check_One_Role
     (Parts : Language.Item_Vectors.Vector;
      Part  : Language.Item;
      Skip  : Natural) return Error_Options.Option
   is
      Role : constant String := Role_Of (Part);
   begin
      if Role = "" then
         return Error_Options.None;
      end if;
      for I in Parts.First_Index .. Parts.Last_Index loop
         if I /= Skip and then Role_Of (Parts (I)) = Role then
            return At_Reference
              (Part.Name, "a schema has at most one part of type " & Role);
         end if;
      end loop;
      return Error_Options.None;
   end Check_One_Role;

   --  Checks the attributes on the `Schema` or `Override` line itself and
   --  returns the first problem, or none. A schema may have `Version` and
   --  `Description`, an override only `Version`. `Version` must be there and
   --  be a whole number of 1 or more.
   function Check_Definition
     (Parsed : Language.Definition) return Error_Options.Option
   is
      Is_Schema : constant Boolean := Kind_Of (Parsed) = Schema_Kind;

      function Definition_Shape (Name : String) return Shape is
        (if Name = "Version" then Integer_Shape
         elsif Name = "Description" and then Is_Schema then String_Shape
         else No_Shape);

      function Check is new Check_Attributes (Definition_Shape);

      Owner   : constant String :=
        (if Is_Schema then "a schema" else "an override");
      Problem : constant Error_Options.Option :=
        Check (Parsed.Attributes, Owner);
      At_Version : constant Natural := Find (Parsed.Attributes, "Version");
   begin
      if Problem.Found then
         return Problem;
      end if;
      if At_Version = 0 then
         return At_Reference
           (Parsed.Name,
            (if Is_Schema then "the schema '" else "the override '")
            & To_String (Parsed.Name.Name) & "' needs 'Version'");
      end if;
      declare
         Version : constant Language.Attribute :=
           Parsed.Attributes (At_Version);
      begin
         if Version.Item.Number not in 1 .. Long_Long_Integer (Positive'Last)
         then
            return At_Value
              (Version,
               "'Version' takes a whole number of 1 or more, not"
               & Version.Item.Number'Image);
         end if;
      end;
      return Error_Options.None;
   end Check_Definition;

   --  Checks one part (the one at Index) and returns the first problem it
   --  finds, or none. It compares the part only with the parts above it:
   --
   --  * each attribute belongs to this kind of part, appears once and has
   --    the right kind of value
   --  * no part above has the same name
   --  * there is only one Heading, one Lead and one Checklist
   --  * its `Fails_When` is right on its own and with its `Message`
   --
   --  In a schema it also checks that `Under` names a section above that is
   --  not itself under another, that the part has the attributes it must
   --  have, and that `Where` comes with `For_Each`. An override skips
   --  these: its parts change parts of the schema, so Apply checks them once
   --  the override is applied.
   function Check_Part
     (Parsed : Language.Definition; Index : Positive)
      return Error_Options.Option
   is
      Is_Schema : constant Boolean := Kind_Of (Parsed) = Schema_Kind;
      Item      : constant Language.Item := Parsed.Items (Index);
      Kind      : constant Part_Kind := Part_Of (Item);
      Name      : constant String := To_String (Item.Name.Name);

      function Part_Shape (Attribute : String) return Shape is
        (Shape_Of (Kind, Attribute));

      function Check is new Check_Attributes (Part_Shape);

      Problem : constant Error_Options.Option :=
        Check (Item.Attributes, Noun (Kind) & " '" & Name & "'");
   begin
      if Problem.Found then
         return Problem;
      end if;

      for J in Parsed.Items.First_Index .. Index - 1 loop
         declare
            Earlier : constant Language.Item := Parsed.Items (J);
         begin
            if Earlier.Name.Name = Item.Name.Name then
               return At_Reference
                 (Item.Name, "the part '" & Name & "' is given twice");
            end if;
            if Kind in Heading_Part | Lead_Part | Checklist_Part
              and then Part_Of (Earlier) = Kind
            then
               return At_Reference
                 (Item.Kind,
                  "a second " & Word (Kind) & ", '" & Name & "': "
                  & (if Is_Schema then "a schema" else "an override")
                  & " has one at most");
            end if;
         end;
      end loop;

      declare
         Pattern_Problem : constant Error_Options.Option :=
           Check_Patterns (Item);
      begin
         if Pattern_Problem.Found then
            return Pattern_Problem;
         end if;
      end;

      if not Is_Schema then
         --  What an override's part names may be in its schema: Apply checks
         --  `Under`, what a new part needs and the rules of the types Id and
         --  Status on the part it gives.
         return Check_Section_Type (Item);
      end if;

      declare
         Type_Problem : constant Error_Options.Option :=
           Check_Type_Rules (Item);
         Earlier      : Language.Item_Vectors.Vector;
      begin
         if Type_Problem.Found then
            return Type_Problem;
         end if;
         for J in Parsed.Items.First_Index .. Index - 1 loop
            Earlier.Append (Parsed.Items (J));
         end loop;
         declare
            Role_Problem : constant Error_Options.Option :=
              Check_One_Role (Earlier, Item, 0);
         begin
            if Role_Problem.Found then
               return Role_Problem;
            end if;
         end;
      end;

      declare
         At_Under : constant Natural := Find (Item.Attributes, "Under");
      begin
         if At_Under > 0 then
            declare
               Under  : constant Language.Attribute :=
                 Item.Attributes (At_Under);
               Parent : constant String := To_String (Under.Item.Name);
               Found  : Natural := 0;
            begin
               for J in Parsed.Items.First_Index .. Index - 1 loop
                  if To_String (Parsed.Items (J).Name.Name) = Parent
                    and then Part_Of (Parsed.Items (J)) = Section_Part
                  then
                     Found := J;
                  end if;
               end loop;
               if Found = 0 then
                  return At_Value
                    (Under,
                     "'Under' takes a section written before this one, "
                     & "and '" & Parent & "' is none");
               end if;
               if Find (Parsed.Items (Found).Attributes, "Under") > 0 then
                  return At_Value
                    (Under,
                     "'Under' takes a section that is not under another, "
                     & "and '" & Parent & "' is");
               end if;
            end;
         end if;
      end;

      if Missing (Item) /= "" then
         return At_Reference
           (Item.Name,
            Noun (Kind) & " '" & Name & "' needs " & Missing (Item));
      end if;
      return Check_Where (Item);
   end Check_Part;

   --  The first problem with a parsed Schema or Override, or none: its own
   --  attributes (Check_Definition), then each part in written order
   --  (Check_Part), then the properties the patterns of a schema name, which
   --  may be fields declared further down.
   function Checked
     (Parsed : Language.Definition) return Error_Options.Option
   is
      Problem : Error_Options.Option := Check_Definition (Parsed);
   begin
      if Problem.Found then
         return Problem;
      end if;
      for I in Parsed.Items.First_Index .. Parsed.Items.Last_Index loop
         Problem := Check_Part (Parsed, I);
         if Problem.Found then
            return Problem;
         end if;
      end loop;
      if Kind_Of (Parsed) = Schema_Kind then
         declare
            Fields : constant Text_Lists.Vector := Field_Names (Parsed.Items);
         begin
            for Part of Parsed.Items loop
               Problem := Check_Properties (Part, Fields);
               if Problem.Found then
                  return Problem;
               end if;
            end loop;
         end;
      end if;
      return Error_Options.None;
   end Checked;

   function In_File
     (Error : Source_Errors.Source_Error; File : String)
      return Source_Errors.Source_Error
   is (if File = "" then Error else Source_Errors.With_File (Error, File));

   function Read (Source, File : String) return Read_Results.Result is
      Parsed : constant Parser.Parse_Results.Result :=
        Parser.Parse_Source (Source, Grammar);
   begin
      if not Parser.Parse_Results.Is_Success (Parsed) then
         return Read_Results.Failure
           (In_File (Parser.Parse_Results.Error (Parsed), File));
      end if;
      declare
         Def     : constant Language.Definition :=
           Parser.Parse_Results.Value (Parsed);
         Problem : constant Error_Options.Option := Checked (Def);
      begin
         if Problem.Found then
            return Read_Results.Failure (In_File (Problem.Value, File));
         end if;
         return Read_Results.Success (Def);
      end;
   end Read;

   function Id_Of (Name : String; Version : Positive) return String is
      Lower  : constant String :=
        Ada.Strings.Fixed.Translate
          (Ada.Characters.Handling.To_Lower (Name),
           Ada.Strings.Maps.To_Mapping ("_", "-"));
      Number : constant String := Positive'Image (Version);
   begin
      return Lower & "/v" & Number (Number'First + 1 .. Number'Last);
   end Id_Of;

   function Id_Of (Def : Language.Definition) return String is
     (Id_Of
        (To_String (Def.Name.Name),
         Positive
           (Def.Attributes (Find (Def.Attributes, "Version")).Item.Number)));

   ---------------------------------------------------------------------------
   --  To_JSON
   ---------------------------------------------------------------------------

   use Synapse.Core.JSON.Builders;

   --  Each member of the JSON object Rule, in its order.
   procedure Add_Members
     (Members : in out Member_Lists.Vector; Rule : JSON.Value) is
   begin
      for I in 1 .. JSON.Length (Rule) loop
         Add (Members, JSON.Member_Key (Rule, I), JSON.Member_At (Rule, I));
      end loop;
   end Add_Members;

   function Lower (Text : String) return String
   renames Ada.Characters.Handling.To_Lower;

   --  The JSON form of a value Read accepted: True and False as booleans,
   --  any other name in lower case (`String` is "string", `Warn` is
   --  "warn").
   function To_Value (Item : Language.Value) return JSON.Value is
     (case Item.Kind is
        when Language.Name_Value    =>
          (if To_String (Item.Name) = "True" then JSON.Make_Boolean (True)
           elsif To_String (Item.Name) = "False"
           then JSON.Make_Boolean (False)
           else JSON.Make_String (Lower (To_String (Item.Name)))),
        when Language.String_Value  =>
          JSON.Make_String (To_String (Item.Text)),
        when Language.Integer_Value => JSON.Make_Integer (Item.Number),
        when Language.JSON_Value    => Item.Json,
        when Language.Pattern_Value => Language.Terms.To_JSON (Item.Terms));

   function Has (Part : Language.Item; Name : String) return Boolean is
     (Find (Part.Attributes, Name) > 0);

   function Attribute_Of
     (Part : Language.Item; Name : String) return Language.Value
   is (Part.Attributes (Find (Part.Attributes, Name)).Item);

   function Name_Of (Part : Language.Item; Name : String) return String is
     (To_String (Attribute_Of (Part, Name).Name));

   function Flag
     (Part : Language.Item; Name : String; Default : Boolean) return Boolean
   is (if Has (Part, Name) then Name_Of (Part, Name) = "True" else Default);

   --  Name's member, when Part gives the attribute Attribute.
   procedure Add_If_Given
     (Members   : in out Member_Lists.Vector;
      Part      : Language.Item;
      Attribute : String;
      Key       : String) is
   begin
      if Has (Part, Attribute) then
         Add (Members, Key, To_Value (Attribute_Of (Part, Attribute)));
      end if;
   end Add_If_Given;

   --  The pattern of a field of type Id.
   Id_Pattern : constant String := "^[a-z][a-z0-9-]*-[0-9]{3,}$";

   --  A field of type Id or Status is a string with `role`; an Id also has
   --  Id_Pattern and never changes.
   function Field_Value (Part : Language.Item) return JSON.Value is
      Members : Member_Lists.Vector;
      Role    : constant String := Role_Of (Part);
   begin
      if Role = "" then
         Add_If_Given (Members, Part, "Type", "type");
      else
         Add (Members, "type", JSON.Make_String ("string"));
      end if;
      Add (Members, "required",
           JSON.Make_Boolean (Flag (Part, "Required", False)));
      Add_If_Given (Members, Part, "Items", "items");
      Add_If_Given (Members, Part, "Min_Length", "min_length");
      Add_If_Given (Members, Part, "Const", "const");
      if Role = "Id" then
         Add (Members, "pattern", JSON.Make_String (Id_Pattern));
      else
         Add_If_Given (Members, Part, "Pattern", "pattern");
      end if;
      Add_If_Given (Members, Part, "Enum", "enum");
      if Name_Of (Part, "Type") = "Timestamp" then
         Add (Members, "format",
              JSON.Make_String ("YYYY-MM-DDTHH:MM:SSZ07:00"));
         Add (Members, "timezone", JSON.Make_String ("local"));
      end if;
      Add_If_Given (Members, Part, "Update_On", "update_on");
      if Flag (Part, "Fixed", False) or else Role = "Id" then
         Add (Members, "mutable", JSON.Make_Boolean (False));
      end if;
      if Role /= "" then
         Add (Members, "role", JSON.Make_String (Lower (Role)));
      end if;
      Add_If_Given (Members, Part, "Description", "description");
      return To_Object (Members);
   end Field_Value;

   function Heading_Value (Part : Language.Item) return JSON.Value is
      Members : Member_Lists.Vector;
   begin
      Add (Members, "required",
           JSON.Make_Boolean (Flag (Part, "Required", True)));
      Add (Members, "count", JSON.Make_Integer (1));
      Add_If_Given (Members, Part, "Equals", "equals");
      return To_Object (Members);
   end Heading_Value;

   function Preamble_Value (Part : Language.Item) return JSON.Value is
      Members : Member_Lists.Vector;
   begin
      Add (Members, "type", JSON.Make_String ("blockquote"));
      Add (Members, "required",
           JSON.Make_Boolean (Flag (Part, "Required", True)));
      Add (Members, "position", JSON.Make_String ("immediately_after_h1"));
      Add_If_Given (Members, Part, "Marker", "marker");
      Add_If_Given (Members, Part, "Pattern", "pattern");
      return To_Object (Members);
   end Preamble_Value;

   function Lead_Value (Part : Language.Item) return JSON.Value is
      Members : Member_Lists.Vector;
   begin
      Add (Members, "type", JSON.Make_String ("prose"));
      Add (Members, "required",
           JSON.Make_Boolean (Flag (Part, "Required", True)));
      Add (Members, "position", JSON.Make_String ("before_sections"));
      return To_Object (Members);
   end Lead_Value;

   function Checklist_Value (Part : Language.Item) return JSON.Value is
      Members : Member_Lists.Vector;
   begin
      Add (Members, "required",
           JSON.Make_Boolean (Flag (Part, "Required", True)));
      Add_If_Given (Members, Part, "Min_Items", "min_items");
      Add (Members, "position", JSON.Make_String ("before_sections"));
      Add_If_Given (Members, Part, "Nested_Items", "nested_items");
      Add_If_Given (Members, Part, "Allowed_Children", "allowed_children");
      return To_Object (Members);
   end Checklist_Value;

   --  The level of the section Part: its Level, else 2, or with Under one
   --  more than its parent's.
   function Level_Of
     (Def : Language.Definition; Part : Language.Item) return Long_Long_Integer
   is
   begin
      if Has (Part, "Level") then
         return Attribute_Of (Part, "Level").Number;
      end if;
      if Has (Part, "Under") then
         for Other of Def.Items loop
            if Part_Of (Other) = Section_Part
              and then To_String (Other.Name.Name) = Name_Of (Part, "Under")
            then
               return Level_Of (Def, Other) + 1;
            end if;
         end loop;
      end if;
      return 2;
   end Level_Of;

   function Section_Value
     (Def : Language.Definition; Part : Language.Item) return JSON.Value
   is
      Members  : Member_Lists.Vector;
      Children : Value_Lists.Vector;
   begin
      if not Has (Part, "Title_Pattern") then
         Add (Members, "title",
              (if Has (Part, "Title")
               then To_Value (Attribute_Of (Part, "Title"))
               else JSON.Make_String
                 (Ada.Strings.Fixed.Translate
                    (To_String (Part.Name.Name),
                     Ada.Strings.Maps.To_Mapping ("_", " ")))));
      end if;
      Add (Members, "level", JSON.Make_Integer (Level_Of (Def, Part)));
      Add (Members, "required",
           JSON.Make_Boolean (Flag (Part, "Required", True)));
      if Flag (Part, "Non_Empty", not Has (Part, "Enum")) then
         Add (Members, "non_empty", JSON.Make_Boolean (True));
      end if;
      if Has (Part, "Enum") then
         declare
            Content : Member_Lists.Vector;
         begin
            Add (Content, "type", JSON.Make_String ("string"));
            Add (Content, "enum", To_Value (Attribute_Of (Part, "Enum")));
            Add (Members, "content", To_Object (Content));
         end;
      end if;
      if Role_Of (Part) = "Status" then
         Add (Members, "role", JSON.Make_String ("status"));
      end if;
      Add_If_Given (Members, Part, "Max_Occurs", "max_occurs");
      Add_If_Given (Members, Part, "Repeatable", "repeatable");
      Add_If_Given (Members, Part, "Title_Pattern", "title_pattern");
      for Other of Def.Items loop
         if Part_Of (Other) = Section_Part
           and then Has (Other, "Under")
           and then Name_Of (Other, "Under") = To_String (Part.Name.Name)
         then
            Children.Append (Section_Value (Def, Other));
         end if;
      end loop;
      if not Children.Is_Empty then
         Add (Members, "children", To_Array (Children));
      end if;
      return To_Object (Members);
   end Section_Value;

   function Var (Name : String) return JSON.Value is
     (JSON.Make_Object
        ([1 => (Key  => To_Unbounded_String ("var"),
                Item => JSON.Make_String (Name))]));

   --  `name`, then Rule's members, then `message`.
   function With_Message
     (Name : String; Rule : JSON.Value; Message : String) return JSON.Value
   is
      Members : Member_Lists.Vector;
   begin
      Add (Members, "name", JSON.Make_String (Name));
      Add_Members (Members, Rule);
      Add (Members, "message", JSON.Make_String (Message));
      return To_Object (Members);
   end With_Message;

   function One_Member (Key : String; Item : JSON.Value) return JSON.Value is
     (JSON.Make_Object
        ([1 => (Key => To_Unbounded_String (Key), Item => Item)]));

   --  Rule's members, then a `when` that skips the rule for a note without
   --  the value Path. A rule cannot hold a null, so "is given" is "is true,
   --  or is the empty text".
   function Only_When_Given
     (Rule : JSON.Value; Path : String) return JSON.Value
   is
      Members : Member_Lists.Vector;
   begin
      Add_Members (Members, Rule);
      Add (Members, "when",
           One_Member
             ("or",
              JSON.Make_Array
                ([One_Member ("!", One_Member ("!", Var (Path))),
                  One_Member
                    ("==",
                     JSON.Make_Array
                       ([Var (Path), JSON.Make_String ("")]))])));
      return To_Object (Members);
   end Only_When_Given;

   --  The checks a Field's Unique (or `Type => Id`) and In_Vocabulary give,
   --  in that order, each named "from field {name}". That of In_Vocabulary
   --  skips a note without the field, unless the field is Required.
   procedure Add_Derived_Checks
     (Checks : in out Value_Lists.Vector; Part : Language.Item)
   is
      Field : constant String := "frontmatter." & To_String (Part.Name.Name);
      Name  : constant String := "from field " & To_String (Part.Name.Name);
   begin
      if Flag (Part, "Unique", False) or else Role_Of (Part) = "Id" then
         Checks.Append
           (With_Message
              (Name, One_Member ("on_create", Var ("id_is_unique")),
               Field & ": identity already exists"));
      end if;
      if Has (Part, "In_Vocabulary") then
         declare
            Vocabulary : constant String :=
              To_String (Attribute_Of (Part, "In_Vocabulary").Text);
            Listed     : constant JSON.Value :=
              Var ("vocabularies." & Vocabulary);

            function If_Given (Rule : JSON.Value) return JSON.Value is
              (if Flag (Part, "Required", False) then Rule
               else Only_When_Given (Rule, Field));
         begin
            if Name_Of (Part, "Type") = "List" then
               Checks.Append
                 (With_Message
                    (Name,
                     If_Given
                       (One_Member
                          ("all",
                           JSON.Make_Array
                             ([Var (Field),
                               One_Member
                                 ("in",
                                  JSON.Make_Array ([Var (""), Listed]))]))),
                     Field & ": every value must be in " & Vocabulary
                     & ".conf"));
            else
               Checks.Append
                 (With_Message
                    (Name,
                     If_Given
                       (One_Member
                          ("in", JSON.Make_Array ([Var (Field), Listed]))),
                     Field & ": not in " & Vocabulary & ".conf"));
            end if;
         end;
      end if;
   end Add_Derived_Checks;

   --  `when`, `for_each` and `where`, each when Part gives it.
   procedure Add_Per_Item
     (Members : in out Member_Lists.Vector; Part : Language.Item) is
   begin
      Add_If_Given (Members, Part, "When", "when");
      Add_If_Given (Members, Part, "For_Each", "for_each");
      Add_If_Given (Members, Part, "Where", "where");
   end Add_Per_Item;

   --  The rule of a Check or Lint: `fails_when` and, with `On => Create`,
   --  `on`; or the members of `Rule`, wrapped in `on_create` with
   --  `On => Create`, then `when`, `for_each` and `where`.
   procedure Add_Rule
     (Members : in out Member_Lists.Vector; Part : Language.Item) is
   begin
      if Has (Part, "Fails_When") then
         Add_If_Given (Members, Part, "Fails_When", "fails_when");
         Add_If_Given (Members, Part, "On", "on");
         return;
      end if;
      declare
         Rule : constant JSON.Value := To_Value (Attribute_Of (Part, "Rule"));
      begin
         Add_Members
           (Members,
            (if Has (Part, "On") then One_Member ("on_create", Rule)
             else Rule));
      end;
      Add_Per_Item (Members, Part);
   end Add_Rule;

   --  `name`, the rule, then `message`.
   function Check_Value (Part : Language.Item) return JSON.Value is
      Members : Member_Lists.Vector;
   begin
      Add (Members, "name", JSON.Make_String (To_String (Part.Name.Name)));
      Add_Rule (Members, Part);
      Add_If_Given (Members, Part, "Message", "message");
      return To_Object (Members);
   end Check_Value;

   --  `name`, the rule, then `message` and `severity` (Warn when not given).
   function Lint_Value (Part : Language.Item) return JSON.Value is
      Members : Member_Lists.Vector;
   begin
      Add (Members, "name", JSON.Make_String (To_String (Part.Name.Name)));
      Add_Rule (Members, Part);
      Add_If_Given (Members, Part, "Message", "message");
      Add (Members, "severity",
           JSON.Make_String
             (if Has (Part, "Severity") then Lower (Name_Of (Part, "Severity"))
              else "warn"));
      return To_Object (Members);
   end Lint_Value;

   function To_JSON (Def : Language.Definition) return JSON.Value is
      Fields, Top, Body_Members : Member_Lists.Vector;
      Preambles, Sections, Checks, Written_Checks, Lints : Value_Lists.Vector;
   begin
      for Part of Def.Items loop
         case Part_Of (Part) is
            when Field_Part =>
               Add (Fields, To_String (Part.Name.Name), Field_Value (Part));
               Add_Derived_Checks (Checks, Part);
            when Heading_Part =>
               Add (Body_Members, "h1", Heading_Value (Part));
            when Preamble_Part =>
               Preambles.Append (Preamble_Value (Part));
            when Lead_Part =>
               Add (Body_Members, "lead", Lead_Value (Part));
            when Checklist_Part =>
               Add (Body_Members, "checklist", Checklist_Value (Part));
            when Section_Part =>
               if not Has (Part, "Under") then
                  Sections.Append (Section_Value (Def, Part));
               end if;
            when Check_Part =>
               Written_Checks.Append (Check_Value (Part));
            when Lint_Part =>
               Lints.Append (Lint_Value (Part));
         end case;
      end loop;
      Checks.Append (Written_Checks);

      if not Preambles.Is_Empty then
         Add (Body_Members, "preamble", To_Array (Preambles));
      end if;
      if not Sections.Is_Empty then
         Add (Body_Members, "sections", To_Array (Sections));
         Add (Body_Members, "section_order", JSON.Make_String ("relative"));
      end if;

      Add (Top, "schema", JSON.Make_String ("synapse-note-schema/v1"));
      Add (Top, "id", JSON.Make_String (Id_Of (Def)));
      Add (Top, "frontmatter", One_Member ("fields", To_Object (Fields)));
      Add (Top, "body", To_Object (Body_Members));
      Add (Top, "checks", To_Array (Checks));
      if not Lints.Is_Empty then
         Add (Top, "lints", To_Array (Lints));
      end if;
      return To_Object (Top);
   end To_JSON;

   ---------------------------------------------------------------------------
   --  Apply
   ---------------------------------------------------------------------------

   --  The index of the part named Name in Def, or 0.
   function Part_Index
     (Def : Language.Definition; Name : String) return Natural
   is
   begin
      for I in Def.Items.First_Index .. Def.Items.Last_Index loop
         if To_String (Def.Items (I).Name.Name) = Name then
            return I;
         end if;
      end loop;
      return 0;
   end Part_Index;

   --  Whether a section of Def has `Under => Name`.
   function Has_Children (Def : Language.Definition; Name : String)
     return Boolean is
   begin
      for Other of Def.Items loop
         if Part_Of (Other) = Section_Part
           and then Has (Other, "Under")
           and then Name_Of (Other, "Under") = Name
         then
            return True;
         end if;
      end loop;
      return False;
   end Has_Children;

   --  The first problem with the `Under` of the section Part in the applied
   --  schema Def, at the override's value, or none.
   function Check_Under
     (Def : Language.Definition; Part : Language.Item; Id : String)
      return Error_Options.Option
   is
      Under  : constant Language.Attribute :=
        Part.Attributes (Find (Part.Attributes, "Under"));
      Parent : constant String := To_String (Under.Item.Name);
      Found  : constant Natural := Part_Index (Def, Parent);
   begin
      if Found = 0 or else Part_Of (Def.Items (Found)) /= Section_Part then
         return At_Value
           (Under,
            "'Under' takes a section of " & Id & ", and '" & Parent
            & "' is none");
      end if;
      if Has (Def.Items (Found), "Under") then
         return At_Value
           (Under,
            "'Under' takes a section that is not under another, and '"
            & Parent & "' is");
      end if;
      if Has_Children (Def, To_String (Part.Name.Name)) then
         return At_Value
           (Under,
            "'" & To_String (Part.Name.Name)
            & "' has sections under it, so it cannot be under another");
      end if;
      return Error_Options.None;
   end Check_Under;

   --  The error at the first of `When`, `For_Each` and `Where` that Change
   --  gives without a `Rule` to the part Base, which has `Fails_When`, or
   --  none.
   function Check_Rule_Change
     (Base, Change : Language.Item; Id : String) return Error_Options.Option
   is
   begin
      if not Has (Base, "Fails_When")
        or else Has (Change, "Fails_When")
        or else Has (Change, "Rule")
      then
         return Error_Options.None;
      end if;
      for Given of Change.Attributes loop
         declare
            Name : constant String := To_String (Given.Name.Name);
         begin
            if Is_Logic_Attribute (Name) then
               return At_Reference
                 (Given.Name,
                  Noun (Part_Of (Base)) & " '" & To_String (Base.Name.Name)
                  & "' of " & Id & " is written with 'Fails_When', so '"
                  & Name & "' has no rule to go with; give 'Fails_When', or "
                  & "a whole 'Rule'");
            end if;
         end;
      end loop;
      return Error_Options.None;
   end Check_Rule_Change;

   --  Base's part with Change's attributes laid over its own. A rule in one
   --  form takes the place of a rule in the other.
   function Merged (Base, Change : Language.Item) return Language.Item is
      function Is_Replaced (Name : String) return Boolean is
        ((Name = "Fails_When" and then Has (Change, "Rule"))
         or else (Is_Logic_Attribute (Name)
                  and then Has (Change, "Fails_When")));

      Result : Language.Item := Base;
   begin
      Result.Attributes.Clear;
      for Kept of Base.Attributes loop
         if not Is_Replaced (To_String (Kept.Name.Name)) then
            Result.Attributes.Append (Kept);
         end if;
      end loop;
      for Given of Change.Attributes loop
         declare
            At_Base : constant Natural :=
              Find (Result.Attributes, To_String (Given.Name.Name));
         begin
            if At_Base = 0 then
               Result.Attributes.Append (Given);
            else
               Result.Attributes.Replace_Element (At_Base, Given);
            end if;
         end;
      end loop;
      return Result;
   end Merged;

   --  Where a new part goes in Def: at the end, or a section with `Under`
   --  after its parent's last child.
   function New_Part_Position
     (Def : Language.Definition; Part : Language.Item) return Positive
   is
      Last : Natural := 0;
   begin
      if Part_Of (Part) = Section_Part and then Has (Part, "Under") then
         declare
            Parent : constant String := Name_Of (Part, "Under");
         begin
            for I in Def.Items.First_Index .. Def.Items.Last_Index loop
               if To_String (Def.Items (I).Name.Name) = Parent
                 or else (Part_Of (Def.Items (I)) = Section_Part
                          and then Has (Def.Items (I), "Under")
                          and then Name_Of (Def.Items (I), "Under") = Parent)
               then
                  Last := I;
               end if;
            end loop;
         end;
      end if;
      return (if Last = 0 then Def.Items.Last_Index + 1 else Last + 1);
   end New_Part_Position;

   --  The first problem with adding Part, which Def lacks, or none.
   function Check_New_Part
     (Def : Language.Definition; Part : Language.Item; Id : String)
      return Error_Options.Option
   is
      Kind : constant Part_Kind := Part_Of (Part);
      Name : constant String := To_String (Part.Name.Name);
   begin
      if Missing (Part) /= "" then
         return At_Reference
           (Part.Name,
            Id & " has no " & Word (Kind) & " '" & Name & "', and a new "
            & Word (Kind) & " needs " & Missing (Part));
      end if;
      if Kind in Heading_Part | Lead_Part | Checklist_Part then
         for Other of Def.Items loop
            if Part_Of (Other) = Kind then
               return At_Reference
                 (Part.Kind,
                  "a second " & Word (Kind) & ", '" & Name & "': " & Id
                  & " has one already, '" & To_String (Other.Name.Name)
                  & "'");
            end if;
         end loop;
      end if;
      return Error_Options.None;
   end Check_New_Part;

   --  The first problem with the patterns of Part, the part that Change
   --  gave in a schema with Fields, or none: a property that is no field, or
   --  a variable in the message that the patterns do not have. The message
   --  may be the base's; the error is then at the name in Change.
   function Check_Applied_Patterns
     (Part, Change : Language.Item; Fields : Text_Lists.Vector)
      return Error_Options.Option
   is
      Undeclared : constant Error_Options.Option :=
        Check_Properties (Part, Fields);
      Problem    : constant Optional_Text.Option := Message_Problem (Part);
   begin
      if Undeclared.Found or else not Problem.Found then
         return Undeclared;
      end if;
      return
        (if Has (Change, "Message")
         then At_Value
           (Change.Attributes (Find (Change.Attributes, "Message")),
            To_String (Problem.Value))
         else At_Reference (Change.Name, To_String (Problem.Value)));
   end Check_Applied_Patterns;

   function Apply
     (Base, Override : Language.Definition) return Read_Results.Result
   is
      Id     : constant String := Id_Of (Base);
      Result : Language.Definition := Base;
   begin
      if Id_Of (Override) /= Id then
         return Read_Results.Failure
           (Source_Errors.Make
              ("this override is for " & Id_Of (Override)
               & ", but the schema is " & Id,
               Override.Name.Line, Override.Name.Column));
      end if;

      for Change of Override.Items loop
         declare
            Name    : constant String := To_String (Change.Name.Name);
            At_Base : constant Natural := Part_Index (Result, Name);
            Problem : Error_Options.Option := Error_Options.None;
         begin
            if At_Base = 0 then
               Problem := Check_New_Part (Result, Change, Id);
               if not Problem.Found then
                  Result.Items.Insert
                    (New_Part_Position (Result, Change), Change);
               end if;
            elsif Part_Of (Result.Items (At_Base)) /= Part_Of (Change) then
               Problem :=
                 At_Reference
                   (Change.Kind,
                    "'" & Name & "' is a "
                    & Word (Part_Of (Result.Items (At_Base))) & " in " & Id
                    & ", not a " & Word (Part_Of (Change)));
            else
               Problem :=
                 Check_Rule_Change (Result.Items (At_Base), Change, Id);
               if not Problem.Found then
                  Result.Items.Replace_Element
                    (At_Base, Merged (Result.Items (At_Base), Change));
               end if;
            end if;

            if not Problem.Found and then Has (Change, "Under") then
               Problem :=
                 Check_Under
                   (Result, Result.Items (Part_Index (Result, Name)), Id);
            end if;
            if not Problem.Found then
               Problem :=
                 Check_Where (Result.Items (Part_Index (Result, Name)));
            end if;
            if not Problem.Found then
               declare
                  At_Result : constant Positive := Part_Index (Result, Name);
                  --  The applied part, named where the override names it.
                  Applied   : Language.Item := Result.Items (At_Result);
               begin
                  Applied.Name := Change.Name;
                  Problem := Check_Type_Rules (Applied);
                  if not Problem.Found then
                     Problem :=
                       Check_One_Role (Result.Items, Applied, At_Result);
                  end if;
               end;
            end if;
            if Problem.Found then
               return Read_Results.Failure (Problem.Value);
            end if;
         end;
      end loop;

      --  Only now are all fields known that the override adds.
      declare
         Fields : constant Text_Lists.Vector := Field_Names (Result.Items);
      begin
         for Change of Override.Items loop
            declare
               Problem : constant Error_Options.Option :=
                 Check_Applied_Patterns
                   (Result.Items
                      (Part_Index (Result, To_String (Change.Name.Name))),
                    Change, Fields);
            begin
               if Problem.Found then
                  return Read_Results.Failure (Problem.Value);
               end if;
            end;
         end loop;
      end;
      return Read_Results.Success (Result);
   end Apply;

end Synapse.Core.Schema_Language;
