with Ada.Directories;
with Ada.Strings.Unbounded;

with AUnit.Assertions;
with Synapse.Adapters.Fake_Variables;
with Synapse.Adapters.File_Bytes;
with Synapse.Core.JSON;
with Synapse.Core.Language.Source_Errors;
with Synapse.Core.Schema_Language;
with Synapse.Test_Scratch;

package body Synapse.Adapters.Schema_Loader.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Synapse.Test_Scratch;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   procedure Put (Path, Text : String) is
      Slash : Natural := 0;
   begin
      for I in reverse Path'Range loop
         if Path (I) = '/' then
            Slash := I;
            exit;
         end if;
      end loop;
      Ada.Directories.Create_Path (Path (Path'First .. Slash - 1));
      File_Bytes.Write (Path, Text);
   end Put;

   function Tags_Schema (Name : String := "A") return String is
     ("Schema " & Name & " [Version => 1] {" & LF &
      "   Field tags  [Type => List, Required => True];" & LF &
      "   Field title [Type => String];" & LF &
      "   Heading Title [Required => False];" & LF & "}" & LF);

   --  A schema that passes Note_Schema.Validate_Schema.
   function Title_Schema (Name : String) return String is
     ("Schema " & Name & " [Version => 1] {" & LF &
      "   Field title [Type => String, Required => True];" & LF &
      "   Heading Title [Required => False];" & LF & "}" & LF);

   function Fault (Result : Load_Result) return String is
     (if Load_Results.Is_Success (Result) then "<loaded>"
      else To_String (Load_Results.Error (Result)));

   --  Whether the loaded schema has a `tags` field and requires it.
   function Tags_Required (Result : Load_Result) return Boolean is
     (Load_Results.Is_Success (Result)
      and then Core.JSON.As_Boolean
        (Core.JSON.Member_Value
           (Core.JSON.Member_Value
              (Core.JSON.Member_Value
                 (Core.JSON.Member_Value
                    (Load_Results.Value (Result), "frontmatter"),
                  "fields"),
               "tags"),
            "required")));

   procedure Faults_Are_Named (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      V   : Fake_Variables.Fake_Variables;
   begin
      Assert
        (Fault (Load_Schema (V, "", "a/v1")) = "ContentRootMissing",
         "no content root");
      V.Set ("SYNAPSE_CONTENT_ROOT", "");
      Assert
        (Fault (Load_Schema (V, "", "a/v1")) = "ContentRootMissing",
         "an empty one");
      V.Set ("SYNAPSE_CONTENT_ROOT", Path (Dir));
      Assert
        (Fault (Load_Schema (V, "", "a/v1")) = "FileNotFound", "no file");
      Put
        (Path (Dir, "schema/a/v1.synapse"), "Schema A [Version => 1] {" & LF);
      declare
         Got : constant String := Fault (Load_Schema (V, "", "a/v1"));
         Want : constant String := Path (Dir, "schema/a/v1.synapse") & ":";
      begin
         Assert
           (Got'Length > Want'Length
            and then Got (Got'First .. Got'First + Want'Length - 1) = Want,
            "a syntax error names its file, line and column: " & Got);
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Faults_Are_Named;

   procedure A_Schema_Must_Have_The_Id_Of_Its_Path
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      V    : Fake_Variables.Fake_Variables;
   begin
      V.Set ("SYNAPSE_CONTENT_ROOT", Path (Dir));
      Put (Path (Dir, "schema/a/v1.synapse"), Tags_Schema ("B"));
      Assert
        (Fault (Load_Schema (V, "", "a/v1")) =
         Path (Dir, "schema/a/v1.synapse") &
         ":1:8: the schema in this file is b/v1, but its path says a/v1",
         "a name that does not match: " & Fault (Load_Schema (V, "", "a/v1")));
      Put
        (Path (Dir, "schema/a/v1.synapse"),
         "Schema A [Version => 2] {" & LF &
         "   Heading Title [Required => False];" & LF & "}" & LF);
      Assert
        (Fault (Load_Schema (V, "", "a/v1")) =
         Path (Dir, "schema/a/v1.synapse") &
         ":1:8: the schema in this file is a/v2, but its path says a/v1",
         "a Version that does not match: "
         & Fault (Load_Schema (V, "", "a/v1")));
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Schema_Must_Have_The_Id_Of_Its_Path;

   procedure A_Vault_Override_Is_Applied (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      V     : Fake_Variables.Fake_Variables;
      Vault : constant String  := Path (Dir, "vault");
   begin
      V.Set ("SYNAPSE_CONTENT_ROOT", Path (Dir, "content"));
      V.Set ("XDG_CONFIG_HOME", Path (Dir, "config"));
      V.Set ("HOME", Path (Dir, "home"));
      Put (Path (Dir, "content/schema/a/v1.synapse"), Tags_Schema ("A"));
      Put (Path (Dir, "content/schema/b/v1.synapse"), Tags_Schema ("B"));
      Ada.Directories.Create_Path (Vault);
      Assert (Tags_Required (Load_Schema (V, Vault, "a/v1")), "as shipped");

      Put
        (Path (Dir, "vault/.synapse/schema-overrides/a/v1.synapse"),
         "Override A [Version => 1] {" & LF &
         "   Field tags [Required => False];" & LF & "}" & LF);
      Assert
        (Load_Results.Is_Success (Load_Schema (V, Vault, "a/v1"))
         and then not Tags_Required (Load_Schema (V, Vault, "a/v1")),
         "the vault's override changes the field: "
         & Fault (Load_Schema (V, Vault, "a/v1")));
      Assert
        (Tags_Required (Load_Schema (V, Vault, "b/v1")),
         "an override for one id never affects another");
      Assert
        (Tags_Required (Load_Schema (V, "", "a/v1")),
         "without a vault no override is read");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Vault_Override_Is_Applied;

   procedure An_Override_Text_Is_Applied_To_Its_Shipped_Schema
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      package Read_Results renames Core.Schema_Language.Read_Results;
      Dir : constant Scratch := Make;
      V   : Fake_Variables.Fake_Variables;

      function Applied (Text : String) return Read_Results.Result is
        (Apply_Override
           (V, Read_Results.Value (Core.Schema_Language.Read (Text, ""))));

      function Message (Result : Read_Results.Result) return String is
        (if Read_Results.Is_Success (Result) then "<applied>"
         else Core.Language.Source_Errors.Image (Read_Results.Error (Result)));
   begin
      Put (Path (Dir, "content/schema/a/v1.synapse"), Tags_Schema ("A"));
      Assert
        (Message
           (Applied
              ("Override A [Version => 1] {" & LF & "   Section Risks;" & LF &
               "}" & LF))
         = "1:10: no shipped schema a/v1 for this override",
         "no content root, no shipped schema");
      V.Set ("SYNAPSE_CONTENT_ROOT", Path (Dir, "content"));
      declare
         Got : constant Read_Results.Result :=
           Applied
             ("Override A [Version => 1] {" & LF &
              "   Field tags [Required => False];" & LF & "}" & LF);
      begin
         Assert
           (Read_Results.Is_Success (Got)
            and then not Core.JSON.As_Boolean
              (Core.JSON.Member_Value
                 (Core.JSON.Member_Value
                    (Core.JSON.Member_Value
                       (Core.JSON.Member_Value
                          (Core.Schema_Language.To_JSON
                             (Read_Results.Value (Got)),
                           "frontmatter"),
                        "fields"),
                     "tags"),
                  "required")),
            "the override changes the shipped field: " & Message (Got));
      end;
      Assert
        (Message
           (Applied
              ("Override B [Version => 1] {" & LF & "   Section Risks;" & LF &
               "}" & LF))
         = "1:10: no shipped schema b/v1 for this override",
         "an id the package lacks");
      declare
         Found : constant String :=
           Message
             (Applied
                ("Override A [Version => 1] {" & LF &
                 "   Section Risks [Under => Nowhere];" & LF & "}" & LF));
      begin
         Assert
           (Found'Length > 2
            and then Found (Found'First .. Found'First + 1) = "2:",
            "what Apply finds, with no file: " & Found);
      end;
      Put (Path (Dir, "content/schema/a/v1.synapse"), "Schema A {");
      Assert
        (Ada.Strings.Unbounded.Index
           (To_Unbounded_String
              (Message
                 (Applied
                    ("Override A [Version => 1] {" & LF &
                     "   Section Risks;" & LF & "}" & LF))),
            Path (Dir, "content/schema/a/v1.synapse") & ":") = 1,
         "a broken shipped file is its own error");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end An_Override_Text_Is_Applied_To_Its_Shipped_Schema;

   procedure An_Override_In_The_Configuration_Is_Not_Read
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      V     : Fake_Variables.Fake_Variables;
      Vault : constant String  := Path (Dir, "vault");
      Relax : constant String  :=
        "Override A [Version => 1] {" & LF &
        "   Field tags [Required => False];" & LF & "}" & LF;
   begin
      V.Set ("SYNAPSE_CONTENT_ROOT", Path (Dir, "content"));
      V.Set ("XDG_CONFIG_HOME", Path (Dir, "config"));
      V.Set ("HOME", Path (Dir, "home"));
      Put (Path (Dir, "content/schema/a/v1.synapse"), Tags_Schema ("A"));
      Ada.Directories.Create_Path (Vault);
      Put (Path (Dir, "config/synapse/schema-overrides/a/v1.synapse"), Relax);
      Put (Path (Dir, "config/synapse/schema-overrides/a/v1.yaml"), Relax);
      Put (Path (Dir, "home/.claude/schema-overrides/a/v1.synapse"), Relax);
      Assert
        (Tags_Required (Load_Schema (V, Vault, "a/v1")),
         "only the vault's overrides count");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end An_Override_In_The_Configuration_Is_Not_Read;

   procedure A_Broken_Override_Names_Its_File_Line_And_Column
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      V     : Fake_Variables.Fake_Variables;
      Vault : constant String  := Path (Dir, "vault");
      File  : constant String  :=
        Path (Dir, "vault/.synapse/schema-overrides/a/v1.synapse");
   begin
      V.Set ("SYNAPSE_CONTENT_ROOT", Path (Dir, "content"));
      Put (Path (Dir, "content/schema/a/v1.synapse"), Tags_Schema ("A"));
      Put
        (File,
         "Override A [Version => 1] {" & LF &
         "   Lint No_Hard_Wrapp [Severity => Error];" & LF & "}" & LF);
      Assert
        (Fault (Load_Schema (V, Vault, "a/v1")) =
         File & ":2:9: a/v1 has no Lint 'No_Hard_Wrapp', and a new Lint "
         & "needs 'Fails_When' or 'Rule'",
         "a missing part: " & Fault (Load_Schema (V, Vault, "a/v1")));

      Put
        (File,
         "Override B [Version => 1] {" & LF &
         "   Field tags [Required => False];" & LF & "}" & LF);
      Assert
        (Fault (Load_Schema (V, Vault, "a/v1")) =
         File & ":1:10: the schema in this file is b/v1, but its path says "
         & "a/v1",
         "an override for another id: "
         & Fault (Load_Schema (V, Vault, "a/v1")));

      Put (File, Tags_Schema ("A"));
      Assert
        (Fault (Load_Schema (V, Vault, "a/v1")) =
         File & ":1:1: expected an Override, found a Schema",
         "a schema where an override goes: "
         & Fault (Load_Schema (V, Vault, "a/v1")));
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Broken_Override_Names_Its_File_Line_And_Column;

   --  Every problem Check_Files gives, as `file:line:column: message`, one
   --  per line.
   function Images (V : Fake_Variables.Fake_Variables; Vault : String)
     return String
   is
      Text : Unbounded_String;
   begin
      for P of Check_Files (V, Vault) loop
         Append (Text, Core.Language.Source_Errors.Image (P) & LF);
      end loop;
      return To_String (Text);
   end Images;

   procedure The_Shipped_Schemas_Have_No_Problems
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      V : Fake_Variables.Fake_Variables;
   begin
      V.Set ("SYNAPSE_CONTENT_ROOT", "../../packages/synapse");
      Assert (Images (V, "") = "", "shipped schemas: " & Images (V, ""));
   end The_Shipped_Schemas_Have_No_Problems;

   procedure The_Shipped_Design_Schema_Marks_Its_Id_And_Status
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use Core.JSON;
      V      : Fake_Variables.Fake_Variables;
      Result : Load_Result;
   begin
      V.Set ("SYNAPSE_CONTENT_ROOT", "../../packages/synapse");
      Result := Load_Schema (V, "", "vault-design-note/v1");
      Assert (Load_Results.Is_Success (Result), Fault (Result));
      declare
         Doc      : constant Value := Load_Results.Value (Result);
         Note_Id  : constant Value :=
           Member_Value
             (Member_Value (Member_Value (Doc, "frontmatter"), "fields"),
              "note_id");
         Sections : constant Value :=
           Member_Value (Member_Value (Doc, "body"), "sections");
         Found    : Boolean := False;
      begin
         Assert
           (As_String (Member_Value (Note_Id, "role")) = "id",
            "note_id has role id");
         for I in 1 .. Length (Sections) loop
            if As_String (Member_Value (Element (Sections, I), "title"))
              = "Status"
            then
               Found := True;
               Assert
                 (Has_Member (Element (Sections, I), "role")
                  and then As_String
                    (Member_Value (Element (Sections, I), "role"))
                    = "status",
                  "the Status section has role status");
            end if;
         end loop;
         Assert (Found, "the design schema has a Status section");
      end;
   end The_Shipped_Design_Schema_Marks_Its_Id_And_Status;

   procedure A_Broken_Override_Is_One_Problem (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      V     : Fake_Variables.Fake_Variables;
      Vault : constant String  := Path (Dir, "vault");
      File  : constant String  :=
        Path (Dir, "vault/.synapse/schema-overrides/a/v1.synapse");

      --  Check_Files over the vault with Text as the override gives Want.
      procedure Expect (Text, Want, What : String) is
      begin
         Put (File, Text);
         Assert (Images (V, Vault) = Want, What & ": " & Images (V, Vault));
      end Expect;
   begin
      V.Set ("SYNAPSE_CONTENT_ROOT", Path (Dir, "content"));
      Put
        (Path (Dir, "content/schema/a/v1.synapse"),
         "Schema A [Version => 1] {" & LF &
         "   Field title [Type => String, Required => True];" & LF &
         "   Heading Title [Required => False];" & LF &
         "   Check Always [Rule => {""=="": [1, 1]}, Message => ""never""];"
         & LF & "}" & LF);
      Assert (Images (V, Vault) = "", "no override: " & Images (V, Vault));

      Expect
        ("Override A [Version => 1] {" & LF &
         "   Field title [Required => False];" & LF & "}" & LF,
         "", "a valid override");
      Put (File, "Override A [Version => 1] {" & LF);
      declare
         Got : constant String := Images (V, Vault);
      begin
         Assert
           (Got'Length > File'Length + 1
            and then Got (Got'First .. Got'First + File'Length) = File & ":"
            and then (for all I in Got'First .. Got'Last - 1 =>
                        Got (I) /= LF),
            "a syntax error is one problem with its file: " & Got);
      end;
      Expect
        ("Schema A [Version => 1] {" & LF &
         "   Field title [Type => String];" & LF & "}" & LF,
         File & ":1:1: expected an Override, found a Schema" & LF,
         "a schema where an override goes");
      Expect
        ("Override B [Version => 1] {" & LF &
         "   Field title [Required => False];" & LF & "}" & LF,
         File & ":1:10: the schema in this file is b/v1, but its path says "
         & "a/v1" & LF,
         "an override for another id");
      Expect
        ("Override A [Version => 1] {" & LF &
         "   Lint No_Hard_Wrapp [Severity => Error];" & LF & "}" & LF,
         File & ":2:9: a/v1 has no Lint 'No_Hard_Wrapp', and a new Lint "
         & "needs 'Fails_When' or 'Rule'" & LF,
         "a missing part");

      declare
         Other : constant String :=
           Path (Dir, "vault/.synapse/schema-overrides/b/v1.synapse");
      begin
         Ada.Directories.Delete_File (File);
         Put
           (Other,
            "Override B [Version => 1] {" & LF &
            "   Field title [Required => False];" & LF & "}" & LF);
         Assert
           (Images (V, Vault) =
            Other & ":1:10: no shipped schema b/v1 for this override" & LF,
            "an override with no shipped schema: " & Images (V, Vault));
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Broken_Override_Is_One_Problem;

   procedure A_Vault_Schema_Is_Found_First (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      V     : Fake_Variables.Fake_Variables;
      Vault : constant String  := Path (Dir, "vault");
      Own   : constant String  :=
        Path (Dir, "vault/.synapse/schema/meeting/v1.synapse");
      Where : Location;
   begin
      Put (Own, Tags_Schema ("Meeting"));
      Where := Locate (V, Vault, "meeting/v1");
      Assert
        (Where.Found and then Where.Source = From_Vault
         and then To_String (Where.Path) = Own,
         "the vault file is found without a content root");
      Assert
        (Tags_Required (Load_Schema (V, Vault, "meeting/v1")),
         "and loads without one: "
         & Fault (Load_Schema (V, Vault, "meeting/v1")));
      Assert
        (Fault (Load_Schema (V, Vault, "a/v1")) = "ContentRootMissing",
         "only a package schema needs the content root");

      V.Set ("SYNAPSE_CONTENT_ROOT", Path (Dir, "content"));
      Put (Path (Dir, "content/schema/a/v1.synapse"), Tags_Schema ("A"));
      Assert
        (Tags_Required (Load_Schema (V, Vault, "meeting/v1")),
         "a vault schema loads with a content root too");
      Where := Locate (V, Vault, "a/v1");
      Assert
        (Where.Found and then Where.Source = From_Package
         and then To_String (Where.Path) =
           Path (Dir, "content/schema/a/v1.synapse"),
         "with no vault file the package is used");
      Assert (Tags_Required (Load_Schema (V, Vault, "a/v1")), "and loads");
      Assert
        (not Locate (V, Vault, "none/v1").Found
         and then Fault (Load_Schema (V, Vault, "none/v1")) = "FileNotFound",
         "neither file");
      Assert
        (not Locate (V, Vault, "../meeting/v1").Found,
         "an unsafe id is never looked up");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Vault_Schema_Is_Found_First;

   procedure A_Shipped_Id_In_The_Vault_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      V     : Fake_Variables.Fake_Variables;
      Vault : constant String  := Path (Dir, "vault");
      Copy  : constant String  :=
        Path (Dir, "vault/.synapse/schema/a/v1.synapse");
      Want  : constant String  :=
        Copy & ":1:8: a/v1 is a shipped schema; copy it under a kind name "
        & "of your own";
   begin
      V.Set ("SYNAPSE_CONTENT_ROOT", Path (Dir, "content"));
      Put (Path (Dir, "content/schema/a/v1.synapse"), Title_Schema ("A"));
      Put (Copy, Title_Schema ("A"));
      Assert
        (Fault (Load_Schema (V, Vault, "a/v1")) = Want,
         "Load_Schema refuses it: " & Fault (Load_Schema (V, Vault, "a/v1")));
      Assert
        (Images (V, Vault) = Want & LF,
         "Check_Files names it: " & Images (V, Vault));
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Shipped_Id_In_The_Vault_Is_Refused;

   procedure A_Broken_Vault_Schema_Is_A_Problem
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      V     : Fake_Variables.Fake_Variables;
      Vault : constant String  := Path (Dir, "vault");
      Own   : constant String  :=
        Path (Dir, "vault/.synapse/schema/meeting/v1.synapse");
   begin
      Put (Own, Title_Schema ("Meeting"));
      Assert (Images (V, Vault) = "", "a good one: " & Images (V, Vault));
      Put (Own, Title_Schema ("Other"));
      Assert
        (Images (V, Vault) =
         Own & ":1:8: the schema in this file is other/v1, but its path says "
         & "meeting/v1" & LF,
         "the id of its path: " & Images (V, Vault));
      Assert
        (Fault (Load_Schema (V, Vault, "meeting/v1")) =
         Own & ":1:8: the schema in this file is other/v1, but its path says "
         & "meeting/v1",
         "Load_Schema gives the same: "
         & Fault (Load_Schema (V, Vault, "meeting/v1")));
      Put
        (Own,
         "Schema Meeting [Version => 1] {" & LF &
         "   Field status [Type => Status];" & LF & "}" & LF);
      Assert
        (Images (V, Vault) = Own & ":2:10: Type => Status needs Enum" & LF,
         "an error at its line and column: " & Images (V, Vault));
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Broken_Vault_Schema_Is_A_Problem;

   procedure Schemas_Are_Listed_From_Both_Sources
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      V      : Fake_Variables.Fake_Variables;
      Vault  : constant String  := Path (Dir, "vault");
      Listed : Listed_Vectors.Vector;

      procedure Expect
        (At_Index : Positive; Id, File : String; Source : Schema_Source;
         Reserved : Boolean)
      is
         Item : constant Listed_Schema := Listed (At_Index);
      begin
         Assert
           (To_String (Item.Id) = Id and then To_String (Item.Path) = File
            and then Item.Source = Source and then Item.Reserved = Reserved,
            "row" & At_Index'Image & ": " & To_String (Item.Id) & " "
            & To_String (Item.Path) & " " & Item.Source'Image
            & Item.Reserved'Image);
      end Expect;
   begin
      V.Set ("SYNAPSE_CONTENT_ROOT", Path (Dir, "content"));
      Put (Path (Dir, "content/schema/b/v1.synapse"), Tags_Schema ("B"));
      Put
        (Path (Dir, "vault/.synapse/schema/b/v1.synapse"), Tags_Schema ("B"));
      Put
        (Path (Dir, "vault/.synapse/schema/a/v1.synapse"), Tags_Schema ("A"));
      Listed := List_Schemas (V, Vault);
      Assert (Natural (Listed.Length) = 3, "three rows" & Listed.Length'Image);
      Expect
        (1, "a/v1", Path (Dir, "vault/.synapse/schema/a/v1.synapse"),
         From_Vault, False);
      Expect
        (2, "b/v1", Path (Dir, "vault/.synapse/schema/b/v1.synapse"),
         From_Vault, True);
      Expect
        (3, "b/v1", Path (Dir, "content/schema/b/v1.synapse"), From_Package,
         False);
      Assert
        (Natural (List_Schemas (V, "").Length) = 1, "no vault: the package");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Schemas_Are_Listed_From_Both_Sources;

   procedure Vocabularies_Are_Found_Through_The_Tiers
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      V   : Fake_Variables.Fake_Variables;
   begin
      V.Set ("HOME", Path (Dir));
      Assert
        (not Load_Vocabulary (V, "synapse-tag-vocabulary.conf").Found, "none");
      Put
        (Path (Dir, ".claude/synapse-tag-vocabulary.conf"),
         "a" & LF & "b" & LF);
      declare
         Found : constant Maybe_Text :=
           Load_Vocabulary (V, "synapse-tag-vocabulary.conf");
      begin
         Assert
           (Found.Found and then To_String (Found.Value) = "a" & LF & "b" & LF,
            "read");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Vocabularies_Are_Found_Through_The_Tiers;

   procedure Schema_Ids_Must_Be_Kind_Slash_Version
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Safe (Id : String) is
      begin
         Assert (Is_Safe_Schema_Id (Id), "safe: " & Id);
      end Safe;

      procedure Unsafe (Id : String) is
      begin
         Assert (not Is_Safe_Schema_Id (Id), "unsafe: '" & Id & "'");
      end Unsafe;
   begin
      Safe ("vault-note/v1");
      Safe ("vault_task_note/v1");
      Safe ("a/b/c");
      Safe ("A1/B2");
      Unsafe ("");
      Unsafe ("vault-note");
      Unsafe ("../secret");
      Unsafe ("a/../b");
      Unsafe ("/a/b");
      Unsafe ("a//b");
      Unsafe ("a/b/");
      Unsafe ("a/./b");
      Unsafe ("a\b");
      Unsafe ("a/b.yaml");
      Unsafe ("a/b c");
      Unsafe ("a/b:c");
      Unsafe ("/");
   end Schema_Ids_Must_Be_Kind_Slash_Version;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Adapters.Schema_Loader");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Faults_Are_Named'Access, "Faults are named");
      Register_Routine
        (T, A_Schema_Must_Have_The_Id_Of_Its_Path'Access,
         "A schema must have the id of its path");
      Register_Routine
        (T, A_Vault_Override_Is_Applied'Access,
         "A vault override is applied");
      Register_Routine
        (T, An_Override_Text_Is_Applied_To_Its_Shipped_Schema'Access,
         "An override text is applied to its shipped schema");
      Register_Routine
        (T, An_Override_In_The_Configuration_Is_Not_Read'Access,
         "An override in the configuration is not read");
      Register_Routine
        (T, A_Broken_Override_Names_Its_File_Line_And_Column'Access,
         "A broken override names its file, line and column");
      Register_Routine
        (T, The_Shipped_Schemas_Have_No_Problems'Access,
         "The shipped schemas have no problems");
      Register_Routine
        (T, The_Shipped_Design_Schema_Marks_Its_Id_And_Status'Access,
         "The shipped design schema marks its id and status");
      Register_Routine
        (T, A_Broken_Override_Is_One_Problem'Access,
         "A broken override is one problem");
      Register_Routine
        (T, A_Vault_Schema_Is_Found_First'Access,
         "A vault schema is found first");
      Register_Routine
        (T, A_Shipped_Id_In_The_Vault_Is_Refused'Access,
         "A shipped id in the vault is refused");
      Register_Routine
        (T, A_Broken_Vault_Schema_Is_A_Problem'Access,
         "A broken vault schema is a problem");
      Register_Routine
        (T, Schemas_Are_Listed_From_Both_Sources'Access,
         "Schemas are listed from both sources");
      Register_Routine
        (T, Vocabularies_Are_Found_Through_The_Tiers'Access,
         "Vocabularies are found through the tiers");
      Register_Routine
        (T, Schema_Ids_Must_Be_Kind_Slash_Version'Access,
         "Schema ids must be kind/version");
   end Register_Tests;

end Synapse.Adapters.Schema_Loader.Tests;
