with Ada.Directories;
with Ada.Strings.Fixed;
with Synapse.Commands.Vault_Usage;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;
with Synapse.Test_Vault;
with AUnit.Assertions;

package body Synapse.Commands.Vault_Check.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;
   use Synapse.Test_Vault;

   LF : constant Character := Character'Val (10);
   HT : constant Character := ASCII.HT;

   Schema : constant String :=
     "Schema Vault_Note [Version => 1] {" & LF &
     "   Field schema  [Type => String, Required => True," &
     " Const => ""vault-note/v1""];" & LF &
     "   Field title   [Type => String, Required => True];" & LF &
     "   Field note_id [Type => String, Required => True];" & LF &
     "   Field tags    [Type => List, Items => String, Required => True];" &
     LF & "   Heading Title [Equals => ""frontmatter.title""];" & LF &
     "   Check Filename_Is_Title [Rule => {""eq"": [{""var"": " &
     """filename.stem""}, {""var"": ""frontmatter.title""}]}," &
     " Message => ""filename.stem: must equal frontmatter.title""];" & LF &
     "   Check Tags_Known [Rule => {""all"": [{""var"": " &
     """frontmatter.tags""}, {""in"": [{""var"": """"}, {""var"": " &
     """vocabularies.synapse-tag-vocabulary""}]}]}," &
     " Message => ""not in the vocabulary""];" & LF &
     "   Lint No_Hard_Wrap [For_Each => ""body.blocks""," &
     " Where => {""=="": [{""var"": ""kind""}, ""paragraph""]}," &
     " Rule => {""=="": [{""var"": ""lines""}, 1]}," &
     " Message => ""a paragraph is wrapped by hand""," &
     " Severity => Warn];" & LF & "}" & LF;

   function Note
     (Title : String; Tags : String := "[a]"; Text : String := "Short.";
      Id    : String := "note_id: sb-001" & LF) return String is
     ("---" & LF & "schema: vault-note/v1" & LF & "title: " & Title & LF & Id &
      "tags: " & Tags & LF & "---" & LF & "# " & Title & LF & LF & Text & LF);

   procedure Prepare (F : in out Fixture; Dir : Scratch) is
   begin
      Use_Vault (F, Dir);
      Put_Schema (Dir, "vault-note/v1", Schema);
      Put_Config (Dir, "synapse-tag-vocabulary.conf", "a" & LF & "b" & LF);
   end Prepare;

   procedure Check_Counts_Conforming_And_Legacy_Notes
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      Put (Dir, "Good.md", Note ("Good"));
      Put (Dir, "old.md", "no schema" & LF);
      Assert (Run (Env (F), Args) = 0, "success: " & F.Console.Out_Text);
      Assert
        (F.Console.Out_Text =
         "2 notes: 1 schema-declaring (1 conformant, 0 violations), 1 legacy" &
         LF,
         "the summary: " & F.Console.Out_Text);
      Assert (F.Console.Err_Text = "", "nothing on standard error");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Counts_Conforming_And_Legacy_Notes;

   procedure Check_Reports_A_Violating_Note_And_Returns_1
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      Put (Dir, "Bad.md", Note ("Bad", Id => ""));
      Assert (Run (Env (F), Args) = 1, "code 1");
      Assert
        (F.Console.Out_Text =
         "Bad.md" & HT & "vault-note/v1 (package)" & HT &
         "frontmatter.note_id: required field is missing" &
         LF &
         "1 notes: 1 schema-declaring (0 conformant, 1 violations), 0 legacy" &
         LF,
         "the row then the summary: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Reports_A_Violating_Note_And_Returns_1;

   procedure Check_Reports_A_Schema_That_Cannot_Be_Loaded
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      Put (Dir, "U.md", "---" & LF & "schema: nope/v9" & LF & "---" & LF);
      Assert (Run (Env (F), Args) = 1, "code 1");
      Assert
        (F.Console.Out_Text =
         "U.md" & HT & "nope/v9 (missing)" & HT & "FileNotFound" & LF &
         "1 notes: 1 schema-declaring (0 conformant, 1 violations), 0 legacy" &
         LF,
         "named by its fault: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Reports_A_Schema_That_Cannot_Be_Loaded;

   procedure Check_Reads_Each_Vocabulary_For_Every_Note_That_Needs_It
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      Put (Dir, "In.md", Note ("In", Tags => "[a]"));
      Put
        (Dir, "Out.md",
         Note ("Out", Tags => "[zzz]", Id => "note_id: sb-002" & LF));
      Assert (Run (Env (F), Args) = 1, "one violation");
      Assert
        (F.Console.Out_Text =
         "Out.md" & HT & "vault-note/v1 (package)" & HT &
         "not in the vocabulary" & LF &
         "2 notes: 2 schema-declaring (1 conformant, 1 violations), 0 legacy" &
         LF,
         "only the tag outside the vocabulary: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Reads_Each_Vocabulary_For_Every_Note_That_Needs_It;

   procedure Check_Prints_Lints_As_Advice_And_Still_Succeeds
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      Put (Dir, "W.md", Note ("W", Text => "wrapped" & LF & "across lines"));
      Assert (Run (Env (F), Args) = 0, "a lint is not a violation");
      Assert
        (F.Console.Out_Text =
         "1 notes: 1 schema-declaring (1 conformant, 0 violations), 0 legacy" &
         LF & LF & "Lint (advisory, 1 finding(s) across 1 note(s)):" & LF &
         "W.md" & HT & "W.md:9: a paragraph is wrapped by hand" & LF,
         "the advisory section: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Prints_Lints_As_Advice_And_Still_Succeeds;

   procedure Check_Counts_Only_The_Notes_That_Have_A_Lint
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      Put (Dir, "W.md", Note ("W", Text => "wrapped" & LF & "across lines"));
      Put (Dir, "Z.md", Note ("Z", Id => "note_id: sb-002" & LF));
      Assert (Run (Env (F), Args) = 0, "success");
      Assert
        (Ada.Strings.Fixed.Index
           (F.Console.Out_Text, "1 finding(s) across 1 note(s)") >
         0,
         "one note of two: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Counts_Only_The_Notes_That_Have_A_Lint;

   procedure Check_Names_A_Rule_That_Fails_Instead_Of_Stopping
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put_Schema
        (Dir, "vault-note/v1",
         "Schema Vault_Note [Version => 1] {" & LF &
         "   Field title [Type => String];" & LF &
         "   Heading Title [Required => False];" & LF &
         "   Check Hard_Wrap [Rule => {""hard_wrap"": [{""var"": " &
         """body.prose""}, 0]}, Message => ""wrapped""];" & LF & "}" & LF);
      Put
        (Dir, "x.md",
         "---" & LF & "schema: vault-note/v1" & LF & "title: X" & LF & "---" &
         LF & "# X" & LF);
      Put (Dir, "y.md", "legacy" & LF);
      Assert (Run (Env (F), Args) = 1, "code 1");
      Assert
        (F.Console.Out_Text =
         "x.md" & HT & "vault-note/v1 (package)" & HT & "InvalidArguments" &
         LF &
         "2 notes: 1 schema-declaring (0 conformant, 1 violations), 1 legacy" &
         LF,
         "the sweep went on: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Names_A_Rule_That_Fails_Instead_Of_Stopping;

   procedure Check_Takes_No_Arguments (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      Assert (Run (Env (F), Args ("x")) = 2, "an argument");
      Assert (F.Console.Err_Text = Vault_Usage.Check, "the usage");
      F.Console.Clear;
      Assert (Run (Env (F), Args ("--help")) = 0, "help");
      Assert (F.Console.Err_Text = Vault_Usage.Check, "its usage");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Takes_No_Arguments;

   procedure Check_Needs_A_Vault (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      F.Vars.Set ("HOME", Path (Dir, "home"));
      Assert (Run (Env (F), Args) = 1, "code 1");
      Assert
        (F.Console.Err_Text = "synapse-vault: no vault" & LF, "the message");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Needs_A_Vault;

   --  Views and reports: a good view, a broken one and a report naming a
   --  view that is not there.

   Good_View : constant String := "View Ok [Where => {}, Fields => []];" & LF;

   Missing_Report : constant String :=
     "Report R {" & LF & "   S [View => Missing];" & LF & "}" & LF;

   procedure Check_Reports_A_Broken_View_File_With_Its_Place
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      Put (Dir, "Good.md", Note ("Good"));
      Put (Dir, ".synapse/views/Ok.synapse", Good_View);
      Put (Dir, ".synapse/views/Broken.synapse", "View Broken [Where => 1];");
      Assert (Run (Env (F), Args) = 1, "a problem is code 1");
      Assert
        (F.Console.Out_Text =
         Path (Dir, "vault/.synapse/views/Broken.synapse") &
         ":1:23: 'Where' takes a list of patterns or a JSON object, " &
         "a JsonLogic rule" & LF &
         "1 notes: 1 schema-declaring (1 conformant, 0 violations), " &
         "0 legacy, 2 view and report files (1 problems)" & LF,
         "the problem with file, line and column, then the summary: " &
         F.Console.Out_Text);
      F.Console.Clear;
      Ada.Directories.Delete_File
        (Path (Dir, "vault/.synapse/views/Broken.synapse"));
      Assert (Run (Env (F), Args) = 0, "no problem, code 0");
      Assert
        (F.Console.Out_Text =
         "1 notes: 1 schema-declaring (1 conformant, 0 violations), " &
         "0 legacy, 1 view and report files (0 problems)" & LF,
         "the good view counted: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Reports_A_Broken_View_File_With_Its_Place;

   procedure Check_Reports_A_Broken_Override_With_Its_Place
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      F    : aliased Fixture;
      File : constant String  :=
        Path (Dir, "vault/.synapse/schema-overrides/vault-note/v1.synapse");
   begin
      Prepare (F, Dir);
      Put (Dir, "Good.md", Note ("Good"));
      Put
        (Dir, ".synapse/schema-overrides/vault-note/v1.synapse",
         "Override Vault_Note [Version => 1] {" & LF &
         "   Lint No_Hard_Wrapp [Severity => Error];" & LF & "}" & LF);
      Assert (Run (Env (F), Args) = 1, "a broken override is code 1");
      declare
         Out_Text : constant String := F.Console.Out_Text;
         Want     : constant String :=
           File & ":2:9: vault-note/v1 has no Lint 'No_Hard_Wrapp', and a "
           & "new Lint needs 'Fails_When' or 'Rule'" & LF;
      begin
         Assert
           (Ada.Strings.Fixed.Index (Out_Text, Want) > 0,
            "the override with file, line and column: " & Out_Text);
      end;
      F.Console.Clear;
      Put
        (Dir, ".synapse/schema-overrides/vault-note/v1.synapse",
         "Override Vault_Note [Version => 1] {" & LF &
         "   Lint No_Hard_Wrap [Severity => Error];" & LF & "}" & LF);
      Assert
        (Run (Env (F), Args) = 0, "a valid override: " & F.Console.Out_Text);
      Assert
        (F.Console.Out_Text =
         "1 notes: 1 schema-declaring (1 conformant, 0 violations), " &
         "0 legacy" & LF,
         "nothing said about a valid override: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Reports_A_Broken_Override_With_Its_Place;

   procedure Check_Source_Checks_Only_The_Text_On_Stdin
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      Put (Dir, "Bad.md", Note ("Bad", Id => ""));
      Put (Dir, ".synapse/views/Ok.synapse", Good_View);
      F.Console.Set_Stdin (Good_View);
      Assert
        (Run (Env (F), Args ("--source", "-")) = 0,
         "a good text, and the bad note is not checked");
      Assert
        (F.Console.Out_Text = "1 view and report files (0 problems)" & LF,
         "only the text: " & F.Console.Out_Text);
      F.Console.Clear;
      F.Console.Set_Stdin ("View V [Fields => []];");
      Assert (Run (Env (F), Args ("--source", "-")) = 1, "a bad text");
      Assert
        (F.Console.Out_Text =
         "1:6: the view 'V' needs 'Where'" & LF &
         "1 view and report files (1 problems)" & LF,
         "its place without a file: " & F.Console.Out_Text);
      F.Console.Clear;
      F.Console.Set_Stdin (Missing_Report);
      Assert
        (Run (Env (F), Args ("--source", "-")) = 1,
         "a report naming a missing view");
      Assert
        (F.Console.Out_Text =
         "2:15: unknown view 'Missing'" & LF &
         "1 view and report files (1 problems)" & LF,
         "at the name: " & F.Console.Out_Text);
      F.Console.Clear;
      F.Console.Set_Stdin
        ("Report R {" & LF & "   S [View => Ok];" & LF & "}" & LF);
      Assert
        (Run (Env (F), Args ("--source", "-")) = 0,
         "a report naming the vault's view");
      F.Console.Clear;
      F.Console.Set_Stdin
        ("View V [Fields => []," & LF &
         "   Where => [ [:note, colour, ""red""] ]];" & LF);
      Assert
        (Run (Env (F), Args ("--source", "-")) = 1, "a pattern's wrong name");
      Assert
        (Ada.Strings.Fixed.Index
           (F.Console.Out_Text, "2:23: a note has no name 'colour'; ") =
         1,
         "at the name in the pattern: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Source_Checks_Only_The_Text_On_Stdin;

   procedure Check_JSON_Has_Its_Shape (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      Put (Dir, "Bad.md", Note ("Bad", Id => ""));
      Put (Dir, "W.md", Note ("W", Text => "wrapped" & LF & "across lines"));
      Put (Dir, ".synapse/views/Ok.synapse", Good_View);
      Put (Dir, ".synapse/reports/R.synapse", Missing_Report);
      Assert (Run (Env (F), Args ("--format", "json")) = 1, "code 1");
      Assert
        (F.Console.Out_Text =
         "{""format"":""synapse-vault-check/v1""," &
         """notes"":{""checked"":2,""conformant"":1,""violations"":1," &
         """legacy"":0}," &
         """violations"":[{""name"":""Bad.md"",""message"":" &
         """frontmatter.note_id: required field is missing""," &
         """schema"":""vault-note/v1"",""schema_source"":""package""}]," &
         """definitions"":[{""file"":""" &
         Path (Dir, "vault/.synapse/views/Ok.synapse") &
         """,""id"":""Ok"",""kind"":""view""}]," &
         """problems"":[{""file"":""" &
         Path (Dir, "vault/.synapse/reports/R.synapse") &
         """,""line"":2,""column"":15," &
         """message"":""unknown view 'Missing'""}]," &
         """lint"":[{""name"":""W.md"",""message"":" &
         """W.md:9: a paragraph is wrapped by hand""}]}" & LF,
         "the shape: " & F.Console.Out_Text);
      F.Console.Clear;
      F.Console.Set_Stdin (Good_View);
      Assert
        (Run (Env (F), Args ("--source", "-", "--format", "json")) = 0,
         "a draft as JSON");
      Assert
        (F.Console.Out_Text =
         "{""format"":""synapse-vault-check/v1""," &
         """notes"":{""checked"":0,""conformant"":0,""violations"":0," &
         """legacy"":0},""violations"":[]," &
         """definitions"":[{""file"":"""",""id"":""Ok"",""kind"":""view""}]," &
         """problems"":[],""lint"":[]}" & LF,
         "no notes, the draft without a file: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_JSON_Has_Its_Shape;

   procedure Check_Other_Arguments_Are_A_Usage_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      procedure Refused (A1, A2, A3, A4 : String := ""; Why : String) is
      begin
         F.Console.Clear;
         Assert (Run (Env (F), Args (A1, A2, A3, A4)) = 2, Why);
         Assert (F.Console.Err_Text = Vault_Usage.Check, Why & ": the usage");
      end Refused;
   begin
      Prepare (F, Dir);
      Refused ("--format", Why => "--format without a value");
      Refused ("--format", "xml", Why => "an unknown format");
      Refused ("--source", Why => "--source without a value");
      Refused ("--source", "file.synapse", Why => "--source other than -");
      Refused ("--source", "-", "--source", "-", Why => "--source twice");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Other_Arguments_Are_A_Usage_Error;

   --  A kind of the vault's own: a meeting note needs an attendee list.
   Meeting_Schema : constant String :=
     "Schema Meeting_Note [Version => 1] {" & LF &
     "   Field schema    [Type => String, Required => True," &
     " Const => ""meeting-note/v1""];" & LF &
     "   Field title     [Type => String, Required => True];" & LF &
     "   Field attendees [Type => List, Items => String, Required => True];" &
     LF & "   Heading Title [Equals => ""frontmatter.title""];" & LF & "}" &
     LF;

   procedure Check_Names_A_Vault_Schema_On_A_Violation
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      Put (Dir, ".synapse/schema/meeting-note/v1.synapse", Meeting_Schema);
      Put
        (Dir, "M.md",
         "---" & LF & "schema: meeting-note/v1" & LF & "title: M" & LF &
         "---" & LF & "# M" & LF);
      Assert (Run (Env (F), Args) = 1, "code 1");
      Assert
        (F.Console.Out_Text =
         "M.md" & HT & "meeting-note/v1 (vault)" & HT &
         "frontmatter.attendees: required field is missing" & LF &
         "1 notes: 1 schema-declaring (0 conformant, 1 violations), 0 legacy" &
         LF,
         "the vault schema in the row: " & F.Console.Out_Text);
      F.Console.Clear;
      Assert (Run (Env (F), Args ("--format", "json")) = 1, "code 1 as JSON");
      Assert
        (Ada.Strings.Fixed.Index
           (F.Console.Out_Text,
            """violations"":[{""name"":""M.md"",""message"":" &
            """frontmatter.attendees: required field is missing""," &
            """schema"":""meeting-note/v1"",""schema_source"":""vault""}]") >
         0,
         "the vault schema in the JSON: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Names_A_Vault_Schema_On_A_Violation;

   procedure Check_Names_A_Shipped_Schema_On_A_Violation
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Prepare (F, Dir);
      Put (Dir, "Bad.md", Note ("Bad", Id => ""));
      Put (Dir, "U.md", "---" & LF & "schema: nope/v9" & LF & "---" & LF);
      Assert (Run (Env (F), Args) = 1, "code 1");
      Assert
        (Ada.Strings.Fixed.Index
           (F.Console.Out_Text,
            "Bad.md" & HT & "vault-note/v1 (package)" & HT) > 0,
         "the shipped schema in the row: " & F.Console.Out_Text);
      F.Console.Clear;
      Assert (Run (Env (F), Args ("--format", "json")) = 1, "code 1 as JSON");
      Assert
        (Ada.Strings.Fixed.Index
           (F.Console.Out_Text,
            """schema"":""vault-note/v1"",""schema_source"":""package""}") >
         0,
         "the shipped schema in the JSON: " & F.Console.Out_Text);
      Assert
        (Ada.Strings.Fixed.Index
           (F.Console.Out_Text,
            """schema"":""nope/v9"",""schema_source"":null}") > 0,
         "a missing schema has a null source: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Check_Names_A_Shipped_Schema_On_A_Violation;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Commands.Vault_Check");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Check_Counts_Conforming_And_Legacy_Notes'Access,
         "Check counts conforming and legacy notes");
      Register_Routine
        (T, Check_Reports_A_Violating_Note_And_Returns_1'Access,
         "Check reports a violating note and returns 1");
      Register_Routine
        (T, Check_Reports_A_Schema_That_Cannot_Be_Loaded'Access,
         "Check reports a schema that cannot be loaded");
      Register_Routine
        (T, Check_Reads_Each_Vocabulary_For_Every_Note_That_Needs_It'Access,
         "Check reads each vocabulary for every note that needs it");
      Register_Routine
        (T, Check_Prints_Lints_As_Advice_And_Still_Succeeds'Access,
         "Check prints lints as advice and still succeeds");
      Register_Routine
        (T, Check_Counts_Only_The_Notes_That_Have_A_Lint'Access,
         "Check counts only the notes that have a lint");
      Register_Routine
        (T, Check_Names_A_Rule_That_Fails_Instead_Of_Stopping'Access,
         "Check names a rule that fails instead of stopping");
      Register_Routine
        (T, Check_Takes_No_Arguments'Access, "Check takes no arguments");
      Register_Routine (T, Check_Needs_A_Vault'Access, "Check needs a vault");
      Register_Routine
        (T, Check_Reports_A_Broken_View_File_With_Its_Place'Access,
         "Check reports a broken view file with its place");
      Register_Routine
        (T, Check_Reports_A_Broken_Override_With_Its_Place'Access,
         "Check reports a broken override with its place");
      Register_Routine
        (T, Check_Source_Checks_Only_The_Text_On_Stdin'Access,
         "Check --source checks only the text on stdin");
      Register_Routine
        (T, Check_JSON_Has_Its_Shape'Access, "Check JSON has its shape");
      Register_Routine
        (T, Check_Other_Arguments_Are_A_Usage_Error'Access,
         "Check other arguments are a usage error");
      Register_Routine
        (T, Check_Names_A_Vault_Schema_On_A_Violation'Access,
         "Check names a vault schema on a violation");
      Register_Routine
        (T, Check_Names_A_Shipped_Schema_On_A_Violation'Access,
         "Check names a shipped schema on a violation");
   end Register_Tests;

end Synapse.Commands.Vault_Check.Tests;
