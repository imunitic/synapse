with Ada.Strings.Fixed;

with AUnit.Assertions;

with Synapse.Pipeline.Definitions;
with Synapse.Pipeline.Fake_Files;
with Synapse.Pipeline.Search_Paths;

package body Synapse.Pipeline.Exports.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  A comment, odd spacing and a blank line, which parsing would lose.
   Lint_Text : constant String :=
     "--  Checks the style." & LF & LF
     & "Prompt   Lint [" & LF
     & "   Prompt => ""Lint \""it\"".""" & LF & "];" & LF;

   --  Main does not reach Stray and Stray_Text. Its step B overrides
   --  the agent of the system Base. Choosing picks one of Docs_Change,
   --  Small_Fix and Child.
   procedure Add_Definitions (F : in out Fake_Files.Fake_Files) is
   begin
      F.Add_File
        ("/defs/Main.synapse",
         "Pipeline Main { A [System => Base];"
         & " B [System => Base, Agent => Writer, Prompt => Lint,"
         & " Harness => Codex, Model => ""z-model""];"
         & " C [Harness => Claude, Prompt => ""x"", Pipeline => Child]; }");
      F.Add_File
        ("/defs/Base.synapse",
         "System Base [Harness => Claude, Model => Opus, "
         & "Agent => Reviewer, Prompt => ""Do it.""];");
      F.Add_File
        ("/defs/Reviewer.synapse", "Agent Reviewer [Prompt => Role];");
      F.Add_File
        ("/defs/Writer.synapse", "Agent Writer [Prompt => ""Write.""];");
      F.Add_File
        ("/defs/Role.synapse", "Prompt Role [Prompt => ""You review.""];");
      F.Add_File ("/defs/Lint.synapse", Lint_Text);
      F.Add_File
        ("/defs/Child.synapse",
         "Pipeline Child { A [Harness => Claude, Model => Opus, "
         & "Prompt => Child_Task]; }");
      F.Add_File
        ("/defs/Child_Task.synapse",
         "Prompt Child_Task [Prompt => ""A child's task.""];");
      F.Add_File
        ("/defs/Stray.synapse",
         "Pipeline Stray { A [Harness => Opencode, Prompt => Stray_Text]; }");
      F.Add_File
        ("/defs/Stray_Text.synapse",
         "Prompt Stray_Text [Prompt => ""Not needed.""];");
      F.Add_File
        ("/defs/Overrides.synapse",
         "Pipeline Overrides { A [System => Base, Agent => Writer]; }");
      F.Add_File
        ("/defs/Choosing.synapse",
         "Pipeline Choosing { A [Harness => Claude, Prompt => ""x"","
         & " Pipeline => {""cases"": ["
         & "{""when"": {""=="": [{""var"": ""data.kind""}, ""docs""]},"
         & " ""pipeline"": ""Docs_Change""},"
         & " {""when"": {""=="": [{""var"": ""data.kind""}, ""small""]},"
         & " ""pipeline"": ""Small_Fix""},"
         & " {""when"": {""=="": [{""var"": ""data.kind""}, ""text""]},"
         & " ""pipeline"": ""Docs_Change""}],"
         & " ""else"": ""Child""}]; }");
      F.Add_File
        ("/defs/Docs_Change.synapse",
         "Pipeline Docs_Change { A [Harness => Claude, Prompt => Role]; }");
      F.Add_File
        ("/defs/Small_Fix.synapse",
         "Pipeline Small_Fix { A [Harness => Claude, Prompt => Lint];"
         & " B [Harness => Claude, Prompt => Role]; }");
   end Add_Definitions;

   function Defs_Of (F : Fake_Files.Fake_Files) return Namespaces.Namespace is
      Roots : Search_Paths.Root_Vectors.Vector;
   begin
      Roots.Append
        (Search_Paths.Root'(Path => To_Unbounded_String ("/defs"),
                            Required => True));
      return Definitions.Load (F, Roots).Definitions;
   end Defs_Of;

   --  The export of the pipeline called Name, which must succeed.
   function Export_Of (Name : String) return Export is
      F : Fake_Files.Fake_Files;
   begin
      Add_Definitions (F);
      declare
         R : constant Export_Results.Result :=
           Collect (F, Defs_Of (F), Name, "synapse-pipeline 1.2.3");
      begin
         Assert
           (Export_Results.Is_Success (R),
            "is exported: "
            & (if Export_Results.Is_Success (R) then ""
               else To_String (Export_Results.Error (R))));
         return Export_Results.Value (R);
      end;
   end Export_Of;

   --  Each definition as `kind name;`, in the export's order.
   function Listing (Of_Export : Export) return String is
      Result : Unbounded_String;
   begin
      for D of Of_Export.Definitions loop
         Append
           (Result,
            Syntax.Kind_Word (D.Kind) & " " & To_String (D.Name) & ";");
      end loop;
      return To_String (Result);
   end Listing;

   --  How many definitions of the export are called Name.
   function Times (Of_Export : Export; Name : String) return Natural is
      Result : Natural := 0;
   begin
      for D of Of_Export.Definitions loop
         if To_String (D.Name) = Name then
            Result := Result + 1;
         end if;
      end loop;
      return Result;
   end Times;

   function Joined (Items : Synapse.Core.Text_Lists.Vector) return String is
      Result : Unbounded_String;
   begin
      for Item of Items loop
         Append (Result, To_String (Item) & ";");
      end loop;
      return To_String (Result);
   end Joined;

   procedure Everything_The_Pipeline_Reaches_Goes_In_Once
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Export := Export_Of ("Main");

      procedure Is_In_Once (Name : String) is
      begin
         Assert
           (Times (Made, Name) = 1, Name & " is in once: " & Listing (Made));
      end Is_In_Once;
   begin
      Is_In_Once ("Main");
      Is_In_Once ("Base");
      Is_In_Once ("Reviewer");
      Is_In_Once ("Role");
      Is_In_Once ("Lint");
      Is_In_Once ("Child");
      Is_In_Once ("Child_Task");
      Assert (To_String (Made.Pipeline) = "Main", "it names its pipeline");
      Assert
        (To_String (Made.Exported_By) = "synapse-pipeline 1.2.3",
         "and what exported it");
   end Everything_The_Pipeline_Reaches_Goes_In_Once;

   procedure A_Definition_It_Does_Not_Reach_Stays_Out
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Export := Export_Of ("Main");
   begin
      Assert
        (Times (Made, "Stray") = 0 and then Times (Made, "Stray_Text") = 0,
         "neither is in: " & Listing (Made));
   end A_Definition_It_Does_Not_Reach_Stays_Out;

   procedure A_Systems_Agent_That_The_Step_Overrides_Goes_In
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Export := Export_Of ("Overrides");
   begin
      Assert
        (Listing (Made) =
         "pipeline Overrides;system Base;agent Reviewer;agent Writer;"
         & "prompt Role;",
         "the overridden agent and its prompt are in: " & Listing (Made));
   end A_Systems_Agent_That_The_Step_Overrides_Goes_In;

   procedure Every_Pipeline_Of_A_Choice_Goes_In_Once
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Export := Export_Of ("Choosing");
      Read : constant Export_Results.Result := Parse (To_Text (Made));
   begin
      Assert
        (Listing (Made) =
         "pipeline Choosing;pipeline Child;pipeline Docs_Change;"
         & "pipeline Small_Fix;prompt Child_Task;prompt Lint;prompt Role;",
         "those of the cases and the else, with their prompts: "
         & Listing (Made));
      Assert
        (Export_Results.Is_Success (Read)
         and then Export_Results.Value (Read) = Made,
         "and the export is read back the same");
   end Every_Pipeline_Of_A_Choice_Goes_In_Once;

   procedure The_Pipeline_Is_First_Then_Kind_And_Name
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Export := Export_Of ("Main");
   begin
      Assert
        (Listing (Made) =
         "pipeline Main;pipeline Child;system Base;agent Reviewer;"
         & "agent Writer;prompt Child_Task;prompt Lint;prompt Role;",
         "in order: " & Listing (Made));
   end The_Pipeline_Is_First_Then_Kind_And_Name;

   procedure A_Text_Keeps_Its_Comments_And_Layout
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      for D of Export_Of ("Main").Definitions loop
         if To_String (D.Name) = "Lint" then
            Assert
              (To_String (D.Text) = Lint_Text,
               "the file's own text: " & To_String (D.Text));
            return;
         end if;
      end loop;
      Assert (False, "Lint is in the export");
   end A_Text_Keeps_Its_Comments_And_Layout;

   procedure Harnesses_And_Models_Are_Sorted_And_Listed_Once
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Export := Export_Of ("Main");
   begin
      Assert
        (Joined (Made.Harnesses) = "claude;codex;",
         "the harnesses: " & Joined (Made.Harnesses));
      Assert
        (Joined (Made.Models) = "Opus;z-model;",
         "the models: " & Joined (Made.Models));
   end Harnesses_And_Models_Are_Sorted_And_Listed_Once;

   procedure The_Same_Pipeline_Gives_The_Same_Text_Twice
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Text  : constant String := To_Text (Export_Of ("Main"));
      Start : constant String :=
        "{" & LF
        & "  ""format"": ""synapse-pipeline-export/v1""," & LF
        & "  ""pipeline"": ""Main""," & LF
        & "  ""exported_by"": ""synapse-pipeline 1.2.3""," & LF
        & "  ""harnesses"": [" & LF
        & "    ""claude""," & LF
        & "    ""codex""" & LF
        & "  ]," & LF
        & "  ""models"": [" & LF
        & "    ""Opus""," & LF
        & "    ""z-model""" & LF
        & "  ]," & LF
        & "  ""definitions"": [" & LF
        & "    {" & LF
        & "      ""kind"": ""pipeline""," & LF
        & "      ""name"": ""Main""," & LF
        & "      ""text"": ""Pipeline Main {";
   begin
      Assert (Text = To_Text (Export_Of ("Main")), "the same text");
      Assert
        (Ada.Strings.Fixed.Index (Text, Start) = Text'First,
         "members in the format's order: " & Text);
      Assert
        (Text (Text'Last - 1 .. Text'Last) = "}" & LF,
         "with one line feed at the end");
   end The_Same_Pipeline_Gives_The_Same_Text_Twice;

   --  Loads the definitions, replaces Lint's file by Content (no file when
   --  Readable is False), and says why the export fails.
   function Failure_With (Content : String; Readable : Boolean) return String
   is
      F : Fake_Files.Fake_Files;
   begin
      Add_Definitions (F);
      declare
         Defs : constant Namespaces.Namespace := Defs_Of (F);
      begin
         F.Files.Include ("/defs/Lint.synapse", Content);
         if not Readable then
            F.Unreadable.Include ("/defs/Lint.synapse");
         end if;
         declare
            R : constant Export_Results.Result :=
              Collect (F, Defs, "Main", "synapse-pipeline 1.2.3");
         begin
            return
              (if Export_Results.Is_Success (R) then "<exported>"
               else To_String (Export_Results.Error (R)));
         end;
      end;
   end Failure_With;

   procedure A_File_That_Cannot_Be_Exported_Is_Named
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Unreadable : constant String := Failure_With ("", Readable => False);
      Not_UTF8   : constant String :=
        Failure_With ("--  " & Character'Val (16#FF#), Readable => True);
   begin
      Assert
        (Unreadable = "cannot read /defs/Lint.synapse",
         "a file that is gone: " & Unreadable);
      Assert
        (Not_UTF8 = "/defs/Lint.synapse is not valid UTF-8",
         "a file that is not text: " & Not_UTF8);
   end A_File_That_Cannot_Be_Exported_Is_Named;

   --  Why Text is refused, or `<read>` when it is not.
   function Refusal (Text : String) return String is
      R : constant Export_Results.Result := Parse (Text);
   begin
      return
        (if Export_Results.Is_Success (R) then "<read>"
         else To_String (Export_Results.Error (R)));
   end Refusal;

   --  One element of `definitions`. Text is put in as JSON writes it.
   function Entry_Of (Kind, Name, Text : String) return String is
     ("{""kind"": """ & Kind & """, ""name"": """ & Name
      & """, ""text"": """ & Text & """}");

   --  An export of the pipeline Main with these definitions.
   function Export_With (Definitions : String) return String is
     ("{""format"": """ & Format & """, ""pipeline"": ""Main"", "
      & """definitions"": [" & Definitions & "]}");

   Main_Entry : constant String :=
     Entry_Of ("pipeline", "Main", "Pipeline Main { A [Prompt => Role]; }");

   Role_Text : constant String := "Prompt Role [Prompt => \""x\""];";

   procedure Assert_Refused (Text, Why : String) is
      Got : constant String := Refusal (Text);
   begin
      Assert (Got = Why, "refused with: " & Got & "; expected: " & Why);
   end Assert_Refused;

   procedure What_Is_Written_Is_Read_Back_The_Same
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Export := Export_Of ("Main");
      Read : constant Export_Results.Result := Parse (To_Text (Made));
   begin
      Assert
        (Export_Results.Is_Success (Read),
         "it is read: " & Refusal (To_Text (Made)));
      Assert (Export_Results.Value (Read) = Made, "and is the same export");
   end What_Is_Written_Is_Read_Back_The_Same;

   procedure An_Unknown_Format_Is_Refused_With_Its_Name
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert_Refused
        ("{""format"": ""synapse-pipeline-export/v2""}",
         "the export has the format ""synapse-pipeline-export/v2"", and only "
         & """synapse-pipeline-export/v1"" is known here");
      Assert_Refused
        ("{""format"": 1}",
         "this is not an export: it has no string 'format'");
   end An_Unknown_Format_Is_Refused_With_Its_Name;

   procedure Text_That_Is_Not_JSON_Is_Refused (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert_Refused
        ("Pipeline Main { }",
         "this is not an export: it is not JSON from byte 0 on");
      Assert_Refused
        ("[]", "this is not an export: it has no string 'format'");
   end Text_That_Is_Not_JSON_Is_Refused;

   procedure A_Missing_Or_Wrong_Member_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Start : constant String := "{""format"": """ & Format & """";
      Whole : constant String :=
        Start & ", ""pipeline"": ""Main"", ""definitions"": ["
        & Main_Entry & "]";
   begin
      Assert_Refused
        (Start & ", ""definitions"": []}",
         "the export has no string 'pipeline'");
      Assert_Refused
        (Start & ", ""pipeline"": ""Main"", ""definitions"": {}}",
         "the export has no list 'definitions'");
      Assert_Refused
        (Export_With ("{""kind"": ""agent"", ""name"": ""A""}"),
         "a definition must have the strings 'kind', 'name' and 'text'");
      Assert_Refused
        (Export_With (Entry_Of ("skill", "Role", Role_Text)),
         "the definition ""Role"" is of the unknown kind ""skill""");
      Assert_Refused
        (Whole & ", ""models"": [""Opus"", 1]}",
         "the export's 'models' is not a list of strings");
      Assert_Refused
        (Whole & ", ""exported_by"": 1}",
         "the export's 'exported_by' is not a string");
      Assert_Refused (Whole & ", ""added_later"": 1}", "<read>");
   end A_Missing_Or_Wrong_Member_Is_Refused;

   procedure A_Text_That_Is_Too_Large_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      use Ada.Strings.Fixed;
   begin
      Assert_Refused
        (Export_With
           (Entry_Of
              ("prompt", "Role",
               Role_Text & (File_System.Max_File_Size * ' '))),
         "the text of the prompt ""Role"" is larger than 1024 KiB");
   end A_Text_That_Is_Too_Large_Is_Refused;

   procedure A_Text_That_Declares_Another_Name_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert_Refused
        (Export_With (Entry_Of ("prompt", "Other", Role_Text)),
         "the text of the prompt ""Other"" declares the prompt ""Role""");
      Assert_Refused
        (Export_With (Entry_Of ("agent", "Role", Role_Text)),
         "the text of the agent ""Role"" declares the prompt ""Role""");
      Assert_Refused
        (Export_With (Entry_Of ("prompt", "../x", Role_Text)),
         "the text of the prompt ""../x"" declares the prompt ""Role""");
   end A_Text_That_Declares_Another_Name_Is_Refused;

   procedure A_Text_That_Does_Not_Parse_Is_Refused_With_Its_Line
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Start : constant String :=
        "the text of the prompt ""Role"" does not parse: 2:13: ";
      Got   : constant String :=
        Refusal
          (Export_With
             (Entry_Of ("prompt", "Role", "--  A comment\nPrompt Role ;")));
      Path  : constant String :=
        Refusal
          (Export_With (Entry_Of ("prompt", "../x", "Prompt ../x [];")));
   begin
      Assert
        (Ada.Strings.Fixed.Index (Got, Start) = Got'First,
         "with the line and column: " & Got);
      Assert
        (Ada.Strings.Fixed.Index (Path, "does not parse: 1:8: ") > 0,
         "a path is no name in a text either: " & Path);
   end A_Text_That_Does_Not_Parse_Is_Refused_With_Its_Line;

   procedure A_Name_Listed_Twice_Is_Refused (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Role : constant String := Entry_Of ("prompt", "Role", Role_Text);
   begin
      Assert_Refused
        (Export_With (Main_Entry & "," & Role & "," & Role),
         "the export has more than one definition named 'Role', "
         & "upper and lower case being the same");
      Assert_Refused
        (Export_With
           (Main_Entry & "," & Role & ","
            & Entry_Of ("agent", "ROLE", "Agent ROLE [Prompt => Role];")),
         "the export has more than one definition named 'ROLE', "
         & "upper and lower case being the same");
   end A_Name_Listed_Twice_Is_Refused;

   procedure A_Pipeline_That_Is_Not_Inside_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Why : constant String :=
        "the export does not hold its pipeline ""Main""";
   begin
      Assert_Refused (Export_With (""), Why);
      Assert_Refused
        (Export_With
           (Entry_Of ("prompt", "Main", "Prompt Main [Prompt => \""x\""];")),
         Why);
   end A_Pipeline_That_Is_Not_Inside_Is_Refused;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Exports");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Everything_The_Pipeline_Reaches_Goes_In_Once'Access,
         "Everything the pipeline reaches goes in once");
      Register_Routine
        (T, A_Definition_It_Does_Not_Reach_Stays_Out'Access,
         "A definition it does not reach stays out");
      Register_Routine
        (T, A_Systems_Agent_That_The_Step_Overrides_Goes_In'Access,
         "A system's agent that the step overrides goes in");
      Register_Routine
        (T, Every_Pipeline_Of_A_Choice_Goes_In_Once'Access,
         "Every pipeline of a choice goes in once");
      Register_Routine
        (T, The_Pipeline_Is_First_Then_Kind_And_Name'Access,
         "The pipeline is first, then kind and name");
      Register_Routine
        (T, A_Text_Keeps_Its_Comments_And_Layout'Access,
         "A text keeps its comments and layout");
      Register_Routine
        (T, Harnesses_And_Models_Are_Sorted_And_Listed_Once'Access,
         "Harnesses and models are sorted and listed once");
      Register_Routine
        (T, The_Same_Pipeline_Gives_The_Same_Text_Twice'Access,
         "The same pipeline gives the same text twice");
      Register_Routine
        (T, A_File_That_Cannot_Be_Exported_Is_Named'Access,
         "A file that cannot be exported is named");
      Register_Routine
        (T, What_Is_Written_Is_Read_Back_The_Same'Access,
         "What is written is read back the same");
      Register_Routine
        (T, An_Unknown_Format_Is_Refused_With_Its_Name'Access,
         "An unknown format is refused with its name");
      Register_Routine
        (T, Text_That_Is_Not_JSON_Is_Refused'Access,
         "Text that is not JSON is refused");
      Register_Routine
        (T, A_Missing_Or_Wrong_Member_Is_Refused'Access,
         "A missing or wrong member is refused");
      Register_Routine
        (T, A_Text_That_Is_Too_Large_Is_Refused'Access,
         "A text that is too large is refused");
      Register_Routine
        (T, A_Text_That_Declares_Another_Name_Is_Refused'Access,
         "A text that declares another name is refused");
      Register_Routine
        (T, A_Text_That_Does_Not_Parse_Is_Refused_With_Its_Line'Access,
         "A text that does not parse is refused with its line");
      Register_Routine
        (T, A_Name_Listed_Twice_Is_Refused'Access,
         "A name listed twice is refused");
      Register_Routine
        (T, A_Pipeline_That_Is_Not_Inside_Is_Refused'Access,
         "A pipeline that is not inside is refused");
   end Register_Tests;

end Synapse.Pipeline.Exports.Tests;
