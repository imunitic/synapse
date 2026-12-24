with Ada.Directories;
with Ada.Exceptions;
with Ada.Streams.Stream_IO;

with AUnit.Assertions;

with Synapse.Adapters.Fake_Store;
with Synapse.Core.Patterns;
with Synapse.Core.Text_Lists;

package body Synapse.Core.Vault_Views.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  The view of the design note's example.
   Ready_Without_Task : constant String :=
     "View Ready_Without_Task [Description => ""Designs that are ready and "
     & "have no task yet."","
     & LF & "   Where  => {""and"": [{""glob"": [""designs/*"", "
     & "{""var"": ""path""}]},"
     & LF & "                      {""regexp"": [""## Status\n+Ready"", "
     & "{""var"": ""content""}]},"
     & LF & "                      {""!"": {""regexp"": "
     & "[""^> Compiled[ ]task:"", {""var"": ""content""}]}}]},"
     & LF & "   Sort   => ""frontmatter.updated"", Order => Descending,"
     & LF & "   Fields => [""frontmatter.title"", ""frontmatter.project""]];"
     & LF;

   --  The report of the design note's example.
   Status : constant String :=
     "Report Status [Description => ""What in the vault needs a decision.""] {"
     & LF & "   Discussing     [View => Designs_Discussing];"
     & LF & "   Not_Compiled   [View => Ready_Without_Task, "
     & "Title => ""Ready, not yet compiled""];"
     & LF & "   Open_Questions [Title => ""Ready, with open questions"","
     & LF & "                   Where => {""regexp"": "
     & "[""## Open Questions\n+- "", {""var"": ""content""}]},"
     & LF & "                   Fields => [""frontmatter.title""]];"
     & LF & "}" & LF;

   function Read_OK (Source : String) return Definition is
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
            Got : constant String :=
              Source_Errors.Image (Read_Results.Error (R));
            Want : constant String :=
              Source_Errors.Image (Source_Errors.Make (Message, Line, Column));
         begin
            Assert (Got = Want, "want " & Want & ", got " & Got);
         end;
      end if;
   end Assert_Fails;

   procedure The_Design_View_Reads (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      D : constant Definition := Read_OK (Ready_Without_Task);
   begin
      Assert (D.Kind = View_Definition, "a view");
      Assert (To_String (D.The_View.Id) = "Ready_Without_Task", "its id");
      Assert
        (To_String (D.The_View.Description)
         = "Designs that are ready and have no task yet.",
         "its description");
      Assert
        (Synapse.Core.JSON.Has_Member (D.The_View.Where, "and"),
         "its rule");
      Assert
        (Natural (D.The_View.Fields.Length) = 2
         and then To_String (D.The_View.Fields (1)) = "frontmatter.title"
         and then To_String (D.The_View.Fields (2)) = "frontmatter.project",
         "its fields");
      Assert (To_String (D.The_View.Sort) = "frontmatter.updated", "sort");
      Assert (D.The_View.Order = Descending, "order");
      Assert (D.The_View.Limit = 0, "no limit");
      Assert (not D.The_View.Shipped, "not shipped");
   end The_Design_View_Reads;

   procedure A_View_Defaults (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      D : constant Definition :=
        Read_OK
          ("View V [Where => {""=="": [1, 1]}, Fields => [], Limit => 5];");
   begin
      Assert (D.The_View.Order = Ascending, "ascending by default");
      Assert (Length (D.The_View.Sort) = 0, "no sort");
      Assert (D.The_View.Limit = 5, "the limit");
      Assert (D.The_View.Fields.Is_Empty, "no fields");
      Assert
        (Read_OK ("View V [Where => {}, Fields => [], Limit => 50000];")
           .The_View.Limit = 50_000,
         "a large limit");
   end A_View_Defaults;

   procedure The_Design_Report_Reads (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      D : constant Definition := Read_OK (Status);
   begin
      Assert (D.Kind = Report_Definition, "a report");
      declare
         R : Report renames D.The_Report;
      begin
         Assert (To_String (R.Id) = "Status", "its id");
         Assert
           (To_String (R.Description) = "What in the vault needs a decision.",
            "its description");
         Assert (Natural (R.Sections.Length) = 3, "three sections");
         Assert
           (R.Sections (1).Uses_View
            and then To_String (R.Sections (1).View_Name)
                     = "Designs_Discussing"
            and then To_String (R.Sections (1).Title) = "Discussing",
            "the first names a view, its title from its name");
         Assert
           (R.Sections (1).View_Line = 2
            and then R.Sections (1).View_Column = 28,
            "where the view's name is");
         Assert
           (To_String (R.Sections (2).Title) = "Ready, not yet compiled",
            "a title of its own");
         Assert
           (not R.Sections (3).Uses_View
            and then To_String (R.Sections (3).Id) = "Open_Questions"
            and then Synapse.Core.JSON.Has_Member
                       (R.Sections (3).Inline.Where, "regexp")
            and then Natural (R.Sections (3).Inline.Fields.Length) = 1,
            "the third is inline");
      end;
   end The_Design_Report_Reads;

   procedure Each_Error_Is_At_Its_Place (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        ("View V [Where => {}, Fields => [], Colour => ""red""];", 1, 36,
         "'Colour' is not an attribute of a view");
      Assert_Fails
        ("View V [Where => ""x"", Fields => []];", 1, 18,
         "'Where' takes a list of patterns or a JSON object, a JsonLogic "
         & "rule");
      Assert_Fails
        ("View V [Where => 1, Fields => []];", 1, 18,
         "'Where' takes a list of patterns or a JSON object, a JsonLogic "
         & "rule");
      Assert_Fails
        ("View V [Where => [1], Fields => []];", 1, 19,
         "a pattern is [thing, name, value] or [operator, value, value]");
      Assert_Fails
        ("View V [Where => [" & LF & "   [:note, blocks, :b]," & LF
         & "   [:b, colour, ""red""]], Fields => []];", 3, 9,
         "a block has no name 'colour'; its names are kind, text, words, "
         & "line, lines, section, links, depth, checked");
      Assert_Fails
        ("Report R {" & LF
         & "  A [Where => [ [:result, outcome, ""x""] ], Fields => []];" & LF
         & "}", 2, 18,
         "':result' has no value yet; it has to stand in the last place of "
         & "a pattern above");
      Assert_Fails
        ("View V [Where => {}, Fields => [""a"", """"]];", 1, 32,
         "'Fields' takes a JSON array of field paths, each a non-empty "
         & "string");
      Assert_Fails
        ("View V [Where => {}, Fields => [], Order => Sideways];", 1, 45,
         "'Order' takes Ascending or Descending, not 'Sideways'");
      Assert_Fails
        ("View V [Where => {}, Fields => [], Order => ""Descending""];", 1, 45,
         "'Order' takes a name, not a string");
      Assert_Fails
        ("View V [Where => {}, Fields => [], Limit => 0];", 1, 45,
         "'Limit' takes a whole number of 1 or more, not 0");
      Assert_Fails
        ("View V [Where => {}, Fields => [], Sort => 3];", 1, 44,
         "'Sort' takes a string, not an integer");
      Assert_Fails
        ("View V [Fields => []];", 1, 6, "the view 'V' needs 'Where'");
      Assert_Fails
        ("View V [Where => {}];", 1, 6, "the view 'V' needs 'Fields'");
      Assert_Fails
        ("View V [Where => {}, Fields => [], Where => {}];", 1, 36,
         "'Where' is given twice");
      Assert_Fails
        ("Report R [Where => {}] {}", 1, 11,
         "'Where' is not an attribute of a report");
      Assert_Fails
        ("Report R {" & LF & "  A [View => V, Where => {}, Fields => []];"
         & LF & "}", 2, 17,
         "the section 'A' names a view, so it cannot also give 'Where'");
      Assert_Fails
        ("Report R {" & LF & "  A [Title => ""a""];" & LF & "}", 2, 3,
         "the section 'A' needs either 'View' or 'Where'");
      Assert_Fails
        ("Report R {" & LF & "  A [Where => {}];" & LF & "}", 2, 3,
         "the section 'A' needs 'Fields'");
      Assert_Fails
        ("Report R {" & LF & "  A [Description => ""a""];" & LF & "}", 2, 6,
         "'Description' is not an attribute of a section");
      Assert_Fails
        ("Report R {" & LF & "  A [View => V];" & LF & "  A [View => W];"
         & LF & "}", 3, 3, "the section 'A' is given twice");
      Assert_Fails
        ("Report R {" & LF & "  View [View => V];" & LF & "}", 2, 3,
         "'View' is a keyword and cannot name a section");
      Assert_Fails
        ("View Report [Where => {}, Fields => []];", 1, 6,
         "'Report' is a keyword and cannot name a View");
      Assert_Fails
        ("Report R {" & LF & "  A -> B;" & LF & "}", 2, 5,
         "expected '[' after the section name 'A', found '->'");
   end Each_Error_Is_At_Its_Place;

   procedure A_Pipeline_Is_Not_A_View (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert_Fails
        ("Pipeline P { A [Prompt => ""x""]; }", 1, 1,
         "expected View or Report, found 'Pipeline'");
   end A_Pipeline_Is_Not_A_View;

   procedure An_Error_Names_Its_File (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R : constant Read_Results.Result :=
        Read ("View V [Where => {}];", "views/V.synapse");
   begin
      Assert
        (not Read_Results.Is_Success (R)
         and then Source_Errors.Image (Read_Results.Error (R))
                  = "views/V.synapse:1:6: the view 'V' needs 'Fields'",
         "the file in the error");
   end An_Error_Names_Its_File;

   procedure Resolve_Binds_The_Views (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      D       : constant Definition := Read_OK (Status);
      Item    : Report := D.The_Report;
      Views   : View_Vectors.Vector;
      Problem : Error_Options.Option;
   begin
      Views.Append
        (Read_OK
           ("View Designs_Discussing [Where => {}, Fields => [""path""]];")
           .The_View);
      Problem := Resolve (Item, Views);
      Assert (Problem.Found, "Ready_Without_Task is missing");
      if Problem.Found then
         Assert
           (Source_Errors.Image (Problem.Value)
            = "3:28: unknown view 'Ready_Without_Task'",
            "at the view's name, says "
            & Source_Errors.Image (Problem.Value));
      end if;

      Views.Append (Read_OK (Ready_Without_Task).The_View);
      Item := D.The_Report;
      Problem := Resolve (Item, Views);
      Assert (not Problem.Found, "every view is there");
      Assert
        (To_String (Item.Sections (2).Inline.Sort) = "frontmatter.updated",
         "the section holds its view");
   end Resolve_Binds_The_Views;

   --  Four notes: two updated on the same day, one later, one never.
   --  The store lists them by path.
   function Note (Title, Updated : String) return String is
     ("---" & LF & "title: """ & Title & """" & LF
      & (if Updated = "" then "" else "updated: """ & Updated & """" & LF)
      & "tags: [""x""]" & LF & "---" & LF & "# " & Title & LF);

   procedure Fill (S : in out Synapse.Adapters.Fake_Store.Fake_Store) is
   begin
      S.Nodes.Include ("notes/a.md", Note ("A", "2026-01-02"));
      S.Nodes.Include ("notes/b.md", Note ("B", "2026-03-01"));
      S.Nodes.Include ("notes/c.md", Note ("C", ""));
      S.Nodes.Include ("notes/d.md", Note ("D", "2026-01-02"));
   end Fill;

   function Every_Note return Synapse.Core.JSON.Value is
     (Synapse.Core.JSON.Parse
        ("{""glob"": [""notes/*"", {""var"": ""path""}]}").Item);

   function Titles_View
     (Sort : String; Order : Sort_Order; Limit : Natural) return View
   is
      Made : View :=
        (Id    => To_Unbounded_String ("Every_Note"),
         Where => Every_Note,
         Sort  => To_Unbounded_String (Sort),
         Order => Order,
         Limit => Limit,
         others => <>);
   begin
      Made.Fields.Append (To_Unbounded_String ("frontmatter.title"));
      return Made;
   end Titles_View;

   --  The paths of Result's rows, one per line.
   function Paths (Result : Section_Result) return String is
      Text : Unbounded_String;
   begin
      for Row of Result.Rows loop
         Append (Text, Row.Path & LF);
      end loop;
      return To_String (Text);
   end Paths;

   procedure Assert_Paths (Result : Section_Result; Want, What : String) is
      Got : constant String := Paths (Result);
   begin
      Assert (Got = Want, What & ": want " & Want & "got " & Got);
   end Assert_Paths;

   procedure Patterns_Choose_The_Rows (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : Synapse.Adapters.Fake_Store.Fake_Store;

      function Task_Note (Status : String) return String is
        ("---" & LF & "title: ""T""" & LF & "task_id: ""x-1""" & LF
         & "status: " & Status & LF & "---" & LF & "# T" & LF);

      --  The view of the design note.
      Tasks_Open : constant View :=
        Read_OK
          ("View Tasks_Open [Description => ""Task notes that are to do or "
           & "in progress.""," & LF
           & "   Where  => [" & LF
           & "      [:note, folder, ""tasks""]," & LF
           & "      [:note, ""status"", [""TODO"", ""IN-PROGRESS""]]]," & LF
           & "   Fields => [""frontmatter.title"", ""frontmatter.task_id"", "
           & """frontmatter.status""]];").The_View;
      Sections   : constant Report :=
        Read_OK
          ("Report R {" & LF
           & "  Done [Where => [ [:note, ""status"", ""DONE""] ], "
           & "Fields => []];" & LF & "}").The_Report;
   begin
      S.Nodes.Include ("tasks/a.md", Task_Note ("TODO"));
      S.Nodes.Include ("tasks/b.md", Task_Note ("DONE"));
      S.Nodes.Include ("tasks/sub/c.md", Task_Note ("IN-PROGRESS"));
      S.Nodes.Include ("notes/d.md", Task_Note ("TODO"));
      Assert_Paths
        (Run (S, Tasks_Open), "tasks/a.md" & LF & "tasks/sub/c.md" & LF,
         "the open tasks");
      Assert_Paths
        (Run (S, Sections) (1), "tasks/b.md" & LF, "a section's own rule");
   end Patterns_Choose_The_Rows;

   procedure A_Rule_That_Takes_Too_Long_Is_Named
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Slow : constant String :=
        "[Where => [ [:note, blocks, :a], [:note, blocks, :b], "
        & "[:b, kind, ""none""] ], Fields => []];";
      S    : Synapse.Adapters.Fake_Store.Fake_Store;
      Text : Unbounded_String;

      procedure Stopped (Item : Report; Want : String) is
      begin
         declare
            Got : constant Section_Result_Vectors.Vector := Run (S, Item);
         begin
            Assert (False, "is not stopped:" & Got.Length'Image);
         end;
      exception
         when Error : Synapse.Core.Patterns.Too_Long =>
            Assert
              (Ada.Exceptions.Exception_Message (Error) = Want,
               "says " & Ada.Exceptions.Exception_Message (Error));
      end Stopped;

      Own     : constant Report :=
        Read_OK ("Report R { Mine " & Slow & " }").The_Report;
      Named   : Report :=
        Read_OK ("Report R { Mine [View => Slow_One]; }").The_Report;
      Views   : View_Vectors.Vector;
      Problem : Error_Options.Option;
   begin
      for I in 1 .. 2000 loop
         Append (Text, "- item" & I'Image & LF);
      end loop;
      S.Nodes.Include ("a.md", To_String (Text));
      Views.Append (Read_OK ("View Slow_One " & Slow).The_View);
      Problem := Resolve (Named, Views);
      Assert (not Problem.Found, "the view is there");
      Stopped (Own, "the section 'Mine' takes too long");
      Stopped (Named, "the view 'Slow_One' takes too long");
   end A_Rule_That_Takes_Too_Long_Is_Named;

   procedure Sorts_Descending (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S      : Synapse.Adapters.Fake_Store.Fake_Store;
      Result : Section_Result;
   begin
      Fill (S);
      Result := Run (S, Titles_View ("frontmatter.updated", Descending, 0));
      Assert_Paths
        (Result,
         "notes/b.md" & LF & "notes/a.md" & LF & "notes/d.md" & LF
         & "notes/c.md" & LF,
         "latest first, ties in the store's order, missing last");
      Assert
        (Natural (Result.Rows (1).Values.Length) = 1,
         "the sort field is not shown when it is not among the fields");
      Assert
        (Synapse.Core.JSON.As_String (Result.Rows (1).Values (1)) = "B",
         "each row keeps its own fields");
      Assert (To_String (Result.Title) = "Every Note", "the view's title");
   end Sorts_Descending;

   procedure A_Missing_Value_Comes_Last (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : Synapse.Adapters.Fake_Store.Fake_Store;
   begin
      Fill (S);
      Assert_Paths
        (Run (S, Titles_View ("frontmatter.updated", Ascending, 0)),
         "notes/a.md" & LF & "notes/d.md" & LF & "notes/b.md" & LF
         & "notes/c.md" & LF,
         "ascending, a missing value still last");
      Assert_Paths
        (Run (S, Titles_View ("frontmatter.nowhere", Descending, 0)),
         "notes/a.md" & LF & "notes/b.md" & LF & "notes/c.md" & LF
         & "notes/d.md" & LF,
         "no row has the value: the store's order");
   end A_Missing_Value_Comes_Last;

   procedure Limit_Cuts_After_Sorting (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : Synapse.Adapters.Fake_Store.Fake_Store;
   begin
      Fill (S);
      Assert_Paths
        (Run (S, Titles_View ("frontmatter.updated", Descending, 2)),
         "notes/b.md" & LF & "notes/a.md" & LF,
         "the two latest");
      Assert_Paths
        (Run (S, Titles_View ("", Ascending, 3)),
         "notes/a.md" & LF & "notes/b.md" & LF & "notes/c.md" & LF,
         "without a sort, the first three in the store's order");
   end Limit_Cuts_After_Sorting;

   --  The shipped views and reports of this checkout; the tests run from
   --  tests/unit.
   Shipped_Root : constant String := "../../packages/synapse";

   function Read_File (Path : String) return String is
      File : Ada.Streams.Stream_IO.File_Type;
   begin
      Assert (Ada.Directories.Exists (Path), Path & " exists");
      Ada.Streams.Stream_IO.Open (File, Ada.Streams.Stream_IO.In_File, Path);
      declare
         Text : String (1 .. Natural (Ada.Streams.Stream_IO.Size (File)));
      begin
         String'Read (Ada.Streams.Stream_IO.Stream (File), Text);
         Ada.Streams.Stream_IO.Close (File);
         return Text;
      end;
   end Read_File;

   --  The definition in the shipped file Folder/Name.synapse.
   function Shipped (Folder, Name : String) return Definition is
      Path : constant String :=
        Shipped_Root & "/" & Folder & "/" & Name & ".synapse";
      R    : constant Read_Results.Result := Read (Read_File (Path), Path);
   begin
      Assert
        (Read_Results.Is_Success (R),
         "reads: " & (if Read_Results.Is_Success (R) then ""
                      else Source_Errors.Image (Read_Results.Error (R))));
      return Read_Results.Value (R);
   end Shipped;

   --  Every shipped view, in file-name order.
   function Shipped_Views return View_Vectors.Vector is
      use Ada.Directories;
      Names  : Synapse.Core.Text_Lists.Set;
      Search : Search_Type;
      Found  : Directory_Entry_Type;
      Views  : View_Vectors.Vector;
   begin
      Start_Search
        (Search, Shipped_Root & "/views", "*.synapse",
         [Ordinary_File => True, others => False]);
      while More_Entries (Search) loop
         Get_Next_Entry (Search, Found);
         Names.Include (Base_Name (Simple_Name (Found)));
      end loop;
      End_Search (Search);
      for Name of Names loop
         declare
            D : constant Definition := Shipped ("views", Name);
         begin
            Assert (D.Kind = View_Definition, Name & " is a view");
            Assert
              (To_String (D.The_View.Id) = Name,
               Name & " is named after its file");
            Views.Append (D.The_View);
         end;
      end loop;
      return Views;
   end Shipped_Views;

   type Report_Names is array (Positive range <>) of Unbounded_String;

   function "+" (S : String) return Unbounded_String
     renames To_Unbounded_String;

   procedure Every_Shipped_File_Reads (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Views : constant View_Vectors.Vector := Shipped_Views;
   begin
      Assert (Natural (Views.Length) >= 11, "every shipped view");
      for Name of Report_Names'[+"Status", +"Vault_Health"] loop
         declare
            D       : constant Definition :=
              Shipped ("reports", To_String (Name));
            Item    : Report := D.The_Report;
            Problem : Error_Options.Option;
         begin
            Assert
              (D.Kind = Report_Definition, To_String (Name) & " is a report");
            Problem := Resolve (Item, Views);
            Assert
              (not Problem.Found,
               To_String (Name) & " names only shipped views: "
               & (if Problem.Found then Source_Errors.Image (Problem.Value)
                  else ""));
         end;
      end loop;
      declare
         Health : constant Report := Shipped ("reports", "Vault_Health")
                                       .The_Report;
         Titles : Unbounded_String;
      begin
         for Section of Health.Sections loop
            Append (Titles, Section.Title & " ");
         end loop;
         Assert
           (To_String (Titles)
            = "No_Hard_Wrap No_Hedges No_Transcript Links_Listed "
              & "Summary_Has_Content ",
            "one section a rule, titled after it, got " & To_String (Titles));
      end;
   end Every_Shipped_File_Reads;

   function Design_Note (Status, Text : String) return String is
     ("---" & LF & "title: ""D""" & LF & "schema: vault-design-note/v1"
      & LF & "tags: []" & LF & "---" & LF & "# D" & LF & LF
      & "## Status" & LF & Status & LF & LF & "## Approach" & LF & Text
      & LF);

   procedure Ready_With_Hedges_Finds_Ready (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S : Synapse.Adapters.Fake_Store.Fake_Store;
   begin
      S.Nodes.Include
        ("designs/p/Ready.md", Design_Note ("Ready", "Storage is TBD."));
      S.Nodes.Include
        ("designs/p/Talk.md", Design_Note ("Discussing", "Storage is TBD."));
      S.Nodes.Include
        ("designs/p/Decided.md", Design_Note ("Ready", "Storage is SQLite."));
      S.Nodes.Include
        ("notes/Ready.md", Design_Note ("Ready", "Storage is TBD."));
      Assert_Paths
        (Run (S, Shipped ("views", "Ready_With_Hedges").The_View),
         "designs/p/Ready.md" & LF,
         "the Ready design with TBD, not the Discussing one");
   end Ready_With_Hedges_Finds_Ready;

   --  A report of two sections, each naming a view, resolved.
   function Two_Sections return Report is
      Views : View_Vectors.Vector;
      D     : constant Definition :=
        Read_OK
          ("Report Pair {" & LF
           & "   Latest [View => Every_Note, Title => ""Latest two""];" & LF
           & "   All_Of_Them [View => Untitled];" & LF & "}" & LF);
      Item  : Report := D.The_Report;
      Bare  : View := Titles_View ("", Ascending, 0);
   begin
      Views.Append (Titles_View ("frontmatter.updated", Descending, 2));
      Bare.Id := To_Unbounded_String ("Untitled");
      Bare.Fields.Clear;
      Views.Append (Bare);
      Assert (not Resolve (Item, Views).Found, "resolves");
      return Item;
   end Two_Sections;

   procedure A_Report_Runs_Each_Section (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S       : Synapse.Adapters.Fake_Store.Fake_Store;
      Results : Section_Result_Vectors.Vector;
   begin
      Fill (S);
      Results := Run (S, Two_Sections);
      Assert (Natural (Results.Length) = 2, "one result a section");
      Assert
        (To_String (Results (1).Id) = "Latest"
         and then To_String (Results (1).Title) = "Latest two",
         "the first section's id and its own title");
      Assert
        (To_String (Results (2).Id) = "All_Of_Them"
         and then To_String (Results (2).Title) = "All Of Them",
         "the second section's id and its default title");
      Assert_Paths
        (Results (1), "notes/b.md" & LF & "notes/a.md" & LF,
         "the first section runs its view");
      declare
         Got  : constant String := To_Text (Results, Titled => True);
         Want : constant String :=
           "Latest two" & LF
           & "notes/b.md" & ASCII.HT & "B" & LF
           & "notes/a.md" & ASCII.HT & "A" & LF
           & LF & "All Of Them" & LF
           & "notes/a.md" & LF & "notes/b.md" & LF & "notes/c.md" & LF
           & "notes/d.md" & LF;
      begin
         Assert (Got = Want, "titled text: want " & Want & "got " & Got);
      end;
   end A_Report_Runs_Each_Section;

   procedure The_JSON_Has_Its_Shape (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S       : Synapse.Adapters.Fake_Store.Fake_Store;
      Results : Section_Result_Vectors.Vector;
   begin
      Fill (S);
      Results := Run (S, Two_Sections);
      Results (2).Rows.Set_Length (1);
      declare
         Got  : constant String := To_JSON (Results);
         Want : constant String :=
           "{""format"":""synapse-vault-search/v1"",""sections"":["
           & "{""id"":""Latest"",""title"":""Latest two"",""rows"":["
           & "{""path"":""notes/b.md"","
           & """fields"":{""frontmatter.title"":""B""}},"
           & "{""path"":""notes/a.md"","
           & """fields"":{""frontmatter.title"":""A""}}]},"
           & "{""id"":""All_Of_Them"",""title"":""All Of Them"",""rows"":["
           & "{""path"":""notes/a.md"",""fields"":{}}]}]}";
      begin
         Assert (Got = Want, "want " & Want & " got " & Got);
      end;
      Assert
        (To_JSON (Section_Result_Vectors.Empty_Vector)
         = "{""format"":""synapse-vault-search/v1"",""sections"":[]}",
         "no sections");
   end The_JSON_Has_Its_Shape;

   --  What `vault-search --fields frontmatter.title,tags,frontmatter.updated`
   --  prints for the rule Every_Note: the path, then each value, a string
   --  bare and anything else as compact JSON, null for a missing one.
   procedure Untitled_Text_Is_Vault_Search (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S       : Synapse.Adapters.Fake_Store.Fake_Store;
      Item    : View := Titles_View ("", Ascending, 0);
      Results : Section_Result_Vectors.Vector;
      HT      : constant Character := ASCII.HT;
   begin
      Fill (S);
      Item.Fields.Append (To_Unbounded_String ("tags"));
      Item.Fields.Append (To_Unbounded_String ("frontmatter.updated"));
      Results.Append (Run (S, Item));
      declare
         Got  : constant String := To_Text (Results, Titled => False);
         Want : constant String :=
           "notes/a.md" & HT & "A" & HT & "[""x""]" & HT & "2026-01-02" & LF
           & "notes/b.md" & HT & "B" & HT & "[""x""]" & HT & "2026-03-01" & LF
           & "notes/c.md" & HT & "C" & HT & "[""x""]" & HT & "null" & LF
           & "notes/d.md" & HT & "D" & HT & "[""x""]" & HT & "2026-01-02"
           & LF;
      begin
         Assert (Got = Want, "want " & Want & "got " & Got);
      end;
      Item.Fields.Clear;
      Results.Clear;
      Results.Append (Run (S, Item));
      Results.Append (Run (S, Item));
      Assert
        (To_Text (Results, Titled => False)
         = "notes/a.md" & LF & "notes/b.md" & LF & "notes/c.md" & LF
           & "notes/d.md" & LF & "notes/a.md" & LF & "notes/b.md" & LF
           & "notes/c.md" & LF & "notes/d.md" & LF,
         "no fields: bare paths, sections one after the other");
   end Untitled_Text_Is_Vault_Search;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Vault_Views");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, The_Design_View_Reads'Access,
         "The design's view reads with its rule, fields, sort and order");
      Register_Routine
        (T, A_View_Defaults'Access, "A view's defaults");
      Register_Routine
        (T, The_Design_Report_Reads'Access,
         "The design's report reads, one section a view, one inline");
      Register_Routine
        (T, Each_Error_Is_At_Its_Place'Access,
         "Each error is at its line and column");
      Register_Routine
        (T, A_Pipeline_Is_Not_A_View'Access,
         "A Pipeline keyword is not a view or a report");
      Register_Routine
        (T, An_Error_Names_Its_File'Access, "An error names its file");
      Register_Routine
        (T, Resolve_Binds_The_Views'Access,
         "Resolve binds the views and finds a missing one");
      Register_Routine
        (T, Sorts_Descending'Access,
         "Run sorts descending, ties in the store's order");
      Register_Routine
        (T, A_Missing_Value_Comes_Last'Access,
         "Run puts a missing sort value last");
      Register_Routine
        (T, Patterns_Choose_The_Rows'Access, "Patterns choose the rows");
      Register_Routine
        (T, A_Rule_That_Takes_Too_Long_Is_Named'Access,
         "A rule that takes too long is named");
      Register_Routine
        (T, Limit_Cuts_After_Sorting'Access, "Limit cuts after sorting");
      Register_Routine
        (T, A_Report_Runs_Each_Section'Access,
         "A report gives one section a view, in order, with titles");
      Register_Routine
        (T, The_JSON_Has_Its_Shape'Access,
         "To_JSON gives synapse-vault-search/v1");
      Register_Routine
        (T, Untitled_Text_Is_Vault_Search'Access,
         "Untitled text is what vault-search --fields prints");
      Register_Routine
        (T, Every_Shipped_File_Reads'Access,
         "Every shipped view and report reads, the reports resolve");
      Register_Routine
        (T, Ready_With_Hedges_Finds_Ready'Access,
         "Ready_With_Hedges finds a Ready design with TBD, not a Discussing "
         & "one");
   end Register_Tests;

end Synapse.Core.Vault_Views.Tests;
