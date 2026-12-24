with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with Synapse.Adapters.File_Bytes;

with Synapse.Commands.Vault_Usage;
with Synapse.Test_Environment;
with Synapse.Test_Scratch;
with Synapse.Test_Vault;
with AUnit.Assertions;

package body Synapse.Commands.Vault_Search.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;
   use Synapse.Test_Vault;

   LF : constant Character := Character'Val (10);
   HT : constant Character := ASCII.HT;

   function Note (Title, Tags, Text : String) return String is
     ("---" & LF & "title: " & Title & LF & "tags: " & Tags & LF & "---" & LF &
      Text & LF);

   procedure Fill (Dir : Scratch) is
   begin
      Put (Dir, "a.md", Note ("A", "[x, y]", "alpha beta" & LF & "gamma"));
      Put (Dir, "b.md", Note ("B", "[z]", "beta only"));
      Put (Dir, "c.md", "no frontmatter alpha" & LF);
   end Fill;

   Rule_Tagged_X : constant String := "{""in"": [""x"", {""var"": ""tags""}]}";

   procedure Search_Prints_The_Path_And_Each_Asked_For_Field
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill (Dir);
      F.Console.Set_Stdin (Rule_Tagged_X);
      Assert
        (Run_Search
           (Env (F), Args ("--fields", "frontmatter.title,tags,missing")) =
         0,
         "success");
      Assert
        (F.Console.Out_Text =
         "a.md" & HT & "A" & HT & "[""x"",""y""]" & HT & "null" & LF,
         "a string bare, a list and a missing field as JSON: " &
         F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Prints_The_Path_And_Each_Asked_For_Field;

   procedure Search_Without_Fields_Prints_Bare_Paths
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill (Dir);
      F.Console.Set_Stdin ("true");
      Assert (Run_Search (Env (F), Args) = 0, "success");
      Assert
        (F.Console.Out_Text = "a.md" & LF & "b.md" & LF & "c.md" & LF,
         "every note: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Without_Fields_Prints_Bare_Paths;

   procedure Search_Trims_The_Fields_And_Skips_Empty_Ones
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill (Dir);
      F.Console.Set_Stdin (Rule_Tagged_X);
      Assert
        (Run_Search (Env (F), Args ("--fields", " frontmatter.title ,, ")) = 0,
         "ok");
      Assert
        (F.Console.Out_Text = "a.md" & HT & "A" & LF,
         "only title: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Trims_The_Fields_And_Skips_Empty_Ones;

   procedure Search_Fields_May_Be_Given_Twice (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill (Dir);
      F.Console.Set_Stdin (Rule_Tagged_X);
      Assert
        (Run_Search
           (Env (F),
            Args ("--fields", "frontmatter.title", "--fields", "tags")) =
         0,
         "ok");
      Assert
        (F.Console.Out_Text = "a.md" & HT & "A" & HT & "[""x"",""y""]" & LF,
         "both: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Fields_May_Be_Given_Twice;

   procedure Search_Stdin_That_Is_Not_JSON_Fails (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      F.Console.Set_Stdin ("not json");
      Assert (Run_Search (Env (F), Args) = 1, "code 1");
      Assert
        (F.Console.Err_Text = "synapse-vault: stdin is not valid JSON" & LF,
         "the message");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Stdin_That_Is_Not_JSON_Fails;

   procedure Search_Takes_Patterns_On_Stdin (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      procedure Refused (Rule, Want : String) is
      begin
         F.Console.Clear;
         F.Console.Set_Stdin (Rule);
         Assert (Run_Search (Env (F), Args) = 1, "code 1: " & Rule);
         Assert
           (F.Console.Out_Text = "" and then F.Console.Err_Text = Want & LF,
            "want " & Want & ", got " & F.Console.Err_Text);
      end Refused;
   begin
      Use_Vault (F, Dir);
      Fill (Dir);
      F.Console.Set_Stdin
        (" " & HT & ASCII.CR & LF & "[ [:note, ""tags"", ""x""] ]" & LF);
      Assert
        (Run_Search (Env (F), Args ("--fields", "frontmatter.title")) = 0,
         "success: " & F.Console.Err_Text);
      Assert
        (F.Console.Out_Text = "a.md" & HT & "A" & LF,
         "the note with the tag: " & F.Console.Out_Text);

      Refused
        ("[" & LF & "  [:note ""tags"", ""x""]]",
         "vault-search: 2:10: expected ',' or ']', found a string");
      Refused
        ("[" & LF & "  [:block, kind, ""x""]]",
         "vault-search: 2:4: ':block' has no value yet; it has to stand in " &
         "the last place of a pattern above");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Takes_Patterns_On_Stdin;

   procedure Search_Says_What_Takes_Too_Long (T : in out Test_Cases_Class) is
      use Ada.Strings.Unbounded;
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      F    : aliased Fixture;
      Slow : constant String :=
        "[ [:note, blocks, :a], [:note, blocks, :b], [:b, kind, ""none""] ]";
      Text : Unbounded_String;
   begin
      Use_Vault (F, Dir);
      for I in 1 .. 2000 loop
         Append (Text, "- item" & I'Image & LF);
      end loop;
      Put (Dir, "a.md", To_String (Text));
      F.Console.Set_Stdin (Slow);
      Assert (Run_Search (Env (F), Args) = 1, "code 1 for a rule");
      Assert
        (F.Console.Err_Text = "vault-search: the rule takes too long" & LF,
         "the rule: " & F.Console.Err_Text);
      F.Console.Clear;
      F.Console.Set_Stdin
        ("View Slow [Where => " & Slow & ", Fields => []];");
      Assert
        (Run_Search (Env (F), Args ("--view", "Slow", "--source", "-")) = 1,
         "code 1 for a view");
      Assert
        (F.Console.Err_Text =
         "vault-search: the view 'Slow' takes too long" & LF,
         "the view: " & F.Console.Err_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Says_What_Takes_Too_Long;

   procedure Search_Arguments_It_Does_Not_Know_Are_A_Usage_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Assert (Run_Search (Env (F), Args ("--fields")) = 2, "dangling");
      Assert (Run_Search (Env (F), Args ("extra")) = 2, "stray");
      Assert
        (F.Console.Err_Text = Vault_Usage.Search & Vault_Usage.Search,
         "the usage");
      F.Console.Clear;
      Assert (Run_Search (Env (F), Args ("--fields", "a", "-h")) = 0, "help");
      Assert (F.Console.Err_Text = Vault_Usage.Search, "help prints it");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Arguments_It_Does_Not_Know_Are_A_Usage_Error;

   procedure Search_Text_Prints_Node_Score_And_Line_Ranges
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill (Dir);
      Assert (Run_Search_Text (Env (F), Args ("alpha")) = 0, "success");
      Assert
        (F.Console.Out_Text =
         "a.md" & HT & "0.5" & HT & "5" & LF & "c.md" & HT & "0.5" & HT & "1" &
         LF,
         "the matching lines, frontmatter counted: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Text_Prints_Node_Score_And_Line_Ranges;

   procedure Search_Text_Merges_Adjacent_Lines_And_Finds_Any_Word
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill (Dir);
      Assert (Run_Search_Text (Env (F), Args ("alpha gamma")) = 0, "success");
      Assert
        (F.Console.Out_Text
           (F.Console.Out_Text'First .. F.Console.Out_Text'First + 4) =
         "a.md" & HT,
         "the best note first");
      Assert
        (Ada.Strings.Fixed.Index (F.Console.Out_Text, HT & "5-6" & LF) > 0,
         "lines 5 and 6 as one range: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Text_Merges_Adjacent_Lines_And_Finds_Any_Word;

   procedure Search_Text_Takes_An_Unquoted_Phrase_As_One_Query
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir    : constant Scratch := Make;
      Quoted : aliased Fixture;
      Bare   : aliased Fixture;
   begin
      Use_Vault (Quoted, Dir);
      Fill (Dir);
      Assert
        (Run_Search_Text (Env (Quoted), Args ("alpha gamma")) = 0, "quoted");
      Use_Vault (Bare, Dir);
      Assert
        (Run_Search_Text (Env (Bare), Args ("alpha", "gamma")) = 0, "bare");
      Assert
        (Bare.Console.Out_Text = Quoted.Console.Out_Text,
         "the same hits: " & Bare.Console.Out_Text);
      Assert
        (Run_Search_Text (Env (Bare), Args ("--namespace", "w@m")) = 2,
         "a flag with no query");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Text_Takes_An_Unquoted_Phrase_As_One_Query;

   procedure Search_Text_Prints_At_Most_Ten_Notes (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      for I in 1 .. 12 loop
         Put
           (Dir,
            "n" &
            Ada.Strings.Fixed.Trim (Integer'Image (I), Ada.Strings.Both) &
            ".md",
            "common word" & LF);
      end loop;
      Assert (Run_Search_Text (Env (F), Args ("common")) = 0, "success");
      Assert
        (Ada.Strings.Fixed.Count (F.Console.Out_Text, "" & LF) = 10,
         "ten rows: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Text_Prints_At_Most_Ten_Notes;

   procedure Search_Text_With_Nothing_Found_Prints_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill (Dir);
      Assert (Run_Search_Text (Env (F), Args ("zzzzqq")) = 0, "success");
      Assert (F.Console.Out_Text = "", "nothing");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Text_With_Nothing_Found_Prints_Nothing;

   procedure Search_Text_Scopes_By_A_Path_Filter_On_Stdin
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill (Dir);
      F.Console.Set_Stdin ("{""glob"": [""a*"", {""var"": ""path""}]}");
      Assert
        (Run_Search_Text (Env (F), Args ("alpha", "--path-filter")) = 0, "ok");
      Assert
        (F.Console.Out_Text = "a.md" & HT & "0.6666667" & HT & "5" & LF,
         "only a.md: " & F.Console.Out_Text);
      F.Console.Clear;
      F.Console.Set_Stdin ("oops");
      Assert
        (Run_Search_Text (Env (F), Args ("alpha", "--path-filter")) = 1,
         "a filter that is not JSON");
      Assert
        (F.Console.Err_Text = "synapse-vault: stdin is not valid JSON" & LF,
         "the message");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Text_Scopes_By_A_Path_Filter_On_Stdin;

   procedure Search_Text_Scopes_By_A_Namespace (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill (Dir);
      Put
        (Dir, "synapse/widget@main/Index.md",
         "---" & LF & "branch: main" & LF & "remote: r" & LF & "---" & LF &
         "alpha" & LF);
      Put (Dir, "synapse/widget@main/n.md", "alpha node" & LF);
      F.Vars.Set ("SYNAPSE_REPO_ROOT", "/w");
      F.Vars.Set ("SYNAPSE_BRANCH", "main");
      F.Vars.Set ("SYNAPSE_REMOTE", "r");
      F.Vars.Set ("SYNAPSE_NAMESPACE", "widget@main");
      Assert
        (Run_Search_Text
           (Env (F), Args ("alpha", "--namespace", "widget@main")) =
         0,
         "success: " & F.Console.Err_Text);
      Assert
        (Ada.Strings.Fixed.Index (F.Console.Out_Text, "a.md") = 0
         and then
           Ada.Strings.Fixed.Index
             (F.Console.Out_Text, "synapse/widget@main/n.md") >
           0,
         "only that graph: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Text_Scopes_By_A_Namespace;

   procedure Search_Text_Ands_The_Namespace_With_A_Path_Filter
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Put
        (Dir, "synapse/widget@main/Index.md",
         "---" & LF & "branch: main" & LF & "remote: r" & LF & "---" & LF &
         "alpha" & LF);
      Put (Dir, "synapse/widget@main/n.md", "alpha node" & LF);
      Put (Dir, "synapse/widget@main/m.md", "alpha other" & LF);
      F.Vars.Set ("SYNAPSE_REPO_ROOT", "/w");
      F.Vars.Set ("SYNAPSE_BRANCH", "main");
      F.Vars.Set ("SYNAPSE_REMOTE", "r");
      F.Console.Set_Stdin ("{""glob"": [""*/n.md"", {""var"": ""path""}]}");
      Assert
        (Run_Search_Text
           (Env (F),
            Args ("alpha", "--namespace", "widget@main", "--path-filter")) =
         0,
         "success: " & F.Console.Err_Text);
      Assert
        (Ada.Strings.Fixed.Index
           (F.Console.Out_Text, "synapse/widget@main/n.md") >
         0
         and then Ada.Strings.Fixed.Index (F.Console.Out_Text, "m.md") = 0,
         "both limits apply: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Text_Ands_The_Namespace_With_A_Path_Filter;

   procedure Search_Text_Refuses_A_Namespace_That_Has_No_Graph
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill (Dir);
      Assert
        (Run_Search_Text
           (Env (F), Args ("alpha", "--namespace", "gadget@main")) =
         1,
         "code 1");
      Assert (F.Console.Out_Text = "", "nothing printed");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Text_Refuses_A_Namespace_That_Has_No_Graph;

   procedure Search_Text_Refuses_A_Namespace_That_Is_Not_Plain
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill (Dir);
      F.Vars.Set ("SYNAPSE_REPO_ROOT", "/w");
      F.Vars.Set ("SYNAPSE_BRANCH", "main");
      F.Vars.Set ("SYNAPSE_REMOTE", "r");
      Assert
        (Run_Search_Text
           (Env (F), Args ("alpha", "--namespace", "wi""dget@main")) =
         2,
         "code 2: " & F.Console.Err_Text);
      Assert
        (Ada.Strings.Fixed.Index
           (F.Console.Err_Text, "--namespace expects <repo>@<branch>") >
         0,
         "the message: " & F.Console.Err_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Text_Refuses_A_Namespace_That_Is_Not_Plain;

   procedure Search_Text_Arguments_It_Does_Not_Know_Are_A_Usage_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Assert (Run_Search_Text (Env (F), Args) = 2, "no query");
      Assert
        (Run_Search_Text
           (Env (F), Args ("q", "--path-filter", "--path-filter")) =
         2,
         "a flag twice");
      Assert
        (Run_Search_Text (Env (F), Args ("q", "--namespace")) = 2, "dangling");
      Assert
        (Run_Search_Text
           (Env (F), Args ("q", "--namespace", "a@b", "--namespace", "c@d")) =
         2,
         "a namespace twice");
      Assert
        (Run_Search_Text (Env (F), Args ("q", "--path-filter", "extra")) = 2,
         "a word after a flag");
      F.Console.Clear;
      Assert
        (Run_Search_Text (Env (F), Args ("q", "--wat")) = 2, "an unknown flag");
      F.Console.Clear;
      Assert (Run_Search_Text (Env (F), Args ("--help")) = 0, "help");
      Assert (F.Console.Err_Text = Vault_Usage.Search_Text, "its usage");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Text_Arguments_It_Does_Not_Know_Are_A_Usage_Error;

   --  Views and reports: a view in the vault, and a view and a report
   --  shipped under the content root.

   Tagged_X_View : constant String :=
     "View Tagged_X [Description => ""notes tagged x""," & LF &
     "   Where => {""in"": [""x"", {""var"": ""tags""}]}," & LF &
     "   Fields => [""frontmatter.title""]];" & LF;

   All_Notes_View : constant String :=
     "View All_Notes [Description => ""every note""," & LF &
     "   Where => {""=="": [1, 1]}, Fields => [""frontmatter.title""]," &
     LF & "   Sort => ""frontmatter.title"", Order => Descending];" & LF;

   Overview_Report : constant String :=
     "Report Overview {" & LF &
     "   Tagged [View => Tagged_X, Title => ""Tagged x""];" & LF &
     "   Every [View => All_Notes];" & LF & "}" & LF;

   procedure Put_Content (Dir : Scratch; Name, Text : String) is
      Full : constant String := Path (Dir, "content/" & Name);
   begin
      Ada.Directories.Create_Path
        (Ada.Directories.Containing_Directory (Full));
      Synapse.Adapters.File_Bytes.Write (Full, Text);
   end Put_Content;

   procedure Fill_Views (Dir : Scratch) is
   begin
      Fill (Dir);
      Put (Dir, ".synapse/views/Tagged_X.synapse", Tagged_X_View);
      Put_Content (Dir, "views/All_Notes.synapse", All_Notes_View);
      Put_Content (Dir, "reports/Overview.synapse", Overview_Report);
   end Fill_Views;

   procedure Search_Rule_As_JSON_Is_One_Section_Named_Search
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill (Dir);
      F.Console.Set_Stdin (Rule_Tagged_X);
      Assert
        (Run_Search
           (Env (F),
            Args ("--fields", "frontmatter.title", "--format", "json")) =
         0,
         "success");
      Assert
        (F.Console.Out_Text =
         "{""format"":""synapse-vault-search/v1"",""sections"":[" &
         "{""id"":""search"",""title"":""search"",""rows"":[" &
         "{""path"":""a.md"",""fields"":{""frontmatter.title"":""A""}}" &
         "]}]}" & LF,
         "one section: " & F.Console.Out_Text);
      F.Console.Clear;
      F.Console.Set_Stdin (Rule_Tagged_X);
      Assert
        (Run_Search (Env (F), Args ("--format", "text")) = 0, "text works");
      Assert
        (F.Console.Out_Text = "a.md" & LF,
         "text as before: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Rule_As_JSON_Is_One_Section_Named_Search;

   procedure Search_View_Runs_A_Vault_View_And_A_Shipped_One
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill_Views (Dir);
      Assert
        (Run_Search (Env (F), Args ("--view", "Tagged_X")) = 0, "vault view");
      Assert
        (F.Console.Out_Text = "a.md" & HT & "A" & LF,
         "its rows, untitled: " & F.Console.Out_Text);
      F.Console.Clear;
      Assert
        (Run_Search (Env (F), Args ("--view", "All_Notes")) = 0,
         "shipped view");
      Assert
        (F.Console.Out_Text =
         "b.md" & HT & "B" & LF & "a.md" & HT & "A" & LF & "c.md" & HT &
         "null" & LF,
         "sorted descending, the missing title last: " & F.Console.Out_Text);
      F.Console.Clear;
      Assert
        (Run_Search
           (Env (F), Args ("--view", "Tagged_X", "--format", "json")) =
         0,
         "json");
      Assert
        (F.Console.Out_Text =
         "{""format"":""synapse-vault-search/v1"",""sections"":[" &
         "{""id"":""Tagged_X"",""title"":""Tagged X"",""rows"":[" &
         "{""path"":""a.md"",""fields"":{""frontmatter.title"":""A""}}" &
         "]}]}" & LF,
         "the view as one section: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_View_Runs_A_Vault_View_And_A_Shipped_One;

   procedure Search_Report_Prints_Each_Section_Under_Its_Title
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill_Views (Dir);
      Assert
        (Run_Search (Env (F), Args ("--report", "Overview")) = 0, "success");
      Assert
        (F.Console.Out_Text =
         "Tagged x" & LF & "a.md" & HT & "A" & LF & LF & "Every" & LF &
         "b.md" & HT & "B" & LF & "a.md" & HT & "A" & LF & "c.md" & HT &
         "null" & LF,
         "two titled sections: " & F.Console.Out_Text);
      F.Console.Clear;
      Assert
        (Run_Search
           (Env (F), Args ("--report", "Overview", "--format", "json")) =
         0,
         "json");
      Assert
        (Ada.Strings.Fixed.Index
           (F.Console.Out_Text,
            "{""id"":""Tagged"",""title"":""Tagged x"",""rows"":[") > 0
         and then Ada.Strings.Fixed.Index
             (F.Console.Out_Text, "{""id"":""Every"",""title"":""Every""") > 0,
         "both sections in the JSON: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Report_Prints_Each_Section_Under_Its_Title;

   procedure Search_Lists_The_Views_And_The_Reports
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill_Views (Dir);
      Assert (Run_Search (Env (F), Args ("--views")) = 0, "views");
      Assert
        (F.Console.Out_Text =
         "Tagged_X" & HT & "vault" & HT & "notes tagged x" & LF &
         "All_Notes" & HT & "shipped" & HT & "every note" & LF,
         "the vault's first: " & F.Console.Out_Text);
      F.Console.Clear;
      Assert
        (Run_Search (Env (F), Args ("--views", "--format", "json")) = 0,
         "views as json");
      Assert
        (F.Console.Out_Text =
         "{""format"":""synapse-vault-search-definitions/v1"",""views"":[" &
         "{""id"":""Tagged_X"",""description"":""notes tagged x""," &
         """shipped"":false,""file"":""" &
         Path (Dir, "vault/.synapse/views/Tagged_X.synapse") &
         """,""fields"":[""frontmatter.title""]}," &
         "{""id"":""All_Notes"",""description"":""every note""," &
         """shipped"":true,""file"":""" &
         Path (Dir, "content/views/All_Notes.synapse") &
         """,""fields"":[""frontmatter.title""]}]}" & LF,
         "the views: " & F.Console.Out_Text);
      F.Console.Clear;
      Assert (Run_Search (Env (F), Args ("--reports")) = 0, "reports");
      Assert
        (F.Console.Out_Text = "Overview" & HT & "shipped" & HT & LF,
         "the report, no description: " & F.Console.Out_Text);
      F.Console.Clear;
      Assert
        (Run_Search (Env (F), Args ("--format", "json", "--reports")) = 0,
         "reports as json");
      Assert
        (F.Console.Out_Text =
         "{""format"":""synapse-vault-search-definitions/v1"",""reports"":[" &
         "{""id"":""Overview"",""description"":"""",""shipped"":true," &
         """file"":""" & Path (Dir, "content/reports/Overview.synapse") &
         """,""sections"":[" &
         "{""id"":""Tagged"",""title"":""Tagged x"",""view"":""Tagged_X""}," &
         "{""id"":""Every"",""title"":""Every"",""view"":""All_Notes""}]}]}" &
         LF,
         "the report with its sections: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Lists_The_Views_And_The_Reports;

   procedure Search_Source_Takes_The_Place_Of_A_Vault_View
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill_Views (Dir);
      F.Console.Set_Stdin
        ("View Tagged_X [Where => {""in"": [""z"", {""var"": ""tags""}]}," &
         " Fields => [""frontmatter.title""]];" & LF);
      Assert
        (Run_Search (Env (F), Args ("--view", "Tagged_X", "--source", "-")) =
         0,
         "the draft runs");
      Assert
        (F.Console.Out_Text = "b.md" & HT & "B" & LF,
         "the draft's rows, not the file's: " & F.Console.Out_Text);
      F.Console.Clear;
      F.Console.Set_Stdin
        ("View Tagged_X [Where => [ [:note, ""tags"", ""y""] ]," &
         " Fields => [""frontmatter.title""]];" & LF);
      Assert
        (Run_Search (Env (F), Args ("--view", "Tagged_X", "--source", "-")) =
         0,
         "a draft with patterns runs");
      Assert
        (F.Console.Out_Text = "a.md" & HT & "A" & LF,
         "the rows its patterns fit: " & F.Console.Out_Text);
      F.Console.Clear;
      F.Console.Set_Stdin
        ("Report Overview {" & LF & "   Only [View => Tagged_X];" & LF & "}" &
         LF);
      Assert
        (Run_Search
           (Env (F), Args ("--source", "-", "--report", "Overview")) =
         0,
         "a draft report runs");
      Assert
        (F.Console.Out_Text = "Only" & LF & "a.md" & HT & "A" & LF,
         "its one section: " & F.Console.Out_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Source_Takes_The_Place_Of_A_Vault_View;

   procedure Search_Source_That_Does_Not_Fit_Fails
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill_Views (Dir);
      F.Console.Set_Stdin (Tagged_X_View);
      Assert
        (Run_Search (Env (F), Args ("--view", "Other", "--source", "-")) = 1,
         "another id");
      Assert
        (F.Console.Err_Text =
         "synapse-vault: stdin defines 'Tagged_X', not 'Other'" & LF,
         "says so: " & F.Console.Err_Text);
      F.Console.Clear;
      F.Console.Set_Stdin (Tagged_X_View);
      Assert
        (Run_Search (Env (F), Args ("--report", "Tagged_X", "--source", "-")) =
         1,
         "a view for a report");
      Assert
        (F.Console.Err_Text =
         "synapse-vault: stdin holds a view, not a report" & LF,
         "says so: " & F.Console.Err_Text);
      F.Console.Clear;
      F.Console.Set_Stdin ("View Tagged_X [Where => 1];" & LF);
      Assert
        (Run_Search (Env (F), Args ("--view", "Tagged_X", "--source", "-")) =
         1,
         "a draft that does not check");
      Assert
        (Ada.Strings.Fixed.Index (F.Console.Err_Text, "1:") = 1,
         "the problem at its line and column: " & F.Console.Err_Text);
      F.Console.Clear;
      F.Console.Set_Stdin
        ("Report Overview {" & LF & "   Only [View => Nope];" & LF & "}" &
         LF);
      Assert
        (Run_Search (Env (F), Args ("--report", "Overview", "--source", "-")) =
         1,
         "a draft naming no view");
      Assert
        (F.Console.Err_Text = "2:18: unknown view 'Nope'" & LF,
         "at the name: " & F.Console.Err_Text);
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Source_That_Does_Not_Fit_Fails;

   procedure Search_Unknown_Or_Broken_Definition_Fails
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Vault (F, Dir);
      Fill_Views (Dir);
      Assert (Run_Search (Env (F), Args ("--view", "Nope")) = 1, "no view");
      Assert
        (F.Console.Err_Text = "synapse-vault: no view 'Nope'" & LF,
         "says so: " & F.Console.Err_Text);
      F.Console.Clear;
      Assert
        (Run_Search (Env (F), Args ("--report", "Tagged_X")) = 1,
         "a view is no report");
      Assert
        (F.Console.Err_Text = "synapse-vault: no report 'Tagged_X'" & LF,
         "says so: " & F.Console.Err_Text);
      F.Console.Clear;
      Put (Dir, ".synapse/views/Broken.synapse", "View Broken [Where => 1];");
      Assert
        (Run_Search (Env (F), Args ("--view", "Broken")) = 1, "a broken view");
      Assert
        (Ada.Strings.Fixed.Index
           (F.Console.Err_Text,
            Path (Dir, "vault/.synapse/views/Broken.synapse") & ":1:") =
         1,
         "its problem with file, line and column: " & F.Console.Err_Text);
      F.Console.Clear;
      Assert
        (Run_Search (Env (F), Args ("--view", "Tagged_X")) = 0,
         "the broken file does not stop the others");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Unknown_Or_Broken_Definition_Fails;

   procedure Search_Mixing_The_Ways_To_Ask_Is_A_Usage_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;

      procedure Refused (A1, A2, A3, A4 : String := ""; Why : String) is
      begin
         F.Console.Clear;
         Assert (Run_Search (Env (F), Args (A1, A2, A3, A4)) = 2, Why);
         Assert (F.Console.Err_Text = Vault_Usage.Search, Why & ": usage");
      end Refused;
   begin
      Use_Vault (F, Dir);
      Fill_Views (Dir);
      Refused ("--view", "A", "--report", "B", Why => "view and report");
      Refused ("--view", "A", "--views", Why => "view and views");
      Refused ("--reports", "--views", Why => "reports and views");
      Refused ("--report", "A", "--report", "B", Why => "two reports");
      Refused ("--view", "A", "--fields", "x", Why => "fields with a view");
      Refused ("--views", "--fields", "x", Why => "fields with a list");
      Refused ("--source", "-", Why => "source with a rule");
      Refused ("--views", "--source", "-", Why => "source with a list");
      Refused ("--view", "A", "--source", "x", Why => "source is not -");
      Refused ("--format", "xml", Why => "an unknown format");
      Refused ("--format", Why => "a format without a value");
      Refused ("--view", Why => "a view without an id");
      Refused ("--view", "--views", Why => "a flag as the id");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Search_Mixing_The_Ways_To_Ask_Is_A_Usage_Error;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Commands.Vault_Search");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Search_Prints_The_Path_And_Each_Asked_For_Field'Access,
         "Search prints the path and each asked for field");
      Register_Routine
        (T, Search_Without_Fields_Prints_Bare_Paths'Access,
         "Search without fields prints bare paths");
      Register_Routine
        (T, Search_Trims_The_Fields_And_Skips_Empty_Ones'Access,
         "Search trims the fields and skips empty ones");
      Register_Routine
        (T, Search_Fields_May_Be_Given_Twice'Access,
         "Search fields may be given twice");
      Register_Routine
        (T, Search_Stdin_That_Is_Not_JSON_Fails'Access,
         "Search stdin that is not JSON fails");
      Register_Routine
        (T, Search_Takes_Patterns_On_Stdin'Access,
         "Search takes patterns on stdin");
      Register_Routine
        (T, Search_Says_What_Takes_Too_Long'Access,
         "Search says what takes too long");
      Register_Routine
        (T, Search_Arguments_It_Does_Not_Know_Are_A_Usage_Error'Access,
         "Search arguments it does not know are a usage error");
      Register_Routine
        (T, Search_Rule_As_JSON_Is_One_Section_Named_Search'Access,
         "Search rule as JSON is one section named search");
      Register_Routine
        (T, Search_View_Runs_A_Vault_View_And_A_Shipped_One'Access,
         "Search view runs a vault view and a shipped one");
      Register_Routine
        (T, Search_Report_Prints_Each_Section_Under_Its_Title'Access,
         "Search report prints each section under its title");
      Register_Routine
        (T, Search_Lists_The_Views_And_The_Reports'Access,
         "Search lists the views and the reports");
      Register_Routine
        (T, Search_Source_Takes_The_Place_Of_A_Vault_View'Access,
         "Search source takes the place of a vault view");
      Register_Routine
        (T, Search_Source_That_Does_Not_Fit_Fails'Access,
         "Search source that does not fit fails");
      Register_Routine
        (T, Search_Unknown_Or_Broken_Definition_Fails'Access,
         "Search unknown or broken definition fails");
      Register_Routine
        (T, Search_Mixing_The_Ways_To_Ask_Is_A_Usage_Error'Access,
         "Search mixing the ways to ask is a usage error");
      Register_Routine
        (T, Search_Text_Prints_Node_Score_And_Line_Ranges'Access,
         "Search text prints node score and line ranges");
      Register_Routine
        (T, Search_Text_Merges_Adjacent_Lines_And_Finds_Any_Word'Access,
         "Search text merges adjacent lines and finds any word");
      Register_Routine
        (T, Search_Text_Takes_An_Unquoted_Phrase_As_One_Query'Access,
         "Search text takes an unquoted phrase as one query");
      Register_Routine
        (T, Search_Text_Prints_At_Most_Ten_Notes'Access,
         "Search text prints at most ten notes");
      Register_Routine
        (T, Search_Text_With_Nothing_Found_Prints_Nothing'Access,
         "Search text with nothing found prints nothing");
      Register_Routine
        (T, Search_Text_Scopes_By_A_Path_Filter_On_Stdin'Access,
         "Search text scopes by a path filter on stdin");
      Register_Routine
        (T, Search_Text_Scopes_By_A_Namespace'Access,
         "Search text scopes by a namespace");
      Register_Routine
        (T, Search_Text_Ands_The_Namespace_With_A_Path_Filter'Access,
         "Search text ands the namespace with a path filter");
      Register_Routine
        (T, Search_Text_Refuses_A_Namespace_That_Has_No_Graph'Access,
         "Search text refuses a namespace that has no graph");
      Register_Routine
        (T, Search_Text_Refuses_A_Namespace_That_Is_Not_Plain'Access,
         "Search text refuses a namespace that is not plain");
      Register_Routine
        (T, Search_Text_Arguments_It_Does_Not_Know_Are_A_Usage_Error'Access,
         "Search text arguments it does not know are a usage error");
   end Register_Tests;

end Synapse.Commands.Vault_Search.Tests;
