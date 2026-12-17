with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.JSON;
with Synapse.Core.Optional_Text;
with Synapse.Core.Text_Lists;
with Synapse.Pipeline.Child_Runs;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.States;

package body Synapse.Pipeline.Prompts.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   package JSON renames Synapse.Core.JSON;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   function Has (Text, Part : String) return Boolean is
     (Ada.Strings.Fixed.Index (Text, Part) > 0);

   procedure A_Prompt_Is_Role_Assignment_Input_And_The_Contract
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Text : constant String :=
        Build
          (Role            => "You review.",
           Assignment      => "Review it.",
           Pipeline        => "P",
           Step            => "Review",
           Initial_Input   => JSON.Parse ("{""n"":1}").Item,
           Previous_Output => JSON.Parse ("{""outcome"":""Done""}").Item);
   begin
      Assert
        (Has (Text, "You review." & LF & LF & "Review it." & LF & LF
                    & "You are running as the step Review"),
         "role, assignment, then who it is");
      Assert (Has (Text, "started with this input:" & LF & "{""n"":1}"),
              "the input");
      Assert
        (Has (Text, "reported this result:" & LF & "{""outcome"":""Done""}"),
         "what came before");
      Assert
        (Has (Text, """outcome"": ""<one word>""")
         and then Has (Text, "`outcome` is one word naming what actually "
                             & "happened, never empty."),
         "with no outcomes declared the outcome is a free word");
   end A_Prompt_Is_Role_Assignment_Input_And_The_Contract;

   procedure The_Parts_Tell_What_The_Author_Wrote_From_What_Is_Added
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Part_Vectors.Vector :=
        Parts
          (Role            => "You review.",
           Assignment      => "Review it.",
           Pipeline        => "P",
           Step            => "Review",
           Initial_Input   => JSON.Parse ("{""n"":1}").Item,
           Previous_Output => JSON.Parse ("{""outcome"":""Done""}").Item);
   begin
      Assert
        (Natural (Made.Length) = 6
         and then Made (1).Kind = Role_Part
         and then Made (2).Kind = Assignment_Part
         and then Made (3).Kind = Protocol_Part
         and then Made (4).Kind = Input_Part
         and then Made (5).Kind = Previous_Part
         and then Made (6).Kind = Contract_Part,
         "every part there is, in the order the prompt has them");
      Assert
        (To_String (Made (1).Text) = "You review."
         and then To_String (Made (2).Text) = "Review it.",
         "the first two are the author's words, as they are");
      Assert
        (Text_Of (Made) =
         Build
           (Role            => "You review.",
            Assignment      => "Review it.",
            Pipeline        => "P",
            Step            => "Review",
            Initial_Input   => JSON.Parse ("{""n"":1}").Item,
            Previous_Output => JSON.Parse ("{""outcome"":""Done""}").Item),
         "and the prompt is what the parts make");
      Assert
        (Natural
           (Parts
              (Role            => "",
               Assignment      => "Do it.",
               Pipeline        => "P",
               Step            => "A",
               Initial_Input   => JSON.Null_Value,
               Previous_Output => JSON.Null_Value).Length) = 3,
         "a part that is empty is left out: assignment, protocol, contract");
   end The_Parts_Tell_What_The_Author_Wrote_From_What_Is_Added;

   procedure An_Interactive_Prompt_Says_A_Person_Can_Answer
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Headless    : constant String :=
        Build
          (Role            => "You review.",
           Assignment      => "Review it.",
           Pipeline        => "P",
           Step            => "Review",
           Initial_Input   => JSON.Null_Value,
           Previous_Output => JSON.Null_Value,
           Answering       => Prompts.Nobody);
      Interactive : constant String :=
        Build
          (Role            => "You review.",
           Assignment      => "Review it.",
           Pipeline        => "P",
           Step            => "Review",
           Initial_Input   => JSON.Null_Value,
           Previous_Output => JSON.Null_Value,
           Answering       => In_Terminal);
      Nobody      : constant String :=
        "Nobody is available to answer questions, so make reasonable "
        & "decisions and carry on.";
      Where       : constant Natural :=
        Ada.Strings.Fixed.Index (Headless, Nobody);
   begin
      Assert (Where > 0, "the headless prompt says nobody is available");
      Assert
        (not Has (Interactive, "Nobody is available")
         and then Has (Interactive, "A person can answer in this terminal."),
         "the interactive one says a person can answer");
      Assert
        (Interactive =
         Headless (Headless'First .. Where - 1)
         & "A person can answer in this terminal. When you need a decision "
         & "or a permission that you cannot reasonably make yourself, ask in "
         & "plain text and wait for the answer, and give the reply below "
         & "only when you are done, never with a question. If you are "
         & "stuck, cannot finish, or a command was denied, do not end with "
         & "an outcome that says so while the person can help: say what "
         & "stopped you and what you need, ask in plain text, wait, and "
         & "carry on from the answer. A message that tells you to stop and "
         & "explain to the user means: explain it here and wait. Report such "
         & "an outcome only when the person tells you to stop."
         & Headless (Where + Nobody'Length .. Headless'Last),
         "and everything else, the contract included, is the same");
   end An_Interactive_Prompt_Says_A_Person_Can_Answer;

   procedure A_Step_That_May_Ask_Is_Told_To_Ask_With_A_Question
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Headless : constant String :=
        Build
          (Role            => "You review.",
           Assignment      => "Review it.",
           Pipeline        => "P",
           Step            => "Review",
           Initial_Input   => JSON.Null_Value,
           Previous_Output => JSON.Null_Value,
           Answering       => Prompts.Nobody);
      Asking   : constant String :=
        Build
          (Role            => "You review.",
           Assignment      => "Review it.",
           Pipeline        => "P",
           Step            => "Review",
           Initial_Input   => JSON.Null_Value,
           Previous_Output => JSON.Null_Value,
           Answering       => By_Question);
      Nobody   : constant String :=
        "Nobody is available to answer questions, so make reasonable "
        & "decisions and carry on.";
      Where    : constant Natural :=
        Ada.Strings.Fixed.Index (Headless, Nobody);
   begin
      Assert (Where > 0, "the headless prompt says nobody is available");
      Assert
        (Asking =
         Headless (Headless'First .. Where - 1)
         & "When you need a person (a decision only they can make, an answer "
         & "to a question, or a command the permission system denied), do "
         & "not guess and do not end with an outcome that says you are "
         & "blocked: answer with {""question"": ""<text>""} instead of the "
         & "reply below. Say what you were doing, what stopped you and what "
         & "you need; for a denied command give the exact command. The run "
         & "waits for the answer and then continues this conversation. Give "
         & "the reply below only when you are done."
         & Headless (Where + Nobody'Length .. Headless'Last),
         "the protocol says to ask with a question, and everything else, the "
         & "contract included, is the same; got: " & Asking);
   end A_Step_That_May_Ask_Is_Told_To_Ask_With_A_Question;

   procedure Declared_Outcomes_Replace_The_Free_Word
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Text : constant String :=
        Build
          (Role            => "",
           Assignment      => "Review it.",
           Pipeline        => "P",
           Step            => "Review",
           Initial_Input   => JSON.Null_Value,
           Previous_Output => JSON.Null_Value,
           Outcomes        =>
             JSON.Parse
               ("{""Approved"": ""It is fine."", ""Rejected"": ""It is not.""}")
               .Item);
   begin
      Assert
        (Has (Text, """outcome"": ""<one of the outcomes below>"""),
         "the shape says to choose");
      Assert
        (Has (Text, "- Approved: It is fine." & LF
                    & "- Rejected: It is not." & LF),
         "each word with what it means, in the order declared");
      Assert
        (not Has (Text, "<one word>")
         and then Has (Text, "`summary` says what you did, for a person."),
         "the free word is gone and the rest of the contract stays");
   end Declared_Outcomes_Replace_The_Free_Word;

   --  The design's example: a required task_id and an optional
   --  instructions, each with its description.
   Two_Fields : constant String :=
     "{""fields"": {"
     & """task_id"": {""type"": ""string"", ""required"": true, "
     & """description"": ""The id of the Synapse Vault task note to "
     & "implement, such as synapse-067.""}, "
     & """instructions"": {""type"": ""string"", "
     & """description"": ""Extra requirements for this run only, in plain "
     & "words.""}}}";

   --  The input part of a prompt for Given under the declaration Declared.
   function Input_Text (Declared, Given : String) return String is
      Made : constant Part_Vectors.Vector :=
        Parts
          (Role            => "",
           Assignment      => "",
           Pipeline        => "P",
           Step            => "Implement",
           Initial_Input   => JSON.Parse (Given).Item,
           Previous_Output => JSON.Null_Value,
           Declared_Input  => JSON.Parse (Declared).Item);
   begin
      for Item of Made loop
         if Item.Kind = Input_Part then
            return To_String (Item.Text);
         end if;
      end loop;
      return "";
   end Input_Text;

   procedure A_Declared_Input_Is_Written_As_A_List_With_Descriptions
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Text : constant String :=
        Build
          (Role            => "",
           Assignment      => "",
           Pipeline        => "P",
           Step            => "Implement",
           Initial_Input   => JSON.Parse
             ("{""task_id"": ""synapse-067""}").Item,
           Previous_Output => JSON.Null_Value,
           Declared_Input  => JSON.Parse (Two_Fields).Item);
   begin
      Assert
        (Has (Text,
              LF & LF & "The pipeline was started with this input:" & LF
              & "- task_id: synapse-067" & LF
              & "  The id of the Synapse Vault task note to implement, "
              & "such as synapse-067." & LF
              & "- instructions: (not given)" & LF
              & "  Extra requirements for this run only, in plain words."
              & LF & LF),
         "the design's example, exactly");
      Assert
        (not Has (Text, "{""task_id"""),
         "the raw JSON is not written as well");
   end A_Declared_Input_Is_Written_As_A_List_With_Descriptions;

   procedure A_Field_Not_Given_Says_Not_Given
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert
        (Input_Text (Two_Fields, "{}") =
         "The pipeline was started with this input:" & LF
         & "- task_id: (not given)" & LF
         & "  The id of the Synapse Vault task note to implement, "
         & "such as synapse-067." & LF
         & "- instructions: (not given)" & LF
         & "  Extra requirements for this run only, in plain words.",
         "every declared field is listed, given or not");
      Assert
        (Has (Input_Text (Two_Fields, "null"), "- task_id: (not given)"),
         "no input at all lists the fields as not given");
   end A_Field_Not_Given_Says_Not_Given;

   procedure A_List_Is_One_Item_Per_Line (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Declared : constant String :=
        "{""fields"": {"
        & """tags"": {""type"": ""list"", ""items"": ""string"", "
        & """description"": ""Tags.""}, "
        & """files"": {""type"": ""list"", ""items"": {""fields"": "
        & "{""path"": {""type"": ""string"", ""description"": ""A path.""}}}, "
        & """description"": ""Files.""}}}";
   begin
      Assert
        (Input_Text
           (Declared,
            "{""tags"": [""a"", ""b c""], "
            & """files"": [{""path"": ""x.adb""}]}") =
         "The pipeline was started with this input:" & LF
         & "- tags:" & LF
         & "  - a" & LF
         & "  - b c" & LF
         & "  Tags." & LF
         & "- files:" & LF
         & "  - {""path"":""x.adb""}" & LF
         & "  Files.",
         "strings as they are, an item with fields as compact JSON");
   end A_List_Is_One_Item_Per_Line;

   procedure An_Integer_And_A_Boolean_Are_Written_As_JSON
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Declared : constant String :=
        "{""fields"": {"
        & """count"": {""type"": ""integer"", ""description"": ""How many.""},"
        & """dry"": {""type"": ""boolean"", ""description"": ""Dry run.""}}}";
   begin
      Assert
        (Input_Text (Declared, "{""count"": 3, ""dry"": false}") =
         "The pipeline was started with this input:" & LF
         & "- count: 3" & LF & "  How many." & LF
         & "- dry: false" & LF & "  Dry run.",
         "as JSON");
   end An_Integer_And_A_Boolean_Are_Written_As_JSON;

   procedure Without_A_Declaration_The_Input_Is_Raw_JSON
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      Assert
        (Input_Text ("null", "{""task_id"": ""synapse-067""}") =
         "The pipeline was started with this input:" & LF
         & "{""task_id"":""synapse-067""}",
         "as before");
      Assert
        (Input_Text ("null", "null") = "",
         "no input and no declaration: no input part");
   end Without_A_Declaration_The_Input_Is_Raw_JSON;

   --  A step's Data: a required task note and an optional list of
   --  problems with fields; and outcomes, one of which has data.
   Step_Data : constant String :=
     "{""fields"": {"
     & """task_note"": {""type"": ""string"", ""required"": true, "
     & """description"": ""The task note's path.""}, "
     & """problems"": {""type"": ""list"", ""items"": {""fields"": {"
     & """file"": {""type"": ""string"", ""required"": true, "
     & """description"": ""The file.""}}}, "
     & """description"": ""What is wrong.""}}}";

   Outcomes_With_Data : constant String :=
     "{""Done"": ""It is done."", "
     & """Blocked"": {""description"": ""It could not be done."", "
     & """data"": {""blocker"": {""type"": ""string"", ""required"": true, "
     & """description"": ""Why.""}}}}";

   procedure The_Contract_Lists_The_Step_s_Data_Fields
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Text : constant String :=
        Build
          (Role            => "",
           Assignment      => "Do it.",
           Pipeline        => "P",
           Step            => "Implement",
           Initial_Input   => JSON.Null_Value,
           Previous_Output => JSON.Null_Value,
           Outcomes        =>
             JSON.Parse ("{""Done"": ""It is done.""}").Item,
           Data            => JSON.Parse (Step_Data).Item);
   begin
      Assert
        (Has (Text, "- Done: It is done." & LF & LF
                    & "Put these fields in data:" & LF
                    & "- task_note (string, required): The task note's path."
                    & LF
                    & "- problems (list of items with fields, optional): "
                    & "What is wrong." & LF
                    & "  - file (string, required): The file." & LF & LF
                    & "The pipeline decides"),
         "each field with its type, whether it is required and its "
         & "description, after the outcome words; got: " & Text);
      declare
         Free : constant String :=
           Build
             (Role            => "",
              Assignment      => "Do it.",
              Pipeline        => "P",
              Step            => "Implement",
              Initial_Input   => JSON.Null_Value,
              Previous_Output => JSON.Null_Value,
              Data            => JSON.Parse (Step_Data).Item);
      begin
         Assert
           (Has (Free, "and may be empty. The object has no other members."
                       & LF & LF & "Put these fields in data:" & LF
                       & "- task_note (string, required)"),
            "with no outcomes declared, the fields follow the contract");
      end;
   end The_Contract_Lists_The_Step_s_Data_Fields;

   procedure The_Contract_Lists_An_Outcome_s_Data_Under_Its_Word
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Text : constant String :=
        Build
          (Role            => "",
           Assignment      => "Do it.",
           Pipeline        => "P",
           Step            => "Implement",
           Initial_Input   => JSON.Null_Value,
           Previous_Output => JSON.Null_Value,
           Outcomes        => JSON.Parse (Outcomes_With_Data).Item);
   begin
      Assert
        (Has (Text, "- Done: It is done." & LF
                    & "- Blocked: It could not be done." & LF & LF
                    & "With Blocked, also put:" & LF
                    & "- blocker (string, required): Why." & LF & LF
                    & "The pipeline decides"),
         "the outcome's fields under its word; got: " & Text);
      Assert
        (not Has (Text, "Put these fields in data:"),
         "no step fields without the step's Data");
   end The_Contract_Lists_An_Outcome_s_Data_Under_Its_Word;

   procedure A_Retry_s_Contract_Names_The_Refused_Problems
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Refused : Synapse.Core.Text_Lists.Vector;
   begin
      Refused.Append
        (To_Unbounded_String ("data.task_note: required field is missing"));
      Refused.Append (To_Unbounded_String ("data.extra: is not declared"));
      declare
         Made : constant Part_Vectors.Vector :=
           Parts
             (Role            => "",
              Assignment      => "Do it.",
              Pipeline        => "P",
              Step            => "Implement",
              Initial_Input   => JSON.Null_Value,
              Previous_Output => JSON.Null_Value,
              Data            => JSON.Parse (Step_Data).Item,
              Refused         => Refused);
         Contract : constant String := To_String (Made.Last_Element.Text);
         Start    : constant String :=
           "Your last answer was refused:" & LF
           & "- data.task_note: required field is missing" & LF
           & "- data.extra: is not declared" & LF & LF
           & "When you are done, reply";
      begin
         Assert
           (Made.Last_Element.Kind = Contract_Part
            and then Contract'Length >= Start'Length
            and then Contract
                       (Contract'First .. Contract'First + Start'Length - 1)
                     = Start,
            "the contract starts with the problems; got: " & Contract);
      end;
   end A_Retry_s_Contract_Names_The_Refused_Problems;

   procedure Without_Data_Or_Refused_The_Prompt_Is_Unchanged
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Outcomes : constant JSON.Value :=
        JSON.Parse ("{""Done"": ""It is done."", ""Failed"": ""No.""}").Item;
      Text     : constant String :=
        Build
          (Role            => "",
           Assignment      => "Do it.",
           Pipeline        => "P",
           Step            => "Implement",
           Initial_Input   => JSON.Null_Value,
           Previous_Output => JSON.Null_Value,
           Outcomes        => Outcomes,
           Data            => JSON.Null_Value,
           Refused         => Synapse.Core.Text_Lists.Vectors.Empty_Vector);
      Free     : constant String :=
        Build
          (Role            => "",
           Assignment      => "Do it.",
           Pipeline        => "P",
           Step            => "Implement",
           Initial_Input   => JSON.Null_Value,
           Previous_Output => JSON.Null_Value);
   begin
      Assert
        (Has (Text, "- Done: It is done." & LF & "- Failed: No." & LF & LF
                    & "The pipeline decides which step runs next from it, "
                    & "so report what is true, not what would be "
                    & "convenient. `summary` says what you did, for a "
                    & "person. `data` is an object holding anything the next "
                    & "step needs, and may be empty. The object has no other "
                    & "members." & LF & LF)
         and then not Has (Text, "Put these fields")
         and then not Has (Text, "also put:")
         and then not Has (Text, "refused"),
         "the declared-outcome contract is as before; got: " & Text);
      Assert
        (Has (Free, "The object has no other members." & LF & LF
                    & "Make that object with this command")
         and then not Has (Free, "Put these fields"),
         "the free-word contract adds only the command; got: " & Free);
   end Without_Data_Or_Refused_The_Prompt_Is_Unchanged;

   procedure The_Contract_Ends_With_The_Command_That_Builds_The_Reply
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Command  : constant String :=
        "Make that object with this command, with your values filled in, "
        & "and reply with exactly what it prints:" & LF
        & "synapse-pipeline result --pipeline Develop_Feature --step Review "
        & "--stdin <<'RESULT'" & LF
        & "{""outcome"": ""<word>"", ""summary"": ""<text>"", ""data"": {}}"
        & LF & "RESULT" & LF
        & "The shell takes the lines up to RESULT as they are, so quote only "
        & "as JSON does; an apostrophe needs nothing. When it prints problems "
        & "instead of the object, correct them and run it again. If you "
        & "cannot run the command, reply with the object directly.";
      Declared : constant JSON.Value :=
        JSON.Parse ("{""Done"": ""It is done.""}").Item;
      Refused  : Synapse.Core.Text_Lists.Vector;

      --  The contract part ends with the command, a blank line before it, and
      --  keeps the direct reply format.
      procedure Check
        (What        : String;
         Outcomes    : JSON.Value := JSON.Null_Value;
         Data        : JSON.Value := JSON.Null_Value;
         Refusals    : Synapse.Core.Text_Lists.Vector :=
           Synapse.Core.Text_Lists.Vectors.Empty_Vector;
         Answering   : Answer_Mode := Prompts.Nobody)
      is
         Made     : constant Part_Vectors.Vector :=
           Parts
             (Role            => "",
              Assignment      => "Do it.",
              Pipeline        => "Develop_Feature",
              Step            => "Review",
              Initial_Input   => JSON.Null_Value,
              Previous_Output => JSON.Null_Value,
              Outcomes        => Outcomes,
              Answering       => Answering,
              Data            => Data,
              Refused         => Refusals);
         Contract : constant String := To_String (Made.Last_Element.Text);
         Ending   : constant String := LF & LF & Command;
      begin
         Assert
           (Made.Last_Element.Kind = Contract_Part
            and then Contract'Length > Ending'Length
            and then Contract
                       (Contract'Last - Ending'Length + 1 .. Contract'Last)
                     = Ending
            and then Has (Contract, "reply with one JSON object and nothing "
                                    & "else")
            and then Has (Contract, "The object has no other members."),
            What & "; got: " & Contract);
      end Check;
   begin
      Refused.Append (To_Unbounded_String ("data.extra: is not declared"));
      Check ("declared outcomes", Outcomes => Declared);
      Check ("a free word");
      Check
        ("declared data after the outcome words",
         Outcomes => Declared, Data => JSON.Parse (Step_Data).Item);
      Check
        ("declared data with a free word",
         Data => JSON.Parse (Step_Data).Item);
      Check
        ("a refused retry",
         Data => JSON.Parse (Step_Data).Item, Refusals => Refused);
      Check
        ("an interactive prompt", Outcomes => Declared,
         Answering => In_Terminal);
      Check
        ("a prompt that may ask", Outcomes => Declared,
         Answering => By_Question);
   end The_Contract_Ends_With_The_Command_That_Builds_The_Reply;

   procedure Instructions_Add_The_Continue_Part
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Last    : constant JSON.Value :=
        JSON.Parse
          ("{""outcome"":""Blocked"",""summary"":""No branch."","
           & """data"":{""reason"":""no branch"",""n"":2}}").Item;
      Made    : constant Part_Vectors.Vector :=
        Parts
          (Role            => "You implement.",
           Assignment      => "Implement it.",
           Pipeline        => "P",
           Step            => "Implement",
           Initial_Input   => JSON.Parse ("{""n"":1}").Item,
           Previous_Output => JSON.Parse ("{""outcome"":""Done""}").Item,
           Instructions    => "Use the branch feature/x.",
           Last_Result     => Last);
      Without : constant Part_Vectors.Vector :=
        Parts
          (Role            => "You implement.",
           Assignment      => "Implement it.",
           Pipeline        => "P",
           Step            => "Implement",
           Initial_Input   => JSON.Parse ("{""n"":1}").Item,
           Previous_Output => JSON.Parse ("{""outcome"":""Done""}").Item,
           Last_Result     => Last);
   begin
      Assert
        (Natural (Made.Length) = 7
         and then Made (1).Kind = Role_Part
         and then Made (2).Kind = Assignment_Part
         and then Made (3).Kind = Protocol_Part
         and then Made (4).Kind = Input_Part
         and then Made (5).Kind = Previous_Part
         and then Made (6).Kind = Continue_Part
         and then Made (7).Kind = Contract_Part,
         "the continue part comes after previous and before the contract");
      Assert
        (To_String (Made (6).Text) =
         "Your previous attempt ended with this result. A person has looked "
         & "at it and gives you these instructions:" & LF
         & "outcome: Blocked" & LF
         & "summary: No branch." & LF
         & "data: {""reason"":""no branch"",""n"":2}" & LF
         & LF
         & "Use the branch feature/x.",
         "the heading, the three result lines and the instructions; got: "
         & To_String (Made (6).Text));
      Assert (Name_Of (Continue_Part) = "continue", "its name");
      Assert
        (Natural (Without.Length) = 6
         and then (for all Item of Without => Item.Kind /= Continue_Part),
         "without instructions there is no continue part");
   end Instructions_Add_The_Continue_Part;

   procedure Earlier_Tries_Are_Told_Before_The_Contract
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      package Optional_Text renames Synapse.Core.Optional_Text;

      function Made (Earlier : Earlier_Tries.Report) return Part_Vectors.Vector
      is
        (Parts
           (Role            => "You implement.",
            Assignment      => "Implement it.",
            Pipeline        => "P",
            Step            => "Implement",
            Initial_Input   => JSON.Null_Value,
            Previous_Output => JSON.Parse ("{""outcome"":""Done""}").Item,
            Instructions    => "Go on.",
            Earlier         => Earlier,
            Execution_Id    => "exec-1"));

      Cut   : constant String :=
        "An earlier try of this step was interrupted. Its changes may be in "
        & "the working folder: look at them first and build on them. "
        & "synapse-pipeline changes exec-1 --step Implement prints what the "
        & "sessions that ended changed.";
      Asked : constant String :=
        "Earlier tries of this step asked these questions and got these "
        & "answers. They still hold:" & LF & LF
        & "Question: Which branch?" & LF & "Answer: main" & LF & LF
        & "Question: Which port?" & LF
        & "Answer, given by claude, an agent that watches this run for the "
        & "person: 80";
      Told  : constant String :=
        "The result of an earlier try of this step was looked at and answered "
        & "with these instructions. They still hold:" & LF & LF
        & "Instructions: Fix the test." & LF & LF
        & "Instructions, given by claude, an agent that watches this run for "
        & "the person: Use main.";

      Earlier : Earlier_Tries.Report;

      procedure Check (Expected, Which : String) is
         Got : constant Part_Vectors.Vector := Made (Earlier);
      begin
         Assert
           (Natural (Got.Length) = 7
            and then Got (4).Kind = Previous_Part
            and then Got (5).Kind = Earlier_Part
            and then Got (6).Kind = Continue_Part,
            Which & ": the part comes after previous and before continue");
         Assert
           (To_String (Got (5).Text) = Expected,
            Which & "; got: " & To_String (Got (5).Text));
      end Check;
   begin
      Assert
        ((for all Item of Made (Earlier) => Item.Kind /= Earlier_Part),
         "with nothing to tell there is no such part");
      Assert (Name_Of (Earlier_Part) = "earlier", "its name");
      Earlier.Interrupted := True;
      Check (Cut, "only interrupted");
      Earlier.Questions.Append
        (Earlier_Tries.Answered_Question'
           (Question => To_Unbounded_String ("Which branch?"),
            Answer   => To_Unbounded_String ("main"),
            By       => Optional_Text.None));
      Earlier.Questions.Append
        (Earlier_Tries.Answered_Question'
           (Question => To_Unbounded_String ("Which port?"),
            Answer   => To_Unbounded_String ("80"),
            By       =>
              Optional_Text.Of_Value (To_Unbounded_String ("claude"))));
      Check (Cut & LF & LF & Asked, "interrupted, with answers");
      Earlier.Interrupted := False;
      Check (Asked, "only answers");
      Earlier.Instructions.Append
        (Earlier_Tries.Instruction'
           (Text => To_Unbounded_String ("Fix the test."),
            By   => Optional_Text.None));
      Earlier.Instructions.Append
        (Earlier_Tries.Instruction'
           (Text => To_Unbounded_String ("Use main."),
            By   =>
              Optional_Text.Of_Value (To_Unbounded_String ("claude"))));
      Check (Asked & LF & LF & Told, "answers and instructions");
      Earlier.Questions.Clear;
      Check (Told, "only instructions");
   end Earlier_Tries_Are_Told_Before_The_Contract;

   procedure An_Answer_Names_Who_Gave_It_For_The_Person
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      package Optional_Text renames Synapse.Core.Optional_Text;
   begin
      Assert
        (Answer_Text ("use main", Optional_Text.None) = "use main",
         "the person's own answer is told as it is");
      Assert
        (Answer_Text
           ("use main",
            Optional_Text.Of_Value (To_Unbounded_String ("claude")))
         = "Answered by claude, an agent that watches this run for the "
           & "person:" & LF & LF & "use main",
         "an answer given for the person says who gave it first");
   end An_Answer_Names_Who_Gave_It_For_The_Person;

   --  The parts of a prompt for the conversion session of a step that ran
   --  a child, given the result of the step before all the same.
   function With_Child (Ended : Child_Runs.Child_Result)
      return Part_Vectors.Vector
   is
     (Parts
        (Role            => "You convert.",
         Assignment      => "Convert it.",
         Pipeline        => "P",
         Step            => "Build",
         Initial_Input   => JSON.Parse ("{""n"":1}").Item,
         Previous_Output => JSON.Parse ("{""outcome"":""Done""}").Item,
         Child           => (Present => True, Ended => Ended)));

   --  A child of Build_Task that failed with Kind and Message at Step,
   --  started as Id ("" when it did not start).
   function Failed
     (Id, Step : String; Kind : Failures.Failure_Kind; Message : String)
      return Child_Runs.Child_Result
   is
     (Ending       => Child_Runs.Child_Failed,
      Pipeline     => To_Unbounded_String ("Build_Task"),
      Execution_Id => To_Unbounded_String (Id),
      Failure      =>
        (Kind    => Kind,
         Step    => To_Unbounded_String (Step),
         Message => To_Unbounded_String (Message),
         Reset   => <>));

   procedure A_Completed_Child_Takes_The_Previous_Part_s_Place
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Part_Vectors.Vector :=
        With_Child
          ((Ending       => Child_Runs.Child_Completed,
            Pipeline     => To_Unbounded_String ("Build_Task"),
            Execution_Id => To_Unbounded_String ("run-7"),
            Output       =>
              JSON.Parse
                ("{""outcome"":""Built"",""summary"":""ok"","
                 & """data"":{}}").Item));
   begin
      Assert
        (Natural (Made.Length) = 6
         and then Made (1).Kind = Role_Part
         and then Made (2).Kind = Assignment_Part
         and then Made (3).Kind = Protocol_Part
         and then Made (4).Kind = Input_Part
         and then Made (5).Kind = Child_Part
         and then Made (6).Kind = Contract_Part,
         "the child part comes after the input, and there is no previous");
      Assert
        (To_String (Made (5).Text) =
         "The pipeline Build_Task ran as the child run run-7 and ended with "
         & "this result:" & LF
         & "{""outcome"":""Built"",""summary"":""ok"",""data"":{}}" & LF
         & "Read its record with synapse-pipeline info run-7 when the "
         & "result alone is not enough.",
         "the heading, the result and the info line; got: "
         & To_String (Made (5).Text));
      Assert (Name_Of (Child_Part) = "child", "its name");
   end A_Completed_Child_Takes_The_Previous_Part_s_Place;

   procedure A_Failed_Child_Names_Its_Step_Kind_And_Message
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      At_Step : constant Part_Vectors.Vector :=
        With_Child
          (Failed
             ("run-8", "Compile", Failures.Execution_Error, "it broke"));
      Early   : constant Part_Vectors.Vector :=
        With_Child
          (Failed ("run-9", "", Failures.Execution_Error, "no input"));
      Unborn  : constant Part_Vectors.Vector :=
        With_Child
          (Failed ("", "", Failures.Execution_Error, "nested too deep"));
   begin
      Assert
        (Natural (At_Step.Length) = 6
         and then At_Step (5).Kind = Child_Part
         and then (for all Item of At_Step => Item.Kind /= Previous_Part),
         "a failed child takes the previous part's place too");
      Assert
        (To_String (At_Step (5).Text) =
         "The pipeline Build_Task ran as the child run run-8 and failed at "
         & "step Compile: execution_error: it broke" & LF
         & "Read its record with synapse-pipeline info run-8 when the "
         & "result alone is not enough.",
         "the step, kind and message; got: " & To_String (At_Step (5).Text));
      Assert
        (To_String (Early (5).Text) =
         "The pipeline Build_Task ran as the child run run-9 and failed "
         & "before its first step: execution_error: no input" & LF
         & "Read its record with synapse-pipeline info run-9 when the "
         & "result alone is not enough.",
         "no step: before its first step; got: "
         & To_String (Early (5).Text));
      Assert
        (To_String (Unborn (5).Text) =
         "The pipeline Build_Task did not start: nested too deep",
         "no id: did not start, and no info line; got: "
         & To_String (Unborn (5).Text));
   end A_Failed_Child_Names_Its_Step_Kind_And_Message;

   procedure Without_A_Child_There_Is_No_Child_Part
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Part_Vectors.Vector :=
        Parts
          (Role            => "You convert.",
           Assignment      => "Convert it.",
           Pipeline        => "P",
           Step            => "Build",
           Initial_Input   => JSON.Parse ("{""n"":1}").Item,
           Previous_Output => JSON.Parse ("{""outcome"":""Done""}").Item,
           Child           => (Present => False));
   begin
      Assert
        (Natural (Made.Length) = 6
         and then Made (5).Kind = Previous_Part
         and then (for all Item of Made => Item.Kind /= Child_Part),
         "the previous part, as before");
   end Without_A_Child_There_Is_No_Child_Part;

   --  The failure a handler caught at Build's second visit, with Child as
   --  the id of its failed child run.
   function Caught_At_Build (Child : String) return States.Caught_Failure is
     (Present => True,
      Failure =>
        (Kind    => Failures.Execution_Error,
         Step    => To_Unbounded_String ("Build"),
         Message => To_Unbounded_String ("it broke"),
         Reset   => <>),
      Visit   => 2,
      Child   => To_Unbounded_String (Child));

   --  The parts of the handler Diagnose's prompt, which caught Caught.
   function Handler_Parts
     (Caught : States.Caught_Failure) return Part_Vectors.Vector is
     (Parts
        (Role            => "You diagnose.",
         Assignment      => "Find out why.",
         Pipeline        => "P",
         Step            => "Diagnose",
         Initial_Input   => JSON.Parse ("{""n"":1}").Item,
         Previous_Output => JSON.Parse ("{""outcome"":""Done""}").Item,
         Caught          => Caught));

   procedure A_Handler_Is_Told_The_Failure_It_Caught
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made     : constant Part_Vectors.Vector :=
        Handler_Parts (Caught_At_Build (""));
      Expected : constant array (Positive range <>) of Part_Kind :=
        (Role_Part, Assignment_Part, Protocol_Part, Input_Part, Failure_Part,
         Previous_Part, Contract_Part);
   begin
      Assert
        (Natural (Made.Length) = Expected'Length
         and then (for all I in Expected'Range =>
                     Made (I).Kind = Expected (I)),
         "role, assignment, protocol, input, failure, previous, contract");
      Assert
        (To_String (Made (5).Text) =
         "The step Build failed in visit 2 with execution_error: it broke",
         "the step, visit, kind and message; got: "
         & To_String (Made (5).Text));
      Assert
        (To_String (Made (6).Text) =
         "The step Build was given this result:" & LF
         & "{""outcome"":""Done""}",
         "the result the failed step was given; got: "
         & To_String (Made (6).Text));
      Assert (Name_Of (Failure_Part) = "failure", "the part's name");
   end A_Handler_Is_Told_The_Failure_It_Caught;

   procedure A_Caught_Child_Points_At_Its_Record
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Part_Vectors.Vector :=
        Handler_Parts (Caught_At_Build ("exec-7"));
   begin
      Assert
        (To_String (Made (5).Text) =
         "The step Build failed in visit 2 with execution_error: it broke"
         & LF & "Its child run was exec-7; read its record with "
         & "synapse-pipeline info exec-7.",
         "the info line; got: " & To_String (Made (5).Text));
   end A_Caught_Child_Points_At_Its_Record;

   procedure Without_A_Caught_Failure_There_Is_No_Failure_Part
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Made : constant Part_Vectors.Vector :=
        Handler_Parts ((Present => False));
   begin
      Assert
        (Natural (Made.Length) = 6
         and then Made (5).Kind = Previous_Part
         and then (for all Item of Made => Item.Kind /= Failure_Part),
         "the parts as before");
      Assert
        (To_String (Made (5).Text) =
         "The step before yours reported this result:" & LF
         & "{""outcome"":""Done""}",
         "and the previous part's usual words");
   end Without_A_Caught_Failure_There_Is_No_Failure_Part;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Prompts");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Prompt_Is_Role_Assignment_Input_And_The_Contract'Access,
         "A prompt is role, assignment, input and the contract");
      Register_Routine
        (T, The_Parts_Tell_What_The_Author_Wrote_From_What_Is_Added'Access,
         "The parts tell what the author wrote from what is added");
      Register_Routine
        (T, An_Interactive_Prompt_Says_A_Person_Can_Answer'Access,
         "An interactive prompt says a person can answer");
      Register_Routine
        (T, A_Step_That_May_Ask_Is_Told_To_Ask_With_A_Question'Access,
         "A step that may ask is told to ask with a question");
      Register_Routine
        (T, Declared_Outcomes_Replace_The_Free_Word'Access,
         "Declared outcomes replace the free word");
      Register_Routine
        (T, A_Declared_Input_Is_Written_As_A_List_With_Descriptions'Access,
         "A declared input is written as a list with descriptions");
      Register_Routine
        (T, A_Field_Not_Given_Says_Not_Given'Access,
         "A field not given says (not given)");
      Register_Routine
        (T, A_List_Is_One_Item_Per_Line'Access, "A list is one item per line");
      Register_Routine
        (T, An_Integer_And_A_Boolean_Are_Written_As_JSON'Access,
         "An integer and a boolean are written as JSON");
      Register_Routine
        (T, Without_A_Declaration_The_Input_Is_Raw_JSON'Access,
         "Without a declaration the input is raw JSON as before");
      Register_Routine
        (T, The_Contract_Lists_The_Step_s_Data_Fields'Access,
         "The contract lists the step's data fields");
      Register_Routine
        (T, The_Contract_Lists_An_Outcome_s_Data_Under_Its_Word'Access,
         "The contract lists an outcome's data under its word");
      Register_Routine
        (T, A_Retry_s_Contract_Names_The_Refused_Problems'Access,
         "A retry's contract names the refused problems");
      Register_Routine
        (T, Without_Data_Or_Refused_The_Prompt_Is_Unchanged'Access,
         "Without Data or Refused the prompt is unchanged");
      Register_Routine
        (T, The_Contract_Ends_With_The_Command_That_Builds_The_Reply'Access,
         "The contract ends with the command that builds the reply");
      Register_Routine
        (T, Instructions_Add_The_Continue_Part'Access,
         "Instructions add the continue part");
      Register_Routine
        (T, Earlier_Tries_Are_Told_Before_The_Contract'Access,
         "Earlier tries are told before the contract");
      Register_Routine
        (T, An_Answer_Names_Who_Gave_It_For_The_Person'Access,
         "An answer names who gave it for the person");
      Register_Routine
        (T, A_Completed_Child_Takes_The_Previous_Part_s_Place'Access,
         "A completed child takes the previous part's place");
      Register_Routine
        (T, A_Failed_Child_Names_Its_Step_Kind_And_Message'Access,
         "A failed child names its step, kind and message");
      Register_Routine
        (T, Without_A_Child_There_Is_No_Child_Part'Access,
         "Without a child there is no child part");
      Register_Routine
        (T, A_Handler_Is_Told_The_Failure_It_Caught'Access,
         "A handler is told the failure it caught");
      Register_Routine
        (T, A_Caught_Child_Points_At_Its_Record'Access,
         "A caught child points at its record");
      Register_Routine
        (T, Without_A_Caught_Failure_There_Is_No_Failure_Part'Access,
         "Without a caught failure there is no failure part");
   end Register_Tests;

end Synapse.Pipeline.Prompts.Tests;
