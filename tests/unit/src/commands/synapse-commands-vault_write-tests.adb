with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.Projects;
with Synapse.Adapters.Work_Dirs;
with Synapse.Brain.Entries;
with Synapse.Brain.Store;
with Synapse.Commands.Vault_Read;
with Synapse.Commands.Vault_Usage;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;
with Synapse.Test_Vault;
with AUnit.Assertions;

package body Synapse.Commands.Vault_Write.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   use Ada.Strings.Unbounded;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;
   use Synapse.Test_Vault;

   LF : constant Character := Character'Val (10);

   Note : constant String :=
     "---" & LF & "title: ""A""" & LF & "---" & LF & "# A" & LF & LF &
     "## Sub" & LF & "old" & LF & LF & "## Other ^blk" & LF & "keep" & LF;

   function Read (Dir : Scratch; Name : String) return String is
     (Adapters.File_Bytes.Read (Path (Dir, "vault/" & Name), 1_000_000));

   procedure Write_Stores_The_Note_And_Prints_Its_Path
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      F.Console.Set_Stdin (Note);
      Assert (Run_Write (Env (F), Args ("a/b.md")) = 0, "success");
      Assert (F.Console.Out_Text = "a/b.md" & LF, "the path");
      Assert (Read (Dir, "a/b.md") = Note, "the text, exactly");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Write_Stores_The_Note_And_Prints_Its_Path;

   procedure Write_Replaces_What_Was_There (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "n.md", "old");
      F.Console.Set_Stdin ("new");
      Assert (Run_Write (Env (F), Args ("n.md")) = 0, "success");
      Assert (Read (Dir, "n.md") = "new", "replaced");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Write_Replaces_What_Was_There;

   procedure Write_Refuses_A_Path_That_Leaves_The_Vault
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      F.Console.Set_Stdin ("x");
      Assert (Run_Write (Env (F), Args ("../out.md")) = 1, "code 1");
      Assert
        (F.Console.Err_Text = "synapse-vault: write failed" & LF,
         "the message: " & F.Console.Err_Text);
      Assert (F.Console.Out_Text = "", "nothing printed");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Write_Refuses_A_Path_That_Leaves_The_Vault;

   procedure Write_Reports_A_Note_Its_Schema_Rejects
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put_Schema
        (Dir, "t-note/v1",
         "Schema T_Note [Version => 1] {" & LF &
         "   Field title [Type => String, Required => True];" & LF &
         "   Heading Title [Required => False];" & LF &
         "   Check Stem [Rule => {""eq"": [{""var"": ""filename.stem""}," &
         " {""var"": ""filename.stem""}]}, Message => ""never""];" & LF &
         "}" & LF);
      F.Console.Set_Stdin
        ("---" & LF & "schema: t-note/v1" & LF & "---" & LF & "# X" & LF);
      Assert (Run_Write (Env (F), Args ("x.md")) = 1, "code 1");
      Assert
        (F.Console.Err_Text =
         "synapse-vault: write rejected (422): frontmatter.title: required " &
         "field is missing" & LF,
         "the status and reason: " & F.Console.Err_Text);
      Assert
        (not Ada.Directories.Exists (Path (Dir, "vault/x.md")),
         "nothing written");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Write_Reports_A_Note_Its_Schema_Rejects;

   procedure Write_Arguments_That_Are_Not_One_Path_Are_A_Usage_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Assert (Run_Write (Env (F), Args) = 2, "none");
      Assert (Run_Write (Env (F), Args ("a", "b")) = 2, "two");
      F.Console.Clear;
      Assert (Run_Write (Env (F), Args ("-h")) = 0, "help");
      Assert (F.Console.Err_Text = Vault_Usage.Write, "its usage");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Write_Arguments_That_Are_Not_One_Path_Are_A_Usage_Error;

   procedure Write_With_The_Git_Integration_Commits_The_Note
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      F.Vars.Set ("SYNAPSE_VAULT_INTEGRATIONS", "git");
      F.Console.Set_Stdin ("text" & LF);
      Assert (Run_Write (Env (F), Args ("n.md")) = 0, "success");
      Assert (Commit_Count (Path (Dir, "vault")) = 1, "one commit");
      Assert
        (Head_Subject (Path (Dir, "vault")) = "vault: n.md", "its subject");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Write_With_The_Git_Integration_Commits_The_Note;

   procedure Patch_Replaces_A_Heading_S_Section_And_Prints_The_Path
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "n.md", Note);
      F.Console.Set_Stdin ("new" & LF);
      Assert
        (Run_Patch (Env (F), Args ("n.md", "--heading", "A::Sub")) = 0,
         "success: " & F.Console.Err_Text);
      Assert (F.Console.Out_Text = "n.md" & LF, "the path");
      Assert
        (Ada.Strings.Fixed.Index (Read (Dir, "n.md"), "## Sub" & LF & "new") >
         0
         and then Ada.Strings.Fixed.Index (Read (Dir, "n.md"), "old") = 0,
         "replaced: " & Read (Dir, "n.md"));
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Patch_Replaces_A_Heading_S_Section_And_Prints_The_Path;

   procedure Patch_Appends_Prepends_And_Creates (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "n.md", Note);
      F.Console.Set_Stdin ("more" & LF);
      Assert
        (Run_Patch
           (Env (F), Args ("n.md", "--heading", "A::Sub", "--append")) =
         0,
         "append");
      Assert
        (Ada.Strings.Fixed.Index (Read (Dir, "n.md"), "old" & LF & "more") > 0,
         "after the old text");
      Assert
        (Run_Patch
           (Env (F), Args ("n.md", "--heading", "A::New", "--create")) =
         0,
         "create");
      Assert
        (Ada.Strings.Fixed.Index (Read (Dir, "n.md"), "## New") > 0,
         "the new heading");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Patch_Appends_Prepends_And_Creates;

   procedure Patch_Finds_A_Heading_Whose_Text_Has_A_Single_Colon
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "n.md", "# A" & LF & LF & "## Note: more" & LF & "old" & LF);
      F.Console.Set_Stdin ("new" & LF);
      Assert
        (Run_Patch (Env (F), Args ("n.md", "--heading", "A::Note: more")) = 0,
         "success: " & F.Console.Err_Text);
      Assert
        (Ada.Strings.Fixed.Index (Read (Dir, "n.md"), "old") = 0, "replaced");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Patch_Finds_A_Heading_Whose_Text_Has_A_Single_Colon;

   procedure Patch_Renames_A_Heading_And_Prints_Its_New_Path
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "n.md", Note);
      F.Console.Set_Stdin ("Renamed");
      Assert
        (Run_Patch
           (Env (F),
            Args ("n.md", "--heading", "A::Sub", "--rename-heading")) =
         0,
         "success: " & F.Console.Err_Text);
      Assert
        (F.Console.Out_Text = "n.md" & LF & "A::Renamed" & LF,
         "the path and the new heading path: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Patch_Renames_A_Heading_And_Prints_Its_New_Path;

   procedure Patch_Sets_A_Block_And_A_Frontmatter_Key
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "n.md", Note);
      F.Console.Set_Stdin ("kept?" & LF);
      Assert
        (Run_Patch (Env (F), Args ("n.md", "--block", "blk")) = 0, "block");
      F.Console.Set_Stdin ("B");
      Assert
        (Run_Patch (Env (F), Args ("n.md", "--frontmatter", "title")) = 0,
         "frontmatter: " & F.Console.Err_Text);
      Assert
        (Ada.Strings.Fixed.Index (Read (Dir, "n.md"), "title: B") > 0,
         "the key: " & Read (Dir, "n.md"));
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Patch_Sets_A_Block_And_A_Frontmatter_Key;

   procedure Patch_Says_Why_It_Cannot (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "n.md", Note);
      Put (Dir, "plain.md", "no frontmatter" & LF);
      F.Console.Set_Stdin ("x");
      Assert
        (Run_Patch (Env (F), Args ("gone.md", "--heading", "A")) = 1, "a");
      Assert (Run_Patch (Env (F), Args ("n.md", "--block", "nope")) = 1, "b");
      Assert
        (Run_Patch (Env (F), Args ("plain.md", "--frontmatter", "k")) = 1,
         "c");
      Assert
        (Run_Patch
           (Env (F), Args ("n.md", "--block", "blk", "--rename-heading")) =
         1,
         "d");
      F.Console.Set_Stdin ("two" & LF & "lines");
      Assert
        (Run_Patch
           (Env (F),
            Args ("n.md", "--heading", "A::Sub", "--rename-heading")) =
         1,
         "e");
      Assert
        (F.Console.Err_Text =
         "synapse-vault: no such note: gone.md" & LF &
         "synapse-vault: target not found in n.md" & LF &
         "synapse-vault: no frontmatter in plain.md" & LF &
         "synapse-vault: --rename-heading only applies to --heading" & LF &
         "synapse-vault: a heading's new text must be a single line" & LF,
         "each message: " & F.Console.Err_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Patch_Says_Why_It_Cannot;

   procedure Patch_Refuses_To_Drop_Sub_Headings (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      F      : aliased Fixture;
      Nested : constant String  :=
        "# A" & LF & LF & "## Approach" & LF & "old" & LF & LF &
        "### Alternatives considered" & LF & "none" & LF & LF & "## Next" &
        LF & "keep" & LF;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "n.md", Nested);
      F.Console.Set_Stdin ("only a paragraph" & LF);
      Assert
        (Run_Patch
           (Env (F), Args ("n.md", "--heading", "A::Approach", "--replace")) =
         1,
         "refused");
      Assert (Read (Dir, "n.md") = Nested, "unchanged: " & Read (Dir, "n.md"));
      Assert (F.Console.Out_Text = "", "no path: " & F.Console.Out_Text);
      Assert
        (F.Console.Err_Text =
         "synapse-vault: replacing ""Approach"" in n.md would remove its " &
         "sub-headings: Alternatives considered. Include them in the new " &
         "text, change the text with vault-edit, or pass " &
         "--drop-subsections." & LF,
         "names the sub-heading: " & F.Console.Err_Text);
      Assert
        (Run_Patch
           (Env (F),
            Args
              ("n.md", "--heading", "A::Approach", "--replace",
               "--drop-subsections")) =
         0,
         "with --drop-subsections: " & F.Console.Err_Text);
      Assert
        (Ada.Strings.Fixed.Index (Read (Dir, "n.md"), "Alternatives") = 0
         and then Ada.Strings.Fixed.Index
             (Read (Dir, "n.md"), "## Approach" & LF & "only a paragraph") >
           0
         and then Ada.Strings.Fixed.Index (Read (Dir, "n.md"), "## Next") > 0,
         "the sub-heading is gone: " & Read (Dir, "n.md"));
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Patch_Refuses_To_Drop_Sub_Headings;

   procedure Patch_Arguments_It_Does_Not_Know_Are_A_Usage_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Assert (Run_Patch (Env (F), Args) = 2, "no path");
      Assert (Run_Patch (Env (F), Args ("n.md")) = 2, "no target");
      Assert (Run_Patch (Env (F), Args ("n.md", "--heading")) = 2, "dangling");
      Assert
        (Run_Patch (Env (F), Args ("n.md", "--heading", "A", "--block", "b")) =
         2,
         "two targets");
      Assert (Run_Patch (Env (F), Args ("n.md", "--wat")) = 2, "unknown");
      F.Console.Clear;
      Assert (Run_Patch (Env (F), Args ("--help")) = 0, "help first");
      Assert
        (Run_Patch (Env (F), Args ("n.md", "--heading", "A", "-h")) = 0,
         "help late");
      Assert
        (F.Console.Err_Text = Vault_Usage.Patch & Vault_Usage.Patch, "usage");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Patch_Arguments_It_Does_Not_Know_Are_A_Usage_Error;

   procedure Edit_Replaces_One_Exact_Match_And_Prints_The_Path
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "n.md", Note);
      F.Console.Set_Stdin ("new");
      Assert
        (Run_Edit (Env (F), Args ("n.md", "--old", "old")) = 0,
         "success: " & F.Console.Err_Text);
      Assert (F.Console.Out_Text = "n.md" & LF, "the path");
      Assert
        (Read (Dir, "n.md") =
         "---" & LF & "title: ""A""" & LF & "---" & LF & "# A" & LF & LF &
         "## Sub" & LF & "new" & LF & LF & "## Other ^blk" & LF & "keep" & LF,
         "only the match changed: " & Read (Dir, "n.md"));
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Edit_Replaces_One_Exact_Match_And_Prints_The_Path;

   procedure Edit_Reads_The_Old_Text_From_A_File (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "n.md", Note);
      Adapters.File_Bytes.Write
        (Path (Dir, "old.md"), "## Sub" & LF & "old" & LF);
      F.Console.Set_Stdin ("## Sub" & LF & "changed" & LF);
      Assert
        (Run_Edit (Env (F), Args ("n.md", "--old-file", Path (Dir, "old.md")))
         = 0,
         "success: " & F.Console.Err_Text);
      Assert
        (Ada.Strings.Fixed.Index
           (Read (Dir, "n.md"), "## Sub" & LF & "changed" & LF & LF) >
         0
         and then Ada.Strings.Fixed.Index (Read (Dir, "n.md"), "old") = 0,
         "replaced: " & Read (Dir, "n.md"));
      F.Console.Clear;
      Assert
        (Run_Edit
           (Env (F), Args ("n.md", "--old-file", Path (Dir, "missing.md"))) =
         1,
         "a missing file");
      Assert
        (F.Console.Err_Text =
         "synapse-vault: cannot read " & Path (Dir, "missing.md") & LF,
         "says so: " & F.Console.Err_Text);
      F.Console.Clear;
      Adapters.File_Bytes.Write (Path (Dir, "empty.md"), "");
      Assert
        (Run_Edit
           (Env (F), Args ("n.md", "--old-file", Path (Dir, "empty.md"))) =
         1,
         "an empty file");
      Assert
        (F.Console.Err_Text = "synapse-vault: the old text is empty" & LF,
         "says so: " & F.Console.Err_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Edit_Reads_The_Old_Text_From_A_File;

   procedure Edit_With_Empty_Stdin_Deletes_The_Match
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "n.md", Note);
      F.Console.Set_Stdin ("");
      Assert
        (Run_Edit (Env (F), Args ("n.md", "--old", "old" & LF)) = 0,
         "success: " & F.Console.Err_Text);
      Assert
        (Ada.Strings.Fixed.Index
           (Read (Dir, "n.md"), "## Sub" & LF & LF & "## Other") >
         0,
         "deleted: " & Read (Dir, "n.md"));
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Edit_With_Empty_Stdin_Deletes_The_Match;

   procedure Edit_Refuses_No_Match_And_Several_Matches_And_Writes_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "n.md", Note);
      F.Console.Set_Stdin ("x");
      Assert
        (Run_Edit (Env (F), Args ("n.md", "--old", "absent")) = 1,
         "no match");
      Assert
        (Run_Edit (Env (F), Args ("n.md", "--old", "## ")) = 1,
         "several matches");
      Assert
        (Run_Edit (Env (F), Args ("n.md", "--old", "#")) = 1,
         "several matches, two on one line");
      Put (Dir, "m.md", "aa" & LF);
      Assert
        (Run_Edit (Env (F), Args ("m.md", "--old", "a")) = 1,
         "several matches, all on one line");
      Assert
        (Run_Edit (Env (F), Args ("gone.md", "--old", "a")) = 1,
         "no such note");
      Assert (Read (Dir, "n.md") = Note, "unchanged: " & Read (Dir, "n.md"));
      Assert
        (Read (Dir, "m.md") = "aa" & LF, "unchanged: " & Read (Dir, "m.md"));
      Assert (F.Console.Out_Text = "", "no path: " & F.Console.Out_Text);
      Assert
        (F.Console.Err_Text =
         "synapse-vault: no match for the old text in n.md" & LF &
         "synapse-vault: the old text occurs 2 times in n.md, at lines " &
         "6, 9. Add surrounding text to make it unique, or pass --all." & LF &
         "synapse-vault: the old text occurs 5 times in n.md, at lines " &
         "4, 6 (2 times), 9 (2 times). Add surrounding text to make it " &
         "unique, or pass --all." & LF &
         "synapse-vault: the old text occurs 2 times in m.md, at line " &
         "1 (2 times). Add surrounding text to make it unique, or pass " &
         "--all." & LF &
         "synapse-vault: no such note: gone.md" & LF,
         "each message: " & F.Console.Err_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Edit_Refuses_No_Match_And_Several_Matches_And_Writes_Nothing;

   procedure Edit_All_Replaces_Every_Match (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "n.md", Note);
      F.Console.Set_Stdin ("### ");
      Assert
        (Run_Edit (Env (F), Args ("n.md", "--old", "## ", "--all")) = 0,
         "success: " & F.Console.Err_Text);
      Assert
        (Ada.Strings.Fixed.Index (Read (Dir, "n.md"), "### Sub") > 0
         and then Ada.Strings.Fixed.Index (Read (Dir, "n.md"), "### Other") >
           0,
         "both replaced: " & Read (Dir, "n.md"));
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Edit_All_Replaces_Every_Match;

   procedure Edit_Arguments_It_Does_Not_Know_Are_A_Usage_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "n.md", Note);
      Assert (Run_Edit (Env (F), Args) = 2, "no path");
      Assert (Run_Edit (Env (F), Args ("n.md")) = 2, "no old flag");
      Assert (Run_Edit (Env (F), Args ("n.md", "--all")) = 2, "only --all");
      Assert (Run_Edit (Env (F), Args ("n.md", "--old")) = 2, "dangling");
      Assert
        (Run_Edit
           (Env (F), Args ("n.md", "--old", "a", "--old-file", "f.md")) =
         2,
         "both old flags");
      Assert (Run_Edit (Env (F), Args ("n.md", "--old", "")) = 2, "empty");
      Assert
        (Run_Edit (Env (F), Args ("n.md", "--old", "old", "--wat")) = 2,
         "unknown");
      Assert (Read (Dir, "n.md") = Note, "unchanged");
      F.Console.Clear;
      Assert (Run_Edit (Env (F), Args ("--help")) = 0, "help first");
      Assert
        (Run_Edit (Env (F), Args ("n.md", "--old", "a", "-h")) = 0,
         "help late");
      Assert
        (F.Console.Err_Text = Vault_Usage.Edit & Vault_Usage.Edit, "usage");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Edit_Arguments_It_Does_Not_Know_Are_A_Usage_Error;

   procedure Rename_Moves_The_Note_And_Rewrites_Its_Links
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put
        (Dir, "a.md", "---" & LF & "title: a" & LF & "---" & LF & "# a" & LF);
      Put (Dir, "b.md", "see [[a]]" & LF);
      Assert (Run_Rename (Env (F), Args ("a.md", "c.md")) = 0, "success");
      Assert (F.Console.Out_Text = "c.md" & LF, "the new path");
      Assert (not Ada.Directories.Exists (Path (Dir, "vault/a.md")), "gone");
      Assert
        (Read (Dir, "b.md") = "see [[c]]" & LF,
         "the link follows: " & Read (Dir, "b.md"));
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Rename_Moves_The_Note_And_Rewrites_Its_Links;

   procedure Rename_Of_A_Missing_Note_Fails_And_Bad_Arguments_Are_A_Usage_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Assert (Run_Rename (Env (F), Args ("gone.md", "x.md")) = 1, "missing");
      Assert
        (F.Console.Err_Text = "synapse-vault: no such note: gone.md" & LF,
         "the message");
      F.Console.Clear;
      Assert (Run_Rename (Env (F), Args ("a")) = 2, "one");
      Assert (Run_Rename (Env (F), Args ("a", "b", "c")) = 2, "three");
      Assert (Run_Rename (Env (F), Args) = 2, "none");
      Assert (Run_Rename (Env (F), Args ("--help")) = 0, "help");
      Assert
        (F.Console.Err_Text =
         Vault_Usage.Rename & Vault_Usage.Rename & Vault_Usage.Rename &
         Vault_Usage.Rename,
         "usage each time");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Rename_Of_A_Missing_Note_Fails_And_Bad_Arguments_Are_A_Usage_Error;

   procedure Delete_Removes_The_Note_And_Unlinks_The_Links_To_It
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "a.md", "x" & LF);
      Put (Dir, "b.md", "see [[a]]" & LF);
      Assert (Run_Delete (Env (F), Args ("a.md")) = 0, "success");
      Assert (F.Console.Out_Text = "a.md" & LF, "the path");
      Assert (not Ada.Directories.Exists (Path (Dir, "vault/a.md")), "gone");
      Assert
        (Read (Dir, "b.md") = "see a" & LF,
         "plain text: " & Read (Dir, "b.md"));
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Delete_Removes_The_Note_And_Unlinks_The_Links_To_It;

   procedure Delete_Of_A_Missing_Note_Fails_And_A_Bad_Argument_Is_A_Usage_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Assert (Run_Delete (Env (F), Args ("gone.md")) = 1, "missing");
      Assert
        (F.Console.Err_Text = "synapse-vault: no such note: gone.md" & LF,
         "the message");
      Assert (Run_Delete (Env (F), Args) = 2, "none");
      Assert (Run_Delete (Env (F), Args ("a", "b")) = 2, "two");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Delete_Of_A_Missing_Note_Fails_And_A_Bad_Argument_Is_A_Usage_Error;

   procedure Every_Write_Command_Needs_A_Vault (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      F.Vars.Set ("HOME", Path (Dir, "home"));
      Assert (Run_Write (Env (F), Args ("a.md")) = 1, "write");
      Assert (Run_Patch (Env (F), Args ("a.md", "--block", "b")) = 1, "patch");
      Assert (Run_Edit (Env (F), Args ("a.md", "--old", "x")) = 1, "edit");
      Assert (Run_Rename (Env (F), Args ("a.md", "b.md")) = 1, "rename");
      Assert (Run_Delete (Env (F), Args ("a.md")) = 1, "delete");
      Assert
        (F.Console.Err_Text =
         "synapse-vault: no vault" & LF & "synapse-vault: no vault" & LF &
         "synapse-vault: no vault" & LF & "synapse-vault: no vault" & LF &
         "synapse-vault: no vault" & LF,
         "each says so");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Every_Write_Command_Needs_A_Vault;

   procedure The_Pusher_With_No_Vault_Is_An_Error_And_With_One_Does_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Assert (Run_Git_Pusher (Env (F), Args) = 2, "no vault argument");
      Assert
        (Run_Git_Pusher (Env (F), Args (Path (Dir, "vault"))) = 0,
         "a vault that is no repository");
      Assert
        (F.Console.Out_Text = "" and then F.Console.Err_Text = "", "silent");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Pusher_With_No_Vault_Is_An_Error_And_With_One_Does_Nothing;

   package Entries renames Synapse.Brain.Entries;
   package Store renames Synapse.Brain.Store;

   function Work_Dir (F : Fixture) return String is
     (Synapse.Adapters.Work_Dirs.Root (F.Vars));

   --  The record of the brain, "" when there is none.
   function Record_Text (F : Fixture) return String is
     (if Ada.Directories.Exists (Store.Record_Path (Work_Dir (F)))
      then
        Adapters.File_Bytes.Read
          (Store.Record_Path (Work_Dir (F)), 1_000_000)
      else "");

   --  What the record gets for a change of the note Target: a line feed on
   --  both sides of the entry.
   function Change
     (F : Fixture; Target : String; Other : String := "") return String is
     (LF &
      Entries.To_Line
        (Entries.Item'
           (Kind    => Entries.Note_Changed,
            At_Time => F.Clock.Now,
            Topic   =>
              To_Unbounded_String
                (Synapse.Adapters.Projects.Project_At (F.Vars, ".")),
            Target  => To_Unbounded_String (Target),
            Other   => To_Unbounded_String (Other),
            others  => <>)) &
      LF);

   procedure Each_Write_Command_Tells_The_Brain_Once
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      F.Clock.Now := To_Unbounded_String ("2026-01-05T10:00:00Z");
      F.Console.Set_Stdin (Note);
      Assert (Run_Write (Env (F), Args ("a.md")) = 0, "write");
      F.Console.Set_Stdin ("new" & LF);
      Assert
        (Run_Patch (Env (F), Args ("a.md", "--heading", "A::Sub")) = 0,
         "patch");
      Assert (Run_Edit (Env (F), Args ("a.md", "--old", "keep")) = 0, "edit");
      Assert (Run_Rename (Env (F), Args ("a.md", "d/b.md")) = 0, "rename");
      Assert (Run_Delete (Env (F), Args ("d/b.md")) = 0, "delete");
      Assert
        (Record_Text (F) =
         Change (F, "a.md") & Change (F, "a.md") & Change (F, "a.md") &
         Change (F, "a.md", Other => "d/b.md") & Change (F, "d/b.md"),
         "one entry each: " & Record_Text (F));
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Each_Write_Command_Tells_The_Brain_Once;

   procedure A_Refused_Write_Does_Not_Tell_The_Brain
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      F.Clock.Now := To_Unbounded_String ("2026-01-05T10:00:00Z");
      Put (Dir, "n.md", Note);
      F.Console.Set_Stdin ("x");
      Assert (Run_Write (Env (F), Args ("../out.md")) = 1, "write");
      Assert
        (Run_Patch (Env (F), Args ("n.md", "--heading", "A::No")) = 1,
         "patch");
      Assert (Run_Edit (Env (F), Args ("n.md", "--old", "zzz")) = 1, "edit");
      Assert (Run_Rename (Env (F), Args ("gone.md", "x.md")) = 1, "rename");
      Assert (Run_Delete (Env (F), Args ("gone.md")) = 1, "delete");
      Assert (Record_Text (F) = "", "no entry: " & Record_Text (F));
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Refused_Write_Does_Not_Tell_The_Brain;

   procedure A_Brain_That_Is_Off_Is_Told_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      F.Clock.Now := To_Unbounded_String ("2026-01-05T10:00:00Z");
      F.Vars.Set ("SYNAPSE_BRAIN", "off");
      F.Console.Set_Stdin ("x");
      Assert (Run_Write (Env (F), Args ("a.md")) = 0, "write");
      Assert (Run_Rename (Env (F), Args ("a.md", "b.md")) = 0, "rename");
      Assert (Run_Delete (Env (F), Args ("b.md")) = 0, "delete");
      Assert
        (not Ada.Directories.Exists (Store.Folder (Work_Dir (F))),
         "no folder");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Brain_That_Is_Off_Is_Told_Nothing;

   procedure A_Brain_That_Cannot_Be_Written_Changes_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      F.Clock.Now := To_Unbounded_String ("2026-01-05T10:00:00Z");
      --  A file where the work directory should be.
      Put (Dir, "../blocked", "a file");
      F.Vars.Set ("SYNAPSE_WORK_DIR", Path (Dir, "blocked"));
      F.Console.Set_Stdin (Note);
      Assert (Run_Write (Env (F), Args ("a.md")) = 0, "write");
      F.Console.Set_Stdin ("new" & LF);
      Assert
        (Run_Patch (Env (F), Args ("a.md", "--heading", "A::Sub")) = 0,
         "patch");
      Assert (Run_Edit (Env (F), Args ("a.md", "--old", "keep")) = 0, "edit");
      Assert (Run_Rename (Env (F), Args ("a.md", "b.md")) = 0, "rename");
      Assert (Run_Delete (Env (F), Args ("b.md")) = 0, "delete");
      Assert
        (F.Console.Out_Text =
         "a.md" & LF & "a.md" & LF & "a.md" & LF & "b.md" & LF & "b.md" & LF,
         "the output as ever: " & F.Console.Out_Text);
      Assert (F.Console.Err_Text = "", "silent: " & F.Console.Err_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Brain_That_Cannot_Be_Written_Changes_Nothing;

   Only : constant String := "SYNAPSE_VAULT_ONLY_NOTE";

   Refused : constant String := "only n.md may be written (" & Only & ")";

   --  A vault of two notes, `n.md` the only one that may be written.
   procedure Restrict (F : in out Fixture; Dir : Scratch) is
   begin
      Use_Vault (F, Dir);
      F.Vars.Set (Only, "n.md");
      Put (Dir, "n.md", Note);
      Put (Dir, "other.md", "see [[n]]" & LF & Note);
   end Restrict;

   procedure Every_Change_Of_Another_Note_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      Other : constant String := "see [[n]]" & LF & Note;

      --  Code of a command on another note, and what it said.
      procedure Check (Code : Exit_Code; Message, What : String) is
      begin
         Assert (Code = 1, What & ": code");
         Assert
           (F.Console.Err_Text = "synapse-vault: " & Message & LF,
            What & ": " & F.Console.Err_Text);
         Assert (F.Console.Out_Text = "", What & ": nothing printed");
         Assert (Read (Dir, "other.md") = Other, What & ": unchanged");
         Assert (Read (Dir, "n.md") = Note, What & ": no link rewritten");
         Assert
           (not Ada.Directories.Exists (Path (Dir, "vault/new.md")),
            What & ": no file");
         Assert
           (Commit_Count (Path (Dir, "vault")) = 0, What & ": no commit");
         F.Console.Clear;
      end Check;
   begin
      Restrict (F, Dir);
      F.Vars.Set ("SYNAPSE_VAULT_INTEGRATIONS", "git");
      F.Console.Set_Stdin ("x" & LF);
      Check
        (Run_Write (Env (F), Args ("other.md")),
         "write rejected (403): " & Refused, "write");
      F.Console.Set_Stdin ("x" & LF);
      Check
        (Run_Write (Env (F), Args ("new.md")),
         "write rejected (403): " & Refused, "write of a new note");
      F.Console.Set_Stdin ("x" & LF);
      Check
        (Run_Write (Env (F), Args ("./n.md")),
         "write rejected (403): " & Refused, "another spelling");
      F.Console.Set_Stdin ("x" & LF);
      Check
        (Run_Patch (Env (F), Args ("other.md", "--heading", "A::Sub")),
         "write rejected (403): " & Refused, "patch");
      Check
        (Run_Edit (Env (F), Args ("other.md", "--old", "keep")),
         "write rejected (403): " & Refused, "edit");
      Check
        (Run_Rename (Env (F), Args ("other.md", "new.md")), Refused, "rename");
      Check
        (Run_Rename (Env (F), Args ("n.md", "other.md")), Refused,
         "rename onto another note");
      Check (Run_Delete (Env (F), Args ("other.md")), Refused, "delete");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Every_Change_Of_Another_Note_Is_Refused;

   procedure The_One_Note_May_Be_Changed (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Restrict (F, Dir);
      F.Console.Set_Stdin (Note);
      Assert (Run_Write (Env (F), Args ("n.md")) = 0, "write");
      F.Console.Set_Stdin ("new" & LF);
      Assert
        (Run_Patch (Env (F), Args ("n.md", "--heading", "A::Sub")) = 0,
         "patch");
      Assert (Run_Edit (Env (F), Args ("n.md", "--old", "keep")) = 0, "edit");
      Assert
        (Run_Rename (Env (F), Args ("n.md", "m.md")) = 0,
         "rename: " & F.Console.Err_Text);
      Assert
        (Ada.Strings.Fixed.Index (Read (Dir, "other.md"), "see [[m]]") > 0,
         "the link follows");
      F.Vars.Set (Only, "m.md");
      Assert (Run_Delete (Env (F), Args ("m.md")) = 0, "delete");
      Assert (not Ada.Directories.Exists (Path (Dir, "vault/m.md")), "gone");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_One_Note_May_Be_Changed;

   procedure Another_Note_Can_Still_Be_Read (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Restrict (F, Dir);
      Assert
        (Synapse.Commands.Vault_Read.Run_Read (Env (F), Args ("other.md")) = 0,
         "read: " & F.Console.Err_Text);
      Assert
        (F.Console.Out_Text = "see [[n]]" & LF & Note,
         "its text: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Another_Note_Can_Still_Be_Read;

   procedure An_Empty_Or_Configured_Value_Restricts_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      F.Console.Set_Stdin ("x");
      F.Vars.Set (Only, "");
      Assert (Run_Write (Env (F), Args ("a.md")) = 0, "empty");
      Put_Config (Dir, "synapse.conf", Only & "=n.md" & LF);
      F.Vars.Set (Only, "");
      Assert
        (Run_Write (Env (F), Args ("b.md")) = 0, "the configuration file");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end An_Empty_Or_Configured_Value_Restricts_Nothing;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Commands.Vault_Write");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Write_Stores_The_Note_And_Prints_Its_Path'Access,
         "Write stores the note and prints its path");
      Register_Routine
        (T, Write_Replaces_What_Was_There'Access,
         "Write replaces what was there");
      Register_Routine
        (T, Write_Refuses_A_Path_That_Leaves_The_Vault'Access,
         "Write refuses a path that leaves the vault");
      Register_Routine
        (T, Write_Reports_A_Note_Its_Schema_Rejects'Access,
         "Write reports a note its schema rejects");
      Register_Routine
        (T, Write_Arguments_That_Are_Not_One_Path_Are_A_Usage_Error'Access,
         "Write arguments that are not one path are a usage error");
      Register_Routine
        (T, Write_With_The_Git_Integration_Commits_The_Note'Access,
         "Write with the git integration commits the note");
      Register_Routine
        (T, Patch_Replaces_A_Heading_S_Section_And_Prints_The_Path'Access,
         "Patch replaces a heading's section and prints the path");
      Register_Routine
        (T, Patch_Appends_Prepends_And_Creates'Access,
         "Patch appends prepends and creates");
      Register_Routine
        (T, Patch_Finds_A_Heading_Whose_Text_Has_A_Single_Colon'Access,
         "Patch finds a heading whose text has a single colon");
      Register_Routine
        (T, Patch_Renames_A_Heading_And_Prints_Its_New_Path'Access,
         "Patch renames a heading and prints its new path");
      Register_Routine
        (T, Patch_Sets_A_Block_And_A_Frontmatter_Key'Access,
         "Patch sets a block and a frontmatter key");
      Register_Routine
        (T, Patch_Says_Why_It_Cannot'Access, "Patch says why it cannot");
      Register_Routine
        (T, Patch_Refuses_To_Drop_Sub_Headings'Access,
         "Patch refuses to drop sub-headings");
      Register_Routine
        (T, Patch_Arguments_It_Does_Not_Know_Are_A_Usage_Error'Access,
         "Patch arguments it does not know are a usage error");
      Register_Routine
        (T, Edit_Replaces_One_Exact_Match_And_Prints_The_Path'Access,
         "Edit replaces one exact match and prints the path");
      Register_Routine
        (T, Edit_Reads_The_Old_Text_From_A_File'Access,
         "Edit reads the old text from a file");
      Register_Routine
        (T, Edit_With_Empty_Stdin_Deletes_The_Match'Access,
         "Edit with empty stdin deletes the match");
      Register_Routine
        (T,
         Edit_Refuses_No_Match_And_Several_Matches_And_Writes_Nothing'Access,
         "Edit refuses no match and several matches and writes nothing");
      Register_Routine
        (T, Edit_All_Replaces_Every_Match'Access,
         "Edit all replaces every match");
      Register_Routine
        (T, Edit_Arguments_It_Does_Not_Know_Are_A_Usage_Error'Access,
         "Edit arguments it does not know are a usage error");
      Register_Routine
        (T, Rename_Moves_The_Note_And_Rewrites_Its_Links'Access,
         "Rename moves the note and rewrites its links");
      Register_Routine
        (T,
         Rename_Of_A_Missing_Note_Fails_And_Bad_Arguments_Are_A_Usage_Error'
           Access,
         "Rename of a missing note fails and bad arguments are a usage error");
      Register_Routine
        (T, Delete_Removes_The_Note_And_Unlinks_The_Links_To_It'Access,
         "Delete removes the note and unlinks the links to it");
      Register_Routine
        (T,
         Delete_Of_A_Missing_Note_Fails_And_A_Bad_Argument_Is_A_Usage_Error'
           Access,
         "Delete of a missing note fails and a bad argument is a usage error");
      Register_Routine
        (T, Every_Write_Command_Needs_A_Vault'Access,
         "Every write command needs a vault");
      Register_Routine
        (T,
         The_Pusher_With_No_Vault_Is_An_Error_And_With_One_Does_Nothing'Access,
         "The pusher with no vault is an error and with one does nothing");
      Register_Routine
        (T, Each_Write_Command_Tells_The_Brain_Once'Access,
         "Each write command tells the brain once");
      Register_Routine
        (T, A_Refused_Write_Does_Not_Tell_The_Brain'Access,
         "A refused write does not tell the brain");
      Register_Routine
        (T, A_Brain_That_Is_Off_Is_Told_Nothing'Access,
         "A brain that is off is told nothing");
      Register_Routine
        (T, A_Brain_That_Cannot_Be_Written_Changes_Nothing'Access,
         "A brain that cannot be written changes nothing");
      Register_Routine
        (T, Every_Change_Of_Another_Note_Is_Refused'Access,
         "Every change of another note is refused");
      Register_Routine
        (T, The_One_Note_May_Be_Changed'Access,
         "The one note may be changed");
      Register_Routine
        (T, Another_Note_Can_Still_Be_Read'Access,
         "Another note can still be read");
      Register_Routine
        (T, An_Empty_Or_Configured_Value_Restricts_Nothing'Access,
         "An empty or configured value restricts nothing");
   end Register_Tests;

end Synapse.Commands.Vault_Write.Tests;
