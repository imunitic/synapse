with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.Projects;
with Synapse.Adapters.Work_Dirs;
with Synapse.Brain.Entries;
with Synapse.Brain.Store;
with Synapse.Commands.Vault_Usage;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;
with Synapse.Test_Vault;
with AUnit.Assertions;

package body Synapse.Commands.Frontmatter.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   use Ada.Strings.Unbounded;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;
   use Synapse.Test_Vault;

   LF : constant Character := Character'Val (10);

   HT : constant Character := ASCII.HT;

   Note : constant String :=
     "---" & LF & "title: ""Example""" & LF & "status: TODO" & LF &
     "tags: [x, y]" & LF & "---" & LF & "body" & LF & "status: BODY" & LF;

   procedure Parse_Takes_A_Path_And_A_Key_For_Get (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      declare
         Got : constant Request :=
           Parse (Args ("get", "tasks/x.md", "status"));
      begin
         Assert (Got.Op = Get, "a get");
         Assert (To_String (Got.Path) = "tasks/x.md", "the path");
         Assert (To_String (Got.Key) = "status", "the key");
      end;
   end Parse_Takes_A_Path_And_A_Key_For_Get;

   procedure Parse_Takes_A_Bare_Key_And_Value_For_Set
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      declare
         Got : constant Request :=
           Parse (Args ("set", "tasks/x.md", "status", "DONE"));
      begin
         Assert (Got.Op = Set_Value, "a set");
         Assert (To_String (Got.Path) = "tasks/x.md", "the path");
         Assert (To_String (Got.Key) = "status", "the key");
         Assert (To_String (Got.Value) = "DONE", "the value");
      end;
   end Parse_Takes_A_Bare_Key_And_Value_For_Set;

   procedure Parse_Takes_A_Tag_Flag_With_Only_A_Path
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      declare
         Add    : constant Request :=
           Parse (Args ("set", "x.md", "--add-tag", "zig"));
         Remove : constant Request :=
           Parse (Args ("set", "--remove-tag", "zig", "x.md"));
      begin
         Assert
           (Add.Op = Add_Tag and then To_String (Add.Value) = "zig", "add");
         Assert
           (Remove.Op = Remove_Tag and then To_String (Remove.Value) = "zig"
            and then To_String (Remove.Path) = "x.md",
            "remove, the flag in front");
      end;
   end Parse_Takes_A_Tag_Flag_With_Only_A_Path;

   procedure Parse_Refuses_A_Tag_Flag_Together_With_A_Key_And_Value
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert
        (Parse (Args ("set", "x.md", "status", "DONE", "--add-tag", "zig"))
           .Op =
         Invalid,
         "after");
      Assert
        (Parse (Args ("set", "x.md", "--add-tag", "zig", "status", "DONE"))
           .Op =
         Invalid,
         "before");
      Assert
        (Parse (Args ("set", "x.md", "--add-tag", "a", "--remove-tag", "b"))
           .Op =
         Invalid,
         "two tag flags");
   end Parse_Refuses_A_Tag_Flag_Together_With_A_Key_And_Value;

   procedure Parse_Refuses_What_Is_Incomplete_Or_Unknown
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      declare
         Empty_Key  : Lists.Vector := Args ("get", "x.md");
         Empty_Path : Lists.Vector := Args ("get");
      begin
         Empty_Path.Append (Ada.Strings.Unbounded.Null_Unbounded_String);
         Empty_Path.Append (Ada.Strings.Unbounded.To_Unbounded_String ("k"));
         Assert (Parse (Empty_Path).Op = Invalid, "an empty path");
         Empty_Key.Append (Ada.Strings.Unbounded.Null_Unbounded_String);
         Assert (Parse (Empty_Key).Op = Invalid, "an empty key");
      end;
      Assert (Parse (Args).Op = Invalid, "nothing");
      Assert
        (Parse (Args ("set", "x.md", "k", "v", "extra")).Op = Invalid,
         "a fourth word");
      Assert (Parse (Args ("get")).Op = Invalid, "get alone");
      Assert (Parse (Args ("get", "x.md")).Op = Invalid, "get without a key");
      Assert
        (Parse (Args ("get", "x.md", "k", "extra")).Op = Invalid, "extra");
      Assert (Parse (Args ("set")).Op = Invalid, "set alone");
      Assert (Parse (Args ("set", "x.md")).Op = Invalid, "set with a path");
      Assert (Parse (Args ("set", "x.md", "k")).Op = Invalid, "no value");
      Assert
        (Parse (Args ("set", "x.md", "--add-tag")).Op = Invalid, "no tag");
      Assert (Parse (Args ("del", "x.md", "k")).Op = Invalid, "unknown word");
   end Parse_Refuses_What_Is_Incomplete_Or_Unknown;

   procedure Get_Prints_A_Field_As_Written (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "tasks/x.md", Note);
      Assert (Run (Env (F), Args ("get", "tasks/x.md", "title")) = 0, "ok");
      Assert (F.Console.Out_Text = "Example" & LF, "one quote off each end");
      F.Console.Clear;
      Assert (Run (Env (F), Args ("get", "tasks/x.md", "tags")) = 0, "list");
      Assert (F.Console.Out_Text = "[x, y]" & LF, "the list as written");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Get_Prints_A_Field_As_Written;

   procedure Get_Of_An_Absent_Key_Prints_Nothing_And_Succeeds
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "x.md", Note);
      Assert (Run (Env (F), Args ("get", "x.md", "nope")) = 0, "success");
      Assert (F.Console.Out_Text = "", "nothing");
      Put (Dir, "plain.md", "status: not frontmatter" & LF);
      Assert (Run (Env (F), Args ("get", "plain.md", "status")) = 0, "plain");
      Assert
        (F.Console.Out_Text = "", "a note with no frontmatter has no key");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Get_Of_An_Absent_Key_Prints_Nothing_And_Succeeds;

   procedure Get_Does_Not_Read_A_Key_Out_Of_The_Body
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "x.md", Note);
      Assert (Run (Env (F), Args ("get", "x.md", "status")) = 0, "success");
      Assert (F.Console.Out_Text = "TODO" & LF, "the frontmatter's");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Get_Does_Not_Read_A_Key_Out_Of_The_Body;

   procedure Get_Of_A_Missing_Or_Unsafe_Note_Fails
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "../secret.md", Note);
      Assert (Run (Env (F), Args ("get", "gone.md", "k")) = 1, "missing");
      Assert (Run (Env (F), Args ("get", "../x.md", "k")) = 1, "unsafe");
      Assert
        (Run (Env (F), Args ("get", "../secret.md", "title")) = 1,
         "outside the vault, though the file is there");
      Assert
        (F.Console.Err_Text =
         "synapse-frontmatter: no such note: gone.md" & LF &
         "synapse-frontmatter: no such note: ../x.md" & LF &
         "synapse-frontmatter: no such note: ../secret.md" & LF,
         "both messages: " & F.Console.Err_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Get_Of_A_Missing_Or_Unsafe_Note_Fails;

   procedure Frontmatter_Needs_A_Vault_And_A_Valid_Request
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      F.Vars.Set ("HOME", Path (Dir, "home"));
      Assert (Run (Env (F), Args ("get", "x.md", "k")) = 1, "no vault");
      Assert
        (F.Console.Err_Text = "synapse-frontmatter: no vault" & LF, "message");
      F.Console.Clear;
      Assert (Run (Env (F), Args ("get", "x.md")) = 2, "usage error");
      Assert (F.Console.Err_Text = Vault_Usage.Frontmatter, "the usage");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Frontmatter_Needs_A_Vault_And_A_Valid_Request;

   procedure Set_Writes_A_Scalar_And_Prints_The_Path_And_Key
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "x.md", Note);
      Assert (Run (Env (F), Args ("set", "x.md", "status", "DONE")) = 0, "ok");
      Assert (F.Console.Out_Text = "x.md" & HT & "status" & LF, "the row");
      Assert
        (Ada.Strings.Fixed.Index
           (Adapters.File_Bytes.Read (Path (Dir, "vault/x.md"), 100_000),
            "status: DONE") >
         0,
         "written");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Set_Writes_A_Scalar_And_Prints_The_Path_And_Key;

   procedure Set_With_A_Comma_Writes_A_List (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "x.md", Note);
      Assert (Run (Env (F), Args ("set", "x.md", "tags", "a, b")) = 0, "ok");
      Assert
        (Ada.Strings.Fixed.Index
           (Adapters.File_Bytes.Read (Path (Dir, "vault/x.md"), 100_000),
            "tags: [a, b]") >
         0,
         "a real list");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Set_With_A_Comma_Writes_A_List;

   procedure Set_Adds_And_Removes_A_Tag (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "x.md", Note);
      Assert
        (Run (Env (F), Args ("set", "x.md", "--add-tag", "z")) = 0, "add");
      Assert (F.Console.Out_Text = "x.md" & HT & "tags" & LF, "the label");
      Assert
        (Ada.Strings.Fixed.Index
           (Adapters.File_Bytes.Read (Path (Dir, "vault/x.md"), 100_000),
            "tags: [x, y, z]") >
         0,
         "added");
      Assert
        (Run (Env (F), Args ("set", "x.md", "--remove-tag", "x")) = 0,
         "remove");
      Assert
        (Ada.Strings.Fixed.Index
           (Adapters.File_Bytes.Read (Path (Dir, "vault/x.md"), 100_000),
            "tags: [y, z]") >
         0,
         "removed");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Set_Adds_And_Removes_A_Tag;

   procedure Set_Of_A_Missing_Note_Or_A_Note_Without_Frontmatter_Fails
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "plain.md", "no frontmatter" & LF);
      Assert (Run (Env (F), Args ("set", "gone.md", "k", "v")) = 1, "missing");
      Assert (Run (Env (F), Args ("set", "plain.md", "k", "v")) = 1, "plain");
      Assert
        (F.Console.Err_Text =
         "synapse-frontmatter: no such note: gone.md" & LF &
         "synapse-frontmatter: no frontmatter in plain.md" & LF,
         "the messages: " & F.Console.Err_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Set_Of_A_Missing_Note_Or_A_Note_Without_Frontmatter_Fails;

   procedure Set_Refuses_A_Value_Too_Large_To_Write
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "x.md", Note);
      Assert
        (Run (Env (F), Args ("set", "x.md", "k", Ada.Strings.Fixed."*" (2_000_000, 'v')))
         = 1,
         "code 1");
      Assert
        (F.Console.Err_Text =
         "synapse-frontmatter: write failed: too large" & LF,
         "the message");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Set_Refuses_A_Value_Too_Large_To_Write;

   procedure Set_Refuses_A_Tag_Too_Large_To_Add (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put (Dir, "x.md", Note);
      Assert
        (Run
           (Env (F), Args ("set", "x.md", "--add-tag", [1 .. 70_000 => 't'])) =
         1,
         "code 1");
      Assert
        (F.Console.Err_Text =
         "synapse-frontmatter: write failed: too large" & LF,
         "the message");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Set_Refuses_A_Tag_Too_Large_To_Add;

   procedure Help_Anywhere_In_The_Arguments_Prints_The_Usage
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Assert (Run (Env (F), Args ("get", "x.md", "-h")) = 0, "late");
      Assert (Run (Env (F), Args ("--help")) = 0, "first");
      Assert
        (F.Console.Err_Text =
         Vault_Usage.Frontmatter & Vault_Usage.Frontmatter,
         "the usage each time");
      Assert (F.Console.Out_Text = "", "nothing on standard output");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Help_Anywhere_In_The_Arguments_Prints_The_Usage;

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
   function Change (F : Fixture; Target : String) return String
   is
     (LF &
      Entries.To_Line
        (Entries.Item'
           (Kind    => Entries.Note_Changed,
            At_Time => F.Clock.Now,
            Topic   =>
              To_Unbounded_String
                (Synapse.Adapters.Projects.Project_At (F.Vars, ".")),
            Target  => To_Unbounded_String (Target),
            Other   => Null_Unbounded_String,
            others  => <>)) &
      LF);

   procedure Each_Writing_Form_Tells_The_Brain_Once
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      F.Clock.Now := To_Unbounded_String ("2026-01-05T10:00:00Z");
      Put (Dir, "x.md", Note);
      Assert (Run (Env (F), Args ("get", "x.md", "status")) = 0, "get");
      Assert (Record_Text (F) = "", "reading is no change");
      Assert
        (Run (Env (F), Args ("set", "x.md", "status", "DONE")) = 0, "set");
      Assert
        (Run (Env (F), Args ("set", "x.md", "--add-tag", "z")) = 0, "add");
      Assert
        (Run (Env (F), Args ("set", "x.md", "--remove-tag", "z")) = 0,
         "remove");
      Assert
        (Record_Text (F) =
         Change (F, "x.md") & Change (F, "x.md") & Change (F, "x.md"),
         "one entry each: " & Record_Text (F));
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Each_Writing_Form_Tells_The_Brain_Once;

   procedure A_Refused_Set_Or_A_Brain_That_Is_Off_Leaves_No_Entry
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      F.Clock.Now := To_Unbounded_String ("2026-01-05T10:00:00Z");
      Put (Dir, "x.md", Note);
      Put (Dir, "plain.md", "no frontmatter" & LF);
      Assert (Run (Env (F), Args ("set", "gone.md", "k", "v")) = 1, "missing");
      Assert (Run (Env (F), Args ("set", "plain.md", "k", "v")) = 1, "plain");
      F.Vars.Set ("SYNAPSE_BRAIN", "off");
      Assert (Run (Env (F), Args ("set", "x.md", "k", "v")) = 0, "off");
      Assert
        (not Ada.Directories.Exists (Store.Folder (Work_Dir (F))),
         "no folder");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Refused_Set_Or_A_Brain_That_Is_Off_Leaves_No_Entry;

   procedure Set_Succeeds_When_The_Brain_Cannot_Be_Written
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      F.Clock.Now := To_Unbounded_String ("2026-01-05T10:00:00Z");
      Put (Dir, "x.md", Note);
      --  A file where the work directory should be.
      Put (Dir, "../blocked", "a file");
      F.Vars.Set ("SYNAPSE_WORK_DIR", Path (Dir, "blocked"));
      Assert (Run (Env (F), Args ("set", "x.md", "status", "DONE")) = 0, "ok");
      Assert (F.Console.Out_Text = "x.md" & HT & "status" & LF, "the row");
      Assert (F.Console.Err_Text = "", "silent: " & F.Console.Err_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Set_Succeeds_When_The_Brain_Cannot_Be_Written;

   procedure Set_Changes_Only_The_One_Note_That_May_Be_Written
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      Refused : constant String :=
        "synapse-frontmatter: write rejected (403): only n.md may be written" &
        " (SYNAPSE_VAULT_ONLY_NOTE)" & LF;

      function Read (Name : String) return String is
        (Adapters.File_Bytes.Read (Path (Dir, "vault/" & Name), 1_000_000));
   begin
      Use_Vault (F, Dir);
      F.Vars.Set ("SYNAPSE_VAULT_ONLY_NOTE", "n.md");
      Put (Dir, "n.md", Note);
      Put (Dir, "other.md", Note);
      Assert
        (Run (Env (F), Args ("set", "other.md", "status", "DONE")) = 1,
         "a field");
      Assert (F.Console.Err_Text = Refused, F.Console.Err_Text);
      F.Console.Clear;
      Assert
        (Run (Env (F), Args ("set", "other.md", "--add-tag", "z")) = 1,
         "a tag");
      Assert (F.Console.Err_Text = Refused, F.Console.Err_Text);
      Assert (Read ("other.md") = Note, "unchanged");
      Assert
        (Run (Env (F), Args ("set", "n.md", "status", "DONE")) = 0,
         "the one note");
      Assert
        (Ada.Strings.Fixed.Index (Read ("n.md"), "status: DONE") > 0, "set");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Set_Changes_Only_The_One_Note_That_May_Be_Written;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Commands.Frontmatter");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Parse_Takes_A_Path_And_A_Key_For_Get'Access,
         "Parse takes a path and a key for get");
      Register_Routine
        (T, Parse_Takes_A_Bare_Key_And_Value_For_Set'Access,
         "Parse takes a bare key and value for set");
      Register_Routine
        (T, Parse_Takes_A_Tag_Flag_With_Only_A_Path'Access,
         "Parse takes a tag flag with only a path");
      Register_Routine
        (T, Parse_Refuses_A_Tag_Flag_Together_With_A_Key_And_Value'Access,
         "Parse refuses a tag flag together with a key and value");
      Register_Routine
        (T, Parse_Refuses_What_Is_Incomplete_Or_Unknown'Access,
         "Parse refuses what is incomplete or unknown");
      Register_Routine
        (T, Get_Prints_A_Field_As_Written'Access,
         "Get prints a field as written");
      Register_Routine
        (T, Get_Of_An_Absent_Key_Prints_Nothing_And_Succeeds'Access,
         "Get of an absent key prints nothing and succeeds");
      Register_Routine
        (T, Get_Does_Not_Read_A_Key_Out_Of_The_Body'Access,
         "Get does not read a key out of the body");
      Register_Routine
        (T, Get_Of_A_Missing_Or_Unsafe_Note_Fails'Access,
         "Get of a missing or unsafe note fails");
      Register_Routine
        (T, Frontmatter_Needs_A_Vault_And_A_Valid_Request'Access,
         "Frontmatter needs a vault and a valid request");
      Register_Routine
        (T, Set_Writes_A_Scalar_And_Prints_The_Path_And_Key'Access,
         "Set writes a scalar and prints the path and key");
      Register_Routine
        (T, Set_With_A_Comma_Writes_A_List'Access,
         "Set with a comma writes a list");
      Register_Routine
        (T, Set_Adds_And_Removes_A_Tag'Access, "Set adds and removes a tag");
      Register_Routine
        (T, Set_Of_A_Missing_Note_Or_A_Note_Without_Frontmatter_Fails'Access,
         "Set of a missing note or a note without frontmatter fails");
      Register_Routine
        (T, Set_Refuses_A_Value_Too_Large_To_Write'Access,
         "Set refuses a value too large to write");
      Register_Routine
        (T, Set_Refuses_A_Tag_Too_Large_To_Add'Access,
         "Set refuses a tag too large to add");
      Register_Routine
        (T, Help_Anywhere_In_The_Arguments_Prints_The_Usage'Access,
         "Help anywhere in the arguments prints the usage");
      Register_Routine
        (T, Each_Writing_Form_Tells_The_Brain_Once'Access,
         "Each writing form tells the brain once");
      Register_Routine
        (T, A_Refused_Set_Or_A_Brain_That_Is_Off_Leaves_No_Entry'Access,
         "A refused set or a brain that is off leaves no entry");
      Register_Routine
        (T, Set_Succeeds_When_The_Brain_Cannot_Be_Written'Access,
         "Set succeeds when the brain cannot be written");
      Register_Routine
        (T, Set_Changes_Only_The_One_Note_That_May_Be_Written'Access,
         "Set changes only the one note that may be written");
   end Register_Tests;

end Synapse.Commands.Frontmatter.Tests;
