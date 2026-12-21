with Ada.Characters.Latin_1;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Core.Schema_Language;

package body Synapse.Core.Schema_Summary.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Ada.Characters.Latin_1.LF;

   Schema_Dir : constant String := "../../packages/synapse/schema";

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

   --  The schema document of the .synapse text Source.
   function Document (Source, File : String) return JSON.Value is
      Result : constant Schema_Language.Read_Results.Result :=
        Schema_Language.Read (Source, File);
   begin
      Assert
        (Schema_Language.Read_Results.Is_Success (Result),
         File & " reads: "
         & (if Schema_Language.Read_Results.Is_Success (Result) then ""
            else Schema_Language.Source_Errors.Image
                   (Schema_Language.Read_Results.Error (Result))));
      return
        Schema_Language.To_JSON (Schema_Language.Read_Results.Value (Result));
   end Document;

   function Shipped (Name : String) return JSON.Value is
      Path : constant String := Schema_Dir & "/" & Name & "/v1.synapse";
   begin
      return Document (Read_File (Path), Path);
   end Shipped;

   procedure Assert_JSON (Got : JSON.Value; Want, What : String) is
      Parsed : constant JSON.Parse_Result := JSON.Parse (Want);
   begin
      Assert (Parsed.Ok, What & ": the expected text is JSON");
      Assert
        (JSON.To_String (Got) = JSON.To_String (Parsed.Item),
         What & ": want " & JSON.To_String (Parsed.Item) & ", got "
         & JSON.To_String (Got));
   end Assert_JSON;

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   procedure The_Design_Schema_Is_Summed_Up (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Doc     : constant JSON.Value := Shipped ("vault-design-note");
      Summary : constant JSON.Value := Summary_JSON (Doc);
      Fields  : constant JSON.Value := JSON.Member_Value (Summary, "fields");
   begin
      Assert_JSON
        (JSON.Member_Value (Summary, "id_field"), """note_id""", "id_field");
      Assert_JSON
        (JSON.Member_Value (Summary, "status"), "{""section"": ""Status""}",
         "status");
      Assert_JSON
        (JSON.Member_Value (Summary, "sections"),
         "[{""title"": ""Status"", ""title_pattern"": null, ""level"": 2,"
         & " ""required"": true, ""repeatable"": false, ""parent"": null},"
         & " {""title"": ""Problem"", ""title_pattern"": null, ""level"": 2,"
         & " ""required"": true, ""repeatable"": false, ""parent"": null},"
         & " {""title"": ""Approach"", ""title_pattern"": null, ""level"": 2,"
         & " ""required"": true, ""repeatable"": false, ""parent"": null},"
         & " {""title"": ""Alternatives considered"", ""title_pattern"": null,"
         & " ""level"": 3, ""required"": false, ""repeatable"": false,"
         & " ""parent"": ""Approach""},"
         & " {""title"": ""Constraints"", ""title_pattern"": null,"
         & " ""level"": 2, ""required"": true, ""repeatable"": false,"
         & " ""parent"": null},"
         & " {""title"": ""Open Questions"", ""title_pattern"": null,"
         & " ""level"": 2, ""required"": false, ""repeatable"": false,"
         & " ""parent"": null},"
         & " {""title"": ""References"", ""title_pattern"": null,"
         & " ""level"": 2, ""required"": false, ""repeatable"": false,"
         & " ""parent"": null}]",
         "the sections in schema order, a child after its parent");
      Assert_JSON
        (JSON.Element (Fields, 4),
         "{""name"": ""note_id"", ""type"": ""id"", ""required"": true,"
         & " ""rules"": [""never changes"", ""unique in the vault"","
         & " ""must match ^[a-z][a-z0-9-]*-[0-9]{3,}$""],"
         & " ""description"": null}",
         "the id field in words");
      Assert_JSON
        (JSON.Element (Fields, 3),
         "{""name"": ""project"", ""type"": ""string"", ""required"": true,"
         & " ""rules"": [""at least 1 character"", ""in synapse-projects""],"
         & " ""description"": null}",
         "a field in a vocabulary");
      Assert_JSON
        (JSON.Element (Fields, 7),
         "{""name"": ""tags"", ""type"": ""list of string"","
         & " ""required"": true,"
         & " ""rules"": [""in synapse-tag-vocabulary""],"
         & " ""description"": null}",
         "a list field");
      Assert_JSON
        (JSON.Element (JSON.Member_Value (Summary, "checks"), 1),
         "{""name"": ""from field project"","
         & " ""message"": ""frontmatter.project: not in"
         & " synapse-projects.conf""}",
         "a derived check by the name of its field");
      Assert_JSON
        (JSON.Element (JSON.Member_Value (Summary, "lints"), 2),
         "{""name"": ""Title_Without_Id"", ""message"": null,"
         & " ""severity"": ""warn""}",
         "a lint without a message");
   end The_Design_Schema_Is_Summed_Up;

   procedure The_Task_Schema_Has_A_Status_Field (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Doc     : constant JSON.Value := Shipped ("vault-task-note");
      Summary : constant JSON.Value := Summary_JSON (Doc);
      Text    : constant String := Summary_Text (Doc);
   begin
      Assert_JSON
        (JSON.Member_Value (Summary, "status"), "{""field"": ""status""}",
         "status");
      Assert_JSON
        (JSON.Member_Value (Summary, "id_field"), """task_id""", "id_field");
      Assert
        (Has (Text, "  status: status, required; one of TODO, IN-PROGRESS,"
                    & " REVIEW, DONE, CANCELED" & LF),
         "the status field in the text: " & Text);
      Assert
        (Has (Text, "  ### a title matching ^[0-9]{4}-[0-9]{2}-[0-9]{2} "),
         "a section with a title pattern in the text: " & Text);
      Assert
        (Has (Text, "  No_Hard_Wrap (warn): a paragraph is wrapped by hand"
                    & LF),
         "a lint by name in the text: " & Text);
      Assert
        (Has (Text, "  Filename_Is_Title: filename.stem: must equal"
                    & " frontmatter.title" & LF),
         "a check by name in the text: " & Text);
      Assert
        (Has (Text, "Id: the field task_id" & LF
                    & "Status: the field status" & LF),
         "where the id and the status are: " & Text);
   end The_Task_Schema_Has_A_Status_Field;

   procedure The_Skeleton_Starts_A_Task_Note (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Got  : constant String := Skeleton (Shipped ("vault-task-note"));
      Want : constant String :=
        "---" & LF
        & "schema: vault-task-note/v1" & LF
        & "title:" & LF
        & "project:" & LF
        & "task_id:" & LF
        & "created:" & LF
        & "updated:" & LF
        & "tags:" & LF
        & "status: TODO" & LF
        & "---" & LF & LF
        & "# " & LF & LF
        & "## Checklist" & LF;
   begin
      Assert (Got = Want, "the task skeleton: [" & Got & "]");
   end The_Skeleton_Starts_A_Task_Note;

   procedure The_Skeleton_Has_Required_Parts (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Doc : constant JSON.Value :=
        Document
          ("Schema Meeting_Note [Version => 1] {" & LF
           & "   Field schema [Type => String, Required => True,"
           & " Const => ""meeting-note/v1""];" & LF
           & "   Field kind [Type => String, Required => True,"
           & " Const => ""a: b""];" & LF
           & "   Field size [Type => String, Required => True,"
           & " Enum => [""1"", ""large""]];" & LF
           & "   Field room [Type => String];" & LF
           & "   Heading Title;" & LF
           & "   Preamble Agenda [Marker => ""> Agenda:""];" & LF
           & "   Preamble Minutes [Marker => ""> Minutes:"","
           & " Required => False];" & LF
           & "   Section Notes;" & LF
           & "   Section Decisions [Under => Notes];" & LF
           & "   Section Later [Required => False];" & LF
           & "   Section Owner [Under => Later];" & LF
           & "}" & LF,
           "meeting-note/v1.synapse");
      Want : constant String :=
        "---" & LF
        & "schema: meeting-note/v1" & LF
        & "kind: ""a: b""" & LF
        & "size: ""1""" & LF
        & "---" & LF & LF
        & "# " & LF & LF
        & "> Agenda:" & LF & LF
        & "## Notes" & LF & LF
        & "### Decisions" & LF;
   begin
      Assert
        (Skeleton (Doc) = Want,
         "quotes where YAML needs them, required parts only: ["
         & Skeleton (Doc) & "]");
   end The_Skeleton_Has_Required_Parts;

   procedure Without_The_Types_Both_Are_Null (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Summary : constant JSON.Value :=
        Summary_JSON
          (Document
             ("Schema Plain [Version => 1] {" & LF
              & "   Field title [Type => String, Required => True];" & LF
              & "}" & LF,
              "plain/v1.synapse"));
   begin
      Assert_JSON
        (JSON.Member_Value (Summary, "id_field"), "null", "id_field");
      Assert_JSON (JSON.Member_Value (Summary, "status"), "null", "status");
      Assert
        (Has (Summary_Text
                (Document
                   ("Schema Plain [Version => 1] {" & LF
                    & "   Field title [Type => String];" & LF & "}" & LF,
                    "plain/v1.synapse")),
              "Id: none" & LF & "Status: none" & LF),
         "none in the text");
   end Without_The_Types_Both_Are_Null;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Schema_Summary");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, The_Design_Schema_Is_Summed_Up'Access,
         "The design schema is summed up, with its id and status section");
      Register_Routine
        (T, The_Task_Schema_Has_A_Status_Field'Access,
         "The task schema has a status field, and its text names the parts");
      Register_Routine
        (T, The_Skeleton_Starts_A_Task_Note'Access,
         "The skeleton starts a task note");
      Register_Routine
        (T, The_Skeleton_Has_Required_Parts'Access,
         "The skeleton has the required parts, quoted where YAML needs it");
      Register_Routine
        (T, Without_The_Types_Both_Are_Null'Access,
         "Without the types, id_field and status are null");
   end Register_Tests;

end Synapse.Core.Schema_Summary.Tests;
