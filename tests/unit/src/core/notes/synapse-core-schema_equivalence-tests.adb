with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Core.Note_Check;
with Synapse.Core.Note_Model;
with Synapse.Core.Note_Operators;
with Synapse.Core.Note_Schema;
with Synapse.Core.Schema_Language;
with Synapse.Test_Schema_YAML;

package body Synapse.Core.Schema_Equivalence.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;
   use type Ada.Containers.Count_Type;
   use type Synapse.Core.Note_Model.Mode;

   package JSON renames Synapse.Core.JSON;
   package Note_Check renames Synapse.Core.Note_Check;
   package Note_Model renames Synapse.Core.Note_Model;
   package Note_Schema renames Synapse.Core.Note_Schema;
   package Schema_Language renames Synapse.Core.Schema_Language;
   package Schema_YAML renames Synapse.Test_Schema_YAML;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  An em dash, spelled out in bytes.
   Dash : constant String :=
     Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#94#);

   --  The last YAML form of each schema, kept for this test, and the shipped
   --  `.synapse` form; both relative to tests/unit, where the tests run.
   YAML_Dir    : constant String := "fixtures/schema-yaml";
   Synapse_Dir : constant String := "../../packages/synapse/schema";

   Stamp : constant String := """2026-10-06T10:00:00+02:00""";

   ---------------------------------------------------------------------------
   --  The two forms of a schema
   ---------------------------------------------------------------------------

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

   function Checked (Value : JSON.Value; Id, Form : String) return JSON.Value
   is
      Got : constant Note_Schema.Check_Result :=
        Note_Schema.Validate_Schema
          (Value, Id, Synapse.Core.Note_Operators.Operators);
   begin
      Assert
        (Note_Schema.Check_Results.Is_Success (Got),
         Id & " in its " & Form & " form is a valid schema: "
         & (if Note_Schema.Check_Results.Is_Success (Got) then ""
            else To_String (Note_Schema.Check_Results.Error (Got))));
      return Value;
   end Checked;

   function YAML_Form (Id : String) return JSON.Value is
      Path   : constant String := YAML_Dir & "/" & Id & ".yaml";
      Result : constant Schema_YAML.Parse_Result :=
        Schema_YAML.Parse (Read_File (Path));
   begin
      Assert (Schema_YAML.Parse_Results.Is_Success (Result), Path & " parses");
      return Checked (Schema_YAML.Parse_Results.Value (Result), Id, "YAML");
   end YAML_Form;

   function Synapse_Form (Id : String) return JSON.Value is
      Path   : constant String := Synapse_Dir & "/" & Id & ".synapse";
      Result : constant Schema_Language.Read_Results.Result :=
        Schema_Language.Read (Read_File (Path), Path);
   begin
      Assert
        (Schema_Language.Read_Results.Is_Success (Result),
         Path & " reads: "
         & (if Schema_Language.Read_Results.Is_Success (Result) then ""
            else Schema_Language.Source_Errors.Image
                   (Schema_Language.Read_Results.Error (Result))));
      return
        Checked
          (Schema_Language.To_JSON
             (Schema_Language.Read_Results.Value (Result)),
           Id, ".synapse");
   end Synapse_Form;

   ---------------------------------------------------------------------------
   --  Sample notes
   ---------------------------------------------------------------------------

   --  What a sample is for: it passes, the YAML form refuses it on create,
   --  or the YAML form has a lint finding for it. Either way the two forms
   --  must agree; the expectation only shows that the sample tests something.
   type Expectation is (Valid, Refused, Linted);

   type Sample is record
      Name      : Unbounded_String;
      Note      : Unbounded_String;
      Path      : Unbounded_String;
      Duplicate : Boolean;  --  another note holds the id, on create
      Expect    : Expectation;
   end record;

   package Sample_Vectors is new Ada.Containers.Vectors (Positive, Sample);

   --  Source with its first Old replaced by New; Old must be there.
   function Replace (Source, Old, New_Text, Name : String) return String is
      At_Index : constant Natural := Ada.Strings.Fixed.Index (Source, Old);
   begin
      Assert (At_Index > 0, Name & ": the base note holds '" & Old & "'");
      return
        Source (Source'First .. At_Index - 1) & New_Text
        & Source (At_Index + Old'Length .. Source'Last);
   end Replace;

   --  The samples every schema shares, built from a valid Base at Path.
   --  Fields lists the frontmatter lines, each a field the schema requires.
   type Line_List is array (Positive range <>) of Unbounded_String;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   procedure Add
     (List      : in out Sample_Vectors.Vector;
      Name      : String;
      Note      : String;
      Path      : String;
      Expect    : Expectation := Refused;
      Duplicate : Boolean := False) is
   begin
      List.Append
        (Sample'
           (Name      => +Name,
            Note      => +Note,
            Path      => +Path,
            Duplicate => Duplicate,
            Expect    => Expect));
   end Add;

   procedure Add_Shared
     (List   : in out Sample_Vectors.Vector;
      Base   : String;
      Path   : String;
      Id_Key : String;
      Fields : Line_List)
   is
      procedure Change
        (Name, Old, New_Text : String; Expect : Expectation := Refused) is
      begin
         Add (List, Name, Replace (Base, Old, New_Text, Name), Path, Expect);
      end Change;
   begin
      Add (List, "a valid note", Base, Path, Valid);
      for Line of Fields loop
         Change
           ("missing " & To_String (Line), To_String (Line) & LF, "");
      end loop;
      Change ("the schema const wrong", "schema: vault-", "schema: other-");
      Change ("an empty title", "title: Example", "title: """"");
      Change
        ("a malformed id", Id_Key & ": ""sb-001""", Id_Key & ": ""SB-1""");
      Change ("a bad timestamp", "created: " & Stamp, "created: yesterday");
      Change
        ("updated before created", "updated: " & Stamp,
         "updated: ""2026-10-05T10:00:00+02:00""");
      Change
        ("created not equal to updated", "updated: " & Stamp,
         "updated: ""2026-10-07T10:00:00+02:00""");
      Change ("a tag not in the vocabulary", "[synapse, ada]",
              "[synapse, nope]");
      Add (List, "the filename not equal to the title", Base,
           Ada.Directories.Containing_Directory (Path) & "/Other.md");
      Add (List, "the id already taken", Base, Path, Duplicate => True);
      Change ("the H1 not equal to the title", "# Example" & LF,
              "# Other" & LF);
   end Add_Shared;

   function Front (Lines : String) return String
   is ("---" & LF & Lines & "---" & LF);

   function Design_Samples return Sample_Vectors.Vector is
      Path : constant String := "designs/s/Example.md";
      Base : constant String :=
        Front
          ("schema: vault-design-note/v1" & LF & "title: Example" & LF
           & "project: ""sb""" & LF & "note_id: ""sb-001""" & LF
           & "created: " & Stamp & LF & "updated: " & Stamp & LF
           & "tags: [synapse, ada]" & LF)
        & "# Example" & LF & LF & "> Compiled task: [[A task]]" & LF & LF
        & "## Status" & LF & LF & "Ready" & LF & LF
        & "## Problem" & LF & LF & "The problem." & LF & LF
        & "## Approach" & LF & LF & "The approach." & LF & LF
        & "### Alternatives considered" & LF & LF & "Another way." & LF & LF
        & "## Constraints" & LF & LF & "The constraints." & LF;
      List : Sample_Vectors.Vector;

      procedure Change
        (Name, Old, New_Text : String; Expect : Expectation := Refused) is
      begin
         Add (List, Name, Replace (Base, Old, New_Text, Name), Path, Expect);
      end Change;
   begin
      Add_Shared
        (List, Base, Path, "note_id",
         [+"schema: vault-design-note/v1", +"title: Example",
          +"project: ""sb""", +"note_id: ""sb-001""", +("created: " & Stamp),
          +("updated: " & Stamp), +"tags: [synapse, ada]"]);
      Change ("a project not in the vocabulary", "project: ""sb""",
              "project: ""zz""");
      Change ("a malformed preamble line", "> Compiled task: [[A task]]",
              "> Compiled task: A task");
      Change ("missing Status", "## Status" & LF & LF & "Ready" & LF & LF, "");
      Change ("missing Problem",
              "## Problem" & LF & LF & "The problem." & LF & LF, "");
      Change ("missing Approach",
              "## Approach" & LF & LF & "The approach." & LF & LF
              & "### Alternatives considered" & LF & LF & "Another way."
              & LF & LF, "");
      Change ("missing Constraints",
              "## Constraints" & LF & LF & "The constraints." & LF, "");
      Change ("an empty Problem", "The problem." & LF & LF, "");
      Change ("a Status outside its enum", "Ready" & LF, "Maybe" & LF);
      --  Both forms accept it: the child is optional, and a section the
      --  schema does not name is allowed.
      Change ("Alternatives considered at level 2",
              "### Alternatives considered", "## Alternatives considered",
              Valid);
      Change ("a hard-wrapped paragraph", "The approach." & LF,
              "This approach is a sentence that got" & LF
              & "hard-wrapped across two lines." & LF, Linted);
      Add (List, "a title starting with the id",
           Replace
             (Replace (Base, "title: Example", "title: sb-001 Example", "id"),
              "# Example", "# sb-001 Example", "id"),
           "designs/s/sb-001 Example.md", Linted);
      return List;
   end Design_Samples;

   function Task_Samples return Sample_Vectors.Vector is
      Path : constant String := "tasks/s/Example.md";
      Base : constant String :=
        Front
          ("schema: vault-task-note/v1" & LF & "title: Example" & LF
           & "project: ""sb""" & LF & "task_id: ""sb-001""" & LF
           & "created: " & Stamp & LF & "updated: " & Stamp & LF
           & "tags: [synapse, ada]" & LF & "status: TODO" & LF)
        & "# Example" & LF & LF & "> Design note: [[A design]]" & LF & LF
        & "Lead prose." & LF & LF & "## Checklist" & LF & LF
        & "- [ ] first" & LF & LF & "## Notes" & LF & LF
        & "### 2026-10-06 " & Dash & " Summary" & LF & LF & "- done" & LF;
      List : Sample_Vectors.Vector;

      procedure Change
        (Name, Old, New_Text : String; Expect : Expectation := Refused) is
      begin
         Add (List, Name, Replace (Base, Old, New_Text, Name), Path, Expect);
      end Change;
   begin
      Add_Shared
        (List, Base, Path, "task_id",
         [+"schema: vault-task-note/v1", +"title: Example",
          +"project: ""sb""", +"task_id: ""sb-001""", +("created: " & Stamp),
          +("updated: " & Stamp), +"tags: [synapse, ada]",
          +"status: TODO"]);
      Change ("a project not in the vocabulary", "project: ""sb""",
              "project: ""zz""");
      Change ("a malformed preamble line", "> Design note: [[A design]]",
              "> Design note: A design");
      Change ("missing Checklist",
              "## Checklist" & LF & LF & "- [ ] first" & LF & LF, "");
      Change ("a status outside its enum", "status: TODO", "status: WIP");
      Change ("a status other than TODO on create", "status: TODO",
              "status: DONE");
      Change ("no checklist item", "- [ ] first" & LF, "Nothing yet." & LF);
      Change ("a nested checklist item", "- [ ] first" & LF,
              "- [ ] first" & LF & "  - [ ] nested" & LF);
      Change ("a malformed dated entry", "### 2026-10-06 " & Dash & " Summary",
              "### Summary");
      Change ("a hard-wrapped paragraph", "Lead prose." & LF,
              "This lead is a sentence that got" & LF
              & "hard-wrapped across two lines." & LF, Linted);
      Add (List, "a title starting with the id",
           Replace
             (Replace (Base, "title: Example", "title: sb-001 Example", "id"),
              "# Example", "# sb-001 Example", "id"),
           "tasks/s/sb-001 Example.md", Linted);
      return List;
   end Task_Samples;

   function Note_Samples return Sample_Vectors.Vector is
      Path : constant String := "r/Example.md";
      Base : constant String :=
        Front
          ("schema: vault-note/v1" & LF & "title: Example" & LF
           & "note_id: ""sb-001""" & LF & "created: " & Stamp & LF
           & "updated: " & Stamp & LF & "tags: [synapse, ada]" & LF)
        & "# Example" & LF & LF & "## Summary" & LF & LF & "Useful." & LF;
      List : Sample_Vectors.Vector;
   begin
      Add_Shared
        (List, Base, Path, "note_id",
         [+"schema: vault-note/v1", +"title: Example",
          +"note_id: ""sb-001""", +("created: " & Stamp),
          +("updated: " & Stamp), +"tags: [synapse, ada]"]);
      Add (List, "missing Summary",
           Replace (Base, "## Summary" & LF & LF & "Useful." & LF, "",
                    "summary"), Path);
      Add (List, "a hard-wrapped paragraph",
           Replace (Base, "Useful." & LF,
                    "This summary is a sentence that got" & LF
                    & "hard-wrapped across two lines." & LF, "wrap"),
           Path, Linted);
      return List;
   end Note_Samples;

   ---------------------------------------------------------------------------
   --  Comparing the two forms
   ---------------------------------------------------------------------------

   function Context_For
     (Mode : Note_Model.Mode; Duplicate : Boolean) return Note_Model.Context
   is
      Ctx : Note_Model.Context := (Mode => Mode, others => <>);
   begin
      Ctx.Has_Duplicate := Duplicate;
      if Duplicate then
         Ctx.Duplicate_Identity := +"sb-001";
      end if;
      Ctx.Vocabularies.Append
        (Note_Model.Vocabulary_Source'
           (Stem    => +"synapse-projects",
            Content => +("synapse=sb" & LF)));
      Ctx.Vocabularies.Append
        (Note_Model.Vocabulary_Source'
           (Stem    => +"synapse-tag-vocabulary",
            Content => +("synapse" & LF & "ada" & LF)));
      return Ctx;
   end Context_For;

   function Image (R : Note_Schema.Check_Result) return String
   is (if Note_Schema.Check_Results.Is_Success (R) then "valid"
       else "'" & To_String (Note_Schema.Check_Results.Error (R)) & "'");

   function Image (F : Note_Check.Finding_Vectors.Vector) return String is
      Text : Unbounded_String;
   begin
      for Item of F loop
         Append
           (Text,
            "[" & Note_Schema.Severity'Image (Item.Level) & "] "
            & To_String (Item.Message) & "; ");
      end loop;
      return To_String (Text);
   end Image;

   procedure Compare (Id : String) is
      YAML_Schema    : constant JSON.Value := YAML_Form (Id);
      Synapse_Schema : constant JSON.Value := Synapse_Form (Id);
      Samples        : constant Sample_Vectors.Vector :=
        (if Id = "vault-design-note/v1" then Design_Samples
         elsif Id = "vault-task-note/v1" then Task_Samples
         else Note_Samples);
   begin
      for S of Samples loop
         declare
            Note  : constant String := To_String (S.Note);
            Path  : constant String := To_String (S.Path);
            Label : constant String := Id & ", " & To_String (S.Name);
         begin
            for Mode in Note_Model.Create .. Note_Model.Update loop
               declare
                  Ctx  : constant Note_Model.Context :=
                    Context_For (Mode, S.Duplicate);
                  From_YAML : constant Note_Schema.Check_Result :=
                    Note_Check.Validate_Note (YAML_Schema, Note, Path, Ctx);
                  From_Synapse : constant Note_Schema.Check_Result :=
                    Note_Check.Validate_Note
                      (Synapse_Schema, Note, Path, Ctx);
               begin
                  Assert
                    (Image (From_YAML) = Image (From_Synapse),
                     Label & " (" & Note_Model.Mode'Image (Mode)
                     & "): YAML gives " & Image (From_YAML)
                     & ", .synapse gives " & Image (From_Synapse));
                  if Mode = Note_Model.Create then
                     case S.Expect is
                        when Refused =>
                           Assert
                             (not Note_Schema.Check_Results.Is_Success
                                    (From_YAML),
                              Label & ": refused on create");
                        when Valid | Linted =>
                           Assert
                             (Note_Schema.Check_Results.Is_Success
                                (From_YAML),
                              Label & ": valid on create, but "
                              & Image (From_YAML));
                     end case;
                  end if;
               end;
            end loop;

            declare
               From_YAML : constant Note_Check.Finding_Vectors.Vector :=
                 Note_Check.Lint_Note (YAML_Schema, Note, Path);
               From_Synapse : constant Note_Check.Finding_Vectors.Vector :=
                 Note_Check.Lint_Note (Synapse_Schema, Note, Path);
            begin
               Assert
                 (Image (From_YAML) = Image (From_Synapse),
                  Label & ": YAML lints " & Image (From_YAML)
                  & " but .synapse lints " & Image (From_Synapse));
               if S.Expect = Linted then
                  Assert (From_YAML.Length > 0, Label & ": a lint finding");
               elsif S.Expect = Valid then
                  Assert (From_YAML.Is_Empty,
                          Label & ": no lint finding, but "
                          & Image (From_YAML));
               end if;
            end;
         end;
      end loop;
   end Compare;

   procedure Design_Notes_Check_The_Same (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Compare ("vault-design-note/v1");
   end Design_Notes_Check_The_Same;

   procedure Task_Notes_Check_The_Same (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Compare ("vault-task-note/v1");
   end Task_Notes_Check_The_Same;

   procedure Plain_Notes_Check_The_Same (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Compare ("vault-note/v1");
   end Plain_Notes_Check_The_Same;

   ---------------------------------------------------------------------------
   --  Registration
   ---------------------------------------------------------------------------

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Schema_Equivalence");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Design_Notes_Check_The_Same'Access,
         "a design note gets the same verdict and lints from both forms");
      Register_Routine
        (T, Task_Notes_Check_The_Same'Access,
         "a task note gets the same verdict and lints from both forms");
      Register_Routine
        (T, Plain_Notes_Check_The_Same'Access,
         "a plain note gets the same verdict and lints from both forms");
   end Register_Tests;

end Synapse.Core.Schema_Equivalence.Tests;
