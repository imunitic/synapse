with Ada.Containers;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Adapters.Fake_Clock;
with Synapse.Adapters.Fake_Store;
with Synapse.Adapters.Fake_Variables;
with Synapse.Adapters.File_Bytes;
with Synapse.Test_Scratch;

package body Synapse.Adapters.Schema_Validation_Store.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Synapse.Test_Scratch;
   use type Ada.Containers.Count_Type;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   Test_Schema : constant String :=
     "Schema Vault_Note [Version => 1] {" & LF
     & "   Field schema  [Type => String, Required => True,"
     & " Const => ""vault-note/v1""];" & LF
     & "   Field title   [Type => String, Required => True];" & LF
     & "   Field note_id [Type => String, Required => True, Fixed => True];"
     & LF
     & "   Field created [Type => Timestamp, Required => True, Fixed => True];"
     & LF
     & "   Field updated [Type => Timestamp, Required => True];" & LF
     & "   Field tags    [Type => List, Items => String, Required => True];"
     & LF
     & "   Heading Title [Equals => ""frontmatter.title""];" & LF
     & "   Section Summary [Non_Empty => False];" & LF
     & "   Check Filename_Is_Title [Rule => {""eq"": [{""var"": "
     & """filename.stem""}, {""var"": ""frontmatter.title""}]},"
     & " Message => ""filename.stem: must equal frontmatter.title""];" & LF
     & "   Check Unique_Id [On => Create,"
     & " Rule => {""var"": ""id_is_unique""},"
     & " Message => ""frontmatter.note_id: already taken""];" & LF
     & "   Check Updated_After [Rule => {""lte"": [{""var"": "
     & """created_epoch""}, {""var"": ""updated_epoch""}]},"
     & " Message => ""frontmatter.updated: must not precede"
     & " frontmatter.created""];" & LF
     & "   Lint No_Hard_Wrap [For_Each => ""body.blocks"","
     & " Where => {""=="": [{""var"": ""kind""}, ""paragraph""]},"
     & " Rule => {""=="": [{""var"": ""lines""}, 1]},"
     & " Message => ""a paragraph is wrapped by hand"","
     & " Severity => Warn];" & LF
     & "}" & LF;

   Stamp : constant String := "'2026-08-30T01:00:00+02:00'";

   function Note
     (Title : String := "Example"; Summary : String := "Old.";
      Id    : String := "sb-081";
      Tags  : String := "tags: []" & LF) return String
   is ("---" & LF & "schema: vault-note/v1" & LF & "title: " & Title & LF
       & "note_id: " & Id & LF & "created: " & Stamp & LF
       & "updated: " & Stamp & LF & Tags & "---" & LF & LF & "# " & Title & LF
       & LF & "## Summary" & LF & Summary & LF);

   Wrapped : constant String :=
     Note (Summary => "This sentence got" & LF & "hard-wrapped across two"
           & " lines.");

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

   --  A content root holding the test schema, a vault for its overrides, and
   --  everything a store needs.
   type Fixture is limited record
      Dir   : Scratch := Make;
      Fake  : aliased Fake_Store.Fake_Store;
      Vars  : aliased Fake_Variables.Fake_Variables;
      Clock : aliased Fake_Clock.Fake_Clock;
   end record;

   procedure Prepare (F : in out Fixture; Schema : String := Test_Schema) is
   begin
      Put (Path (F.Dir, "schema/vault-note/v1.synapse"), Schema);
      F.Vars.Set ("SYNAPSE_CONTENT_ROOT", Path (F.Dir));
      F.Clock.Now := To_Unbounded_String ("2026-08-30T02:00:00+02:00");
   end Prepare;

   function Store_Of (F : in out Fixture) return Validation_Store
   is (Create (F.Fake'Access, F.Vars'Access, Path (F.Dir, "vault"),
               F.Clock'Access));

   --  Where the vault's override of vault-note/v1 goes.
   function Override_Path (F : Fixture) return String
   is (Path (F.Dir, "vault/.synapse/schema-overrides/vault-note/v1.synapse"));

   procedure Seed (F : in out Fixture; Node, Text : String) is
   begin
      Assert (F.Fake.Write (Node, Text).Accepted, "seed " & Node);
      F.Fake.Reads := 0;
      F.Fake.Lists := 0;
      F.Fake.Writes := 0;
   end Seed;

   procedure Unsafe_Identifiers_Fail_Before_The_Store_Is_Touched
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      declare
         S      : Validation_Store := Store_Of (F);
         Result : constant Port.Write_Result :=
           S.Write ("x.md",
                    "---" & LF & "schema: ../secret" & LF & "---" & LF);
      begin
         Assert (not Result.Accepted and then Result.Status = 422, "refused");
         Assert (To_String (Result.Body_Text)
                 = "frontmatter.schema: unsafe identifier '../secret'",
                 "its message");
         Assert (F.Fake.Writes = 0, "nothing written");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end Unsafe_Identifiers_Fail_Before_The_Store_Is_Touched;

   procedure Legacy_Notes_Pass_Through (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      declare
         S : Validation_Store := Store_Of (F);
      begin
         Assert (S.Write ("legacy.md",
                          "---" & LF & "title: Legacy" & LF & "---" & LF)
                   .Accepted, "no schema, no checks");
         Assert (F.Fake.Writes = 1, "written");
         Assert (S.Write ("plain.md", "no frontmatter").Accepted,
                 "plain text");
         Assert (S.Read ("legacy.md").Found, "reads pass through");
         Assert (S.List.Length = 2, "and lists");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end Legacy_Notes_Pass_Through;

   procedure A_Schema_Cannot_Be_Dropped (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Prepare (F);
      Seed (F, "Example.md", Note);
      declare
         S      : Validation_Store := Store_Of (F);
         Result : constant Port.Write_Result :=
           S.Write ("Example.md", "---" & LF & "title: Example" & LF & "---"
                    & LF);
      begin
         Assert (not Result.Accepted
                 and then To_String (Result.Body_Text)
                          = "frontmatter.schema: cannot be removed from a "
                            & "schema-declaring note", "refused");
         Assert (F.Fake.Writes = 0, "nothing written");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end A_Schema_Cannot_Be_Dropped;

   procedure An_Update_Reads_The_Note_But_Never_Lists_The_Vault
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Prepare (F);
      Seed (F, "Example.md", Note);
      declare
         S : Validation_Store := Store_Of (F);
      begin
         Assert (S.Write ("Example.md", Note (Summary => "Updated.")).Accepted,
                 "accepted");
         Assert (F.Fake.Reads = 1, "one read of the persisted note");
         Assert (F.Fake.Lists = 0, "no scan");
         Assert (F.Fake.Writes = 1, "one write");
         --  `updated` was stamped by the store.
         Assert (Ada.Strings.Fixed.Index
                   (F.Fake.Nodes.Element ("Example.md"),
                    "updated: 2026-08-30T02:00:00+02:00") > 0,
                 "stamped with the clock");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end An_Update_Reads_The_Note_But_Never_Lists_The_Vault;

   procedure Creation_Scans_The_Vault_Once (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Prepare (F);
      declare
         S : Validation_Store := Store_Of (F);
      begin
         Assert (S.Write ("Example.md", Note).Accepted, "accepted");
         Assert (F.Fake.Lists = 1, "one scan");
         Assert (F.Fake.Writes = 1, "one write");
         --  A create keeps the caller's own `updated`.
         Assert (Ada.Strings.Fixed.Index
                   (F.Fake.Nodes.Element ("Example.md"),
                    "updated: " & Stamp) > 0, "not stamped");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end Creation_Scans_The_Vault_Once;

   procedure A_Duplicate_Identity_Is_Refused_On_Create
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Prepare (F);
      Seed (F, "Other.md", Note (Title => "Other", Id => "sb-081"));
      declare
         S      : Validation_Store := Store_Of (F);
         Result : constant Port.Write_Result := S.Write ("Example.md", Note);
      begin
         Assert (not Result.Accepted and then Result.Status = 422,
                 "refused: " & To_String (Result.Body_Text));
         Assert (F.Fake.Writes = 0, "nothing written");
         Assert (S.Write ("Example.md", Note (Id => "sb-082")).Accepted,
                 "a different identity is fine");
         Assert (S.Write ("Example.md", Note (Id => "sb-082")).Accepted,
                 "an update is never scanned");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end A_Duplicate_Identity_Is_Refused_On_Create;

   procedure A_Rejection_Never_Calls_The_Inner_Write
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Prepare (F);
      declare
         S      : Validation_Store := Store_Of (F);
         Result : constant Port.Write_Result :=
           S.Write ("Example.md", Note (Title => "Wrong"));
      begin
         Assert (not Result.Accepted and then Result.Status = 422, "refused");
         Assert (Length (Result.Body_Text) > 0, "with a reason");
         Assert (F.Fake.Writes = 0, "never written");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end A_Rejection_Never_Calls_The_Inner_Write;

   procedure A_Warning_Is_Advisory (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Prepare (F);
      declare
         S      : Validation_Store := Store_Of (F);
         Result : constant Port.Write_Result :=
           S.Write ("Example.md", Wrapped);
      begin
         Assert (Result.Accepted, "accepted");
         Assert (Result.Status = 0 and then Length (Result.Body_Text) = 0,
                 "and the result is unaffected");
         Assert (F.Fake.Writes = 1, "written");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end A_Warning_Is_Advisory;

   function Severity_Error return String is
      Text  : constant String := Test_Schema;
      Start : constant Natural :=
        Ada.Strings.Fixed.Index (Text, "Severity => Warn");
   begin
      return Text (Text'First .. Start - 1) & "Severity => Error"
        & Text (Start + 16 .. Text'Last);
   end Severity_Error;

   procedure An_Error_Finding_Blocks_The_Write (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Prepare (F, Severity_Error);
      declare
         S      : Validation_Store := Store_Of (F);
         Result : constant Port.Write_Result :=
           S.Write ("Example.md", Wrapped);
      begin
         Assert (not Result.Accepted and then Result.Status = 422, "refused");
         Assert (To_String (Result.Body_Text)
                 = "Example.md:13: a paragraph is wrapped by hand",
                 "by the rule: " & To_String (Result.Body_Text));
         Assert (F.Fake.Writes = 0, "never written");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end An_Error_Finding_Blocks_The_Write;

   procedure An_Override_Can_Raise_A_Severity (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Prepare (F);
      declare
         S : Validation_Store := Store_Of (F);
      begin
         Assert (S.Write ("Example.md", Wrapped).Accepted,
                 "without the override the lint only warns");
      end;

      Put (Override_Path (F),
           "Override Vault_Note [Version => 1] {" & LF
           & "   Lint No_Hard_Wrap [Severity => Error];" & LF & "}" & LF);
      F.Fake.Writes := 0;
      declare
         S : Validation_Store := Store_Of (F);
      begin
         Assert (not S.Write ("Example.md", Wrapped).Accepted,
                 "the override names the lint and raises it");
         Assert (F.Fake.Writes = 0, "never written");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end An_Override_Can_Raise_A_Severity;

   procedure An_Override_Can_Relax_A_Required_Field
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
      No_Tags : constant String := Note (Tags => "");
   begin
      Prepare (F);
      declare
         S : Validation_Store := Store_Of (F);
      begin
         Assert (not S.Write ("Example.md", No_Tags).Accepted,
                 "the base schema requires tags");
         Put (Override_Path (F),
              "Override Vault_Note [Version => 1] {" & LF
              & "   Field tags [Required => False];" & LF & "}" & LF);
         Assert (S.Write ("Example.md", No_Tags).Accepted,
                 "the override makes tags optional");
         Assert (F.Fake.Writes = 1, "written once");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end An_Override_Can_Relax_A_Required_Field;

   procedure A_Schema_That_Does_Not_Load_Refuses_The_Write
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Prepare (F);
      declare
         S      : Validation_Store := Store_Of (F);
         Result : constant Port.Write_Result :=
           S.Write ("x.md", "---" & LF & "schema: nothing/v1" & LF & "---"
                    & LF);
      begin
         Assert (To_String (Result.Body_Text) = "schema: FileNotFound",
                 "no such schema: " & To_String (Result.Body_Text));
      end;
      F.Vars.Table.Delete ("SYNAPSE_CONTENT_ROOT");
      declare
         S      : Validation_Store := Store_Of (F);
         Result : constant Port.Write_Result := S.Write ("Example.md", Note);
      begin
         Assert (To_String (Result.Body_Text) = "schema: ContentRootMissing",
                 "no content root");
      end;
      Put (Path (F.Dir, "schema/bad/v1.synapse"),
           "Schema Bad [Version => 1] {" & LF
           & "   Field title [Type => String];" & LF & "}" & LF);
      F.Vars.Set ("SYNAPSE_CONTENT_ROOT", Path (F.Dir));
      declare
         S      : Validation_Store := Store_Of (F);
         Result : constant Port.Write_Result :=
           S.Write ("x.md", "---" & LF & "schema: bad/v1" & LF & "---" & LF);
      begin
         Assert (not Result.Accepted
                 and then Ada.Strings.Fixed.Index
                            (To_String (Result.Body_Text), "schema.") > 0,
                 "an invalid schema document: "
                 & To_String (Result.Body_Text));
         Assert (F.Fake.Writes = 0, "nothing written");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end A_Schema_That_Does_Not_Load_Refuses_The_Write;

   procedure A_Rule_That_Raises_Refuses_The_Write (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F      : Fixture;
      Broken : constant String :=
        "Schema Vault_Note [Version => 1] {" & LF
        & "   Field title [Type => String];" & LF
        & "   Heading Title [Required => False];" & LF
        & "   Check Hard_Wrap [Rule => {""hard_wrap"": [{""var"": "
        & """body.prose""}, 0]}, Message => ""wrapped""];" & LF
        & "}" & LF;
   begin
      Prepare (F, Broken);
      declare
         S      : Validation_Store := Store_Of (F);
         Result : constant Port.Write_Result :=
           S.Write ("x.md", "---" & LF & "schema: vault-note/v1" & LF
                    & "title: X" & LF & "---" & LF & "# X" & LF);
      begin
         Assert (To_String (Result.Body_Text) = "checks: InvalidArguments",
                 "named: " & To_String (Result.Body_Text));
         Assert (F.Fake.Writes = 0, "never written");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end A_Rule_That_Raises_Refuses_The_Write;

   procedure A_Missing_Vocabulary_Skips_The_File (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F      : Fixture;
      Vocab  : constant String :=
        "Schema Vault_Note [Version => 1] {" & LF
        & "   Field tags [Type => List, Items => String];" & LF
        & "   Heading Title [Required => False];" & LF
        & "   Check Tags_Known [Rule => {""all"": [{""var"": "
        & """frontmatter.tags""}, {""in"": [{""var"": """"}, {""var"": "
        & """vocabularies.synapse-tag-vocabulary""}]}]},"
        & " Message => ""not in the vocabulary""];" & LF
        & "}" & LF;
      With_Tag : constant String :=
        "---" & LF & "schema: vault-note/v1" & LF & "title: T" & LF
        & "tags: [a]" & LF & "---" & LF & "# T" & LF;
   begin
      Prepare (F, Vocab);
      F.Vars.Set ("HOME", Path (F.Dir, "home"));
      declare
         S : Validation_Store := Store_Of (F);
      begin
         Assert (not S.Write ("x.md", With_Tag).Accepted,
                 "with no vocabulary file nothing is in it");
         Put (Path (F.Dir, "home/.claude/synapse-tag-vocabulary.conf"),
              "a" & LF & "b" & LF);
         declare
            Result : constant Port.Write_Result := S.Write ("x.md", With_Tag);
         begin
            Assert (Result.Accepted,
                    "found and used: " & To_String (Result.Body_Text));
         end;
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end A_Missing_Vocabulary_Skips_The_File;

   --  A schema of the vault's own, at .synapse/schema/meeting/v1.synapse.
   Meeting_Schema : constant String :=
     "Schema Meeting [Version => 1] {" & LF
     & "   Field schema    [Type => String, Required => True,"
     & " Const => ""meeting/v1""];" & LF
     & "   Field title     [Type => String, Required => True];" & LF
     & "   Field attendees [Type => List, Items => String, Required => True];"
     & LF
     & "   Heading Title [Equals => ""frontmatter.title""];" & LF
     & "}" & LF;

   function Meeting_Path (F : Fixture) return String
   is (Path (F.Dir, "vault/.synapse/schema/meeting/v1.synapse"));

   function Meeting
     (Attendees : String := "attendees: [ana, ivo]" & LF) return String
   is ("---" & LF & "schema: meeting/v1" & LF & "title: Standup" & LF
       & Attendees & "---" & LF & LF & "# Standup" & LF);

   procedure A_Note_Of_A_Vault_Schema_Is_Written
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Prepare (F);
      Put (Meeting_Path (F), Meeting_Schema);
      declare
         S      : Validation_Store := Store_Of (F);
         Result : constant Port.Write_Result := S.Write ("Standup.md", Meeting);
      begin
         Assert (Result.Accepted,
                 "a conforming note: " & To_String (Result.Body_Text));
         Assert (F.Fake.Writes = 1, "written");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end A_Note_Of_A_Vault_Schema_Is_Written;

   procedure A_Note_That_Breaks_A_Vault_Schema_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Prepare (F);
      Put (Meeting_Path (F), Meeting_Schema);
      declare
         S      : Validation_Store := Store_Of (F);
         Result : constant Port.Write_Result :=
           S.Write ("Standup.md", Meeting (Attendees => ""));
      begin
         Assert (not Result.Accepted and then Result.Status = 422, "refused");
         Assert (Ada.Strings.Fixed.Index
                   (To_String (Result.Body_Text), "frontmatter.attendees") > 0,
                 "by the vault schema: " & To_String (Result.Body_Text));
         Assert (F.Fake.Writes = 0, "never written");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end A_Note_That_Breaks_A_Vault_Schema_Is_Refused;

   procedure A_Broken_Vault_Schema_Refuses_The_Write
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Prepare (F);
      Put (Meeting_Path (F),
           "Schema Meeting [Version => 1] {" & LF
           & "   Field status [Type => Status];" & LF & "}" & LF);
      declare
         S      : Validation_Store := Store_Of (F);
         Result : constant Port.Write_Result := S.Write ("Standup.md", Meeting);
      begin
         Assert (not Result.Accepted and then Result.Status = 422, "refused");
         Assert (To_String (Result.Body_Text)
                 = "schema: " & Meeting_Path (F)
                   & ":2:10: Type => Status needs Enum",
                 "at the schema's file, line and column: "
                 & To_String (Result.Body_Text));
         Assert (F.Fake.Writes = 0, "never written");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end A_Broken_Vault_Schema_Refuses_The_Write;

   procedure A_Vault_Id_Field_Of_Its_Own_Name_Is_Unique
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F      : Fixture;
      Schema : constant String :=
        "Schema Meeting [Version => 1] {" & LF
        & "   Field title      [Type => String, Required => True];" & LF
        & "   Field meeting_id [Type => Id, Required => True];" & LF
        & "   Heading Title [Required => False];" & LF & "}" & LF;

      function With_Id (Title, Id : String) return String
      is ("---" & LF & "schema: meeting/v1" & LF & "title: " & Title & LF
          & "meeting_id: " & Id & LF & "---" & LF & LF & "# " & Title & LF);
   begin
      Prepare (F);
      Put (Meeting_Path (F), Schema);
      Seed (F, "Monday.md", With_Id ("Monday", "mt-001"));
      declare
         S      : Validation_Store := Store_Of (F);
         Result : constant Port.Write_Result :=
           S.Write ("Tuesday.md", With_Id ("Tuesday", "mt-001"));
      begin
         Assert (not Result.Accepted and then Result.Status = 422,
                 "the schema's id field is scanned: "
                 & To_String (Result.Body_Text));
         Assert (F.Fake.Writes = 0, "never written");
         Assert (S.Write ("Tuesday.md", With_Id ("Tuesday", "mt-002"))
                   .Accepted, "a different id is fine");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end A_Vault_Id_Field_Of_Its_Own_Name_Is_Unique;

   procedure A_Vault_Copy_Of_A_Shipped_Schema_Refuses_The_Write
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F    : Fixture;
      Copy : constant String :=
        Path (F.Dir, "vault/.synapse/schema/vault-task-note/v1.synapse");
      Task_Schema : constant String :=
        "Schema Vault_Task_Note [Version => 1] {" & LF
        & "   Field title [Type => String, Required => True];" & LF
        & "   Heading Title [Required => False];" & LF & "}" & LF;
   begin
      Prepare (F);
      Put (Path (F.Dir, "schema/vault-task-note/v1.synapse"), Task_Schema);
      Put (Copy, Task_Schema);
      declare
         S      : Validation_Store := Store_Of (F);
         Result : constant Port.Write_Result :=
           S.Write ("Task.md",
                    "---" & LF & "schema: vault-task-note/v1" & LF
                    & "title: Task" & LF & "---" & LF & LF & "# Task" & LF);
      begin
         Assert (not Result.Accepted and then Result.Status = 422, "refused");
         Assert (To_String (Result.Body_Text)
                 = "schema: " & Copy & ":1:8: vault-task-note/v1 is a shipped"
                   & " schema; copy it under a kind name of your own",
                 "with the reserved-id message: "
                 & To_String (Result.Body_Text));
         Assert (F.Fake.Writes = 0, "never written");
      end;
      Remove (F.Dir);
   exception
      when others =>
         Remove (F.Dir);
         raise;
   end A_Vault_Copy_Of_A_Shipped_Schema_Refuses_The_Write;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Adapters.Schema_Validation_Store");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Unsafe_Identifiers_Fail_Before_The_Store_Is_Touched'Access,
         "Unsafe identifiers fail before the store is touched");
      Register_Routine
        (T, Legacy_Notes_Pass_Through'Access, "Legacy notes pass through");
      Register_Routine
        (T, A_Schema_Cannot_Be_Dropped'Access, "A schema cannot be dropped");
      Register_Routine
        (T, An_Update_Reads_The_Note_But_Never_Lists_The_Vault'Access,
         "An update reads the note but never lists the vault");
      Register_Routine
        (T, Creation_Scans_The_Vault_Once'Access,
         "Creation scans the vault once");
      Register_Routine
        (T, A_Duplicate_Identity_Is_Refused_On_Create'Access,
         "A duplicate identity is refused on create");
      Register_Routine
        (T, A_Rejection_Never_Calls_The_Inner_Write'Access,
         "A rejection never calls the inner write");
      Register_Routine
        (T, A_Warning_Is_Advisory'Access, "A warning is advisory");
      Register_Routine
        (T, An_Error_Finding_Blocks_The_Write'Access,
         "An error finding blocks the write");
      Register_Routine
        (T, An_Override_Can_Raise_A_Severity'Access,
         "An override can raise a severity");
      Register_Routine
        (T, An_Override_Can_Relax_A_Required_Field'Access,
         "An override can relax a required field");
      Register_Routine
        (T, A_Schema_That_Does_Not_Load_Refuses_The_Write'Access,
         "A schema that does not load refuses the write");
      Register_Routine
        (T, A_Rule_That_Raises_Refuses_The_Write'Access,
         "A rule that raises refuses the write");
      Register_Routine
        (T, A_Missing_Vocabulary_Skips_The_File'Access,
         "A missing vocabulary skips the file");
      Register_Routine
        (T, A_Note_Of_A_Vault_Schema_Is_Written'Access,
         "A note of a vault schema is written");
      Register_Routine
        (T, A_Note_That_Breaks_A_Vault_Schema_Is_Refused'Access,
         "A note that breaks a vault schema is refused");
      Register_Routine
        (T, A_Broken_Vault_Schema_Refuses_The_Write'Access,
         "A broken vault schema refuses the write");
      Register_Routine
        (T, A_Vault_Id_Field_Of_Its_Own_Name_Is_Unique'Access,
         "A vault id field of its own name is unique");
      Register_Routine
        (T, A_Vault_Copy_Of_A_Shipped_Schema_Refuses_The_Write'Access,
         "A vault copy of a shipped schema refuses the write");
   end Register_Tests;

end Synapse.Adapters.Schema_Validation_Store.Tests;
