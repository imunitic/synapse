with Ada.Directories;
with Ada.Strings.Unbounded;

with AUnit.Assertions;
with Synapse.Adapters.Fake_Variables;
with Synapse.Adapters.File_Bytes;
with Synapse.Core.JSON;
with Synapse.Core.Language.Source_Errors;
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
         & "needs 'Rule'",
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
         & "needs 'Rule'" & LF,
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
        (T, An_Override_In_The_Configuration_Is_Not_Read'Access,
         "An override in the configuration is not read");
      Register_Routine
        (T, A_Broken_Override_Names_Its_File_Line_And_Column'Access,
         "A broken override names its file, line and column");
      Register_Routine
        (T, The_Shipped_Schemas_Have_No_Problems'Access,
         "The shipped schemas have no problems");
      Register_Routine
        (T, A_Broken_Override_Is_One_Problem'Access,
         "A broken override is one problem");
      Register_Routine
        (T, Vocabularies_Are_Found_Through_The_Tiers'Access,
         "Vocabularies are found through the tiers");
      Register_Routine
        (T, Schema_Ids_Must_Be_Kind_Slash_Version'Access,
         "Schema ids must be kind/version");
   end Register_Tests;

end Synapse.Adapters.Schema_Loader.Tests;
