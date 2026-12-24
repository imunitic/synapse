with Ada.Containers;

with AUnit.Assertions;

with Synapse.Core.Language.Parser;
with Synapse.Core.Patterns;

package body Synapse.Core.Vault_Query.Tests is

   use AUnit.Assertions;
   use type Ada.Containers.Count_Type;
   use type JSON.Kind;

   package Port renames Synapse.Ports.Store;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  A store of a few notes that remembers every name it was asked to read:
   --  a test of the path-only short circuit needs to show a read did not
   --  happen and not only that its row is missing.
   type Recording_Store is limited new Port.Store with record
      Names  : Text_Lists.Vector;
      Bodies : Text_Lists.Vector;
      Reads  : Text_Lists.Vector;
   end record;

   overriding function Read
     (S : in out Recording_Store; Node : String) return Port.Maybe_Text;

   overriding function Write
     (S : in out Recording_Store; Node, Content : String)
      return Port.Write_Result;

   overriding function List
     (S : in out Recording_Store) return Text_Lists.Vector;

   overriding function Search
     (S : in out Recording_Store; Query : String)
      return Port.Hit_Vectors.Vector;

   overriding function Read
     (S : in out Recording_Store; Node : String) return Port.Maybe_Text
   is
   begin
      S.Reads.Append (To_Unbounded_String (Node));
      for I in 1 .. Natural (S.Names.Length) loop
         if To_String (S.Names (I)) = Node then
            return (Found => True, Value => S.Bodies (I));
         end if;
      end loop;
      return (Found => False);
   end Read;

   overriding function Write
     (S : in out Recording_Store; Node, Content : String)
      return Port.Write_Result
   is
   begin
      return (others => <>);
   end Write;

   overriding function List
     (S : in out Recording_Store) return Text_Lists.Vector is
     (S.Names);

   overriding function Search
     (S : in out Recording_Store; Query : String)
      return Port.Hit_Vectors.Vector
   is
   begin
      return Port.Hit_Vectors.Empty_Vector;
   end Search;

   procedure Put (S : in out Recording_Store; Name, Text : String) is
   begin
      S.Names.Append (To_Unbounded_String (Name));
      S.Bodies.Append (To_Unbounded_String (Text));
   end Put;

   function Parsed (Text : String) return JSON.Value is
      Got : constant JSON.Parse_Result := JSON.Parse (Text);
   begin
      Assert (Got.Ok, "the filter is JSON: " & Text);
      return Got.Item;
   end Parsed;

   function Fields_Of (A, B : String := "") return Text_Lists.Vector is
      Result : Text_Lists.Vector;
   begin
      if A /= "" then
         Result.Append (To_Unbounded_String (A));
      end if;
      if B /= "" then
         Result.Append (To_Unbounded_String (B));
      end if;
      return Result;
   end Fields_Of;

   procedure Filters_By_Frontmatter_And_Projects_A_Field
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S    : Recording_Store;
      Rows : Row_Vectors.Vector;
   begin
      Put
        (S, "a.md",
         "---" & LF & "status: TODO" & LF & "---" & LF & "body a" & LF);
      Put
        (S, "b.md",
         "---" & LF & "status: DONE" & LF & "---" & LF & "body b" & LF);
      Rows :=
        Query
          (S,
           Parsed ("{""=="": [{""var"": ""frontmatter.status""}, ""TODO""]}"),
           Fields_Of ("frontmatter.status"));
      Assert (Rows.Length = 1, "one match");
      Assert (To_String (Rows (1).Path) = "a.md", "a.md");
      Assert
        (JSON.As_String (Rows (1).Values (1)) = "TODO", "the projected field");
   end Filters_By_Frontmatter_And_Projects_A_Field;

   procedure An_Always_True_Filter_Returns_Every_Node_In_List_Order
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S    : Recording_Store;
      Rows : Row_Vectors.Vector;
   begin
      Put (S, "a.md", "body" & LF);
      Put (S, "b.md", "body" & LF);
      Rows := Query (S, Parsed ("true"), Fields_Of);
      Assert (Rows.Length = 2, "both");
      Assert
        (To_String (Rows (1).Path) = "a.md"
         and then To_String (Rows (2).Path) = "b.md",
         "in list order");
      Assert (Rows (1).Values.Is_Empty, "no fields asked, none given");
   end An_Always_True_Filter_Returns_Every_Node_In_List_Order;

   procedure Content_And_Path_Are_Queryable_Not_Just_Frontmatter
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S    : Recording_Store;
      Rows : Row_Vectors.Vector;
   begin
      Put (S, "designs/x.md", "## Status" & LF & "Ready" & LF);
      Put (S, "tasks/y.md", "## Status" & LF & "Ready" & LF);
      Rows :=
        Query
          (S,
           Parsed
             ("{""and"": [{""glob"": [""designs/*"", {""var"": ""path""}]}," &
              " {""regexp"": [""Ready"", {""var"": ""content""}]}]}"),
           Fields_Of ("path"));
      Assert
        (Rows.Length = 1 and then To_String (Rows (1).Path) = "designs/x.md",
         "only the design that is ready");
      Assert
        (JSON.As_String (Rows (1).Values (1)) = "designs/x.md",
         "path is a field");
   end Content_And_Path_Are_Queryable_Not_Just_Frontmatter;

   procedure A_Tags_Flow_Sequence_Is_An_Array_Field
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S : Recording_Store;
   begin
      Put
        (S, "a.md",
         "---" & LF & "tags: [synapse, vault-infra]" & LF & "---" & LF &
         "body" & LF);
      Put
        (S, "b.md", "---" & LF & "tags:" & LF & "  - other" & LF & "---" & LF);
      Assert
        (Query
           (S, Parsed ("{""in"": [""synapse"", {""var"": ""tags""}]}"),
            Fields_Of)
           .Length =
         1,
         "a flow sequence");
      Assert
        (Query
           (S, Parsed ("{""in"": [""other"", {""var"": ""tags""}]}"),
            Fields_Of)
           .Length =
         1,
         "a block list too");
      Assert
        (Query
           (S,
            Parsed ("{""in"": [""other"", {""var"": ""frontmatter.tags""}]}"),
            Fields_Of)
           .Length =
         1,
         "and under frontmatter");
   end A_Tags_Flow_Sequence_Is_An_Array_Field;

   procedure A_Note_That_Fails_The_Filter_Contributes_No_Row
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S : Recording_Store;
   begin
      Put (S, "a.md", "---" & LF & "status: TODO" & LF & "---" & LF);
      Assert
        (Query
           (S,
            Parsed ("{""=="": [{""var"": ""frontmatter.status""}, ""DONE""]}"),
            Fields_Of)
           .Is_Empty,
         "no row");
   end A_Note_That_Fails_The_Filter_Contributes_No_Row;

   procedure A_Missing_Field_Projects_As_Null_Not_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S    : Recording_Store;
      Rows : Row_Vectors.Vector;
   begin
      Put (S, "a.md", "---" & LF & "title: x" & LF & "---" & LF);
      Rows := Query (S, Parsed ("true"), Fields_Of ("frontmatter.missing"));
      Assert (Rows.Length = 1, "the row");
      Assert (JSON.Kind_Of (Rows (1).Values (1)) = JSON.JSON_Null, "null");
   end A_Missing_Field_Projects_As_Null_Not_An_Error;

   procedure An_Unknown_Operator_Means_No_Match_Not_A_Failure
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S : Recording_Store;
   begin
      Put (S, "a.md", "body" & LF);
      Assert
        (Query (S, Parsed ("{""nonsense-operator"": []}"), Fields_Of).Is_Empty,
         "the row just does not match");
      Assert
        (not Path_Matches (Parsed ("{""nonsense-operator"": []}"), "a.md"),
         "and a path filter that cannot be evaluated does not match");
   end An_Unknown_Operator_Means_No_Match_Not_A_Failure;

   procedure A_Field_That_Cannot_Be_Evaluated_Projects_As_Null
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S    : Recording_Store;
      Rows : Row_Vectors.Vector;
   begin
      Put (S, "a.md", "body" & LF);
      Rows := Query (S, Parsed ("true"), Fields_Of ("content", "no.such"));
      Assert
        (JSON.As_String (Rows (1).Values (1)) = "body" & LF,
         "the whole text, when asked for");
      Assert (JSON.Kind_Of (Rows (1).Values (2)) = JSON.JSON_Null, "null");
   end A_Field_That_Cannot_Be_Evaluated_Projects_As_Null;

   procedure Path_Matches_Evaluates_A_Bare_Path_Filter
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Filter : constant JSON.Value :=
        Parsed ("{""glob"": [""designs/*"", {""var"": ""path""}]}");
   begin
      Assert (Path_Matches (Filter, "designs/x.md"), "matches");
      Assert (not Path_Matches (Filter, "tasks/y.md"), "does not");
   end Path_Matches_Evaluates_A_Bare_Path_Filter;

   procedure A_Failing_Path_Only_And_Clause_Skips_The_Read_Entirely
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S    : Recording_Store;
      Rows : Row_Vectors.Vector;
   begin
      Put (S, "designs/x.md", "## Status" & LF & "Ready" & LF);
      Put (S, "tasks/y.md", "## Status" & LF & "Ready" & LF);
      Rows :=
        Query
          (S,
           Parsed
             ("{""and"": [{""glob"": [""designs/*"", {""var"": ""path""}]}," &
              " {""regexp"": [""Ready"", {""var"": ""content""}]}]}"),
           Fields_Of ("path"));
      Assert (Rows.Length = 1, "one row");
      Assert
        (S.Reads.Length = 1 and then To_String (S.Reads (1)) = "designs/x.md",
         "tasks/y.md was never read, not just filtered out afterwards");
   end A_Failing_Path_Only_And_Clause_Skips_The_Read_Entirely;

   procedure A_Bare_Path_Only_Filter_With_No_And_Still_Skips_The_Read
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S    : Recording_Store;
      Rows : Row_Vectors.Vector;
   begin
      Put (S, "designs/x.md", "## Status" & LF & "Ready" & LF);
      Put (S, "tasks/y.md", "## Status" & LF & "Ready" & LF);
      Rows :=
        Query
          (S, Parsed ("{""glob"": [""designs/*"", {""var"": ""path""}]}"),
           Fields_Of ("path"));
      Assert (Rows.Length = 1, "one row");
      Assert
        (S.Reads.Length = 1 and then To_String (S.Reads (1)) = "designs/x.md",
         "the same saving with no wrapper");
   end A_Bare_Path_Only_Filter_With_No_And_Still_Skips_The_Read;

   procedure A_Filter_With_No_Path_Only_Clause_Reads_Every_Candidate
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S    : Recording_Store;
      Rows : Row_Vectors.Vector;
   begin
      Put (S, "a.md", "---" & LF & "status: TODO" & LF & "---" & LF);
      Put (S, "b.md", "---" & LF & "status: DONE" & LF & "---" & LF);
      Rows :=
        Query
          (S,
           Parsed ("{""=="": [{""var"": ""frontmatter.status""}, ""TODO""]}"),
           Fields_Of);
      Assert (Rows.Length = 1, "one row");
      Assert (S.Reads.Length = 2, "both were read");
   end A_Filter_With_No_Path_Only_Clause_Reads_Every_Candidate;

   procedure An_And_Clause_Mixing_Path_With_Content_Is_Not_Path_Only
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S    : Recording_Store;
      Rows : Row_Vectors.Vector;
   begin
      Put (S, "a.md", "body" & LF);
      Rows :=
        Query
          (S,
           Parsed
             ("{""and"": [{""=="": [{""var"": ""path""}," &
              " {""var"": ""content""}]}]}"),
           Fields_Of);
      Assert (Rows.Is_Empty, "path and content differ");
      Assert (S.Reads.Length = 1, "and the note was read to find out");
   end An_And_Clause_Mixing_Path_With_Content_Is_Not_Path_Only;

   procedure An_And_With_One_Clause_That_Is_Not_An_Array_Is_Handled
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S : Recording_Store;
   begin
      Put (S, "designs/x.md", "x" & LF);
      Put (S, "tasks/y.md", "x" & LF);
      Assert
        (Query
           (S,
            Parsed
              ("{""and"": {""glob"": [""designs/*"", {""var"": ""path""}]}}"),
            Fields_Of)
           .Length =
         1,
         "a single clause given bare");
   end An_And_With_One_Clause_That_Is_Not_An_Array_Is_Handled;

   procedure A_Var_Of_Anything_But_Path_Is_Not_Path_Only
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S : Recording_Store;
   begin
      Put (S, "a.md", "---" & LF & "k: v" & LF & "---" & LF);
      Assert
        (Query
           (S, Parsed ("{""and"": [{""var"": ""frontmatter.k""}]}"), Fields_Of)
           .Length =
         1
         and then S.Reads.Length = 1,
         "read, because it needs the note");
      S.Reads.Clear;
      Assert
        (Query
           (S, Parsed ("{""and"": [{""var"": [""path"", ""d""]}]}"), Fields_Of)
           .Length =
         1
         and then S.Reads.Length = 1,
         "the array form of var is not treated as path only");
   end A_Var_Of_Anything_But_Path_Is_Not_Path_Only;

   procedure Note_Data_Has_The_Four_Fields (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Data : constant JSON.Value :=
        Note_Data
          ("a.md", "---" & LF & "tags: [x]" & LF & "---" & LF & "body" & LF);
   begin
      Assert
        (JSON.Has_Member (Data, "path")
         and then JSON.Has_Member (Data, "content")
         and then JSON.Has_Member (Data, "frontmatter")
         and then JSON.Has_Member (Data, "tags"),
         "path, content, frontmatter, tags");
      Assert
        (JSON.Length
           (JSON.Member_Value (Note_Data ("b.md", "no fm"), "tags")) =
         0,
         "tags are an empty list when the note has none");
   end Note_Data_Has_The_Four_Fields;

   procedure Note_Data_Has_The_Two_Epochs (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      use type JSON.Kind;

      With_Times : constant JSON.Value :=
        Note_Data
          ("a.md",
           "---" & LF & "created: 1970-01-01T01:00:10+01:00" & LF
           & "updated: ""1970-01-01T00:01:00Z""" & LF & "---" & LF);
      Without    : constant JSON.Value :=
        Note_Data
          ("b.md", "---" & LF & "created: yesterday" & LF & "---" & LF);

      function Is_Null (Name : String) return Boolean is
        (JSON.Has_Member (Without, Name)
         and then JSON.Kind_Of (JSON.Member_Value (Without, Name))
                  = JSON.JSON_Null);
   begin
      Assert
        (JSON.As_Integer (JSON.Member_Value (With_Times, "created_epoch"))
         = 10,
         "created in seconds");
      Assert
        (JSON.As_Integer (JSON.Member_Value (With_Times, "updated_epoch"))
         = 60,
         "updated in seconds");
      Assert (Is_Null ("created_epoch"), "null for a text that is no time");
      Assert (Is_Null ("updated_epoch"), "null for a missing property");
   end Note_Data_Has_The_Two_Epochs;

   --  A design note with a Status of Ready and an empty Summary, and a plain
   --  note whose Summary has words.
   procedure Put_Block_Notes (S : in out Recording_Store) is
   begin
      Put
        (S, "designs/empty.md",
         "---" & LF & "title: Empty" & LF & "---" & LF & "# Empty" & LF & LF
         & "## Summary" & LF & LF & "## Status" & LF & LF & "Ready" & LF);
      Put
        (S, "notes/full.md",
         "---" & LF & "title: Full" & LF & "---" & LF & "# Full" & LF & LF
         & "## Summary" & LF & LF & "Two words." & LF);
   end Put_Block_Notes;

   procedure Views_Read_Blocks_And_Sections_When_Asked
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S    : Recording_Store;
      Rows : Row_Vectors.Vector;
   begin
      Put_Block_Notes (S);
      Rows :=
        Query
          (S,
           Parsed
             ("{""=="": [{""var"": ""body.sections.Summary.words""}, 0]}"),
           Fields_Of ("path"));
      Assert (Rows.Length = 1, "one note has an empty Summary");
      Assert
        (To_String (Rows (1).Path) = "designs/empty.md",
         "the empty Summary is found");

      Rows :=
        Query
          (S, Parsed ("{""glob"": [""designs/*"", {""var"": ""path""}]}"),
           Fields_Of ("body.sections.Status.text"));
      Assert (Rows.Length = 1, "one design");
      Assert
        (JSON.Kind_Of (Rows (1).Values (1)) = JSON.JSON_String
         and then JSON.As_String (Rows (1).Values (1)) = "Ready",
         "a field alone brings the sections");

      Rows :=
        Query
          (S, Parsed ("{""glob"": [""designs/*"", {""var"": ""path""}]}"),
           Fields_Of ("body.sections.Summary.line"));
      Assert
        (JSON.Kind_Of (Rows (1).Values (1)) = JSON.JSON_Integer
         and then JSON.As_Integer (Rows (1).Values (1)) = 6,
         "a line is counted in the whole note, frontmatter included");
   end Views_Read_Blocks_And_Sections_When_Asked;

   procedure A_Frontmatter_Only_Query_Builds_No_Body
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S    : Recording_Store;
      Rows : Row_Vectors.Vector;
   begin
      Put_Block_Notes (S);
      Rows :=
        Query
          (S, Parsed ("{""=="": [{""var"": ""frontmatter.title""}, ""Full""]}"),
           Fields_Of ("body"));
      Assert (Rows.Length = 1, "the frontmatter filter matches");
      Assert
        (JSON.Kind_Of (Rows (1).Values (1)) = JSON.JSON_Null,
         "no body without a reader of blocks or sections");
      Assert
        (not JSON.Has_Member (Note_Data ("a.md", "# A" & LF), "body"),
         "Note_Data has no body by default");
      Assert
        (JSON.Has_Member
           (JSON.Member_Value
              (Note_Data ("a.md", "# A" & LF, With_Blocks => True), "body"),
            "blocks"),
         "Note_Data has body.blocks when asked");
   end A_Frontmatter_Only_Query_Builds_No_Body;

   --  The filter for the patterns Text, as a view holds it.
   function Patterns_Of (Text : String) return JSON.Value is
      Terms : constant Language.Parser.Term_Results.Result :=
        Language.Parser.Parse_Patterns (Text);
   begin
      Assert
        (Language.Parser.Term_Results.Is_Success (Terms), "parses: " & Text);
      declare
         Rule : constant Patterns.Rule_Results.Result :=
           Patterns.Read
             (Language.Parser.Term_Results.Value (Terms), Patterns.Note_Rule);
      begin
         Assert (Patterns.Rule_Results.Is_Success (Rule), "reads: " & Text);
         return Patterns.To_JSON (Patterns.Rule_Results.Value (Rule));
      end;
   end Patterns_Of;

   procedure Patterns_On_The_Folder_Read_No_Other_Note
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S    : Recording_Store;
      Rows : Row_Vectors.Vector;
   begin
      Put_Block_Notes (S);
      Put (S, "top.md", "---" & LF & "title: Empty" & LF & "---" & LF);
      Rows :=
        Query
          (S,
           Patterns_Of
             ("[[:note, ""title"", ""Empty""], [:note, folder, ""designs""]]"),
           Fields_Of ("frontmatter.title", "body.sections.Status.text"));
      Assert
        (Rows.Length = 1
         and then To_String (Rows (1).Path) = "designs/empty.md",
         "the design");
      Assert
        (JSON.As_String (Rows (1).Values (1)) = "Empty"
         and then JSON.As_String (Rows (1).Values (2)) = "Ready",
         "its fields, one of them of the body");
      Assert
        (S.Reads.Length = 1
         and then To_String (S.Reads (1)) = "designs/empty.md",
         "no note of another folder is read");
   end Patterns_On_The_Folder_Read_No_Other_Note;

   procedure Patterns_That_Fit_Twice_Give_One_Row
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S    : Recording_Store;
      Rows : Row_Vectors.Vector;
   begin
      Put (S, "a.md", "# A" & LF & LF & "One." & LF & LF & "Two." & LF);
      Put (S, "b.md", "# B" & LF);
      Rows :=
        Query
          (S,
           Patterns_Of
             ("[[:note, blocks, :b], [:b, kind, ""paragraph""]]"),
           Fields_Of);
      Assert
        (Rows.Length = 1 and then To_String (Rows (1).Path) = "a.md",
         "one row for two paragraphs, and the blocks are built");
   end Patterns_That_Fit_Twice_Give_One_Row;

   procedure An_Array_That_Is_No_Rule_Matches_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S : Recording_Store;
   begin
      Put (S, "a.md", "# A" & LF);
      Assert (Query (S, Parsed ("[1]"), Fields_Of).Is_Empty, "a number");
      Assert (Query (S, Parsed ("[]"), Fields_Of).Is_Empty, "no patterns");
      Assert (S.Reads.Is_Empty, "nothing is read");
   end An_Array_That_Is_No_Rule_Matches_Nothing;

   procedure Patterns_That_Take_Too_Long_Leave_Query
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S    : Recording_Store;
      Text : Unbounded_String;
   begin
      for I in 1 .. 2000 loop
         Append (Text, "- item" & I'Image & LF);
      end loop;
      Put (S, "a.md", To_String (Text));
      declare
         Rows : constant Row_Vectors.Vector :=
           Query
             (S,
              Patterns_Of
                ("[[:note, blocks, :a], [:note, blocks, :b], "
                 & "[:b, kind, ""none""]]"),
              Fields_Of);
      begin
         Assert (False, "is not stopped, rows:" & Rows.Length'Image);
      end;
   exception
      when Patterns.Too_Long =>
         null;
   end Patterns_That_Take_Too_Long_Leave_Query;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Vault_Query");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Filters_By_Frontmatter_And_Projects_A_Field'Access,
         "Filters by frontmatter and projects a field");
      Register_Routine
        (T, An_Always_True_Filter_Returns_Every_Node_In_List_Order'Access,
         "An always true filter returns every node in list order");
      Register_Routine
        (T, Content_And_Path_Are_Queryable_Not_Just_Frontmatter'Access,
         "Content and path are queryable, not just frontmatter");
      Register_Routine
        (T, A_Tags_Flow_Sequence_Is_An_Array_Field'Access,
         "Tags are an array field, flow or block");
      Register_Routine
        (T, A_Note_That_Fails_The_Filter_Contributes_No_Row'Access,
         "A note that fails the filter contributes no row");
      Register_Routine
        (T, A_Missing_Field_Projects_As_Null_Not_An_Error'Access,
         "A missing field projects as null, not an error");
      Register_Routine
        (T, An_Unknown_Operator_Means_No_Match_Not_A_Failure'Access,
         "An unknown operator means no match, not a failure");
      Register_Routine
        (T, A_Field_That_Cannot_Be_Evaluated_Projects_As_Null'Access,
         "A field that cannot be evaluated projects as null");
      Register_Routine
        (T, Path_Matches_Evaluates_A_Bare_Path_Filter'Access,
         "Path_Matches evaluates a bare path filter");
      Register_Routine
        (T, A_Failing_Path_Only_And_Clause_Skips_The_Read_Entirely'Access,
         "A failing path-only and clause skips the read entirely");
      Register_Routine
        (T, A_Bare_Path_Only_Filter_With_No_And_Still_Skips_The_Read'Access,
         "A bare path-only filter with no and still skips the read");
      Register_Routine
        (T, A_Filter_With_No_Path_Only_Clause_Reads_Every_Candidate'Access,
         "A filter with no path-only clause reads every candidate");
      Register_Routine
        (T, An_And_Clause_Mixing_Path_With_Content_Is_Not_Path_Only'Access,
         "An and clause mixing path with content is not path only");
      Register_Routine
        (T, An_And_With_One_Clause_That_Is_Not_An_Array_Is_Handled'Access,
         "An and with one clause that is not an array is handled");
      Register_Routine
        (T, A_Var_Of_Anything_But_Path_Is_Not_Path_Only'Access,
         "A var of anything but path is not path only");
      Register_Routine
        (T, Note_Data_Has_The_Four_Fields'Access,
         "Note data has the four fields");
      Register_Routine
        (T, Note_Data_Has_The_Two_Epochs'Access,
         "Note data has the two epochs");
      Register_Routine
        (T, Views_Read_Blocks_And_Sections_When_Asked'Access,
         "Views read blocks and sections when asked");
      Register_Routine
        (T, A_Frontmatter_Only_Query_Builds_No_Body'Access,
         "A frontmatter-only query builds no body");
      Register_Routine
        (T, Patterns_On_The_Folder_Read_No_Other_Note'Access,
         "Patterns on the folder read no other note");
      Register_Routine
        (T, Patterns_That_Fit_Twice_Give_One_Row'Access,
         "Patterns that fit twice give one row");
      Register_Routine
        (T, An_Array_That_Is_No_Rule_Matches_Nothing'Access,
         "An array that is no rule matches nothing");
      Register_Routine
        (T, Patterns_That_Take_Too_Long_Leave_Query'Access,
         "Patterns that take too long leave Query");
   end Register_Tests;

end Synapse.Core.Vault_Query.Tests;
