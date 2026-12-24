with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.Optional_Text;
with Synapse.Pipeline.Fake_Files;
with Synapse.Pipeline.Harnesses;
with Synapse.Pipeline.Search_Paths;
with Synapse.Pipeline.Source_Errors;

package body Synapse.Pipeline.Validation.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   subtype Problem_List is Definitions.Problem_Vectors.Vector;

   type Text_Pair is array (1 .. 2) of Unbounded_String;

   --  A set of definitions every test starts from, all of them sound.
   procedure Add_Sound_Files (F : in out Fake_Files.Fake_Files) is
   begin
      F.Add_File
        ("/defs/Reviewer.synapse",
         "Agent Reviewer [Prompt => ""Review for correctness.""];");
      F.Add_File
        ("/defs/Developer.synapse",
         "Agent Developer [Prompt => Develop_Feature_Prompt];");
      F.Add_File
        ("/defs/Develop_Feature_Prompt.synapse",
         "Prompt Develop_Feature_Prompt [Description => ""How to develop."", "
         & "Prompt => ""Develop the feature.""];");
      F.Add_File
        ("/defs/Strict_Reviewer.synapse",
         "System Strict_Reviewer [Agent => Reviewer, Harness => Claude, "
         & "Permissions => Read_Only];");
      F.Add_File
        ("/defs/Develop_Feature.synapse",
         "Pipeline Develop_Feature {"
         & " Develop [Agent => Developer, Harness => Claude];"
         & " Test [Prompt => ""Run the tests."", Harness => Claude, "
         & "Retries => 1];"
         & " Review [System => Strict_Reviewer, Harness => Codex];"
         & " Review -> Develop [When => Changes_Requested, "
         & "Max_Iterations => 5]; }");
   end Add_Sound_Files;

   function Defs_Roots return Search_Paths.Root_Vectors.Vector is
      Result : Search_Paths.Root_Vectors.Vector;
   begin
      Result.Append
        (Search_Paths.Root'(Path => To_Unbounded_String ("/defs"),
                            Required => True));
      return Result;
   end Defs_Roots;

   function Problems_Of
     (F : Fake_Files.Fake_Files; Name : String;
      Default_Harness : Harnesses.Kind_Options.Option :=
        Harnesses.Kind_Options.Of_Value (Harnesses.Claude);
      Selection : Selections.Selection := Selections.No_Selection)
      return Problem_List
   is
      Report : constant Definitions.Load_Report :=
        Definitions.Load (F, Defs_Roots);
   begin
      return Validate (Report.Definitions, Name, Default_Harness, Selection);
   end Problems_Of;

   function Count_With (P : Problem_List; Message : String) return Natural is
      Count : Natural := 0;
   begin
      for E of P loop
         if Ada.Strings.Fixed.Index (To_String (E.Message), Message) > 0 then
            Count := Count + 1;
         end if;
      end loop;
      return Count;
   end Count_With;

   function Describe (P : Problem_List) return String is
      Text : Unbounded_String;
   begin
      for E of P loop
         Append (Text, " | " & Source_Errors.Image (E));
      end loop;
      return To_String (Text);
   end Describe;

   --  Exactly one problem says Message, in File.
   procedure Assert_Has
     (P : Problem_List; File, Message, Label : String) is
   begin
      Assert
        (Count_With (P, Message) = 1,
         Label & ": one problem says '" & Message & "' in" & Describe (P));
      for E of P loop
         if Ada.Strings.Fixed.Index (To_String (E.Message), Message) > 0 then
            Assert
              (To_String (E.File) = File,
               Label & ": in " & File & ", is "
               & Source_Errors.Image (E));
         end if;
      end loop;
   end Assert_Has;

   procedure Assert_Count (P : Problem_List; N : Natural; Label : String) is
   begin
      Assert
        (Natural (P.Length) = N,
         Label & ": expected" & Natural'Image (N) & " problems, have"
         & Describe (P));
   end Assert_Count;

   procedure A_Sound_Pipeline_Has_No_Problems (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      Assert_Count
        (Problems_Of (F, "Develop_Feature"), 0, "the design example");
   end A_Sound_Pipeline_Has_No_Problems;

   procedure The_Pipeline_Must_Exist_And_Be_A_Pipeline
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File ("/defs/Bad.synapse", "Pipeline Bad {");
      Assert_Has
        (Problems_Of (F, "Nope"), "", "there is no pipeline named 'Nope'",
         "unknown");
      Assert_Has
        (Problems_Of (F, "Reviewer"), "/defs/Reviewer.synapse",
         "'Reviewer' is an agent, not a pipeline", "an agent");
      Assert_Has
        (Problems_Of (F, "Bad"), "/defs/Bad.synapse", "expected '}'",
         "one that failed to load");
   end The_Pipeline_Must_Exist_And_Be_A_Pipeline;

   procedure Attributes_Are_Checked_In_Every_Definition
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Odd_System.synapse", "System Odd_System [Colour => Red];");
      F.Add_File
        ("/defs/Odd.synapse",
         "Pipeline Odd { A [System => Odd_System, Prompt => ""x"", "
         & "Retries => ""2"", Retries => 3]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Odd");
      begin
         Assert_Count (P, 3, "three independent problems, all reported");
         Assert_Has
           (P, "/defs/Odd_System.synapse", "unknown attribute 'Colour'",
            "in the system");
         Assert_Has
           (P, "/defs/Odd.synapse", "'Retries' takes an integer",
            "in the pipeline");
         Assert_Has
           (P, "/defs/Odd.synapse", "'Retries' is given more than once",
            "a repeat");
      end;
   end Attributes_Are_Checked_In_Every_Definition;

   procedure Skill_On_A_Step_Is_An_Unknown_Attribute
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Skilled.synapse",
         "Pipeline Skilled { A [Prompt => ""x"", "
         & "Skill => ""develop-feature""]; }");
      Assert_Has
        (Problems_Of (F, "Skilled"), "/defs/Skilled.synapse",
         "unknown attribute 'Skill'", "a skill");
      Assert_Count (Problems_Of (F, "Skilled"), 1, "and nothing else");
   end Skill_On_A_Step_Is_An_Unknown_Attribute;

   procedure A_Steps_Prompt_Names_A_Prompt_Definition
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Named.synapse",
         "Pipeline Named { A [Prompt => Develop_Feature_Prompt]; }");
      Assert_Count
        (Problems_Of (F, "Named"), 0,
         "a named prompt gives the step its instructions");
   end A_Steps_Prompt_Names_A_Prompt_Definition;

   procedure An_Agents_Prompt_Names_A_Prompt_Definition
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Through_Agent.synapse",
         "Pipeline Through_Agent { A [Agent => Developer]; }");
      Assert_Count
        (Problems_Of (F, "Through_Agent"), 0,
         "the agent's named prompt gives the step its instructions");
   end An_Agents_Prompt_Names_A_Prompt_Definition;

   procedure A_Prompt_Naming_No_Definition_Is_An_Error_At_The_Name
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Lost.synapse", "Pipeline Lost { A [Prompt => Nowhere]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Lost");
      begin
         Assert_Count (P, 1, "only the unknown name");
         Assert_Has
           (P, "/defs/Lost.synapse", "there is no prompt named 'Nowhere'",
            "unknown");
         Assert
           (Source_Errors.Image (P.First_Element) =
              "/defs/Lost.synapse:1:30: there is no prompt named 'Nowhere'",
            "said at the name: " & Describe (P));
      end;
   end A_Prompt_Naming_No_Definition_Is_An_Error_At_The_Name;

   procedure A_Prompt_And_An_Agent_Are_Not_Mistaken
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Mixed.synapse",
         "Pipeline Mixed { A [Prompt => Reviewer];"
         & " B [Agent => Develop_Feature_Prompt]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Mixed");
      begin
         Assert_Has
           (P, "/defs/Mixed.synapse", "'Reviewer' is an agent, not a prompt",
            "an agent given as a prompt");
         Assert_Has
           (P, "/defs/Mixed.synapse",
            "'Develop_Feature_Prompt' is a prompt, not an agent",
            "a prompt given as an agent");
      end;
   end A_Prompt_And_An_Agent_Are_Not_Mistaken;

   procedure A_Prompt_Naming_A_Failed_File_Gives_The_Reason
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Broken_Prompt.synapse", "Prompt Broken_Prompt [Prompt => ];");
      F.Add_File
        ("/defs/Uses_Broken_Prompt.synapse",
         "Pipeline Uses_Broken_Prompt { A [Prompt => Broken_Prompt]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Uses_Broken_Prompt");
      begin
         Assert_Count (P, 1, "the failure, and no follow-on problems");
         Assert_Has
           (P, "/defs/Uses_Broken_Prompt.synapse",
            "prompt 'Broken_Prompt' failed to load: "
            & "/defs/Broken_Prompt.synapse:1:33: expected a value",
            "with its reason");
      end;
   end A_Prompt_Naming_A_Failed_File_Gives_The_Reason;

   procedure A_Prompts_Own_Attributes_Are_Checked
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Harnessed_Prompt.synapse",
         "Prompt Harnessed_Prompt [Prompt => ""x"", Harness => Claude];");
      F.Add_File
        ("/defs/Uses_It.synapse",
         "Pipeline Uses_It { A [Prompt => Harnessed_Prompt];"
         & " B [Prompt => Harnessed_Prompt]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Uses_It");
      begin
         Assert_Count (P, 1, "said once, however often it is used");
         Assert_Has
           (P, "/defs/Harnessed_Prompt.synapse",
            "'Harness' is not an attribute of a prompt",
            "in the prompt's file");
      end;
   end A_Prompts_Own_Attributes_Are_Checked;

   procedure A_Pipelines_Description_Is_Accepted_Its_Harness_Is_Not
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Described.synapse",
         "Pipeline Described [Description => ""Does a thing.""]"
         & " { A [Prompt => ""x""]; }");
      F.Add_File
        ("/defs/Over_Harnessed.synapse",
         "Pipeline Over_Harnessed [Harness => Claude]"
         & " { A [Prompt => ""x""]; }");
      Assert_Count
        (Problems_Of (F, "Described"), 0, "a description is fine");
      Assert_Has
        (Problems_Of (F, "Over_Harnessed"), "/defs/Over_Harnessed.synapse",
         "'Harness' is not an attribute of a pipeline", "a harness is not");
   end A_Pipelines_Description_Is_Accepted_Its_Harness_Is_Not;

   procedure References_Name_What_They_Should (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Refs.synapse",
         "Pipeline Refs { A [System => Nothing, Prompt => ""x""];"
         & " B [System => Reviewer, Prompt => ""x""];"
         & " C [Agent => Strict_Reviewer]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Refs");
      begin
         Assert_Count (P, 3, "three bad references");
         Assert_Has
           (P, "/defs/Refs.synapse", "there is no system named 'Nothing'",
            "unknown");
         Assert_Has
           (P, "/defs/Refs.synapse", "'Reviewer' is an agent, not a system",
            "an agent for a system");
         Assert_Has
           (P, "/defs/Refs.synapse",
            "'Strict_Reviewer' is a system, not an agent",
            "a system for an agent");
      end;
   end References_Name_What_They_Should;

   procedure A_Reference_To_A_Failed_Definition_Says_Why
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Broken_Agent.synapse", "Agent Broken_Agent [Prompt => ];");
      F.Add_File
        ("/defs/Uses_Broken.synapse",
         "Pipeline Uses_Broken { A [Agent => Broken_Agent]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Uses_Broken");
      begin
         Assert_Count (P, 1, "the failure, and no follow-on problems");
         Assert_Has
           (P, "/defs/Uses_Broken.synapse",
            "agent 'Broken_Agent' failed to load: "
            & "/defs/Broken_Agent.synapse:1:31: expected a value",
            "with its reason");
      end;
      Assert_Count
        (Problems_Of (F, "Develop_Feature"), 0,
         "a pipeline that does not need it is unaffected");
   end A_Reference_To_A_Failed_Definition_Says_Why;

   procedure A_System_Cannot_Refer_To_A_System (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Nested.synapse", "System Nested [System => Strict_Reviewer];");
      F.Add_File
        ("/defs/Uses_Nested.synapse",
         "Pipeline Uses_Nested { A [System => Nested, Prompt => ""x""]; }");
      Assert_Has
        (Problems_Of (F, "Uses_Nested"), "/defs/Nested.synapse",
         "a system cannot refer to another system", "nested systems");
   end A_System_Cannot_Refer_To_A_System;

   procedure A_Step_Needs_Instructions_From_Somewhere
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Empty_System.synapse",
         "System Empty_System [Harness => Claude];");
      F.Add_File
        ("/defs/Bare.synapse",
         "Pipeline Bare { A [Harness => Claude]; B [Agent => Reviewer];"
         & " C [System => Strict_Reviewer]; D [System => Empty_System]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Bare");
      begin
         Assert_Count (P, 2, "A and D have none");
         Assert_Has
           (P, "/defs/Bare.synapse", "step 'A' has no instructions",
            "nothing at all");
         Assert_Has
           (P, "/defs/Bare.synapse", "step 'D' has no instructions",
            "a system without any");
      end;
   end A_Step_Needs_Instructions_From_Somewhere;

   procedure Every_Step_Needs_A_Harness (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/No_Harness.synapse", "System No_Harness [Prompt => ""x""];");
      F.Add_File
        ("/defs/Harnessed.synapse",
         "Pipeline Harnessed { A [Prompt => ""x""];"
         & " B [Prompt => ""x"", Harness => Claude];"
         & " C [System => Strict_Reviewer];"
         & " D [System => No_Harness, Prompt => ""x""]; }");
      declare
         P : constant Problem_List :=
           Problems_Of
             (F, "Harnessed",
              Default_Harness => Harnesses.Kind_Options.None);
      begin
         Assert_Count (P, 2, "A and D have none");
         Assert_Has
           (P, "/defs/Harnessed.synapse", "step 'A' has no harness",
            "nothing at all");
         Assert_Has
           (P, "/defs/Harnessed.synapse", "step 'D' has no harness",
            "a system without one");
      end;
      Assert_Count
        (Problems_Of
           (F, "Harnessed",
            Default_Harness => Harnesses.Kind_Options.Of_Value
                                 (Harnesses.Codex)),
         0, "a default harness settles them");
      declare
         Made : constant Selections.Selection_Results.Result :=
           Selections.Make
             (Harnesses.Kind_Options.Of_Value (Harnesses.Opencode),
              Synapse.Core.Optional_Text.None,
              Synapse.Core.Optional_Text.None);
      begin
         Assert_Count
           (Problems_Of
              (F, "Harnessed",
               Default_Harness => Harnesses.Kind_Options.None,
               Selection       => Selections.Selection_Results.Value (Made)),
            0, "a selected harness settles them");
      end;
      F.Add_File
        ("/defs/Misspelt.synapse",
         "Pipeline Misspelt { A [Prompt => ""x"", Harness => Cluade]; }");
      Assert_Has
        (Problems_Of (F, "Misspelt"), "/defs/Misspelt.synapse",
         "'Cluade' is not a harness; the harnesses are Claude, Codex, "
         & "Opencode",
         "a misspelt harness");
   end Every_Step_Needs_A_Harness;

   procedure A_Guard_Must_Be_A_Rule_That_Can_Run (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Guarded.synapse",
         "Pipeline Guarded { A [Prompt => ""x""]; B [Prompt => ""x""];"
         & " A -> B [When => {""frob"": [1]}]; }");
      Assert_Has
        (Problems_Of (F, "Guarded"), "/defs/Guarded.synapse",
         "'When': 'frob' is not a JsonLogic operator", "an unknown operator");
   end A_Guard_Must_Be_A_Rule_That_Can_Run;

   procedure A_Shared_System_Is_Checked_Once (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Odd_System.synapse", "System Odd_System [Colour => Red];");
      F.Add_File
        ("/defs/Twice.synapse",
         "Pipeline Twice { A [System => Odd_System, Prompt => ""x""];"
         & " B [System => Odd_System, Prompt => ""x""]; }");
      Assert_Count
        (Problems_Of (F, "Twice"), 1,
         "reported once however often it is used");
   end A_Shared_System_Is_Checked_Once;

   procedure Edges_Join_Steps_And_Cycles_Are_Bounded
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Loops.synapse",
         "Pipeline Loops { A [Prompt => ""x""]; B [Prompt => ""x""];"
         & " A -> B; B -> A; B -> B [Max_Iterations => 2];"
         & " A -> Ghost; Phantom -> B; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Loops");
      begin
         Assert_Count (P, 3, "an unbounded back-edge and two strangers");
         Assert_Has
           (P, "/defs/Loops.synapse",
            "the edge back to 'A' needs Max_Iterations", "an unbounded cycle");
         Assert_Has
           (P, "/defs/Loops.synapse", "there is no step named 'Ghost'",
            "an unknown target");
         Assert_Has
           (P, "/defs/Loops.synapse", "there is no step named 'Phantom'",
            "an unknown source");
      end;
   end Edges_Join_Steps_And_Cycles_Are_Bounded;

   procedure Steps_Are_Declared_Once_And_A_Pipeline_Has_One
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Twin.synapse",
         "Pipeline Twin { A [Prompt => ""x""]; A [Prompt => ""y""]; }");
      F.Add_File ("/defs/Hollow.synapse", "Pipeline Hollow {}");
      Assert_Has
        (Problems_Of (F, "Twin"), "/defs/Twin.synapse",
         "step 'A' is already declared", "a repeated step");
      Assert_Has
        (Problems_Of (F, "Hollow"), "/defs/Hollow.synapse",
         "needs at least one step", "no steps");
   end Steps_Are_Declared_Once_And_A_Pipeline_Has_One;

   procedure An_Edge_To_End_Needs_No_Step_And_No_Bound
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Gate.synapse",
         "Pipeline Gate { A [Prompt => ""x""]; B [Prompt => ""x""];"
         & " A -> End [When => Stop]; B -> End; }");
      Assert_Count
        (Problems_Of (F, "Gate"), 0,
         "edges to End are neither unknown steps nor back-edges");
      F.Add_File
        ("/defs/Gate_And_Ghost.synapse",
         "Pipeline Gate_And_Ghost { A [Prompt => ""x""];"
         & " A -> End; A -> Ghost; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Gate_And_Ghost");
      begin
         Assert_Count (P, 1, "only the stranger");
         Assert_Has
           (P, "/defs/Gate_And_Ghost.synapse",
            "there is no step named 'Ghost'", "an unknown target");
      end;
   end An_Edge_To_End_Needs_No_Step_And_No_Bound;

   procedure A_Step_That_Declares_Outcomes_Is_Held_To_Them
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Declared.synapse",
         "Pipeline Declared { A [Prompt => ""x"", Outcomes => "
         & "{""Done"": ""It is done."", ""Blocked"": ""It cannot go on.""}];"
         & " B [Prompt => ""x""];"
         & " A -> B [When => Done];"
         & " A -> End [When => {""=="": [{""var"": ""outcome""}, ""Blocked""]}];"
         & " A -> End [When => {"">"": [{""var"": ""data.n""}, 0]}]; }");
      Assert_Count
        (Problems_Of (F, "Declared"), 0,
         "declared words, and a rule over data that is not about outcomes");
      F.Add_File
        ("/defs/Misspelt.synapse",
         "Pipeline Misspelt { A [Prompt => ""x"", Outcomes => "
         & "{""Done"": ""It is done.""}]; B [Prompt => ""x""];"
         & " A -> B [When => Dnoe];"
         & " A -> End [When => {""=="": [{""var"": ""outcome""}, ""Nope""]}]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Misspelt");
      begin
         Assert_Count (P, 2, "both guards name words that are not declared");
         Assert_Has
           (P, "/defs/Misspelt.synapse",
            "step 'A' does not declare the outcome 'Dnoe'", "a bare name");
         Assert_Has
           (P, "/defs/Misspelt.synapse",
            "step 'A' does not declare the outcome 'Nope'", "a rule");
      end;
   end A_Step_That_Declares_Outcomes_Is_Held_To_Them;

   procedure Outcomes_Come_From_The_Step_Else_Its_System
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Judge.synapse",
         "System Judge [Prompt => ""Judge."", Harness => Claude, Outcomes => "
         & "{""Approved"": ""Fine."", ""Rejected"": ""Not fine.""}];");
      F.Add_File
        ("/defs/Judged.synapse",
         "Pipeline Judged { A [System => Judge]; B [Prompt => ""x""];"
         & " C [System => Judge, Outcomes => {""Maybe"": ""Unsure.""}];"
         & " A -> B [When => Approved]; A -> B [When => Maybe];"
         & " C -> End [When => Maybe]; C -> End [When => Approved]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Judged");
      begin
         Assert_Count (P, 2, "A holds its system's words, C holds its own");
         Assert_Has
           (P, "/defs/Judged.synapse",
            "step 'A' does not declare the outcome 'Maybe'",
            "the system's set");
         Assert_Has
           (P, "/defs/Judged.synapse",
            "step 'C' does not declare the outcome 'Approved'",
            "the step's own set replaces the system's");
      end;
   end Outcomes_Come_From_The_Step_Else_Its_System;

   procedure A_Step_Without_Outcomes_Is_Not_Held_To_Any
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Free.synapse",
         "Pipeline Free { A [Prompt => ""x""]; B [Prompt => ""x""];"
         & " A -> B [When => Anything_At_All]; }");
      Assert_Count
        (Problems_Of (F, "Free"), 0, "any word is fine when none is declared");
   end A_Step_Without_Outcomes_Is_Not_Held_To_Any;

   procedure Advice_Names_A_Step_That_Tests_Outcomes_It_Never_Declared
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;

      function Advice_For (Name : String) return Problem_List is
        (Advise (Definitions.Load (F, Defs_Roots).Definitions, Name));
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Free.synapse",
         "Pipeline Free { A [Prompt => ""x""]; B [Prompt => ""x""];"
         & " A -> B [When => Done]; A -> End [When => Stop]; }");
      declare
         P : constant Problem_List := Advice_For ("Free");
      begin
         Assert_Count (P, 1, "once for the step, not once for each edge");
         Assert_Has
           (P, "/defs/Free.synapse",
            "step 'A' has edges that test its outcome but declares no "
            & "Outcomes", "the step is named");
      end;
      F.Add_File
        ("/defs/Careful.synapse",
         "Pipeline Careful { A [Prompt => ""x"", Outcomes => "
         & "{""Done"": ""It is done.""}]; B [Prompt => ""x""];"
         & " A -> B [When => Done]; B -> End [When => {"">"": "
         & "[{""var"": ""data.n""}, 0]}]; B -> End; }");
      Assert_Count
        (Advice_For ("Careful"), 0,
         "a step that declares them, a rule over data and no guard");
      Assert_Count (Advice_For ("Nothing_Like_It"), 0, "no such pipeline");
   end Advice_Names_A_Step_That_Tests_Outcomes_It_Never_Declared;

   --  A field declaration named Name, as Data and an outcome's data write
   --  it.
   function Field (Name : String) return String is
     ("""" & Name & """: {""type"": ""string"", ""description"": ""A "
      & Name & "."", ""required"": false}");

   procedure A_Data_Field_In_A_Steps_Data_And_An_Outcomes_Data_Is_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Both.synapse",
         "Pipeline Both { A [Prompt => ""x"", Data => {""fields"": {"
         & Field ("item") & "}}, Outcomes => {""Blocked"": {"
         & """description"": ""Stuck."", ""data"": {" & Field ("item")
         & ", " & Field ("blocker") & "}}, ""Done"": ""Done.""}]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Both");
      begin
         Assert_Count (P, 1, "only the field in both");
         Assert_Has
           (P, "/defs/Both.synapse",
            "step 'A' declares the data field 'item' that its Data "
            & "declares", "named at the step");
      end;
   end A_Data_Field_In_A_Steps_Data_And_An_Outcomes_Data_Is_An_Error;

   procedure A_Guard_Reading_An_Undeclared_Data_Field_Is_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Unknown.synapse",
         "Pipeline Unknown { A [Prompt => ""x"", Data => {""fields"": {"
         & Field ("item") & "}}]; B [Prompt => ""x""];"
         & " A -> B [When => {""=="": [{""var"": ""data.item""}, ""x""]}];"
         & " A -> End [When => {""=="": [{""var"": ""data.reason.text""},"
         & " 1]}];"
         & " }");
      declare
         P : constant Problem_List := Problems_Of (F, "Unknown");
      begin
         Assert_Count (P, 1, "only the field A does not declare");
         Assert_Has
           (P, "/defs/Unknown.synapse",
            "step 'A' does not declare the data field 'reason'",
            "named by its first segment");
      end;
   end A_Guard_Reading_An_Undeclared_Data_Field_Is_An_Error;

   procedure A_Guard_In_Patterns_Is_Held_To_The_Step
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      --  The problems of an edge from A with Guard, on line 2 from column 1.
      function Guarded_By (Guard : String) return Problem_List is
         F : Fake_Files.Fake_Files;
      begin
         Add_Sound_Files (F);
         F.Add_File
           ("/defs/P.synapse",
            "Pipeline P { A [Prompt => ""x"", Data => {""fields"": {"
            & Field ("item") & "}}, Outcomes => {""Done"": ""Done.""}];"
            & " A -> End [When =>" & Character'Val (10) & Guard & "]; }");
         return Problems_Of (F, "P");
      end Guarded_By;

      --  The one problem of Guard is Message, on line 2 at Column.
      procedure Refused (Guard, Message : String; Column : Positive) is
         P : constant Problem_List := Guarded_By (Guard);
      begin
         Assert_Count (P, 1, Guard);
         Assert_Has (P, "/defs/P.synapse", Message, Guard);
         Assert
           (P.First_Element.Line = 2
            and then P.First_Element.Column = Column,
            Guard & ": its place, is "
            & Source_Errors.Image (P.First_Element));
      end Refused;
   begin
      Assert_Count
        (Guarded_By ("[[:result, outcome, ""Done""], [:result, ""item"", 1]]"),
         0, "a declared outcome and a declared field");
      Refused
        ("[[:result, ""reason"", :why]]",
         "step 'A' does not declare the data field 'reason'", 1);
      Refused
        ("[[:result, outcome, ""Dnoe""]]",
         "step 'A' does not declare the outcome 'Dnoe'", 1);
      Refused ("[[:note, path, :path]]", "':note'", 3);
   end A_Guard_In_Patterns_Is_Held_To_The_Step;

   procedure A_Guard_Reading_An_Outcomes_Data_Field_Is_Accepted
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/By_Word.synapse",
         "Pipeline By_Word { A [Prompt => ""x"", Outcomes => {""Blocked"": {"
         & """description"": ""Stuck."", ""data"": {" & Field ("blocker")
         & "}}, ""Done"": ""Done.""}]; B [Prompt => ""x""];"
         & " A -> B [When => {""=="": [{""var"": [""data.blocker"", """"]},"
         & " ""x""]}];"
         & " A -> End [When => Done]; }");
      Assert_Count
        (Problems_Of (F, "By_Word"), 0, "an outcome's data field is declared");
   end A_Guard_Reading_An_Outcomes_Data_Field_Is_Accepted;

   procedure A_Step_Without_Data_Is_Not_Checked_For_Its_Guards
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Unchecked.synapse",
         "Pipeline Unchecked { A [Prompt => ""x""]; B [Prompt => ""x""];"
         & " A -> B [When => {""=="": [{""var"": ""data.anything""}, 1]}]; }");
      Assert_Count
        (Problems_Of (F, "Unchecked"), 0,
         "A declares no Data and no outcome data");
   end A_Step_Without_Data_Is_Not_Checked_For_Its_Guards;

   --  A pipeline header named Name whose Data declares Fields
   --  (each written as Field writes it), as `Pipeline Name [Data => ...]`.
   function Declaring (Name, Fields : String) return String is
     ("Pipeline " & Name & " [Data => {""fields"": {" & Fields & "}}] ");

   procedure A_Step_Naming_An_Undeclared_Data_Field_Is_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Undeclared.synapse",
         Declaring ("Undeclared", Field ("task_note"))
         & "{ A [Prompt => ""x"", Data => [""task_note"", ""remaining""]]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Undeclared");
      begin
         Assert_Count (P, 1, "only the undeclared name");
         Assert_Has
           (P, "/defs/Undeclared.synapse",
            "step 'A' names the data field 'remaining', which the pipeline "
            & "does not declare", "named at the step");
      end;
   end A_Step_Naming_An_Undeclared_Data_Field_Is_An_Error;

   procedure An_Outcome_Naming_An_Undeclared_Data_Field_Is_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Undeclared.synapse",
         Declaring ("Undeclared", Field ("task_note"))
         & "{ A [Prompt => ""x"", Data => [""task_note""], Outcomes => {"
         & """Blocked"": {""description"": ""Stuck."", ""data"": "
         & "[""blocker""]}, ""Done"": ""Done.""}]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Undeclared");
      begin
         Assert_Count (P, 1, "only the outcome's undeclared name");
         Assert_Has
           (P, "/defs/Undeclared.synapse",
            "step 'A' names the data field 'blocker' in its outcome "
            & "'Blocked', which the pipeline does not declare",
            "named at the step, with the outcome");
      end;
   end An_Outcome_Naming_An_Undeclared_Data_Field_Is_An_Error;

   procedure A_Step_Naming_A_Field_Without_A_Pipeline_Data_Is_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Namer.synapse",
         "System Namer [Harness => Claude, Prompt => ""Name."", "
         & "Data => [""task_note""]];");
      F.Add_File
        ("/defs/Plain.synapse",
         "Pipeline Plain { A [System => Namer]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Plain");
      begin
         Assert_Count (P, 1, "the system's name has no declaration");
         Assert_Has
           (P, "/defs/Plain.synapse",
            "step 'A' names the data field 'task_note', which the pipeline "
            & "does not declare", "reported at the step, in the pipeline");
      end;
   end A_Step_Naming_A_Field_Without_A_Pipeline_Data_Is_An_Error;

   procedure An_Inline_Field_Under_A_Declared_Name_Is_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Shadow.synapse",
         Declaring ("Shadow", Field ("task_note"))
         & "{ A [Prompt => ""x"", Data => {""fields"": {"
         & Field ("task_note") & ", " & Field ("item") & "}}];"
         & " B [Prompt => ""x"", Data => [""task_note""]]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Shadow");
      begin
         Assert_Count (P, 1, "only the field under a declared name");
         Assert_Has
           (P, "/defs/Shadow.synapse",
            "step 'A' declares the data field 'task_note' inline, which the "
            & "pipeline declares; name it instead", "named at the step");
      end;
   end An_Inline_Field_Under_A_Declared_Name_Is_An_Error;

   procedure An_Inline_Outcome_Field_Under_A_Declared_Name_Is_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Shadow.synapse",
         Declaring ("Shadow", Field ("problems"))
         & "{ A [Prompt => ""x"", Outcomes => {""Changes_Requested"": {"
         & """description"": ""Fix it."", ""data"": {" & Field ("problems")
         & "}}, ""Done"": ""Done.""}]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Shadow");
      begin
         Assert_Count (P, 1, "the outcome's field under a declared name");
         Assert_Has
           (P, "/defs/Shadow.synapse",
            "step 'A' declares the data field 'problems' in its outcome "
            & "'Changes_Requested' inline, which the pipeline declares; "
            & "name it instead", "named at the step, with the outcome");
      end;
   end An_Inline_Outcome_Field_Under_A_Declared_Name_Is_An_Error;

   procedure A_Guard_May_Read_A_Field_That_Came_From_A_Name
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Guarded.synapse",
         Declaring ("Guarded", Field ("item") & ", " & Field ("blocker"))
         & "{ A [Prompt => ""x"", Data => [""item""], Outcomes => {"
         & """Blocked"": {""description"": ""Stuck."", ""data"": "
         & "[""blocker""]}, ""Done"": ""Done.""}]; B [Prompt => ""x""];"
         & " A -> B [When => {""=="": [{""var"": ""data.item""}, ""x""]}];"
         & " A -> End [When => {""=="": [{""var"": [""data.blocker"", """"]},"
         & " ""x""]}];"
         & " A -> End [When => {""=="": [{""var"": ""data.other""}, 1]}]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Guarded");
      begin
         Assert_Count (P, 1, "named fields are declared, 'other' is not");
         Assert_Has
           (P, "/defs/Guarded.synapse",
            "step 'A' does not declare the data field 'other'",
            "the field no name gives");
      end;
   end A_Guard_May_Read_A_Field_That_Came_From_A_Name;

   procedure A_Name_In_Both_A_Steps_Data_And_An_Outcomes_Data_Is_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Both.synapse",
         Declaring ("Both", Field ("item") & ", " & Field ("blocker"))
         & "{ A [Prompt => ""x"", Data => [""item""], Outcomes => {"
         & """Blocked"": {""description"": ""Stuck."", ""data"": "
         & "[""item"", ""blocker""]}, ""Done"": ""Done.""}]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "Both");
      begin
         Assert_Count (P, 1, "only the name in both");
         Assert_Has
           (P, "/defs/Both.synapse",
            "step 'A' declares the data field 'item' that its Data "
            & "declares", "reported as for inline fields");
      end;
   end A_Name_In_Both_A_Steps_Data_And_An_Outcomes_Data_Is_An_Error;

   procedure A_Pipeline_Without_Data_And_Inline_Steps_Are_Checked_As_Before
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Inline.synapse",
         "Pipeline Inline { A [Prompt => ""x"", Data => {""fields"": {"
         & Field ("item") & "}}, Outcomes => {""Blocked"": {"
         & """description"": ""Stuck."", ""data"": {" & Field ("blocker")
         & "}}, ""Done"": ""Done.""}]; B [Prompt => ""x""];"
         & " A -> B [When => {""=="": [{""var"": ""data.item""}, ""x""]}];"
         & " A -> End [When => Done]; }");
      Assert_Count
        (Problems_Of (F, "Inline"), 0, "inline data with no pipeline Data");
      Assert_Count
        (Advise (Definitions.Load (F, Defs_Roots).Definitions, "Inline"), 0,
         "and nothing to advise");
   end A_Pipeline_Without_Data_And_Inline_Steps_Are_Checked_As_Before;

   procedure A_Declared_Data_Field_No_Step_Names_Is_A_Warning
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Unused.synapse",
         Declaring
           ("Unused",
            Field ("task_note") & ", " & Field ("blocker") & ", "
            & Field ("spare"))
         & "{ A [Prompt => ""x"", Data => [""task_note""], Outcomes => {"
         & """Blocked"": {""description"": ""Stuck."", ""data"": "
         & "[""blocker""]}, ""Done"": ""Done.""}]; }");
      declare
         P : constant Problem_List :=
           Advise (Definitions.Load (F, Defs_Roots).Definitions, "Unused");
      begin
         Assert_Count (P, 1, "only the field nothing names");
         Assert_Has
           (P, "/defs/Unused.synapse",
            "the pipeline declares the data field 'spare', which no step "
            & "names", "named at the pipeline");
         Assert
           (P.First_Element.Line = 1 and then P.First_Element.Column = 10,
            "at the pipeline's name: " & Describe (P));
      end;
   end A_Declared_Data_Field_No_Step_Names_Is_A_Warning;

   procedure A_Declared_Data_Field_A_System_Names_Is_Not_A_Warning
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/Namer.synapse",
         "System Namer [Harness => Claude, Prompt => ""Name."", "
         & "Data => [""task_note""], Outcomes => {""Blocked"": {"
         & """description"": ""Stuck."", ""data"": [""blocker""]}, "
         & """Done"": ""Done.""}];");
      F.Add_File
        ("/defs/Used.synapse",
         Declaring ("Used", Field ("task_note") & ", " & Field ("blocker"))
         & "{ A [System => Namer]; }");
      Assert_Count
        (Problems_Of (F, "Used"), 0, "the system's names are declared");
      Assert_Count
        (Advise (Definitions.Load (F, Defs_Roots).Definitions, "Used"), 0,
         "the system names both fields");
   end A_Declared_Data_Field_A_System_Names_Is_Not_A_Warning;

   procedure While_Decreasing_Needs_A_Required_Integer_On_A_Self_Edge
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      Whole : constant String :=
        """left"": {""type"": ""integer"", ""required"": true, "
        & """description"": ""Left.""}";

      --  The problems of a pipeline P of steps A and B with Body_Text.
      function Of_Body (Body_Text : String) return Problem_List is
         F : Fake_Files.Fake_Files;
      begin
         Add_Sound_Files (F);
         F.Add_File ("/defs/P.synapse", "Pipeline P " & Body_Text);
         return Problems_Of (F, "P");
      end Of_Body;

      function With_Data (Field_Text : String) return Problem_List is
        (Of_Body
           ("{ A [Prompt => ""x"", Data => {""fields"": {" & Field_Text
            & "}}]; A -> A [While_Decreasing => left]; }"));

      procedure Refused
        (P : Problem_List; Message, Label : String) is
      begin
         Assert_Count (P, 1, Label);
         Assert_Has (P, "/defs/P.synapse", Message, Label);
      end Refused;

      function With_Outcome (Word : String) return Problem_List is
        (Of_Body
           ("{ A [Prompt => ""x"", Outcomes => {""More"": {""description"": "
            & """m"", ""data"": {" & Whole & "}}, ""Done"": ""d""}]; "
            & "A -> A [When => " & Word & ", While_Decreasing => left]; }"));
   begin
      Assert_Count (With_Data (Whole), 0, "a field of the step's Data");
      Assert_Count
        (Of_Body
           ("[Data => {""fields"": {" & Whole & "}}] { A [Prompt => ""x"", "
            & "Data => [""left""]]; A -> A [While_Decreasing => left]; }"),
         0, "a field the pipeline declares");
      Assert_Count (With_Outcome ("More"), 0, "a field of the tested outcome");
      Refused
        (With_Outcome ("Done"),
         "step 'A' does not declare the data field 'left' for this edge",
         "a field of another outcome");
      Refused
        (Of_Body
           ("{ A [Prompt => ""x""]; A -> A [While_Decreasing => left]; }"),
         "step 'A' does not declare the data field 'left' for this edge",
         "a step without data");
      Refused
        (With_Data
           ("""left"": {""type"": ""string"", ""required"": true, "
            & """description"": ""Left.""}"),
         "'While_Decreasing' needs an integer field, and 'left' is not one",
         "a text");
      Refused
        (With_Data
           ("""left"": {""type"": ""integer"", ""description"": ""Left.""}"),
         "'While_Decreasing' needs a required field, and 'left' is not "
         & "required", "an optional field");
      Refused
        (Of_Body
           ("{ A [Prompt => ""x""]; B [Prompt => ""x"", Data => {""fields"": "
            & "{" & Whole & "}}]; B -> A [While_Decreasing => left, "
            & "Max_Iterations => 2]; }"),
         "'While_Decreasing' is only for an edge from a step to itself",
         "between two steps");
      Assert_Has
        (Of_Body
           ("{ A [Prompt => ""x""]; B [Prompt => ""x"", Data => {""fields"": "
            & "{" & Whole & "}}]; B -> A [While_Decreasing => left]; }"),
         "/defs/P.synapse", "the edge back to 'A' needs Max_Iterations, so",
         "it bounds no cycle of two steps");
      Refused
        (Of_Body ("{ A [Prompt => ""x""]; A -> A; }"),
         "the edge back to 'A' needs Max_Iterations or While_Decreasing",
         "a self edge with neither");
   end While_Decreasing_Needs_A_Required_Integer_On_A_Self_Edge;

   procedure Max_Extensions_Needs_A_Limit_On_The_Same_Edge
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      Needs : constant String :=
        "'Max_Extensions' needs Max_Iterations or While_Decreasing on the "
        & "same edge";

      --  The problems of a pipeline P of steps A and B, where A hands on the
      --  integer left, with the edges Edges.
      function With_Edges (Edges : String) return Problem_List is
         F : Fake_Files.Fake_Files;
      begin
         Add_Sound_Files (F);
         F.Add_File
           ("/defs/P.synapse",
            "Pipeline P { A [Prompt => ""x"", Data => {""fields"": "
            & "{""left"": {""type"": ""integer"", ""required"": true, "
            & """description"": ""Left.""}}}]; B [Prompt => ""x""]; "
            & Edges & " }");
         return Problems_Of (F, "P");
      end With_Edges;

      procedure Refused (Edges, Message, Label : String) is
         P : constant Problem_List := With_Edges (Edges);
      begin
         Assert_Count (P, 1, Label);
         Assert_Has (P, "/defs/P.synapse", Message, Label);
      end Refused;
   begin
      Assert_Count
        (With_Edges ("B -> A [Max_Iterations => 2, Max_Extensions => 1];"),
         0, "with Max_Iterations alone");
      Assert_Count
        (With_Edges
           ("A -> A [While_Decreasing => left, Max_Extensions => 100];"),
         0, "with While_Decreasing alone");
      Assert_Count
        (With_Edges
           ("A -> A [While_Decreasing => left, Max_Iterations => 2, "
            & "Max_Extensions => 1];"),
         0, "with both");
      Refused ("A -> B [Max_Extensions => 1];", Needs, "a forward edge");
      Refused
        ("A -> End [When => Done, Max_Extensions => 1];", Needs,
         "an edge to End");
      Assert_Has
        (With_Edges ("B -> A [Max_Extensions => 1];"), "/defs/P.synapse",
         "the edge back to 'A' needs Max_Iterations, so",
         "it bounds no cycle");
      Assert_Has
        (With_Edges ("B -> A [Max_Extensions => 1];"), "/defs/P.synapse",
         Needs, "and has no limit to extend");
      Refused
        ("B -> A [Max_Iterations => 2, Max_Extensions => 101];",
         "'Max_Extensions' is at most 100", "its value is checked");
   end Max_Extensions_Needs_A_Limit_On_The_Same_Edge;

   procedure Ask_And_Max_Extensions_Are_Not_On_The_Same_Edge
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      --  The text of a pipeline P of steps Implement and Review, with the
      --  edges Edges.
      function Text_Of (Edges : String) return String is
        ("Pipeline P { Implement [Prompt => ""x""]; Review [Prompt => "
         & """x""]; " & Edges & " }");

      function With_Edges (Edges : String) return Problem_List is
         F : Fake_Files.Fake_Files;
      begin
         Add_Sound_Files (F);
         F.Add_File ("/defs/P.synapse", Text_Of (Edges));
         return Problems_Of (F, "P");
      end With_Edges;

      Both : constant String :=
        "Implement -> Review; Review -> Implement [When => "
        & "Changes_Requested, Max_Iterations => 2, Max_Extensions => 1, "
        & "Ask => True];";
      Message : constant String :=
        "'Ask' and 'Max_Extensions' cannot be on the same edge: each asks a "
        & "person about the edge";
   begin
      Assert_Count
        (With_Edges ("Implement -> End [When => Blocked, Ask => True];"),
         0, "an Ask edge with When");
      Assert_Count
        (With_Edges ("Implement -> Review [Ask => True];"), 0,
         "an Ask edge without When");
      declare
         P : constant Problem_List := With_Edges (Both);
      begin
         Assert_Count (P, 1, "Ask with Max_Extensions");
         Assert_Has (P, "/defs/P.synapse", Message, "Ask with Max_Extensions");
         Assert
           (P.First_Element.Line = 1
            and then P.First_Element.Column =
                       Ada.Strings.Fixed.Index (Text_Of (Both), "Ask =>"),
            "at the Ask attribute's name: " & Describe (P));
      end;
   end Ask_And_Max_Extensions_Are_Not_On_The_Same_Edge;

   --  A step that runs the pipeline Child, and Child: a sound pair.
   procedure Add_Parent_And_Child (F : in out Fake_Files.Fake_Files) is
   begin
      F.Add_File
        ("/defs/Child.synapse",
         "Pipeline Child { Build [Prompt => ""Build it.""]; }");
      F.Add_File
        ("/defs/Parent.synapse",
         "Pipeline Parent { Run [Pipeline => Child, Prompt => ""Report.""];"
         & " }");
   end Add_Parent_And_Child;

   --  The problems of the pipeline P whose one step has the attributes
   --  Step_Attributes.
   function Problems_Of_Step (Step_Attributes : String) return Problem_List
   is
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      Add_Parent_And_Child (F);
      F.Add_File
        ("/defs/P.synapse",
         "Pipeline P { S [Prompt => ""x"", " & Step_Attributes & "]; }");
      return Problems_Of (F, "P");
   end Problems_Of_Step;

   procedure A_Pipeline_Step_Names_A_Pipeline (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      Add_Parent_And_Child (F);
      Assert_Count (Problems_Of (F, "Parent"), 0, "a sound child");

      declare
         Text : constant String :=
           "Pipeline P { S [Prompt => ""x"", Pipeline => Missing]; }";
         P    : Problem_List;
      begin
         F.Add_File ("/defs/P.synapse", Text);
         P := Problems_Of (F, "P");
         Assert_Count (P, 1, "a missing pipeline");
         Assert_Has
           (P, "/defs/P.synapse", "there is no pipeline named 'Missing'",
            "a missing pipeline");
         Assert
           (P.First_Element.Line = 1
            and then P.First_Element.Column =
                       Ada.Strings.Fixed.Index (Text, "Missing"),
            "at the value: " & Describe (P));
      end;

      Assert_Has
        (Problems_Of_Step ("Pipeline => Strict_Reviewer"), "/defs/P.synapse",
         "'Strict_Reviewer' is a system, not a pipeline", "a system");
   end A_Pipeline_Step_Names_A_Pipeline;

   procedure A_Child_Pipelines_Problems_Are_In_Its_File
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      Add_Parent_And_Child (F);
      F.Add_File
        ("/defs/Child.synapse",
         "Pipeline Child { Build [Prompt => ""Build it."", Colour => Red];"
         & " }");
      declare
         P : constant Problem_List := Problems_Of (F, "Parent");
      begin
         Assert_Count (P, 1, "the child's problem, once");
         Assert_Has
           (P, "/defs/Child.synapse", "Colour", "in the child's file");
      end;
   end A_Child_Pipelines_Problems_Are_In_Its_File;

   procedure A_Pipeline_That_Runs_Itself_Is_An_Error
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
      B : constant String :=
        "Pipeline B { Run_A [Prompt => ""x"", Pipeline => A]; }";
   begin
      Add_Sound_Files (F);
      F.Add_File
        ("/defs/A.synapse",
         "Pipeline A { Run_B [Prompt => ""x"", Pipeline => B]; }");
      F.Add_File ("/defs/B.synapse", B);
      declare
         P : constant Problem_List := Problems_Of (F, "A");
      begin
         Assert_Count (P, 1, "A and B run each other");
         Assert_Has
           (P, "/defs/B.synapse", "pipeline 'A' runs itself: A -> B -> A",
            "A and B run each other");
         Assert
           (P.First_Element.Line = 1
            and then P.First_Element.Column =
                       Ada.Strings.Fixed.Index (B, "A]"),
            "at the value: " & Describe (P));
      end;

      F.Add_File
        ("/defs/A.synapse",
         "Pipeline A { Again [Prompt => ""x"", Pipeline => A]; }");
      declare
         P : constant Problem_List := Problems_Of (F, "A");
      begin
         Assert_Count (P, 1, "A runs itself");
         Assert_Has
           (P, "/defs/A.synapse", "pipeline 'A' runs itself: A -> A",
            "A runs itself");
      end;
   end A_Pipeline_That_Runs_Itself_Is_An_Error;

   procedure On_Fail_Needs_A_Pipeline_And_Two_Outcomes
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Two : constant String :=
        "Outcomes => {""Built"": ""Built."", ""Child_Failed"": ""Failed.""}";
   begin
      Assert_Count
        (Problems_Of_Step ("Pipeline => Child, On_Fail => Continue, " & Two),
         0, "with Pipeline and two outcomes");

      declare
         Text : constant String :=
           "Pipeline P { S [Prompt => ""x"", On_Fail => Continue, " & Two
           & "]; }";
         F    : Fake_Files.Fake_Files;
         P    : Problem_List;
      begin
         Add_Sound_Files (F);
         F.Add_File ("/defs/P.synapse", Text);
         P := Problems_Of (F, "P");
         Assert_Count (P, 1, "without Pipeline");
         Assert_Has
           (P, "/defs/P.synapse", "'On_Fail' needs Pipeline on the same step",
            "without Pipeline");
         Assert
           (P.First_Element.Line = 1
            and then P.First_Element.Column =
                       Ada.Strings.Fixed.Index (Text, "On_Fail"),
            "at the name: " & Describe (P));
      end;

      declare
         Message : constant String :=
           "'On_Fail => Continue' needs at least two declared outcomes, so "
           & "that a failed child run can be reported with one of them";
         One     : constant Problem_List :=
           Problems_Of_Step
             ("Pipeline => Child, On_Fail => Continue, "
              & "Outcomes => {""Built"": ""Built.""}");
         None    : constant Problem_List :=
           Problems_Of_Step ("Pipeline => Child, On_Fail => Continue");
      begin
         Assert_Count (One, 1, "one declared outcome");
         Assert_Has (One, "/defs/P.synapse", Message, "one declared outcome");
         Assert_Count (None, 1, "no declared outcomes");
         Assert_Has (None, "/defs/P.synapse", Message, "no declared outcomes");
      end;
   end On_Fail_Needs_A_Pipeline_And_Two_Outcomes;

   --  The one problem in P is at the first Needle of Text.
   procedure Assert_At
     (P : Problem_List; Text, Needle, Label : String) is
   begin
      Assert
        (P.First_Element.Line = 1
         and then P.First_Element.Column =
                    Ada.Strings.Fixed.Index (Text, Needle),
         Label & ": at '" & Needle & "': " & Describe (P));
   end Assert_At;

   --  A `Pipeline` that chooses First when data.kind is "a", Second when it
   --  is "b", and Otherwise when it is neither.
   function Choice_Of (First, Second, Otherwise : String) return String is
     ("Pipeline => {""cases"": ["
      & "{""when"": {""=="": [{""var"": ""data.kind""}, ""a""]}, "
      & """pipeline"": """ & First & """}, "
      & "{""when"": {""=="": [{""var"": ""data.kind""}, ""b""]}, "
      & """pipeline"": """ & Second & """}], "
      & """else"": """ & Otherwise & """}");

   --  The text of the pipeline P whose one step has the `Pipeline` Choice
   --  and the attributes More.
   function Choosing_Text (Choice : String; More : String := "")
      return String is
     ("Pipeline P { S [Prompt => ""x"", " & Choice & More & "]; }");

   --  The problems of P, as Choosing_Text gives it, among the sound files,
   --  Child, and Other, which is the text Other_Text.
   function Problems_Of_Choice
     (Choice     : String; More : String := "";
      Other_Text : String :=
        "Pipeline Other { Build [Prompt => ""Build it.""]; }")
      return Problem_List
   is
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      Add_Parent_And_Child (F);
      F.Add_File ("/defs/Other.synapse", Other_Text);
      F.Add_File ("/defs/P.synapse", Choosing_Text (Choice, More));
      return Problems_Of (F, "P");
   end Problems_Of_Choice;

   --  P has one problem, which says Message at the start of the choice.
   procedure Assert_At_Choice (P : Problem_List; Message, Label : String) is
   begin
      Assert_Count (P, 1, Label);
      Assert_Has (P, "/defs/P.synapse", Message, Label);
      Assert
        (P.First_Element.Line = 1
         and then P.First_Element.Column =
                    Ada.Strings.Fixed.Index
                      ("Pipeline P { S [Prompt => ""x"", Pipeline => {", "=> {")
                    + 3,
         Label & ": at the value: " & Describe (P));
   end Assert_At_Choice;

   procedure Every_Pipeline_Of_A_Choice_Is_Followed
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Broken : constant String :=
        "Pipeline Other { Build [Prompt => ""Build it."", Colour => Red]; }";
   begin
      Assert_Count
        (Problems_Of_Choice (Choice_Of ("Child", "Other", "Other")), 0,
         "a sound choice of two pipelines");
      Assert_Count
        (Problems_Of_Choice (Choice_Of ("Child", "Child", "Other")), 0,
         "two cases that name the same pipeline");
      Assert_At_Choice
        (Problems_Of_Choice (Choice_Of ("Child", "Missing", "Other")),
         "there is no pipeline named 'Missing'", "missing in a case");
      Assert_At_Choice
        (Problems_Of_Choice (Choice_Of ("Child", "Other", "Missing")),
         "there is no pipeline named 'Missing'", "missing in else");
      Assert_At_Choice
        (Problems_Of_Choice (Choice_Of ("Strict_Reviewer", "Child", "Other")),
         "'Strict_Reviewer' is a system, not a pipeline", "a system");
      Assert_At_Choice
        (Problems_Of_Choice ("Pipeline => {""cases"": []}"),
         """cases"" is a list of at least one case",
         "a choice that is not sound is reported once and not followed");
      declare
         P : constant Problem_List :=
           Problems_Of_Choice
             (Choice_Of ("Other", "Child", "Other"), Other_Text => Broken);
      begin
         Assert_Count (P, 1, "a problem in a case's pipeline, once");
         Assert_Has
           (P, "/defs/Other.synapse", "Colour", "in that pipeline's file");
      end;
   end Every_Pipeline_Of_A_Choice_Is_Followed;

   procedure A_Case_That_Leads_Back_Is_An_Error (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Back : constant String :=
        "Pipeline Other { Again [Prompt => ""x"", Pipeline => P]; }";
      P    : constant Problem_List :=
        Problems_Of_Choice
          (Choice_Of ("Child", "Other", "Child"), Other_Text => Back);
   begin
      Assert_At_Choice
        (Problems_Of_Choice (Choice_Of ("P", "Child", "Other")),
         "pipeline 'P' runs itself: P -> P", "a case that names P itself");
      Assert_Count (P, 1, "a case whose pipeline runs P");
      Assert_Has
        (P, "/defs/Other.synapse",
         "pipeline 'P' runs itself: P -> Other -> P",
         "a case whose pipeline runs P");
      Assert_At (P, Back, "P]", "a case whose pipeline runs P");
   end A_Case_That_Leads_Back_Is_An_Error;

   procedure On_Fail_Continue_Goes_With_A_Choice
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert_Count
        (Problems_Of_Choice
           (Choice_Of ("Child", "Other", "Child"),
            ", On_Fail => Continue, Outcomes => {""Built"": ""Built."", "
            & """Child_Failed"": ""Failed.""}"),
         0, "a choice with On_Fail => Continue and two outcomes");
   end On_Fail_Continue_Goes_With_A_Choice;

   procedure A_Case_That_Can_Never_Run_Is_A_Warning
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      Always : constant String := "{""=="": [1, 1]}";
      Reads  : constant String := "{""=="": [{""var"": ""data.kind""}, 1]}";

      --  Two cases, Child when First and Other when Second.
      function Two_Cases (First, Second : String) return String is
        ("Pipeline => {""cases"": [{""when"": " & First
         & ", ""pipeline"": ""Child""}, {""when"": " & Second
         & ", ""pipeline"": ""Other""}], ""else"": ""Other""}");

      function Advice_On (Choice : String) return Problem_List is
         F : Fake_Files.Fake_Files;
      begin
         F.Add_File ("/defs/P.synapse", Choosing_Text (Choice));
         return Advise (Definitions.Load (F, Defs_Roots).Definitions, "P");
      end Advice_On;
   begin
      Assert_At_Choice
        (Advice_On (Two_Cases (Always, Reads)),
         "step 'S': case 1 is always true, so the cases after it never run",
         "an always true first case");
      Assert_Count
        (Problems_Of_Choice (Two_Cases (Always, Reads)), 0,
         "which is no error");
      Assert_Count
        (Advice_On (Two_Cases (Reads, Always)), 0, "an always true last case");
      Assert_Count
        (Advice_On (Choice_Of ("Child", "Child", "Other")), 0,
         "two cases that name one pipeline");
   end A_Case_That_Can_Never_Run_Is_A_Warning;

   --  A field declaration as Field writes it, but required.
   function Required_Field (Name : String) return String is
     ("""" & Name & """: {""type"": ""string"", ""description"": ""A "
      & Name & "."", ""required"": true}");

   --  An attribute `Data` or `Input`, Key, that declares Fields.
   function Fields_In (Key, Fields : String) return String is
     (Key & " => {""fields"": {" & Fields & "}}");

   --  A step S that runs Needs_Note when data.kind is "a", else Needs_Plan.
   Choosing : constant String :=
     "S [Prompt => ""x"", Pipeline => {""cases"": ["
     & "{""when"": {""=="": [{""var"": ""data.kind""}, ""a""]}, "
     & """pipeline"": ""Needs_Note""}], ""else"": ""Needs_Plan""}]; ";

   --  Every field S and its two pipelines need.
   All_Needed : constant String :=
     Field ("kind") & ", " & Field ("note") & ", " & Field ("plan");

   --  The problems of the pipeline P, which is Text, among Needs_Note, whose
   --  Input requires note and may have extra, Needs_Plan, whose Input
   --  requires plan, and Child.
   function Problems_Of_Giving (Text : String) return Problem_List is
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      Add_Parent_And_Child (F);
      F.Add_File
        ("/defs/Needs_Note.synapse",
         "Pipeline Needs_Note ["
         & Fields_In ("Input", Required_Field ("note") & ", "
                      & Field ("extra"))
         & "] { Build [Prompt => ""x""]; }");
      F.Add_File
        ("/defs/Needs_Plan.synapse",
         "Pipeline Needs_Plan ["
         & Fields_In ("Input", Required_Field ("plan"))
         & "] { Build [Prompt => ""x""]; }");
      F.Add_File ("/defs/P.synapse", Text);
      return Problems_Of (F, "P");
   end Problems_Of_Giving;

   --  Text has one problem, which says Message at the start of the choice.
   procedure Assert_Lacks (Text, Message, Label : String) is
      P : constant Problem_List := Problems_Of_Giving (Text);
   begin
      Assert_Count (P, 1, Label);
      Assert_Has (P, "/defs/P.synapse", Message, Label);
      Assert_At (P, Text, "{""cases""", Label);
   end Assert_Lacks;

   procedure A_First_Choosing_Step_Is_Given_The_Input
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      function With_Input (Fields : String) return String is
        ("Pipeline P [" & Fields_In ("Input", Fields) & "] { " & Choosing
         & "}");
   begin
      Assert_Count
        (Problems_Of_Giving (With_Input (All_Needed)), 0,
         "Input has every field, and an optional one is not needed");
      Assert_Lacks
        (With_Input (Field ("note") & ", " & Field ("plan")),
         "a case of step 'S' reads the data field 'kind', which the "
         & "pipeline's Input does not declare", "a field a case reads");
      Assert_Lacks
        (With_Input (Field ("kind") & ", " & Field ("plan")),
         "pipeline 'Needs_Note' needs the input field 'note', which the "
         & "pipeline's Input does not declare", "a case's pipeline");
      Assert_Lacks
        (With_Input (Field ("kind") & ", " & Field ("note")),
         "pipeline 'Needs_Plan' needs the input field 'plan', which the "
         & "pipeline's Input does not declare", "the else pipeline");
      Assert_Count
        (Problems_Of_Giving ("Pipeline P { " & Choosing & "}"), 0,
         "without Input nothing is known");
      Assert_Count
        (Problems_Of_Giving
           ("Pipeline P [" & Fields_In ("Input", Field ("kind"))
            & "] { S [Prompt => ""x"", Pipeline => Needs_Note]; }"),
         0, "a single Pipeline is not checked");
   end A_First_Choosing_Step_Is_Given_The_Input;

   procedure A_Choosing_Step_Is_Given_The_Step_Before_It
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Lacking : constant String :=
        Fields_In ("Data", Field ("note") & ", " & Field ("plan"));
      Message : constant String :=
        "a case of step 'S' reads the data field 'kind', which step 'A' "
        & "does not declare";

      --  P: the step A with the attributes More, then Between, S and Edges.
      function After_A
        (More : String; Between, Edges : String := "") return String is
        ("Pipeline P { A [Prompt => ""x""" & More & "]; " & Between
         & Choosing & Edges & "}");

      Two_Words : constant String :=
        ", " & Lacking
        & ", Outcomes => {""Done"": ""Done."", ""Stuck"": ""Stuck.""}";
   begin
      Assert_Lacks (After_A (", " & Lacking), Message, "A lacks kind");
      Assert_Count
        (Problems_Of_Giving
           (After_A
              (", " & Lacking & ", Outcomes => {""Done"": {"
               & """description"": ""Done."", ""data"": {" & Field ("kind")
               & "}}}")),
         0, "a field in an outcome's data is declared");
      Assert_Count
        (Problems_Of_Giving (After_A ("")), 0, "A declares no data");
      Assert_Lacks
        (After_A
           (", " & Lacking & ", On_Fail => H",
            Between => "H [Prompt => ""x""]; "),
         Message, "a handler between them is not in the step order");

      Assert_Count
        (Problems_Of_Giving
           (After_A
              (Two_Words,
               Edges => "A -> End [When => Done]; A -> End [When => Stuck]; ")),
         0, "every outcome is routed elsewhere");
      Assert_Count
        (Problems_Of_Giving (After_A (", " & Lacking, Edges => "A -> End; ")),
         0, "an edge that is always taken leads elsewhere");
      Assert_Lacks
        (After_A (Two_Words, Edges => "A -> End [When => Done]; "),
         Message, "one outcome is not routed");
      Assert_Lacks
        (After_A
           (Two_Words,
            Edges =>
              "A -> End [When => Done]; "
              & "A -> A [When => Stuck, Max_Iterations => 2]; "),
         Message, "an edge with a limit is passed over in the end");
   end A_Choosing_Step_Is_Given_The_Step_Before_It;

   procedure A_Choosing_Step_Is_Given_What_Its_Edges_Bring
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Lacking : constant String :=
        Fields_In ("Data", Field ("note") & ", " & Field ("plan"));
   begin
      Assert_Lacks
        ("Pipeline P { A [Prompt => ""x"", " & Lacking & "]; "
         & "B [Prompt => ""x"", " & Fields_In ("Data", All_Needed) & "]; "
         & Choosing & "A -> S; B -> S; }",
         "a case of step 'S' reads the data field 'kind', which step 'A' "
         & "does not declare", "only the step that lacks it is named");
      Assert_Lacks
        ("Pipeline P { A [Prompt => ""x"", " & Lacking & "]; " & Choosing
         & "A -> S; }",
         "which step 'A' does not declare",
         "a step before S with an edge to it is looked at once");
   end A_Choosing_Step_Is_Given_What_Its_Edges_Bring;

   --  The design's example: a pipeline whose handler Diagnose catches every
   --  step's failure, and leads back into the run or to End.
   Build_Feature : constant String :=
     "Pipeline Build_Feature [On_Fail => Diagnose] {"
     & " Implement [Agent => Developer, Harness => Claude, Prompt => ""x""];"
     & " Build [Pipeline => Child, On_Fail => Continue, Harness => Claude,"
     & " Prompt => ""x"", Outcomes => {""Built"": ""Built."","
     & " ""Child_Failed"": ""Failed.""}];"
     & " Diagnose [Harness => Claude, Prompt => ""Find out why."","
     & " Outcomes => {""Fixed"": ""Fixed."", ""Gave_Up"": ""Gave up.""}];"
     & " Diagnose -> Implement [When => Fixed, Max_Iterations => 2];"
     & " Diagnose -> End [When => Gave_Up, Ask => True]; }";

   --  The problems of the pipeline P written as Text, among the sound files.
   function Problems_Of_Text (Text : String) return Problem_List is
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      Add_Parent_And_Child (F);
      F.Add_File ("/defs/P.synapse", Text);
      return Problems_Of (F, "P");
   end Problems_Of_Text;

   procedure A_Handler_Named_By_On_Fail_Is_Accepted
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      F : Fake_Files.Fake_Files;
   begin
      Add_Sound_Files (F);
      Add_Parent_And_Child (F);
      F.Add_File ("/defs/Build_Feature.synapse", Build_Feature);
      Assert_Count
        (Problems_Of (F, "Build_Feature"), 0, "the design's example");
      Assert_Count
        (Problems_Of_Text
           ("Pipeline P { Diagnose [Prompt => ""x""];"
            & " Build [Prompt => ""x"", On_Fail => Diagnose]; }"),
         0, "a handler declared before the step");
      Assert_Count
        (Problems_Of_Text
           ("Pipeline P { Build [Prompt => ""x"", On_Fail => Diagnose];"
            & " Diagnose [Prompt => ""x""]; Diagnose -> End; }"),
         0, "a step name needs no Pipeline and no outcomes; -> End no bound");
   end A_Handler_Named_By_On_Fail_Is_Accepted;

   procedure On_Fail_Must_Name_A_Step (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      On_Step : constant String :=
        "Pipeline P { S [Prompt => ""x"", On_Fail => Missing]; }";
      On_Pipeline : constant String :=
        "Pipeline P [On_Fail => Missing] { S [Prompt => ""x""]; }";
   begin
      for Text of Text_Pair'(To_Unbounded_String (On_Step),
                             To_Unbounded_String (On_Pipeline))
      loop
         declare
            P : constant Problem_List := Problems_Of_Text (To_String (Text));
         begin
            Assert_Count (P, 1, To_String (Text));
            Assert_Has
              (P, "/defs/P.synapse", "there is no step named 'Missing'",
               To_String (Text));
            Assert_At (P, To_String (Text), "Missing", To_String (Text));
         end;
      end loop;

      Assert_Has
        (Problems_Of_Text
           ("Pipeline P { S [Prompt => ""x"", On_Fail => Continue]; }"),
         "/defs/P.synapse", "'On_Fail' needs Pipeline on the same step",
         "Continue still needs a Pipeline");
   end On_Fail_Must_Name_A_Step;

   procedure A_Handler_Cannot_Have_On_Fail (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Chained : constant String :=
        "Pipeline P { S [Prompt => ""x"", On_Fail => Diagnose];"
        & " Diagnose [Prompt => ""x"", On_Fail => Other];"
        & " Other [Prompt => ""x""]; }";
      Itself : constant String :=
        "Pipeline P { S [Prompt => ""x""];"
        & " Diagnose [Prompt => ""x"", On_Fail => Diagnose]; }";
      Message : constant String :=
        "step 'Diagnose' is a handler, so it cannot have 'On_Fail': a "
        & "handler that fails fails the run";
   begin
      declare
         P : constant Problem_List := Problems_Of_Text (Chained);
      begin
         Assert_Count (P, 1, "a handler with its own On_Fail");
         Assert_Has (P, "/defs/P.synapse", Message, "a handler's On_Fail");
         Assert_At (P, Chained, "On_Fail => Other", "a handler's On_Fail");
      end;
      declare
         P : constant Problem_List := Problems_Of_Text (Itself);
      begin
         Assert_Count (P, 1, "a step naming itself");
         Assert_Has (P, "/defs/P.synapse", Message, "a step naming itself");
      end;
   end A_Handler_Cannot_Have_On_Fail;

   procedure No_Edge_Leads_Into_A_Handler (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Text : constant String :=
        "Pipeline P { A [Prompt => ""x"", On_Fail => Diagnose];"
        & " Diagnose [Prompt => ""x""]; A -> Diagnose; }";
      P    : constant Problem_List := Problems_Of_Text (Text);
   begin
      Assert_Count (P, 1, "an edge into a handler");
      Assert_Has
        (P, "/defs/P.synapse",
         "step 'Diagnose' is a handler, reached only by a failure, so no "
         & "edge can lead to it", "an edge into a handler");
      Assert_At (P, Text, "Diagnose;", "an edge into a handler");
   end No_Edge_Leads_Into_A_Handler;

   procedure An_Edge_From_A_Handler_To_A_Step_Is_Bounded
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Text : constant String :=
        "Pipeline P { Implement [Prompt => ""x"", On_Fail => Diagnose];"
        & " Diagnose [Prompt => ""x""]; Diagnose -> Implement; }";
      P    : constant Problem_List := Problems_Of_Text (Text);
   begin
      Assert_Count (P, 1, "an unbounded edge from a handler, reported once");
      Assert_Has
        (P, "/defs/P.synapse",
         "the edge from the handler 'Diagnose' to 'Implement' needs "
         & "Max_Iterations, so that a step that fails again cannot loop for "
         & "ever", "an unbounded edge from a handler");
      Assert_At (P, Text, "Diagnose -> Implement", "at the edge's source");
   end An_Edge_From_A_Handler_To_A_Step_Is_Bounded;

   procedure A_Pipeline_Needs_A_Step_That_Is_Not_A_Handler
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Text : constant String :=
        "Pipeline P [On_Fail => S] { S [Prompt => ""x""]; }";
      P    : constant Problem_List := Problems_Of_Text (Text);
   begin
      Assert_Count (P, 1, "only a handler");
      Assert_Has
        (P, "/defs/P.synapse",
         "a pipeline needs at least one step that is not a handler",
         "only a handler");
      Assert_At (P, Text, "P [", "at the pipeline's name");
   end A_Pipeline_Needs_A_Step_That_Is_Not_A_Handler;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Validation");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Sound_Pipeline_Has_No_Problems'Access,
         "A sound pipeline has no problems");
      Register_Routine
        (T, The_Pipeline_Must_Exist_And_Be_A_Pipeline'Access,
         "The pipeline must exist and be a pipeline");
      Register_Routine
        (T, Attributes_Are_Checked_In_Every_Definition'Access,
         "Attributes are checked in every definition");
      Register_Routine
        (T, Skill_On_A_Step_Is_An_Unknown_Attribute'Access,
         "Skill on a step is an unknown attribute");
      Register_Routine
        (T, A_Steps_Prompt_Names_A_Prompt_Definition'Access,
         "A step's Prompt names a Prompt definition");
      Register_Routine
        (T, An_Agents_Prompt_Names_A_Prompt_Definition'Access,
         "An agent's Prompt names a Prompt definition");
      Register_Routine
        (T, A_Prompt_Naming_No_Definition_Is_An_Error_At_The_Name'Access,
         "A Prompt naming no definition is an error at the name");
      Register_Routine
        (T, A_Prompt_And_An_Agent_Are_Not_Mistaken'Access,
         "A Prompt naming an agent, and an Agent naming a prompt, say so");
      Register_Routine
        (T, A_Prompt_Naming_A_Failed_File_Gives_The_Reason'Access,
         "A Prompt naming a file that failed to load gives the reason");
      Register_Routine
        (T, A_Prompts_Own_Attributes_Are_Checked'Access,
         "A prompt's own attributes are checked");
      Register_Routine
        (T, A_Pipelines_Description_Is_Accepted_Its_Harness_Is_Not'Access,
         "A pipeline's Description is accepted, its Harness is not");
      Register_Routine
        (T, References_Name_What_They_Should'Access,
         "References name what they should");
      Register_Routine
        (T, A_Reference_To_A_Failed_Definition_Says_Why'Access,
         "A reference to a failed definition says why");
      Register_Routine
        (T, A_System_Cannot_Refer_To_A_System'Access,
         "A system cannot refer to a system");
      Register_Routine
        (T, A_Step_Needs_Instructions_From_Somewhere'Access,
         "A step needs instructions from somewhere");
      Register_Routine
        (T, Every_Step_Needs_A_Harness'Access,
         "Every step needs a harness");
      Register_Routine
        (T, A_Guard_Must_Be_A_Rule_That_Can_Run'Access,
         "A guard must be a rule that can run");
      Register_Routine
        (T, A_Shared_System_Is_Checked_Once'Access,
         "A shared system is checked once");
      Register_Routine
        (T, Edges_Join_Steps_And_Cycles_Are_Bounded'Access,
         "Edges join steps and cycles are bounded");
      Register_Routine
        (T, Steps_Are_Declared_Once_And_A_Pipeline_Has_One'Access,
         "Steps are declared once and a pipeline has one");
      Register_Routine
        (T, An_Edge_To_End_Needs_No_Step_And_No_Bound'Access,
         "An edge to End needs no step and no bound");
      Register_Routine
        (T, A_Step_That_Declares_Outcomes_Is_Held_To_Them'Access,
         "A step that declares outcomes is held to them");
      Register_Routine
        (T, Outcomes_Come_From_The_Step_Else_Its_System'Access,
         "Outcomes come from the step, else its system");
      Register_Routine
        (T, A_Step_Without_Outcomes_Is_Not_Held_To_Any'Access,
         "A step without outcomes is not held to any");
      Register_Routine
        (T, Advice_Names_A_Step_That_Tests_Outcomes_It_Never_Declared'Access,
         "Advice names a step that tests outcomes it never declared");
      Register_Routine
        (T,
         A_Data_Field_In_A_Steps_Data_And_An_Outcomes_Data_Is_An_Error'Access,
         "A data field in both a step's Data and an outcome's data is an "
         & "error");
      Register_Routine
        (T, A_Guard_Reading_An_Undeclared_Data_Field_Is_An_Error'Access,
         "A guard reading an undeclared data field is an error");
      Register_Routine
        (T, A_Guard_Reading_An_Outcomes_Data_Field_Is_Accepted'Access,
         "A guard reading an outcome's data field is accepted");
      Register_Routine
        (T, A_Step_Without_Data_Is_Not_Checked_For_Its_Guards'Access,
         "A step without Data is not checked for the fields its guards "
         & "read");
      Register_Routine
        (T, A_Step_Naming_An_Undeclared_Data_Field_Is_An_Error'Access,
         "A step naming an undeclared data field is an error");
      Register_Routine
        (T, An_Outcome_Naming_An_Undeclared_Data_Field_Is_An_Error'Access,
         "An outcome naming an undeclared data field is an error");
      Register_Routine
        (T, A_Step_Naming_A_Field_Without_A_Pipeline_Data_Is_An_Error'Access,
         "A step naming a field without a pipeline Data is an error");
      Register_Routine
        (T, An_Inline_Field_Under_A_Declared_Name_Is_An_Error'Access,
         "An inline field under a declared name is an error");
      Register_Routine
        (T,
         An_Inline_Outcome_Field_Under_A_Declared_Name_Is_An_Error'Access,
         "An inline outcome field under a declared name is an error");
      Register_Routine
        (T, A_Guard_May_Read_A_Field_That_Came_From_A_Name'Access,
         "A guard may read a field that came from a name");
      Register_Routine
        (T,
         A_Name_In_Both_A_Steps_Data_And_An_Outcomes_Data_Is_An_Error'Access,
         "A name in both a step's Data and an outcome's data is an error");
      Register_Routine
        (T,
         A_Pipeline_Without_Data_And_Inline_Steps_Are_Checked_As_Before'Access,
         "A pipeline without Data and steps with inline Data are checked as "
         & "before");
      Register_Routine
        (T, A_Declared_Data_Field_No_Step_Names_Is_A_Warning'Access,
         "A declared data field no step names is a warning");
      Register_Routine
        (T, A_Declared_Data_Field_A_System_Names_Is_Not_A_Warning'Access,
         "A declared data field a system names is not a warning");
      Register_Routine
        (T, While_Decreasing_Needs_A_Required_Integer_On_A_Self_Edge'Access,
         "While_Decreasing needs a required integer on a self edge");
      Register_Routine
        (T, Max_Extensions_Needs_A_Limit_On_The_Same_Edge'Access,
         "Max_Extensions needs a limit on the same edge");
      Register_Routine
        (T, Ask_And_Max_Extensions_Are_Not_On_The_Same_Edge'Access,
         "Ask and Max_Extensions are not on the same edge");
      Register_Routine
        (T, A_Pipeline_Step_Names_A_Pipeline'Access,
         "A pipeline step names a pipeline");
      Register_Routine
        (T, A_Child_Pipelines_Problems_Are_In_Its_File'Access,
         "A child pipeline's problems are in its file");
      Register_Routine
        (T, A_Pipeline_That_Runs_Itself_Is_An_Error'Access,
         "A pipeline that runs itself is an error");
      Register_Routine
        (T, On_Fail_Needs_A_Pipeline_And_Two_Outcomes'Access,
         "On_Fail needs a pipeline and two outcomes");
      Register_Routine
        (T, A_Handler_Named_By_On_Fail_Is_Accepted'Access,
         "A handler named by On_Fail is accepted");
      Register_Routine
        (T, On_Fail_Must_Name_A_Step'Access, "On_Fail must name a step");
      Register_Routine
        (T, A_Handler_Cannot_Have_On_Fail'Access,
         "A handler cannot have On_Fail");
      Register_Routine
        (T, No_Edge_Leads_Into_A_Handler'Access,
         "No edge leads into a handler");
      Register_Routine
        (T, An_Edge_From_A_Handler_To_A_Step_Is_Bounded'Access,
         "An edge from a handler to a step is bounded");
      Register_Routine
        (T, A_Pipeline_Needs_A_Step_That_Is_Not_A_Handler'Access,
         "A pipeline needs a step that is not a handler");
      Register_Routine
        (T, Every_Pipeline_Of_A_Choice_Is_Followed'Access,
         "Every pipeline of a choice is followed");
      Register_Routine
        (T, A_Case_That_Leads_Back_Is_An_Error'Access,
         "A case that leads back is an error");
      Register_Routine
        (T, On_Fail_Continue_Goes_With_A_Choice'Access,
         "On_Fail => Continue goes with a choice");
      Register_Routine
        (T, A_Case_That_Can_Never_Run_Is_A_Warning'Access,
         "A case that can never run is a warning");
      Register_Routine
        (T, A_First_Choosing_Step_Is_Given_The_Input'Access,
         "A first choosing step is given the Input");
      Register_Routine
        (T, A_Choosing_Step_Is_Given_The_Step_Before_It'Access,
         "A choosing step is given the step before it");
      Register_Routine
        (T, A_Choosing_Step_Is_Given_What_Its_Edges_Bring'Access,
         "A choosing step is given what its edges bring");
      Register_Routine
        (T, A_Guard_In_Patterns_Is_Held_To_The_Step'Access,
         "A guard in patterns is held to the step it leaves");
   end Register_Tests;

end Synapse.Pipeline.Validation.Tests;
