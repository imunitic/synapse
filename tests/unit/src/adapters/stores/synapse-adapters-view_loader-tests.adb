with Ada.Directories;
with Ada.Strings.Unbounded;

with AUnit.Assertions;
with Synapse.Adapters.Fake_Store;
with Synapse.Adapters.Fake_Variables;
with Synapse.Adapters.File_Bytes;
with Synapse.Test_Scratch;

package body Synapse.Adapters.View_Loader.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use Synapse.Test_Scratch;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   package Source_Errors renames Vault_Views.Source_Errors;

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

   function View_Text (Id : String; Limit : Positive) return String is
     ("View " & Id & " [Where => {""=="": [1, 1]}, Fields => [""path""],"
      & " Limit =>" & Positive'Image (Limit) & "];" & LF);

   function Report_Text (Id, View_Name : String) return String is
     ("Report " & Id & " [Description => ""d""] {" & LF
      & "   Main [View => " & View_Name & "];" & LF & "}" & LF);

   function Images (Item : Loaded) return String is
      Text : Unbounded_String;
   begin
      for P of Item.Problems loop
         Append (Text, Source_Errors.Image (P) & LF);
      end loop;
      return To_String (Text);
   end Images;

   procedure Shipped_Only (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      V   : Fake_Variables.Fake_Variables;
   begin
      V.Set ("SYNAPSE_CONTENT_ROOT", Path (Dir, "content"));
      Put (Path (Dir, "content/views/A.synapse"), View_Text ("A", 5));
      Put (Path (Dir, "content/reports/R.synapse"), Report_Text ("R", "A"));
      Ada.Directories.Create_Path (Path (Dir, "vault"));
      declare
         Item : constant Loaded := Load (V, Path (Dir, "vault"));
      begin
         Assert (Item.Problems.Is_Empty, "no problems: " & Images (Item));
         Assert
           (Natural (Item.Views.Length) = 1
            and then To_String (Item.Views (1).Id) = "A"
            and then Item.Views (1).Shipped
            and then Item.Views (1).Limit = 5
            and then To_String (Item.Views (1).File)
                     = Path (Dir, "content/views/A.synapse"),
            "the shipped view, marked shipped, with its file");
         Assert
           (Natural (Item.Reports.Length) = 1
            and then To_String (Item.Reports (1).Id) = "R"
            and then Item.Reports (1).Shipped
            and then Item.Reports (1).Sections (1).Inline.Limit = 5,
            "the shipped report, resolved against the view");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Shipped_Only;

   procedure A_Vault_View_Replaces_A_Shipped_One
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      V   : Fake_Variables.Fake_Variables;
   begin
      V.Set ("SYNAPSE_CONTENT_ROOT", Path (Dir, "content"));
      Put (Path (Dir, "content/views/A.synapse"), View_Text ("A", 5));
      Put (Path (Dir, "content/views/B.synapse"), View_Text ("B", 6));
      Put (Path (Dir, "content/reports/R.synapse"), Report_Text ("R", "A"));
      Put (Path (Dir, "vault/.synapse/views/A.synapse"), View_Text ("A", 7));
      declare
         Item : constant Loaded := Load (V, Path (Dir, "vault"));
      begin
         Assert (Item.Problems.Is_Empty, "no problems: " & Images (Item));
         Assert
           (Natural (Item.Views.Length) = 2
            and then To_String (Item.Views (1).Id) = "A"
            and then not Item.Views (1).Shipped
            and then Item.Views (1).Limit = 7
            and then To_String (Item.Views (2).Id) = "B"
            and then Item.Views (2).Shipped,
            "the vault's A first, then the shipped B; the shipped A is gone");
         Assert
           (Item.Reports (1).Sections (1).Inline.Limit = 7,
            "the shipped report runs the vault's A");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Vault_View_Replaces_A_Shipped_One;

   procedure Files_Must_Be_Named_And_Placed_After_What_They_Hold
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      V     : Fake_Variables.Fake_Variables;
      Views : constant String := Path (Dir, "vault/.synapse/views/");
      Reps  : constant String := Path (Dir, "vault/.synapse/reports/");
   begin
      Put (Views & "B.synapse", View_Text ("A", 1));
      Put (Views & "C.synapse", Report_Text ("C", "A"));
      Put (Views & "D.synapse", View_Text ("D", 1));
      Put (Reps & "D.synapse", Report_Text ("D", "D"));
      Put (Views & "E.synapse", View_Text ("E", 1));
      declare
         Item : constant Loaded := Load (V, Path (Dir, "vault"));
      begin
         Assert
           (Images (Item)
            = Views & "B.synapse:1:1: the file name must be the name it"
              & " declares: 'B' declares 'A'" & LF
              & Views & "C.synapse:1:1: 'C' is a report, so it belongs in"
              & " reports/, not in views/" & LF
              & Views & "D.synapse:1:1: 'D' is defined in both "
              & Views & "D.synapse and " & Reps & "D.synapse, so neither can"
              & " be used" & LF
              & Reps & "D.synapse:1:1: 'D' is defined in both "
              & Reps & "D.synapse and " & Views & "D.synapse, so neither can"
              & " be used" & LF,
            "each problem with its file: " & Images (Item));
         Assert
           (Natural (Item.Views.Length) = 1
            and then To_String (Item.Views (1).Id) = "E"
            and then Item.Reports.Is_Empty,
            "only the good file is used");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Files_Must_Be_Named_And_Placed_After_What_They_Hold;

   procedure A_Report_Naming_A_Missing_View_Is_A_Problem
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir  : constant Scratch := Make;
      V    : Fake_Variables.Fake_Variables;
      File : constant String :=
        Path (Dir, "vault/.synapse/reports/R.synapse");
   begin
      Put (File, Report_Text ("R", "Nope"));
      declare
         Item : constant Loaded := Load (V, Path (Dir, "vault"));
      begin
         Assert
           (Images (Item) = File & ":2:18: unknown view 'Nope'" & LF,
            "at the name: " & Images (Item));
         Assert (Item.Reports.Is_Empty, "the report is not used");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Report_Naming_A_Missing_View_Is_A_Problem;

   procedure A_Parse_Error_Has_Its_File_Line_And_Column
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir     : constant Scratch := Make;
      V       : Fake_Variables.Fake_Variables;
      Broken  : constant String :=
        Path (Dir, "vault/.synapse/views/A.synapse");
   begin
      V.Set ("SYNAPSE_CONTENT_ROOT", Path (Dir, "content"));
      Put
        (Broken,
         "View A [Where => {}, Fields => [""x""]," & LF
         & "   Colour => ""red""];" & LF);
      Put (Path (Dir, "content/views/A.synapse"), View_Text ("A", 5));
      Put (Path (Dir, "vault/.synapse/views/B.synapse"), View_Text ("B", 1));
      declare
         Item : constant Loaded := Load (V, Path (Dir, "vault"));
      begin
         Assert
           (Images (Item)
            = Broken & ":2:4: 'Colour' is not an attribute of a view" & LF,
            "file, line and column: " & Images (Item));
         Assert
           (Natural (Item.Views.Length) = 1
            and then To_String (Item.Views (1).Id) = "B",
            "the other file still loads, and the broken override hides the"
            & " shipped A");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end A_Parse_Error_Has_Its_File_Line_And_Column;

   procedure No_Synapse_Folder_At_All (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      V   : Fake_Variables.Fake_Variables;
   begin
      Ada.Directories.Create_Path (Path (Dir, "vault"));
      declare
         Item : constant Loaded := Load (V, Path (Dir, "vault"));
      begin
         Assert
           (Item.Problems.Is_Empty and then Item.Views.Is_Empty
            and then Item.Reports.Is_Empty,
            "nothing, and no problem, without a content root");
      end;
      V.Set ("SYNAPSE_CONTENT_ROOT", Path (Dir, "content"));
      declare
         Item : constant Loaded := Load (V, Path (Dir, "vault"));
      begin
         Assert
           (Item.Problems.Is_Empty and then Item.Views.Is_Empty
            and then Item.Reports.Is_Empty,
            "nothing, and no problem, with a content root that is not there");
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end No_Synapse_Folder_At_All;

   --  The shipped content of this checkout, as the schema tests find theirs:
   --  the tests run from tests/unit.
   Shipped_Root : constant String := "../../packages/synapse";

   procedure Every_Shipped_File_Loads (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      V   : Fake_Variables.Fake_Variables;
   begin
      V.Set ("SYNAPSE_CONTENT_ROOT", Shipped_Root);
      Ada.Directories.Create_Path (Path (Dir, "vault"));
      declare
         Item : constant Loaded := Load (V, Path (Dir, "vault"));
         Ids  : Unbounded_String;
      begin
         Assert (Item.Problems.Is_Empty, "no problems: " & Images (Item));
         for View of Item.Views loop
            Assert (View.Shipped, To_String (View.Id) & " is shipped");
            Append (Ids, View.Id & " ");
         end loop;
         for Report of Item.Reports loop
            Assert (Report.Shipped, To_String (Report.Id) & " is shipped");
            Append (Ids, Report.Id & " ");
         end loop;
         Assert
           (To_String (Ids)
            = "Designs_Discussing Empty_Summary Links_Not_Listed"
              & " Ready_With_Hedges Ready_With_Open_Questions"
              & " Ready_Without_Task Recently_Updated Tasks_In_Review"
              & " Tasks_Open Transcript_Wording Wrapped_Paragraphs"
              & " Status Vault_Health ",
            "every shipped view and report, got " & To_String (Ids));
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Every_Shipped_File_Loads;

   function Design (Title, Status, Extra : String) return String is
     ("---" & LF & "title: """ & Title & """" & LF & "tags: []" & LF
      & "---" & LF & "# " & Title & LF & LF & "## Status" & LF & Status
      & LF & Extra);

   function Task_Note (Title, Status : String) return String is
     ("---" & LF & "title: """ & Title & """" & LF & "status: " & Status
      & LF & "tags: []" & LF & "---" & LF & "# " & Title & LF);

   procedure The_Status_Report (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Dir   : constant Scratch := Make;
      V     : Fake_Variables.Fake_Variables;
      Store : Synapse.Adapters.Fake_Store.Fake_Store;
      Questions : constant String :=
        LF & "## Open Questions" & LF & "- Which way?" & LF;
   begin
      Store.Nodes.Include
        ("designs/p/Talk.md", Design ("Talk", "Discussing", ""));
      Store.Nodes.Include
        ("designs/p/Ready.md", Design ("Ready", "Ready", ""));
      Store.Nodes.Include
        ("designs/p/Compiled.md",
         Design ("Compiled", "Ready", "> Compiled task: [[Built]]" & LF));
      Store.Nodes.Include
        ("designs/p/Asking.md",
         Design ("Asking", "Ready",
                 "> Compiled task: [[Asked]]" & LF & Questions));
      Store.Nodes.Include
        ("notes/Elsewhere.md", Design ("Elsewhere", "Discussing", ""));
      Store.Nodes.Include ("tasks/p/Todo.md", Task_Note ("Todo", "TODO"));
      Store.Nodes.Include
        ("tasks/p/Going.md", Task_Note ("Going", "IN-PROGRESS"));
      Store.Nodes.Include
        ("tasks/p/Review.md", Task_Note ("Review", "REVIEW"));
      Store.Nodes.Include ("tasks/p/Done.md", Task_Note ("Done", "DONE"));
      V.Set ("SYNAPSE_CONTENT_ROOT", Shipped_Root);
      Ada.Directories.Create_Path (Path (Dir, "vault"));
      declare
         Item   : constant Loaded := Load (V, Path (Dir, "vault"));
         Status : Vault_Views.Report;
         Found  : Boolean := False;
      begin
         Assert (Item.Problems.Is_Empty, "no problems: " & Images (Item));
         for Report of Item.Reports loop
            if To_String (Report.Id) = "Status" then
               Status := Report;
               Found := True;
            end if;
         end loop;
         Assert (Found, "Status is shipped");
         declare
            Results : constant Vault_Views.Section_Result_Vectors.Vector :=
              Vault_Views.Run (Store, Status);
            Got     : Unbounded_String;
         begin
            for Section of Results loop
               Append (Got, Section.Id & " (" & Section.Title & "):");
               for Row of Section.Rows loop
                  Append (Got, " " & Row.Path);
               end loop;
               Append (Got, LF);
            end loop;
            Assert
              (To_String (Got)
               = "Discussing (Discussing): designs/p/Talk.md" & LF
                 & "Not_Compiled (Ready, not yet compiled):"
                 & " designs/p/Ready.md" & LF
                 & "Open_Questions (Open questions): designs/p/Asking.md"
                 & LF
                 & "In_Progress (In progress): tasks/p/Going.md"
                 & " tasks/p/Todo.md" & LF
                 & "Awaiting_Review (Awaiting review): tasks/p/Review.md"
                 & LF,
               "the five sections, got" & LF & To_String (Got));
         end;
      end;
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end The_Status_Report;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Adapters.View_Loader");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Shipped_Only'Access, "Shipped only");
      Register_Routine
        (T, A_Vault_View_Replaces_A_Shipped_One'Access,
         "A vault view replaces a shipped one");
      Register_Routine
        (T, Files_Must_Be_Named_And_Placed_After_What_They_Hold'Access,
         "Files must be named and placed after what they hold");
      Register_Routine
        (T, A_Report_Naming_A_Missing_View_Is_A_Problem'Access,
         "A report naming a missing view is a problem");
      Register_Routine
        (T, A_Parse_Error_Has_Its_File_Line_And_Column'Access,
         "A parse error has its file, line and column");
      Register_Routine
        (T, No_Synapse_Folder_At_All'Access, "No .synapse folder at all");
      Register_Routine
        (T, Every_Shipped_File_Loads'Access, "Every shipped file loads");
      Register_Routine
        (T, The_Status_Report'Access, "The shipped report Status");
   end Register_Tests;

end Synapse.Adapters.View_Loader.Tests;
