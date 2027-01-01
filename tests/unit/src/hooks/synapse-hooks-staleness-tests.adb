with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Agents;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;
with Synapse.Test_Repo;
with Synapse.Test_Vault;
with Synapse.Adapters.Docstring_Cache;
with Synapse.Core.Hashing;
with AUnit.Assertions;

package body Synapse.Hooks.Staleness.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   use Ada.Strings.Unbounded;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;
   use Synapse.Test_Repo;
   use Synapse.Test_Vault;

   LF : constant Character := Character'Val (10);

   Remote : constant String := "https://example.com/o/widget.git";

   Engine_Source : constant String :=
     "pub fn start() void {}" & LF & "pub fn stop() void {}" & LF &
     "const x = 1;" & LF;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   --  The context pinned to a checkout on `main`, with a work directory and
   --  no vault namespace. With_Vault False leaves out the vault as well.
   procedure Setup
     (F : aliased in out Fixture; Dir : Scratch; With_Vault : Boolean := True)
   is
   begin
      if With_Vault then
         Use_Vault (F, Dir);
      else
         F.Vars.Set ("HOME", Path (Dir, "home"));
      end if;
      F.Clock.Now := To_Unbounded_String ("2026-09-07T14:32:05+02:00");
      F.Vars.Set ("SYNAPSE_WORK_DIR", Path (Dir, Synapse.Test_Repo.Root_Rel));
      F.Vars.Set ("SYNAPSE_NAMESPACE", Synapse.Test_Repo.Namespace);
      Put_File (Dir, "src/engine.ext", Engine_Source);
      Put_File (Dir, "src/render.ext", "paint" & LF);
      Put_File (Dir, "README.md", "hello" & LF);
      Commit_All (Dir);
      F.Vars.Set ("SYNAPSE_NAMESPACE", "widget@main");
      F.Vars.Set ("SYNAPSE_REPO_ROOT", Repo (Dir));
      F.Vars.Set ("SYNAPSE_BRANCH", "main");
      F.Vars.Set ("SYNAPSE_REMOTE", Remote);
      Ada.Directories.Create_Path (Path (Dir, Synapse.Test_Repo.Work_Rel));
   end Setup;

   procedure Feed (F : aliased in out Fixture; Text : String) is
   begin
      F.Console.Set_Stdin (Text);
   end Feed;

   function Quote (Text : String) return String is ("""" & Text & """");

   procedure Edit (Dir : Scratch; Name, Text : String) is
   begin
      Synapse.Adapters.File_Bytes.Write (Path (Dir, "repo/" & Name), Text);
   end Edit;

   --  `fn start()` of `src/doc.ext` tracked in the docstring index as
   --  `// Starts it.` on line 1 and the declaration on line 2.
   procedure Track_Start (Dir : Scratch) is
      Cache  : Synapse.Adapters.Docstring_Cache.Cache;
      Update : Synapse.Adapters.Docstring_Cache.Update_Vectors.Vector;
   begin
      Synapse.Adapters.Docstring_Cache.Open
        (Cache,
         Path (Dir, Synapse.Test_Repo.Work_Rel & "/_docstring_index.bin"));
      Update.Append
        (Synapse.Adapters.Docstring_Cache.Update'
           (Where =>
              (Path => To_Unbounded_String ("src/doc.ext"),
               Name => To_Unbounded_String ("fn start()"),
               Kind => To_Unbounded_String ("function")),
            Which =>
              (Docstring_Hash  =>
                 Synapse.Core.Hashing.Sha256_Raw ("// Starts it." & LF),
               Decl_Hash       =>
                 Synapse.Core.Hashing.Sha256_Raw ("fn start()" & LF),
               Docstring_Start => 1, Docstring_End => 1, Decl_Start => 2,
               Decl_End        => 2)));
      Assert
        (Synapse.Adapters.Docstring_Cache.Commit
           (Cache, Update,
            Synapse.Adapters.Docstring_Cache.Key_Vectors.Empty_Vector) =
         0,
         "committed");
   end Track_Start;

   procedure Only_Docstrings_Are_Looked_At (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Setup (F, Dir);
      F.Vars.Set ("SYNAPSE_DOCSTRING_STALENESS_DETECTION", "1");
      Edit (Dir, "src/engine.ext", Engine_Source & "more" & LF);
      Feed
        (F,
         "{""session_id"": ""s1"", ""tool_input"": {""file_path"": " &
         Quote (Path (Dir, "repo/src/engine.ext")) & "}}");
      Run (Env (F), Synapse.Brain.Agents.Unknown);
      Assert (F.Console.Out_Text = "", "quiet: " & F.Console.Out_Text);
      Assert
        (not Ada.Directories.Exists
           (Path (Dir, Synapse.Test_Repo.Work_Rel & "/_index.bin")),
         "no index written");
      Assert
        (not Ada.Directories.Exists
           (Path (Dir, Synapse.Test_Repo.Work_Rel & "/unassigned.txt")),
         "nothing queued");
      Assert
        (not Ada.Directories.Exists (Path (Dir, "vault/synapse")),
         "and nothing written to the vault");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Only_Docstrings_Are_Looked_At;

   procedure Without_A_Vault_A_Stale_Docstring_Is_Still_Reported
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Setup (F, Dir, With_Vault => False);
      F.Vars.Set ("SYNAPSE_DOCSTRING_STALENESS_DETECTION", "1");
      Track_Start (Dir);
      Edit
        (Dir, "src/doc.ext",
         "// Starts it, faster." & LF & "fn start()" & LF);
      Feed
        (F,
         "{""session_id"": ""s1"", ""tool_input"": {""file_path"": " &
         Quote (Path (Dir, "repo/src/doc.ext")) & "}}");
      Run (Env (F), Synapse.Brain.Agents.Unknown);
      Assert
        (Has
           (F.Console.Out_Text,
            "- `fn start()` (function): the docstring changed since last checked"),
         "reported: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Without_A_Vault_A_Stale_Docstring_Is_Still_Reported;

   procedure A_Docstring_Edited_Since_It_Was_Checked_Is_Reported
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Setup (F, Dir);
      F.Vars.Set ("SYNAPSE_DOCSTRING_STALENESS_DETECTION", "1");
      Edit (Dir, "src/doc.ext", "// Starts it." & LF & "fn start()" & LF);
      declare
         Cache  : Synapse.Adapters.Docstring_Cache.Cache;
         Update : Synapse.Adapters.Docstring_Cache.Update_Vectors.Vector;
         Doc    : constant String := "// Starts it.";
      begin
         Synapse.Adapters.Docstring_Cache.Open
           (Cache, Path (Dir, Synapse.Test_Repo.Work_Rel & "/_docstring_index.bin"));
         Update.Append
           (Synapse.Adapters.Docstring_Cache.Update'
              (Where =>
                 (Path => To_Unbounded_String ("src/doc.ext"),
                  Name => To_Unbounded_String ("fn start()"),
                  Kind => To_Unbounded_String ("function")),
               Which =>
                 (Docstring_Hash  =>
                    Synapse.Core.Hashing.Sha256_Raw ("// Starts it." & LF),
                  Decl_Hash       =>
                    Synapse.Core.Hashing.Sha256_Raw ("fn start()" & LF),
                  Docstring_Start => 1, Docstring_End => 1, Decl_Start => 2,
                  Decl_End        => 2)));
         Assert
           (Synapse.Adapters.Docstring_Cache.Commit
              (Cache, Update,
               Synapse.Adapters.Docstring_Cache.Key_Vectors.Empty_Vector) =
            0,
            "committed" & Doc);
      end;
      Feed
        (F,
         "{""session_id"": ""s1"", ""tool_input"": {""file_path"": " &
         Quote (Path (Dir, "repo/src/doc.ext")) & "}}");
      Run (Env (F), Synapse.Brain.Agents.Unknown);
      Assert (F.Console.Out_Text = "", "unchanged is quiet");
      Edit
        (Dir, "src/doc.ext",
         "// Starts it, which used to be slow." & LF & "fn start()" & LF);
      F.Console.Clear;
      Feed
        (F,
         "{""session_id"": ""s1"", ""tool_input"": {""file_path"": " &
         Quote (Path (Dir, "repo/src/doc.ext")) & "}}");
      Run (Env (F), Synapse.Brain.Agents.Unknown);
      Assert
        (Has
           (F.Console.Out_Text,
            "Docstring staleness: these declarations' docstrings or bodies changed since they were last checked:"),
         "reported: " & F.Console.Out_Text);
      Assert
        (Has
           (F.Console.Out_Text,
            "- `fn start()` (function): the docstring changed since last checked"),
         "which");
      Assert
        (Has (F.Console.Out_Text, "historian-plague tell: \""used to"),
         "and its tell: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Docstring_Edited_Since_It_Was_Checked_Is_Reported;

   procedure A_Docstring_And_Its_Declaration_Are_Reported_Apart_Or_Together
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Setup (F, Dir);
      F.Vars.Set ("SYNAPSE_DOCSTRING_STALENESS_DETECTION", "1");
      declare
         Cache  : Synapse.Adapters.Docstring_Cache.Cache;
         Update : Synapse.Adapters.Docstring_Cache.Update_Vectors.Vector;
      begin
         Synapse.Adapters.Docstring_Cache.Open
           (Cache, Path (Dir, Synapse.Test_Repo.Work_Rel & "/_docstring_index.bin"));
         Update.Append
           (Synapse.Adapters.Docstring_Cache.Update'
              (Where =>
                 (Path => To_Unbounded_String ("src/doc.ext"),
                  Name => To_Unbounded_String ("fn start()"),
                  Kind => To_Unbounded_String ("function")),
               Which =>
                 (Docstring_Hash  =>
                    Synapse.Core.Hashing.Sha256_Raw ("// Starts it." & LF),
                  Decl_Hash       =>
                    Synapse.Core.Hashing.Sha256_Raw ("fn start()" & LF),
                  Docstring_Start => 1, Docstring_End => 1, Decl_Start => 2,
                  Decl_End        => 2)));
         Assert
           (Synapse.Adapters.Docstring_Cache.Commit
              (Cache, Update,
               Synapse.Adapters.Docstring_Cache.Key_Vectors.Empty_Vector) =
            0,
            "committed");
      end;
      Edit (Dir, "src/doc.ext", "// Starts it." & LF & "fn start(x)" & LF);
      Feed
        (F,
         "{""session_id"": ""s1"", ""tool_input"": {""file_path"": " &
         Quote (Path (Dir, "repo/src/doc.ext")) & "}}");
      Run (Env (F), Synapse.Brain.Agents.Unknown);
      Assert
        (Has
           (F.Console.Out_Text,
            "): the declaration changed since last checked"),
         "declaration: " & F.Console.Out_Text);
      F.Console.Clear;
      Edit
        (Dir, "src/doc.ext",
         "// Starts it differently." & LF & "fn start(x)" & LF);
      Feed
        (F,
         "{""session_id"": ""s1"", ""tool_input"": {""file_path"": " &
         Quote (Path (Dir, "repo/src/doc.ext")) & "}}");
      Run (Env (F), Synapse.Brain.Agents.Unknown);
      Assert
        (Has
           (F.Console.Out_Text,
            "): the docstring and the declaration both changed since last checked"),
         "both: " & F.Console.Out_Text);
      F.Console.Clear;
      Edit (Dir, "src/doc.ext", "// Starts it." & LF & "fn start()" & LF);
      Feed
        (F,
         "{""session_id"": ""s1"", ""tool_input"": {""file_path"": " &
         Quote (Path (Dir, "repo/src/doc.ext")) & "}}");
      Run (Env (F), Synapse.Brain.Agents.Unknown);
      Assert (F.Console.Out_Text = "", "and neither when nothing changed");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Docstring_And_Its_Declaration_Are_Reported_Apart_Or_Together;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Hooks.Staleness");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Only_Docstrings_Are_Looked_At'Access,
         "Only docstrings are looked at");
      Register_Routine
        (T, Without_A_Vault_A_Stale_Docstring_Is_Still_Reported'Access,
         "Without a vault a stale docstring is still reported");
      Register_Routine
        (T, A_Docstring_Edited_Since_It_Was_Checked_Is_Reported'Access,
         "A docstring edited since it was checked is reported");
      Register_Routine
        (T,
         A_Docstring_And_Its_Declaration_Are_Reported_Apart_Or_Together'Access,
         "A docstring and its declaration are reported apart or together");
   end Register_Tests;

end Synapse.Hooks.Staleness.Tests;
