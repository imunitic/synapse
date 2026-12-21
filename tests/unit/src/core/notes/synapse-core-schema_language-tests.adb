with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Core.Note_Operators;
with Synapse.Core.Note_Schema;

package body Synapse.Core.Schema_Language.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  The design-note schema of the design.
   Design_Note : constant String :=
     "-- The schema of a design note: one design discussion in"
     & " the vault."
     & LF & "Schema Vault_Design_Note [Version => 1,"
     & LF & "   Description => ""A design discussion, from Discussing "
     & "to Ready or Reference.""] {"
     & LF & "   Field schema   [Type => String, Required => True, Con"
     & "st => ""vault-design-note/v1""];"
     & LF & "   Field title    [Type => String, Required => True, Min"
     & "_Length => 1];"
     & LF & "   Field project  [Type => String, Required => True, Min"
     & "_Length => 1,"
     & LF & "                   In_Vocabulary => ""synapse-projects""];"
     & LF & "   Field note_id  [Type => String, Required => True, Fix"
     & "ed => True, Unique => True,"
     & LF & "                   Pattern => """"""^[a-z][a-z0-9-]*-[0-9]{"
     & "3,}$""""""];"
     & LF & "   Field created  [Type => Timestamp, Required => True, "
     & "Fixed => True];"
     & LF & "   Field updated  [Type => Timestamp, Required => True,"
     & LF & "                   Update_On => [""vault-write"", ""vault-p"
     & "atch""]];"
     & LF & "   Field tags     [Type => List, Items => String, Requir"
     & "ed => True,"
     & LF & "                   In_Vocabulary => ""synapse-tag-vocabul"
     & "ary""];"
     & LF & ""
     & LF & "   Heading  Title          [Equals => ""frontmatter.title"
     & """];"
     & LF & "   Preamble Compiled_Task  [Marker => ""> Compiled task:"""
     & ", Required => False,"
     & LF & "                            Pattern => """"""^> Compiled ta"
     & "sk: \[\[[^\]]+\]\]$""""""];"
     & LF & "   Section  Status         [Enum => [""Discussing"", ""Read"
     & "y"", ""Reference""]];"
     & LF & "   Section  Problem;"
     & LF & "   Section  Approach;"
     & LF & "   Section  Alternatives_considered [Under => Approach, "
     & "Required => False];"
     & LF & "   Section  Constraints;"
     & LF & "   Section  Open_Questions [Required => False];"
     & LF & "   Section  References     [Required => False];"
     & LF & ""
     & LF & "   Check Filename_Is_Title  [Rule => {""eq"": [{""var"": ""fi"
     & "lename.stem""}, {""var"": ""frontmatter.title""}]},"
     & LF & "                             Message => ""filename.stem: "
     & "must equal frontmatter.title""];"
     & LF & "   Check Updated_After      [Rule => {""lte"": [{""var"": ""c"
     & "reated_epoch""}, {""var"": ""updated_epoch""}]},"
     & LF & "                             Message => ""frontmatter.upd"
     & "ated: must not precede frontmatter.created""];"
     & LF & "   Check Created_Is_Updated [On => Create,"
     & LF & "                             Rule => {""eq"": [{""var"": ""cr"
     & "eated_epoch""}, {""var"": ""updated_epoch""}]},"
     & LF & "                             Message => ""frontmatter.cre"
     & "ated: must equal frontmatter.updated on creation""];"
     & LF & ""
     & LF & "   Lint No_Hard_Wrap        [For_Each => ""body.blocks"","
     & LF & "                             Where    => {""=="": [{""var"": "
     & """kind""}, ""paragraph""]},"
     & LF & "                             Rule     => {""=="": [{""var"": "
     & """lines""}, 1]},"
     & LF & "                             Message  => ""a paragraph is wra"
     & "pped by hand"","
     & LF & "                             Severity => Warn];"
     & LF & "   Lint Title_Without_Id    [Rule => {""!"": {""starts_with"
     & """: [{""var"": ""frontmatter.title""},"
     & LF & "                                                        "
     & "     {""var"": ""frontmatter.note_id""}]}},"
     & LF & "                             Severity => Warn];"
     & LF & "}"
     & LF;

   function Read_OK (Source : String) return Language.Definition is
      R : constant Read_Results.Result := Read (Source, "");
   begin
      Assert
        (Read_Results.Is_Success (R),
         "reads: " & (if Read_Results.Is_Success (R) then ""
                      else Source_Errors.Image (Read_Results.Error (R))));
      return Read_Results.Value (R);
   end Read_OK;

   --  Source must fail with exactly Message at Line and Column.
   procedure Assert_Fails
     (Source : String; Line, Column : Positive; Message : String)
   is
      R : constant Read_Results.Result := Read (Source, "");
   begin
      Assert (not Read_Results.Is_Success (R), "fails: " & Source);
      if not Read_Results.Is_Success (R) then
         declare
            Got  : constant String :=
              Source_Errors.Image (Read_Results.Error (R));
            Want : constant String :=
              Source_Errors.Image (Source_Errors.Make (Message, Line, Column));
         begin
            Assert (Got = Want, "want " & Want & ", got " & Got);
         end;
      end if;
   end Assert_Fails;

   --  A schema X of version 1 whose body is Parts.
   function Schema_With (Parts : String) return String is
     ("Schema X [Version => 1] {" & LF & Parts & LF & "}" & LF);

   procedure The_Design_Schema_Reads (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      D : constant Language.Definition := Read_OK (Design_Note);
   begin
      Assert (Kind_Of (D) = Schema_Kind, "a schema");
      Assert (Id_Of (D) = "vault-design-note/v1", "its id: " & Id_Of (D));
      Assert (Natural (D.Items.Length) = 21, "its 21 parts");
      Assert
        (To_String (D.Items (1).Kind.Name) = "Field"
         and then To_String (D.Items (1).Name.Name) = "schema",
         "the first part is the field schema");
      Assert
        (To_String (D.Items (21).Kind.Name) = "Lint"
         and then To_String (D.Items (21).Name.Name) = "Title_Without_Id",
         "the last part is the lint Title_Without_Id");
   end The_Design_Schema_Reads;

   procedure An_Override_Reads (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      D : constant Language.Definition :=
        Read_OK
          ("Override Vault_Design_Note [Version => 1] {" & LF
           & "   Preamble Compiled_Task [Pattern => ""x""];" & LF
           & "   Lint No_Hard_Wrap [Severity => Error];" & LF & "}" & LF);
   begin
      Assert (Kind_Of (D) = Override_Kind, "an override");
      Assert (Id_Of (D) = "vault-design-note/v1", "its id: " & Id_Of (D));
   end An_Override_Reads;

   procedure Ids_Follow_From_Name_And_Version
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert
        (Id_Of ("Vault_Design_Note", 1) = "vault-design-note/v1",
         "Vault_Design_Note 1");
      Assert (Id_Of ("Graph_Node", 1) = "graph-node/v1", "Graph_Node 1");
      Assert (Id_Of ("Graph_Node", 12) = "graph-node/v12", "Graph_Node 12");
   end Ids_Follow_From_Name_And_Version;

   procedure Version_Is_Required (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        ("Schema X [Description => ""d""] {" & LF & "}" & LF, 1, 8,
         "the schema 'X' needs 'Version'");
      Assert_Fails
        ("Override X {" & LF & "}" & LF, 1, 10,
         "the override 'X' needs 'Version'");
      Assert_Fails
        ("Schema X [Version => 0] {" & LF & "}" & LF, 1, 22,
         "'Version' takes a whole number of 1 or more, not 0");
   end Version_Is_Required;

   procedure An_Unknown_Attribute_Fails (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        (Schema_With ("   Field a [Type => String, Colour => Red];"), 2, 29,
         "'Colour' is not an attribute of the field 'a'");
   end An_Unknown_Attribute_Fails;

   procedure A_Wrong_Value_Kind_Fails (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        (Schema_With ("   Field a [Type => String, Required => ""yes""];"),
         2, 41, "'Required' takes True or False, not a string");
      Assert_Fails
        (Schema_With ("   Field a [Type => Text];"), 2, 21,
         "'Type' takes String, Integer, Boolean, Timestamp, List, Id or "
         & "Status, not 'Text'");
   end A_Wrong_Value_Kind_Fails;

   procedure A_Part_Name_Is_Used_Once (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        (Schema_With ("   Field a [Type => String];" & LF & "   Section a;"),
         3, 12, "the part 'a' is given twice");
   end A_Part_Name_Is_Used_Once;

   procedure A_Second_Heading_Fails (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        (Schema_With ("   Heading T;" & LF & "   Heading U;"), 3, 4,
         "a second Heading, 'U': a schema has one at most");
   end A_Second_Heading_Fails;

   procedure Under_Names_An_Earlier_Section (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        (Schema_With ("   Section A [Under => Nope];"), 2, 24,
         "'Under' takes a section written before this one, "
         & "and 'Nope' is none");
      Assert_Fails
        (Schema_With
           ("   Section A;" & LF & "   Section B [Under => A];" & LF
            & "   Section C [Under => B];"),
         4, 24,
         "'Under' takes a section that is not under another, and 'B' is");
   end Under_Names_An_Earlier_Section;

   procedure A_Part_Needs_Its_Attributes (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        (Schema_With ("   Field a [Required => True];"), 2, 10,
         "the field 'a' needs 'Type'");
      Assert_Fails
        (Schema_With ("   Check C [Rule => {""eq"": [1, 1]}];"), 2, 10,
         "the check 'C' needs 'Message'");
   end A_Part_Needs_Its_Attributes;

   procedure The_Rules_Of_Id_And_Status_Are_Checked
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        (Schema_With ("   Section S [Type => String, Enum => [""a""]];"),
         2, 23, "a section's Type can only be Status");
      Assert_Fails
        (Schema_With ("   Field s [Type => Status];"), 2, 10,
         "Type => Status needs Enum");
      Assert_Fails
        (Schema_With ("   Section S [Type => Status];"), 2, 12,
         "Type => Status needs Enum");
      Assert_Fails
        (Schema_With ("   Field i [Type => Id, Pattern => ""x""];"), 2, 25,
         "'Pattern' is implied by Type => Id");
      Assert_Fails
        (Schema_With ("   Field i [Type => Id, Unique => True];"), 2, 25,
         "'Unique' is implied by Type => Id");
      Assert_Fails
        (Schema_With ("   Field i [Type => Id, Fixed => True];"), 2, 25,
         "'Fixed' is implied by Type => Id");
      Assert_Fails
        (Schema_With
           ("   Field i [Type => Id];" & LF & "   Field j [Type => Id];"),
         3, 10, "a schema has at most one part of type Id");
      Assert_Fails
        (Schema_With
           ("   Field s [Type => Status, Enum => [""a""]];" & LF
            & "   Section T [Type => Status, Enum => [""a""]];"),
         3, 12, "a schema has at most one part of type Status");
      Assert_Fails
        ("Override Vault_Design_Note [Version => 1] {" & LF
         & "   Section Status [Type => String];" & LF & "}" & LF,
         2, 28, "a section's Type can only be Status");
   end The_Rules_Of_Id_And_Status_Are_Checked;

   procedure An_Override_Takes_No_Description
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        ("Override X [Version => 1, Description => ""d""] {" & LF & "}"
         & LF,
         1, 27, "'Description' is not an attribute of an override");
   end An_Override_Takes_No_Description;

   ---------------------------------------------------------------------------
   --  To_JSON
   ---------------------------------------------------------------------------


   package JSON renames Synapse.Core.JSON;

   use type JSON.Value;

   function Parsed (Text : String) return JSON.Value is
      R : constant JSON.Parse_Result := JSON.Parse (Text);
   begin
      Assert (R.Ok, "the expected JSON parses: " & Text);
      return R.Item;
   end Parsed;

   --  The schema document of Source, which must read.
   function Document (Source : String) return JSON.Value is
     (To_JSON (Read_OK (Source)));

   --  The body.sections of a schema X whose body is Parts.
   function Sections_Of (Parts : String) return JSON.Value is
     (JSON.Member_Value
        (JSON.Member_Value (Document (Schema_With (Parts)), "body"),
         "sections"));

   procedure Assert_JSON (Got : JSON.Value; Want : String; What : String) is
   begin
      Assert
        (Got = Parsed (Want),
         What & ": want " & JSON.To_String (Parsed (Want)) & ", got "
         & JSON.To_String (Got));
   end Assert_JSON;

   procedure An_Id_Field_Is_A_Fixed_Unique_String
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Doc : constant JSON.Value :=
        Document
          (Schema_With ("Field note_id [Type => Id, Required => True];"));
   begin
      Assert_JSON
        (JSON.Member_Value (JSON.Member_Value (Doc, "frontmatter"), "fields"),
         "{""note_id"": {""type"": ""string"", ""required"": true,"
         & " ""pattern"": ""^[a-z][a-z0-9-]*-[0-9]{3,}$"","
         & " ""mutable"": false, ""role"": ""id""}}",
         "the Id field");
      Assert_JSON
        (JSON.Member_Value (Doc, "checks"),
         "[{""name"": ""from field note_id"","
         & " ""on_create"": {""var"": ""id_is_unique""},"
         & " ""message"": ""frontmatter.note_id: identity already exists""}]",
         "the check Unique gives");
   end An_Id_Field_Is_A_Fixed_Unique_String;

   procedure A_Status_Field_And_Section_Have_A_Role
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Doc : constant JSON.Value :=
        Document
          (Schema_With
             ("Field status [Type => Status, Required => True,"
              & " Enum => [""TODO"", ""DONE""]];"));
   begin
      Assert_JSON
        (JSON.Member_Value (JSON.Member_Value (Doc, "frontmatter"), "fields"),
         "{""status"": {""type"": ""string"", ""required"": true,"
         & " ""enum"": [""TODO"", ""DONE""], ""role"": ""status""}}",
         "the Status field");
      Assert_JSON
        (JSON.Member_Value (Doc, "checks"), "[]", "no derived check");
      Assert_JSON
        (Sections_Of
           ("Section Status [Type => Status,"
            & " Enum => [""Discussing"", ""Ready""]];"),
         "[{""title"": ""Status"", ""level"": 2, ""required"": true,"
         & " ""content"": {""type"": ""string"","
         & " ""enum"": [""Discussing"", ""Ready""]},"
         & " ""role"": ""status""}]",
         "the Status section");
   end A_Status_Field_And_Section_Have_A_Role;

   --  A schema with neither type has no `role` anywhere.
   function Has_Role (Item : JSON.Value) return Boolean is
   begin
      case JSON.Kind_Of (Item) is
         when JSON.JSON_Object =>
            for I in 1 .. JSON.Length (Item) loop
               if JSON.Member_Key (Item, I) = "role"
                 or else Has_Role (JSON.Member_At (Item, I))
               then
                  return True;
               end if;
            end loop;
         when JSON.JSON_Array =>
            for I in 1 .. JSON.Length (Item) loop
               if Has_Role (JSON.Element (Item, I)) then
                  return True;
               end if;
            end loop;
         when others =>
            null;
      end case;
      return False;
   end Has_Role;

   procedure A_Schema_Without_The_Types_Has_No_Role
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert
        (not Has_Role (Document (Design_Note)),
         "no role in " & JSON.To_String (Document (Design_Note)));
   end A_Schema_Without_The_Types_Has_No_Role;

   procedure The_Design_Schema_Validates (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Result : constant Note_Schema.Check_Result :=
        Note_Schema.Validate_Schema
          (Document (Design_Note), "vault-design-note/v1",
           Note_Operators.Operators);
   begin
      Assert
        (Note_Schema.Check_Results.Is_Success (Result),
         "Validate_Schema accepts it: "
         & (if Note_Schema.Check_Results.Is_Success (Result) then ""
            else To_String (Note_Schema.Check_Results.Error (Result))));
   end The_Design_Schema_Validates;

   --  Validate_Schema requires `checks`, so a schema with no Check and no
   --  derived check still gets an empty list, and no `lints` at all.
   procedure A_Schema_Without_Checks_Validates
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Doc    : constant JSON.Value :=
        Document
          (Schema_With ("   Field a [Type => String];" & LF & "   Heading T;"));
      Result : constant Note_Schema.Check_Result :=
        Note_Schema.Validate_Schema (Doc, "x/v1", Note_Operators.Operators);
   begin
      Assert_JSON (JSON.Member_Value (Doc, "checks"), "[]", "empty checks");
      Assert (not JSON.Has_Member (Doc, "lints"), "no lints member");
      Assert
        (Note_Schema.Check_Results.Is_Success (Result),
         "Validate_Schema accepts it: "
         & (if Note_Schema.Check_Results.Is_Success (Result) then ""
            else To_String (Note_Schema.Check_Results.Error (Result))));
   end A_Schema_Without_Checks_Validates;

   procedure A_Plain_Section_Gets_Its_Defaults
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert_JSON
        (Sections_Of ("Section Problem;"),
         "[{""title"": ""Problem"", ""level"": 2, ""required"": true,"
         & " ""non_empty"": true}]",
         "Section Problem;");
      Assert_JSON
        (Sections_Of ("Section Open_Questions [Required => False];"),
         "[{""title"": ""Open Questions"", ""level"": 2,"
         & " ""required"": false, ""non_empty"": true}]",
         "the name with _ as space");
   end A_Plain_Section_Gets_Its_Defaults;

   procedure A_Section_Under_Another_Is_Its_Child
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert_JSON
        (Sections_Of
           ("Section Approach;" & LF
            & "Section Constraints;" & LF
            & "Section Alternatives_considered [Under => Approach,"
            & " Required => False];"),
         "[{""title"": ""Approach"", ""level"": 2, ""required"": true,"
         & " ""non_empty"": true, ""children"": [{""title"":"
         & " ""Alternatives considered"", ""level"": 3,"
         & " ""required"": false, ""non_empty"": true}]},"
         & " {""title"": ""Constraints"", ""level"": 2,"
         & " ""required"": true, ""non_empty"": true}]",
         "Alternatives considered under Approach");
   end A_Section_Under_Another_Is_Its_Child;

   procedure Title_And_Title_Pattern (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_JSON
        (Sections_Of ("Section Questions [Title => ""Q & A""];"),
         "[{""title"": ""Q & A"", ""level"": 2, ""required"": true,"
         & " ""non_empty"": true}]",
         "Title overrides the name");
      Assert_JSON
        (Sections_Of
           ("Section Notes [Required => False, Non_Empty => False,"
            & " Max_Occurs => 1];" & LF
            & "Section Dated_Entry [Under => Notes, Required => False,"
            & " Non_Empty => False, Repeatable => True,"
            & " Title_Pattern => ""^x$""];"),
         "[{""title"": ""Notes"", ""level"": 2, ""required"": false,"
         & " ""max_occurs"": 1, ""children"": [{""level"": 3,"
         & " ""required"": false, ""repeatable"": true,"
         & " ""title_pattern"": ""^x$""}]}]",
         "Title_Pattern gives no title");
   end Title_And_Title_Pattern;

   procedure An_Enum_Section_Is_Not_Non_Empty
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert_JSON
        (Sections_Of
           ("Section Status [Enum => [""Discussing"", ""Ready""]];"),
         "[{""title"": ""Status"", ""level"": 2, ""required"": true,"
         & " ""content"": {""type"": ""string"","
         & " ""enum"": [""Discussing"", ""Ready""]}}]",
         "Status with Enum");
   end An_Enum_Section_Is_Not_Non_Empty;

   procedure Fields_Give_Derived_Checks_First
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Doc : constant JSON.Value :=
        Document
          (Schema_With
             ("Field project [Type => String, In_Vocabulary => ""p""];"
              & LF
              & "Field note_id [Type => String, Fixed => True,"
              & " Unique => True];" & LF
              & "Field tags [Type => List, Items => String,"
              & " In_Vocabulary => ""t""];" & LF
              & "Field created [Type => Timestamp, Required => True];"
              & LF
              & "Check Same [Rule => {""eq"": [1, 1]},"
              & " Message => ""same""];"));
   begin
      Assert_JSON
        (JSON.Member_Value (Doc, "checks"),
         "[{""name"": ""from field project"","
         & " ""in"": [{""var"": ""frontmatter.project""},"
         & " {""var"": ""vocabularies.p""}],"
         & " ""message"": ""frontmatter.project: not in p.conf""},"
         & " {""name"": ""from field note_id"","
         & " ""on_create"": {""var"": ""id_is_unique""},"
         & " ""message"": ""frontmatter.note_id: identity already exists""},"
         & " {""name"": ""from field tags"","
         & " ""all"": [{""var"": ""frontmatter.tags""},"
         & " {""in"": [{""var"": """"}, {""var"": ""vocabularies.t""}]}],"
         & " ""message"": ""frontmatter.tags: every value must be in"
         & " t.conf""},"
         & " {""name"": ""Same"", ""eq"": [1, 1], ""message"": ""same""}]",
         "the derived checks, then the written one");
      Assert_JSON
        (JSON.Member_Value (JSON.Member_Value (Doc, "frontmatter"), "fields"),
         "{""project"": {""type"": ""string"", ""required"": false},"
         & " ""note_id"": {""type"": ""string"", ""required"": false,"
         & " ""mutable"": false},"
         & " ""tags"": {""type"": ""list"", ""required"": false,"
         & " ""items"": ""string""},"
         & " ""created"": {""type"": ""timestamp"", ""required"": true,"
         & " ""format"": ""YYYY-MM-DDTHH:MM:SSZ07:00"","
         & " ""timezone"": ""local""}}",
         "the fields");
   end Fields_Give_Derived_Checks_First;

   procedure On_Create_Wraps_The_Rule (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Doc : constant JSON.Value :=
        Document
          (Schema_With
             ("Check Fresh [On => Create, Rule => {""eq"": [1, 1]},"
              & " Message => ""fresh""];" & LF
              & "Lint Loud [Rule => {""eq"": [1, 2]}, Severity => Error];"
              & LF & "Lint Quiet [Rule => {""eq"": [2, 2]}];"));
   begin
      Assert_JSON
        (JSON.Member_Value (Doc, "checks"),
         "[{""name"": ""Fresh"", ""on_create"": {""eq"": [1, 1]},"
         & " ""message"": ""fresh""}]",
         "On => Create");
      Assert_JSON
        (JSON.Member_Value (Doc, "lints"),
         "[{""name"": ""Loud"", ""eq"": [1, 2], ""severity"": ""error""},"
         & " {""name"": ""Quiet"", ""eq"": [2, 2], ""severity"": ""warn""}]",
         "the lints, Warn by default");
   end On_Create_Wraps_The_Rule;

   --  The design's No_Hard_Wrap lint.
   No_Hard_Wrap_Lint : constant String :=
     "Lint No_Hard_Wrap [For_Each => ""body.blocks"","
     & " Where => {""=="": [{""var"": ""kind""}, ""paragraph""]},"
     & " Rule => {""=="": [{""var"": ""lines""}, 1]},"
     & " Message => ""a paragraph is wrapped by hand"", Severity => Warn];";

   procedure Per_Item_Attributes_Are_Carried (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Doc    : constant JSON.Value :=
        Document
          (Schema_With
             ("Heading T;" & LF & No_Hard_Wrap_Lint & LF
              & "Check Fresh [On => Create,"
              & " When => {""=="": [{""var"": ""body.sections.Status.text""},"
              & " ""Ready""]}, For_Each => ""body.blocks"","
              & " Rule => {""=="": [1, 1]}, Message => ""fresh""];"));
      Result : constant Note_Schema.Check_Result :=
        Note_Schema.Validate_Schema (Doc, "x/v1", Note_Operators.Operators);
   begin
      Assert_JSON
        (JSON.Member_Value (Doc, "lints"),
         "[{""name"": ""No_Hard_Wrap"", ""=="": [{""var"": ""lines""}, 1],"
         & " ""for_each"": ""body.blocks"","
         & " ""where"": {""=="": [{""var"": ""kind""}, ""paragraph""]},"
         & " ""message"": ""a paragraph is wrapped by hand"","
         & " ""severity"": ""warn""}]",
         "the design's No_Hard_Wrap");
      Assert_JSON
        (JSON.Member_Value (Doc, "checks"),
         "[{""name"": ""Fresh"", ""on_create"": {""=="": [1, 1]},"
         & " ""when"": {""=="": [{""var"": ""body.sections.Status.text""},"
         & " ""Ready""]}, ""for_each"": ""body.blocks"","
         & " ""message"": ""fresh""}]",
         "On => Create wraps only the rule");
      Assert
        (Note_Schema.Check_Results.Is_Success (Result),
         "Validate_Schema accepts it: "
         & (if Note_Schema.Check_Results.Is_Success (Result) then ""
            else To_String (Note_Schema.Check_Results.Error (Result))));
   end Per_Item_Attributes_Are_Carried;

   procedure Where_Needs_For_Each (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        (Schema_With
           ("   Lint L [Where => {""=="": [1, 1]},"
            & " Rule => {""=="": [1, 1]}];"),
         2, 12, "'Where' needs 'For_Each'");
      Assert_Fails
        (Schema_With
           ("   Check C [Rule => {""=="": [1, 1]}, Message => ""m"","
            & " Where => {""=="": [1, 1]}];"),
         2, 53, "'Where' needs 'For_Each'");
      Assert_Fails
        (Schema_With ("   Check C [For_Each => [1], Rule => {}];"), 2, 25,
         "'For_Each' takes a string, not a JSON array");
   end Where_Needs_For_Each;

   ---------------------------------------------------------------------------
   --  Apply
   ---------------------------------------------------------------------------

   --  An override of the design-note schema, version 1, whose body is Parts.
   function Override_With
     (Parts : String; Header : String := "Vault_Design_Note [Version => 1]")
      return String
   is ("Override " & Header & " {" & LF & Parts & LF & "}" & LF);

   --  The design-note schema with Override applied.
   function Applied (Override : String) return Read_Results.Result is
     (Apply (Read_OK (Design_Note), Read_OK (Override)));

   --  The schema document of the design-note schema with Override applied,
   --  which must succeed.
   function Applied_Document (Override : String) return JSON.Value is
      R : constant Read_Results.Result := Applied (Override);
   begin
      Assert
        (Read_Results.Is_Success (R),
         "applies: " & (if Read_Results.Is_Success (R) then ""
                        else Source_Errors.Image (Read_Results.Error (R))));
      Assert (Kind_Of (Read_Results.Value (R)) = Schema_Kind, "a schema");
      return To_JSON (Read_Results.Value (R));
   end Applied_Document;

   --  Applying Override must fail with exactly Message at Line and Column.
   procedure Assert_Apply_Fails
     (Override : String; Line, Column : Positive; Message : String)
   is
      R : constant Read_Results.Result := Applied (Override);
   begin
      Assert (not Read_Results.Is_Success (R), "fails: " & Override);
      if not Read_Results.Is_Success (R) then
         declare
            Got  : constant String :=
              Source_Errors.Image (Read_Results.Error (R));
            Want : constant String :=
              Source_Errors.Image (Source_Errors.Make (Message, Line, Column));
         begin
            Assert (Got = Want, "want " & Want & ", got " & Got);
         end;
      end if;
   end Assert_Apply_Fails;

   function Body_Member (Doc : JSON.Value; Key : String) return JSON.Value is
     (JSON.Member_Value (JSON.Member_Value (Doc, "body"), Key));

   procedure The_Design_Override_Applies (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Doc : constant JSON.Value :=
        Applied_Document
          (Override_With
             ("   Preamble Compiled_Task [Pattern => ""^> x$""];" & LF
              & "   Lint No_Hard_Wrap [Severity => Error];"));
      Result : constant Note_Schema.Check_Result :=
        Note_Schema.Validate_Schema
          (Doc, "vault-design-note/v1", Note_Operators.Operators);
   begin
      Assert_JSON
        (Body_Member (Doc, "preamble"),
         "[{""type"": ""blockquote"", ""required"": false,"
         & " ""position"": ""immediately_after_h1"","
         & " ""marker"": ""> Compiled task:"", ""pattern"": ""^> x$""}]",
         "the new pattern, the rest kept");
      Assert_JSON
        (JSON.Element (JSON.Member_Value (Doc, "lints"), 1),
         "{""name"": ""No_Hard_Wrap"", ""=="": [{""var"": ""lines""}, 1],"
         & " ""for_each"": ""body.blocks"","
         & " ""where"": {""=="": [{""var"": ""kind""}, ""paragraph""]},"
         & " ""message"": ""a paragraph is wrapped by hand"","
         & " ""severity"": ""error""}",
         "No_Hard_Wrap is an error");
      Assert
        (Note_Schema.Check_Results.Is_Success (Result),
         "Validate_Schema accepts it");
   end The_Design_Override_Applies;

   procedure An_Override_Makes_A_Section_Required
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Sections : constant JSON.Value :=
        Body_Member
          (Applied_Document
             (Override_With ("   Section Open_Questions [Required => True];")),
           "sections");
   begin
      Assert_JSON
        (JSON.Element (Sections, 5),
         "{""title"": ""Open Questions"", ""level"": 2, ""required"": true,"
         & " ""non_empty"": true}",
         "Open Questions is required");
   end An_Override_Makes_A_Section_Required;

   procedure A_Mistyped_Name_Needs_The_Attributes_Of_A_New_Part
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert_Apply_Fails
        (Override_With ("   Preamble Compiled_Tsak [Pattern => ""x""];"),
         2, 13,
         "vault-design-note/v1 has no Preamble 'Compiled_Tsak', and a new "
         & "Preamble needs 'Marker'");
      Assert_Apply_Fails
        (Override_With ("   Lint No_Hard_Wrapp [Severity => Error];"),
         2, 9,
         "vault-design-note/v1 has no Lint 'No_Hard_Wrapp', and a new "
         & "Lint needs 'Rule'");
   end A_Mistyped_Name_Needs_The_Attributes_Of_A_New_Part;

   procedure A_Part_Of_Another_Kind_Fails (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_Apply_Fails
        (Override_With ("   Field Problem [Required => False];"), 2, 4,
         "'Problem' is a Section in vault-design-note/v1, not a Field");
   end A_Part_Of_Another_Kind_Fails;

   procedure A_New_Part_Is_Added (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Doc : constant JSON.Value :=
        Applied_Document
          (Override_With
             ("   Check Words [Rule => {""eq"": [1, 1]},"
              & " Message => ""words""];" & LF
              & "   Section Risks [Under => Approach, Required => False];"));
      Checks : constant JSON.Value := JSON.Member_Value (Doc, "checks");
   begin
      Assert
        (JSON.Length (Checks) = 7, "three derived, three written, one new");
      Assert_JSON
        (JSON.Element (Checks, 7),
         "{""name"": ""Words"", ""eq"": [1, 1], ""message"": ""words""}",
         "the new check comes last");
      Assert_JSON
        (JSON.Element (Body_Member (Doc, "sections"), 3),
         "{""title"": ""Approach"", ""level"": 2, ""required"": true,"
         & " ""non_empty"": true, ""children"": [{""title"":"
         & " ""Alternatives considered"", ""level"": 3,"
         & " ""required"": false, ""non_empty"": true},"
         & " {""title"": ""Risks"", ""level"": 3, ""required"": false,"
         & " ""non_empty"": true}]}",
         "the new section is Approach's last child");
   end A_New_Part_Is_Added;

   procedure An_Added_Part_Is_Checked (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_Apply_Fails
        (Override_With ("   Heading Top [Equals => ""x""];"), 2, 4,
         "a second Heading, 'Top': vault-design-note/v1 has one already, "
         & "'Title'");
      Assert_Apply_Fails
        (Override_With ("   Section Risks [Under => Nope];"), 2, 28,
         "'Under' takes a section of vault-design-note/v1, and 'Nope' is "
         & "none");
      Assert_Apply_Fails
        (Override_With
           ("   Section Risks [Under => Alternatives_considered];"),
         2, 28,
         "'Under' takes a section that is not under another, and "
         & "'Alternatives_considered' is");
   end An_Added_Part_Is_Checked;

   procedure An_Override_Sets_Per_Item_Attributes
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Doc     : constant JSON.Value :=
        Applied_Document
          (Override_With
             ("   Check Updated_After [When => {""=="": [1, 1]}];" & LF
              & "   Lint Title_Without_Id [For_Each => ""body.blocks"","
              & " Where => {""=="": [2, 2]}, Message => ""m""];"));
      Updated : constant JSON.Value :=
        JSON.Element (JSON.Member_Value (Doc, "checks"), 5);
      Title   : constant JSON.Value :=
        JSON.Element (JSON.Member_Value (Doc, "lints"), 2);
   begin
      Assert_JSON
        (JSON.Member_Value (Updated, "when"), "{""=="": [1, 1]}",
         "When added to the base check");
      Assert (JSON.Has_Member (Updated, "message"), "its message kept");
      Assert_JSON
        (JSON.Member_Value (Title, "where"), "{""=="": [2, 2]}",
         "Where added to the base lint");
      Assert_JSON
        (JSON.Member_Value (Title, "for_each"), """body.blocks""",
         "For_Each added to the base lint");
      Assert_JSON
        (JSON.Member_Value (Title, "message"), """m""",
         "Message added to the base lint");
      Assert_Apply_Fails
        (Override_With
           ("   Check Updated_After [Where => {""=="": [1, 1]}];"),
         2, 25, "'Where' needs 'For_Each'");
   end An_Override_Sets_Per_Item_Attributes;

   procedure An_Override_Gives_The_Types (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Doc : constant JSON.Value :=
        Applied_Document
          (Override_With ("   Section Status [Type => Status];"));
   begin
      Assert_JSON
        (JSON.Member_Value
           (JSON.Element (Body_Member (Doc, "sections"), 1), "role"),
         """status""", "the base Status section gets the role");
      Assert_Apply_Fails
        (Override_With ("   Field kind [Type => Status];"), 2, 10,
         "Type => Status needs Enum");
      Assert_Apply_Fails
        (Override_With
           ("   Section Status [Type => Status];" & LF
            & "   Field kind [Type => Status, Enum => [""a""]];"),
         3, 10, "a schema has at most one part of type Status");
   end An_Override_Gives_The_Types;

   procedure An_Override_For_Another_Schema_Fails
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert_Apply_Fails
        (Override_With
           ("   Lint No_Hard_Wrap [Severity => Error];",
            "Vault_Task_Note [Version => 1]"),
         1, 10,
         "this override is for vault-task-note/v1, but the schema is "
         & "vault-design-note/v1");
      Assert_Apply_Fails
        (Override_With
           ("   Lint No_Hard_Wrap [Severity => Error];",
            "Vault_Design_Note [Version => 2]"),
         1, 10,
         "this override is for vault-design-note/v2, but the schema is "
         & "vault-design-note/v1");
   end An_Override_For_Another_Schema_Fails;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Schema_Language");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, The_Rules_Of_Id_And_Status_Are_Checked'Access,
         "The rules of the types Id and Status are checked");
      Register_Routine
        (T, An_Id_Field_Is_A_Fixed_Unique_String'Access,
         "An Id field is a fixed, unique string with the id pattern");
      Register_Routine
        (T, A_Status_Field_And_Section_Have_A_Role'Access,
         "A Status field and a Status section have the role status");
      Register_Routine
        (T, A_Schema_Without_The_Types_Has_No_Role'Access,
         "A schema without the types has no role");
      Register_Routine
        (T, An_Override_Gives_The_Types'Access,
         "An override gives the types, and Apply checks their rules");
      Register_Routine
        (T, The_Design_Schema_Reads'Access,
         "The design-note schema of the design reads");
      Register_Routine
        (T, An_Override_Reads'Access,
         "An override reads, with the id of its schema");
      Register_Routine
        (T, Ids_Follow_From_Name_And_Version'Access,
         "An id follows from the name and the version");
      Register_Routine
        (T, Version_Is_Required'Access,
         "Version is required, and 1 or more");
      Register_Routine
        (T, An_Unknown_Attribute_Fails'Access,
         "An unknown attribute of a field fails");
      Register_Routine
        (T, A_Wrong_Value_Kind_Fails'Access,
         "A value of the wrong kind fails");
      Register_Routine
        (T, A_Part_Name_Is_Used_Once'Access,
         "A part name is used once");
      Register_Routine
        (T, A_Second_Heading_Fails'Access,
         "A second Heading fails");
      Register_Routine
        (T, Under_Names_An_Earlier_Section'Access,
         "Under names an earlier section that is not under another");
      Register_Routine
        (T, A_Part_Needs_Its_Attributes'Access,
         "A part in a schema needs the attributes of its kind");
      Register_Routine
        (T, An_Override_Takes_No_Description'Access,
         "An override takes no Description");
      Register_Routine
        (T, The_Design_Schema_Validates'Access,
         "The design-note schema gives a document Validate_Schema accepts");
      Register_Routine
        (T, A_Schema_Without_Checks_Validates'Access,
         "A schema without checks gets an empty checks list and validates");
      Register_Routine
        (T, A_Plain_Section_Gets_Its_Defaults'Access,
         "A section without attributes gets its defaults");
      Register_Routine
        (T, A_Section_Under_Another_Is_Its_Child'Access,
         "A section with Under is its parent's child, one level down");
      Register_Routine
        (T, Title_And_Title_Pattern'Access,
         "Title replaces the name, and Title_Pattern gives no title");
      Register_Routine
        (T, An_Enum_Section_Is_Not_Non_Empty'Access,
         "A section with Enum has content and no non_empty");
      Register_Routine
        (T, Fields_Give_Derived_Checks_First'Access,
         "Unique and In_Vocabulary give checks before the written ones");
      Register_Routine
        (T, On_Create_Wraps_The_Rule'Access,
         "On => Create wraps the rule, and lints carry their severity");
      Register_Routine
        (T, Per_Item_Attributes_Are_Carried'Access,
         "When, For_Each, Where and a lint's Message are carried");
      Register_Routine
        (T, Where_Needs_For_Each'Access,
         "Where needs For_Each, and For_Each takes a string");
      Register_Routine
        (T, The_Design_Override_Applies'Access,
         "The design's override changes the pattern and the lint severity");
      Register_Routine
        (T, An_Override_Makes_A_Section_Required'Access,
         "An override makes an optional section required");
      Register_Routine
        (T, A_Mistyped_Name_Needs_The_Attributes_Of_A_New_Part'Access,
         "A mistyped part name fails for lack of a new part's attributes");
      Register_Routine
        (T, A_Part_Of_Another_Kind_Fails'Access,
         "An override part of another kind than the schema's fails");
      Register_Routine
        (T, A_New_Part_Is_Added'Access,
         "A new check comes last, a new section after its parent's children");
      Register_Routine
        (T, An_Added_Part_Is_Checked'Access,
         "A second Heading and a wrong Under fail");
      Register_Routine
        (T, An_Override_Sets_Per_Item_Attributes'Access,
         "An override adds When, For_Each, Where and Message by part name");
      Register_Routine
        (T, An_Override_For_Another_Schema_Fails'Access,
         "An override of another name or version fails");
   end Register_Tests;

end Synapse.Core.Schema_Language.Tests;
