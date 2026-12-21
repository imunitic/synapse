with Ada.Directories;
with Ada.Strings.Fixed;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;
with Synapse.Test_Vault;
with AUnit.Assertions;

package body Synapse.Commands.Schema.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;
   use Synapse.Test_Vault;

   LF : constant Character := Character'Val (10);
   HT : constant Character := ASCII.HT;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   --  A shipped schema with an id field and a status field.
   Task_Schema : constant String :=
     "Schema Vault_Task_Note [Version => 1] {" & LF &
     "   Field schema  [Type => String, Required => True," &
     " Const => ""vault-task-note/v1""];" & LF &
     "   Field title   [Type => String, Required => True];" & LF &
     "   Field task_id [Type => Id, Required => True];" & LF &
     "   Field status  [Type => Status, Required => True," &
     " Enum => [""TODO"", ""DONE""]];" & LF &
     "   Heading Title [Equals => ""frontmatter.title""];" & LF & "}" & LF;

   Meeting_Schema : constant String :=
     "Schema Meeting_Note [Version => 1] {" & LF &
     "   Field schema [Type => String, Required => True," &
     " Const => ""meeting-note/v1""];" & LF &
     "   Field title  [Type => String, Required => True];" & LF &
     "   Heading Title [Equals => ""frontmatter.title""];" & LF &
     "   Section Agenda;" & LF & "}" & LF;

   --  An override of the shipped task schema: a new section and a changed
   --  field.
   Task_Override : constant String :=
     "Override Vault_Task_Note [Version => 1] {" & LF &
     "   Field   title [Min_Length => 3];" & LF &
     "   Section Risks [Required => False];" & LF & "}" & LF;

   function Note (Schema_Id, Title : String) return String is
     ("---" & LF & "schema: " & Schema_Id & LF & "title: " & Title & LF &
      "---" & LF & "# " & Title & LF);

   procedure Prepare (F : in out Fixture; Dir : Scratch) is
   begin
      Use_Vault (F, Dir);
      Put_Schema (Dir, "vault-task-note/v1", Task_Schema);
      Put (Dir, ".synapse/schema/meeting-note/v1.synapse", Meeting_Schema);
   end Prepare;

   procedure List_Counts_The_Notes_Of_Each_Schema
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      Put (Dir, "A.md", Note ("meeting-note/v1", "A"));
      Put (Dir, "B.md", Note ("meeting-note/v1", "B"));
      Put (Dir, "C.md", Note ("vault-task-note/v1", "C"));
      Put (Dir, "old.md", "no schema" & LF);
      Assert (Run (Env (F), Args ("list")) = 0, "code 0");
      Assert
        (F.Console.Out_Text =
         "meeting-note/v1" & HT & "vault" & HT & "2" & LF &
         "vault-task-note/v1" & HT & "package" & HT & "1" & LF,
         "one row per schema: " & F.Console.Out_Text);
      F.Console.Clear;
      Assert (Run (Env (F), Args ("list", "--json")) = 0, "code 0 as JSON");
      Assert
        (Has
           (F.Console.Out_Text,
            "{""schemas"":[{""id"":""meeting-note/v1"",""source"":""vault"","),
         "the vault schema first: " & F.Console.Out_Text);
      Assert
        (Has
           (F.Console.Out_Text,
            """notes"":1,""reserved"":false,""overridden"":false," &
            """id_field"":""task_id""," &
            """status"":{""field"":""status""},""problem"":null}"),
         "the shipped schema's id and status: " & F.Console.Out_Text);
      Assert
        (Has
           (F.Console.Out_Text,
            """notes"":2,""reserved"":false,""overridden"":false," &
            """id_field"":null," &
            """status"":null,""problem"":null}"),
         "a schema without the types has null for both: " &
         F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end List_Counts_The_Notes_Of_Each_Schema;

   procedure List_Shows_A_Reserved_Vault_File
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      Put (Dir, ".synapse/schema/vault-task-note/v1.synapse", Task_Schema);
      Assert (Run (Env (F), Args ("list")) = 0, "code 0");
      Assert
        (Has
           (F.Console.Out_Text,
            "vault-task-note/v1" & HT & "vault" & HT & "0" & HT &
            Path (Dir, "vault/.synapse/schema/vault-task-note/v1.synapse") &
            ":1:8: vault-task-note/v1 is a shipped schema; copy it under " &
            "a kind name of your own" & LF &
            "vault-task-note/v1" & HT & "package" & HT & "0" & LF),
         "the reserved file with its problem, the shipped one usable: " &
         F.Console.Out_Text);
      F.Console.Clear;
      Assert (Run (Env (F), Args ("list", "--json")) = 0, "code 0 as JSON");
      Assert
        (Has
           (F.Console.Out_Text,
            """reserved"":true,""overridden"":false,""id_field"":null"),
         "reserved in the JSON: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end List_Shows_A_Reserved_Vault_File;

   procedure Show_Gives_The_Text_The_Summary_And_The_Skeleton
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      Assert
        (Run (Env (F), Args ("show", "meeting-note/v1")) = 0, "code 0");
      Assert
        (Ada.Strings.Fixed.Index (F.Console.Out_Text, Meeting_Schema & LF) =
         1,
         "the text first: " & F.Console.Out_Text);
      Assert
        (Has (F.Console.Out_Text, "Agenda"),
         "then the summary: " & F.Console.Out_Text);
      F.Console.Clear;
      Assert
        (Run (Env (F), Args ("show", "vault-task-note/v1", "--json")) = 0,
         "code 0 as JSON");
      Assert
        (Has
           (F.Console.Out_Text,
            "{""id"":""vault-task-note/v1"",""source"":""package"","),
         "id and source: " & F.Console.Out_Text);
      Assert
        (Has (F.Console.Out_Text, """id_field"":""task_id"""),
         "the summary: " & F.Console.Out_Text);
      Assert
        (Has (F.Console.Out_Text, "status: TODO"),
         "the skeleton: " & F.Console.Out_Text);
      Assert
        (Has (F.Console.Out_Text, """problem"":null}"),
         "no problem: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Show_Gives_The_Text_The_Summary_And_The_Skeleton;

   procedure Show_Refuses_An_Unknown_Id (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      Assert (Run (Env (F), Args ("show", "nope/v9")) = 1, "code 1");
      Assert
        (F.Console.Err_Text = "synapse schema: no schema nope/v9" & LF,
         "said on standard error: " & F.Console.Err_Text);
      Assert (F.Console.Out_Text = "", "nothing on standard output");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Show_Refuses_An_Unknown_Id;

   procedure Check_Reads_Stdin_And_Places_Each_Problem
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      F.Console.Set_Stdin
        ("Schema Meeting_Note [Version => 1] {" & LF &
         "   Field state [Type => Status];" & LF & "}" & LF);
      Assert (Run (Env (F), Args ("check", "-")) = 1, "code 1");
      Assert
        (F.Console.Out_Text = "2:10: Type => Status needs Enum" & LF,
         "the problem at its line and column: " & F.Console.Out_Text);
      F.Console.Clear;
      F.Console.Set_Stdin
        ("Schema Meeting_Note [Version => 1] {" & LF &
         "   Field state [Type => Status];" & LF & "}" & LF);
      Assert (Run (Env (F), Args ("check", "-", "--json")) = 1, "code 1");
      Assert
        (F.Console.Out_Text =
         "{""problems"":[{""file"":"""",""line"":2,""column"":10," &
         """message"":""Type => Status needs Enum""}]}" & LF,
         "the problem as JSON: " & F.Console.Out_Text);
      F.Console.Clear;
      F.Console.Set_Stdin (Meeting_Schema);
      Assert (Run (Env (F), Args ("check", "-")) = 0, "a clean text");
      Assert
        (F.Console.Out_Text = "no problems" & LF,
         "says so: " & F.Console.Out_Text);
      F.Console.Clear;
      F.Console.Set_Stdin (Meeting_Schema);
      Assert
        (Run (Env (F), Args ("check", "-", "--json")) = 0,
         "a clean text as JSON");
      Assert
        (F.Console.Out_Text = "{""problems"":[]}" & LF,
         "no problems as JSON: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Reads_Stdin_And_Places_Each_Problem;

   procedure Check_Refuses_A_Shipped_Id_And_A_Wrong_Path
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      F     : aliased Fixture;
      Wrong : constant String :=
        Path (Dir, "vault/.synapse/schema/other/v1.synapse");
   begin
      Prepare (F, Dir);
      F.Console.Set_Stdin (Task_Schema);
      Assert (Run (Env (F), Args ("check", "-")) = 1, "a shipped id");
      Assert
        (F.Console.Out_Text =
         "1:8: vault-task-note/v1 is a shipped schema; copy it under a " &
         "kind name of your own" & LF,
         "the reserved id: " & F.Console.Out_Text);
      F.Console.Clear;
      Assert
        (Run
           (Env (F),
            Args
              ("check",
               Path (Dir, "content/schema/vault-task-note/v1.synapse")))
         = 0,
         "the shipped file itself is fine: " & F.Console.Out_Text);
      F.Console.Clear;
      Put (Dir, ".synapse/schema/other/v1.synapse", Meeting_Schema);
      Assert (Run (Env (F), Args ("check", Wrong)) = 1, "a wrong path");
      Assert
        (F.Console.Out_Text =
         Wrong & ":1:8: the schema in this file is meeting-note/v1, but its " &
         "path says other/v1" & LF,
         "the path rule: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Refuses_A_Shipped_Id_And_A_Wrong_Path;

   procedure New_Writes_A_Schema_That_Check_Accepts
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir     : constant Scratch := Make;
      F       : aliased Fixture;
      Written : constant String :=
        Path (Dir, "vault/.synapse/schema/project-review/v1.synapse");
   begin
      Prepare (F, Dir);
      Assert
        (Run (Env (F), Args ("new", "project-review", "--json")) = 0,
         "code 0: " & F.Console.Err_Text);
      Assert
        (F.Console.Out_Text =
         "{""id"":""project-review/v1"",""path"":""" & Written & """}" & LF,
         "id and path: " & F.Console.Out_Text);
      Assert (Ada.Directories.Exists (Written), "the file is there");
      F.Console.Clear;
      Assert
        (Run (Env (F), Args ("check", Written)) = 0,
         "check accepts it: " & F.Console.Out_Text);
      F.Console.Clear;
      Assert
        (Run (Env (F), Args ("show", "project-review/v1", "--json")) = 0,
         "and it loads: " & F.Console.Out_Text & F.Console.Err_Text);
      F.Console.Clear;
      Assert (Run (Env (F), Args ("new", "other-kind")) = 0, "text form");
      Assert
        (F.Console.Out_Text =
         Path (Dir, "vault/.synapse/schema/other-kind/v1.synapse") & LF,
         "the path: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end New_Writes_A_Schema_That_Check_Accepts;

   procedure New_Refuses_A_Shipped_Id_An_Existing_Kind_And_A_Bad_Kind
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      Assert (Run (Env (F), Args ("new", "vault-task-note")) = 1, "shipped");
      Assert
        (Has (F.Console.Err_Text, "vault-task-note/v1 is a shipped schema"),
         "the reserved id: " & F.Console.Err_Text);
      Assert
        (not Ada.Directories.Exists
           (Path (Dir, "vault/.synapse/schema/vault-task-note")),
         "nothing written");
      F.Console.Clear;
      Assert (Run (Env (F), Args ("new", "meeting-note")) = 1, "existing");
      Assert
        (Has (F.Console.Err_Text, "is there already"),
         "the existing file: " & F.Console.Err_Text);
      F.Console.Clear;
      Assert (Run (Env (F), Args ("new", "Bad--Kind")) = 1, "a bad kind");
      Assert
        (Has (F.Console.Err_Text, "a kind is lower case letters"),
         "the rule: " & F.Console.Err_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end New_Refuses_A_Shipped_Id_An_Existing_Kind_And_A_Bad_Kind;

   procedure Other_Arguments_Are_A_Usage_Error (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : aliased Fixture;
   begin
      Assert (Run (Env (F), Args) = 2, "nothing");
      Assert (Run (Env (F), Args ("frob")) = 2, "an unknown subcommand");
      Assert (Run (Env (F), Args ("list", "extra")) = 2, "list takes no id");
      Assert (Run (Env (F), Args ("show")) = 2, "show needs an id");
      Assert (Run (Env (F), Args ("check", "-", "--yaml")) = 2, "a stranger");
      F.Console.Clear;
      Assert (Run (Env (F), Args ("--help")) = 0, "help is 0");
      Assert
        (Has (F.Console.Err_Text, "usage: synapse schema list [--json]"),
         "the usage: " & F.Console.Err_Text);
      Assert (Run (Env (F), Args ("show", "--help")) = 0, "help of one");
   end Other_Arguments_Are_A_Usage_Error;

   procedure Check_Applies_An_Override_To_Its_Shipped_Schema
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      F      : aliased Fixture;
      Placed : constant String :=
        Path
          (Dir, "vault/.synapse/schema-overrides/vault-task-note/v1.synapse");
      Wrong  : constant String :=
        Path (Dir, "vault/.synapse/schema-overrides/other/v1.synapse");
   begin
      Prepare (F, Dir);
      F.Console.Set_Stdin (Task_Override);
      Assert
        (Run (Env (F), Args ("check", "-")) = 0,
         "a clean override from stdin: " & F.Console.Out_Text);
      Assert
        (F.Console.Out_Text = "no problems" & LF,
         "says so: " & F.Console.Out_Text);
      F.Console.Clear;
      F.Console.Set_Stdin
        ("Override Vault_Task_Note [Version => 1] {" & LF &
         "   Field   title [Min_Length => 3];" & LF &
         "   Section Risks [Under => Nowhere];" & LF & "}" & LF);
      Assert (Run (Env (F), Args ("check", "-", "--json")) = 1, "code 1");
      Assert
        (Has (F.Console.Out_Text, """file"":"""",""line"":3,"),
         "a problem of the applied result at the override's line: " &
         F.Console.Out_Text);
      F.Console.Clear;
      F.Console.Set_Stdin
        ("Override Meeting_Note [Version => 1] {" & LF &
         "   Section Risks;" & LF & "}" & LF);
      Assert (Run (Env (F), Args ("check", "-")) = 1, "no shipped schema");
      Assert
        (F.Console.Out_Text =
         "1:10: no shipped schema meeting-note/v1 for this override" & LF,
         "the loader's message: " & F.Console.Out_Text);
      F.Console.Clear;
      Put
        (Dir, ".synapse/schema-overrides/vault-task-note/v1.synapse",
         Task_Override);
      Assert
        (Run (Env (F), Args ("check", Placed)) = 0,
         "an override at its own path: " & F.Console.Out_Text);
      F.Console.Clear;
      Put (Dir, ".synapse/schema-overrides/other/v1.synapse", Task_Override);
      Assert (Run (Env (F), Args ("check", Wrong)) = 1, "a wrong path");
      Assert
        (F.Console.Out_Text =
         Wrong & ":1:10: the schema in this file is vault-task-note/v1, " &
         "but its path says other/v1" & LF,
         "the path rule: " & F.Console.Out_Text);
      F.Console.Clear;
      Put (Dir, ".synapse/schema-overrides/meeting-note/v1.synapse",
           Meeting_Schema);
      Assert
        (Run
           (Env (F),
            Args
              ("check",
               Path
                 (Dir,
                  "vault/.synapse/schema-overrides/meeting-note/v1.synapse")))
         = 1,
         "a schema among the overrides");
      Assert
        (Has
           (F.Console.Out_Text, ":1:1: expected an Override, found a Schema"),
         "the kind rule: " & F.Console.Out_Text);
      F.Console.Clear;
      Put (Dir, ".synapse/schema/vault-task-note/v1.synapse", Task_Override);
      Assert
        (Run
           (Env (F),
            Args
              ("check",
               Path (Dir, "vault/.synapse/schema/vault-task-note/v1.synapse")))
         = 1,
         "an override among the schemas");
      Assert
        (Has
           (F.Console.Out_Text, ":1:1: expected a Schema, found an Override"),
         "the kind rule: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Applies_An_Override_To_Its_Shipped_Schema;

   procedure Show_And_List_Tell_Of_An_Override (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      F      : aliased Fixture;
      Placed : constant String :=
        Path
          (Dir, "vault/.synapse/schema-overrides/vault-task-note/v1.synapse");
   begin
      Prepare (F, Dir);
      Assert
        (Run (Env (F), Args ("show", "vault-task-note/v1", "--json")) = 0,
         "code 0 without an override");
      Assert
        (Has (F.Console.Out_Text, """override"":null,"),
         "no override: " & F.Console.Out_Text);
      F.Console.Clear;
      Assert (Run (Env (F), Args ("list", "--json")) = 0, "list");
      Assert
        (not Has (F.Console.Out_Text, """overridden"":true"),
         "nothing overridden: " & F.Console.Out_Text);
      F.Console.Clear;
      Put
        (Dir, ".synapse/schema-overrides/vault-task-note/v1.synapse",
         Task_Override);
      Assert
        (Run (Env (F), Args ("show", "vault-task-note/v1", "--json")) = 0,
         "code 0 with an override: " & F.Console.Err_Text);
      Assert
        (Has
           (F.Console.Out_Text,
            """override"":{""path"":""" & Placed & """,""text"":"""),
         "the override's path and text: " & F.Console.Out_Text);
      Assert
        (Has
           (F.Console.Out_Text,
            """parts"":[{""kind"":""Field"",""name"":""title""," &
            """attributes"":[{""name"":""Min_Length"",""value"":""3""}]}," &
            "{""kind"":""Section"",""name"":""Risks""," &
            """attributes"":[{""name"":""Required"",""value"":""False""}]}]}"),
         "the parts it changes, as written: " & F.Console.Out_Text);
      Assert
        (Has (F.Console.Out_Text, """title"":""Risks"""),
         "the summary is of the schema with the override applied: " &
         F.Console.Out_Text);
      F.Console.Clear;
      Assert
        (Run (Env (F), Args ("show", "vault-task-note/v1")) = 0, "text form");
      Assert
        (Has
           (F.Console.Out_Text,
            "-- overridden by " & Placed & LF & Task_Override),
         "the override after the schema: " & F.Console.Out_Text);
      F.Console.Clear;
      Assert (Run (Env (F), Args ("list", "--json")) = 0, "list");
      Assert
        (Has
           (F.Console.Out_Text,
            """source"":""package""," & """path"":"""),
         "the shipped row: " & F.Console.Out_Text);
      Assert
        (Has (F.Console.Out_Text, """overridden"":true"),
         "the shipped schema is overridden: " & F.Console.Out_Text);
      Assert
        (Has
           (F.Console.Out_Text,
            """id"":""meeting-note/v1"",""source"":""vault"""),
         "the vault schema: " & F.Console.Out_Text);
      Assert
        (Has (F.Console.Out_Text, """overridden"":false"),
         "a vault schema is not: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Show_And_List_Tell_Of_An_Override;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Commands.Schema");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, List_Counts_The_Notes_Of_Each_Schema'Access,
         "list counts the notes of each schema");
      Register_Routine
        (T, List_Shows_A_Reserved_Vault_File'Access,
         "list shows a reserved vault file");
      Register_Routine
        (T, Show_Gives_The_Text_The_Summary_And_The_Skeleton'Access,
         "show gives the text, the summary and the skeleton");
      Register_Routine
        (T, Show_Refuses_An_Unknown_Id'Access, "show refuses an unknown id");
      Register_Routine
        (T, Check_Reads_Stdin_And_Places_Each_Problem'Access,
         "check reads stdin and places each problem");
      Register_Routine
        (T, Check_Refuses_A_Shipped_Id_And_A_Wrong_Path'Access,
         "check refuses a shipped id and a wrong path");
      Register_Routine
        (T, Check_Applies_An_Override_To_Its_Shipped_Schema'Access,
         "check applies an override to its shipped schema");
      Register_Routine
        (T, Show_And_List_Tell_Of_An_Override'Access,
         "show and list tell of an override");
      Register_Routine
        (T, New_Writes_A_Schema_That_Check_Accepts'Access,
         "new writes a schema that check accepts");
      Register_Routine
        (T, New_Refuses_A_Shipped_Id_An_Existing_Kind_And_A_Bad_Kind'Access,
         "new refuses a shipped id, an existing kind and a bad kind");
      Register_Routine
        (T, Other_Arguments_Are_A_Usage_Error'Access,
         "other arguments are a usage error");
   end Register_Tests;

end Synapse.Commands.Schema.Tests;
