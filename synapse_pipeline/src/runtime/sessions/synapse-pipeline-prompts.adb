with Ada.Strings.Fixed;

with Synapse.Pipeline.Child_Runs;
with Synapse.Pipeline.Failures;
with Synapse.Pipeline.Outcomes;

package body Synapse.Pipeline.Prompts is

   use Ada.Strings.Unbounded;
   use type Synapse.Core.JSON.Kind;

   package JSON renames Synapse.Core.JSON;
   package Outcome_Words renames Synapse.Pipeline.Outcomes;

   LF : constant Character := Character'Val (10);

   --  What the reply says about `summary` and `data`, the same whatever the
   --  outcome may be.
   Tail : constant String :=
     "`summary` says what you did, for a person. `data` is an object "
     & "holding anything the next step needs, and may be empty. The object "
     & "has no other members.";

   --  The end of the contract: how to make the reply with the program, which
   --  checks it against the step Step of Pipeline.
   function Result_Command (Pipeline, Step : String) return String is
     ("Make that object with this command, with your values filled in, and "
      & "reply with exactly what it prints:" & LF
      & "synapse-pipeline result --pipeline " & Pipeline & " --step " & Step
      & " --stdin <<'RESULT'" & LF
      & "{""outcome"": ""<word>"", ""summary"": ""<text>"", ""data"": {}}" & LF
      & "RESULT" & LF
      & "The shell takes the lines up to RESULT as they are, so quote only as "
      & "JSON does; an apostrophe needs nothing. When it prints problems "
      & "instead of the object, correct them and run it again. If you cannot "
      & "run the command, reply with the object directly.");

   --  One line for each outcome: its word and what it means.
   function Listed (Declared : JSON.Value) return String is
      Lines : Unbounded_String;
   begin
      for I in 1 .. JSON.Length (Declared) loop
         Append
           (Lines,
            "- " & JSON.Member_Key (Declared, I) & ": "
            & Outcome_Words.Meaning_Of
                (Declared, JSON.Member_Key (Declared, I)) & LF);
      end loop;
      return To_String (Lines);
   end Listed;

   --  A value as the input list writes it on its field's line: a string as
   --  it is, anything else as JSON.
   function Plain (Item : JSON.Value) return String is
     (if JSON.Kind_Of (Item) = JSON.JSON_String then JSON.As_String (Item)
      else JSON.To_String (Item));

   --  Given written as the list of the fields Declared names, each with its
   --  description.
   function Listed_Input (Declared, Given : JSON.Value) return String is
      Fields : constant JSON.Value := JSON.Member_Value (Declared, "fields");
      Lines  : Unbounded_String;
   begin
      for I in 1 .. JSON.Length (Fields) loop
         declare
            Name  : constant String := JSON.Member_Key (Fields, I);
            Rules : constant JSON.Value := JSON.Member_At (Fields, I);
            Found : constant Boolean :=
              JSON.Kind_Of (Given) = JSON.JSON_Object
              and then JSON.Has_Member (Given, Name)
              and then JSON.Kind_Of (JSON.Member_Value (Given, Name))
                       /= JSON.JSON_Null;
            Value : constant JSON.Value :=
              (if Found then JSON.Member_Value (Given, Name)
               else JSON.Null_Value);
         begin
            Append (Lines, LF & "- " & Name & ":");
            if not Found
              or else (JSON.Kind_Of (Value) = JSON.JSON_Array
                       and then JSON.Length (Value) = 0)
            then
               Append (Lines, " (not given)");
            elsif JSON.Kind_Of (Value) = JSON.JSON_Array then
               for J in 1 .. JSON.Length (Value) loop
                  Append
                    (Lines, LF & "  - " & Plain (JSON.Element (Value, J)));
               end loop;
            else
               Append (Lines, " " & Plain (Value));
            end if;
            Append
              (Lines,
               LF & "  "
               & JSON.As_String (JSON.Member_Value (Rules, "description")));
         end;
      end loop;
      return To_String (Lines);
   end Listed_Input;

   --  One line for each field Fields maps, `- <name> (<type>, required or
   --  optional): <description>`, each started with Indent. A list of items
   --  with fields says so in its type and has its item fields under it.
   function Listed_Fields (Fields : JSON.Value; Indent : String) return String
   is
      Lines : Unbounded_String;
   begin
      for I in 1 .. JSON.Length (Fields) loop
         declare
            Name     : constant String := JSON.Member_Key (Fields, I);
            Rules    : constant JSON.Value := JSON.Member_At (Fields, I);
            Type_Of  : constant String :=
              JSON.As_String (JSON.Member_Value (Rules, "type"));
            Items    : constant JSON.Value :=
              (if JSON.Has_Member (Rules, "items")
               then JSON.Member_Value (Rules, "items") else JSON.Null_Value);
            Required : constant Boolean :=
              JSON.Has_Member (Rules, "required")
              and then JSON.Kind_Of (JSON.Member_Value (Rules, "required"))
                       = JSON.JSON_Boolean
              and then JSON.As_Boolean (JSON.Member_Value (Rules, "required"));
            Shown    : constant String :=
              (if JSON.Kind_Of (Items) = JSON.JSON_String
               then Type_Of & " of " & JSON.As_String (Items)
               elsif JSON.Kind_Of (Items) = JSON.JSON_Object
               then Type_Of & " of items with fields"
               else Type_Of);
         begin
            Append
              (Lines,
               Indent & "- " & Name & " (" & Shown & ", "
               & (if Required then "required" else "optional") & "): "
               & JSON.As_String (JSON.Member_Value (Rules, "description"))
               & LF);
            if JSON.Kind_Of (Items) = JSON.JSON_Object then
               Append
                 (Lines,
                  Listed_Fields
                    (JSON.Member_Value (Items, "fields"), Indent & "  "));
            end if;
         end;
      end loop;
      return To_String (Lines);
   end Listed_Fields;

   --  What to put in `data`: the fields of the step's Data, then those of
   --  each outcome in Outcomes that has `data`, under its word. Every line
   --  ends with a line feed; "" when nothing is declared.
   function Data_Contract (Outcomes, Data : JSON.Value) return String is
      Lines : Unbounded_String;
   begin
      if JSON.Kind_Of (Data) = JSON.JSON_Object then
         Append
           (Lines,
            "Put these fields in data:" & LF
            & Listed_Fields (JSON.Member_Value (Data, "fields"), ""));
      end if;
      if Outcome_Words.Is_Declared (Outcomes) then
         for I in 1 .. JSON.Length (Outcomes) loop
            declare
               Word   : constant String := JSON.Member_Key (Outcomes, I);
               Fields : constant JSON.Value :=
                 Outcome_Words.Data_Of (Outcomes, Word);
            begin
               if JSON.Kind_Of (Fields) = JSON.JSON_Object then
                  Append
                    (Lines,
                     "With " & Word & ", also put:" & LF
                     & Listed_Fields (Fields, ""));
               end if;
            end;
         end loop;
      end if;
      return To_String (Lines);
   end Data_Contract;

   --  The problems the step's previous answer was refused for, one line
   --  each and a blank line after; "" when there are none.
   function Refusal (Refused : Synapse.Core.Text_Lists.Vector) return String
   is
      Lines : Unbounded_String;
   begin
      if Refused.Is_Empty then
         return "";
      end if;
      Append (Lines, "Your last answer was refused:" & LF);
      for Problem of Refused loop
         Append (Lines, "- " & Problem & LF);
      end loop;
      return To_String (Lines) & LF;
   end Refusal;

   --  The member Name of Result as a line of the continue part: a string as
   --  it is, anything else as JSON, "" when Result has no such member.
   function Member_Text (Result : JSON.Value; Name : String) return String is
     (if JSON.Kind_Of (Result) = JSON.JSON_Object
        and then JSON.Has_Member (Result, Name)
      then Plain (JSON.Member_Value (Result, Name))
      else "");

   --  Who By is, the name of one who answers for the person.
   function Watcher (By : String) return String is
     (By & ", an agent that watches this run for the person");

   function Answer_Text
     (Text : String; By : Synapse.Core.Optional_Text.Option) return String is
     (if By.Found
      then "Answered by " & Watcher (To_String (By.Value)) & ":" & LF & LF
           & Text
      else Text);

   --  The earlier part: that a try of Step in the run Execution_Id was
   --  interrupted, when one was, the questions with their answers and the
   --  instructions that were given; "" when there is none of them.
   function Earlier_Report_Of
     (Earlier : Earlier_Tries.Report; Step, Execution_Id : String)
      return String
   is
      Text : Unbounded_String;

      --  What parts the next paragraph from the one before, if any.
      function Gap return String is
        (if Length (Text) > 0 then LF & LF else "");

      --  Who answered, when it was not the person.
      function Given_By (By : Synapse.Core.Optional_Text.Option)
         return String is
        (if By.Found then ", given by " & Watcher (To_String (By.Value))
         else "");
   begin
      if Earlier.Interrupted then
         Append
           (Text,
            "An earlier try of this step was interrupted. Its changes may be "
            & "in the working folder: look at them first and build on them. "
            & "synapse-pipeline changes " & Execution_Id & " --step " & Step
            & " prints what the sessions that ended changed.");
      end if;
      if not Earlier.Questions.Is_Empty then
         Append
           (Text,
            Gap
            & "Earlier tries of this step asked these questions and got "
            & "these answers. They still hold:");
         for Item of Earlier.Questions loop
            Append
              (Text,
               LF & LF & "Question: " & To_String (Item.Question) & LF
               & "Answer" & Given_By (Item.By)
               & ": " & To_String (Item.Answer));
         end loop;
      end if;
      if not Earlier.Instructions.Is_Empty then
         Append
           (Text,
            Gap
            & "The result of an earlier try of this step was looked at and "
            & "answered with these instructions. They still hold:");
         for Item of Earlier.Instructions loop
            Append
              (Text,
               LF & LF & "Instructions" & Given_By (Item.By)
               & ": " & To_String (Item.Text));
         end loop;
      end if;
      return To_String (Text);
   end Earlier_Report_Of;

   --  The continue part: Last_Result, which the person looked at, and the
   --  Instructions they gave.
   function Continuation
     (Instructions : String; Last_Result : JSON.Value) return String is
     ("Your previous attempt ended with this result. A person has looked at "
      & "it and gives you these instructions:" & LF
      & "outcome: " & Member_Text (Last_Result, "outcome") & LF
      & "summary: " & Member_Text (Last_Result, "summary") & LF
      & "data: "
      & (if JSON.Kind_Of (Last_Result) = JSON.JSON_Object
           and then JSON.Has_Member (Last_Result, "data")
         then JSON.To_String (JSON.Member_Value (Last_Result, "data"))
         else "{}")
      & LF & LF & Instructions);

   --  The child part: how the child run in Ended went, and where its
   --  record is when it was started.
   function Child_Report_Of (Ended : Child_Runs.Child_Result) return String
   is
      use type Child_Runs.Child_Ending;

      Name : constant String := To_String (Ended.Pipeline);
      Id   : constant String := To_String (Ended.Execution_Id);
      Info : constant String :=
        "Read its record with synapse-pipeline info " & Id
        & " when the result alone is not enough.";
   begin
      if Ended.Ending = Child_Runs.Child_Completed then
         return
           "The pipeline " & Name & " ran as the child run " & Id
           & " and ended with this result:" & LF
           & JSON.To_String (Ended.Output) & LF & Info;
      end if;
      declare
         Step   : constant String := To_String (Ended.Failure.Step);
         Reason : constant String :=
           Failures.Name_Of (Ended.Failure.Kind) & ": "
           & To_String (Ended.Failure.Message);
      begin
         if Id = "" then
            return
              "The pipeline " & Name & " did not start: "
              & To_String (Ended.Failure.Message);
         end if;
         return
           "The pipeline " & Name & " ran as the child run " & Id & " and "
           & (if Step = "" then "failed before its first step: "
              else "failed at step " & Step & ": ")
           & Reason & LF & Info;
      end;
   end Child_Report_Of;

   --  The failure part: the failure Caught holds, at which visit of its
   --  step, and where the failed child run's record is when there was one.
   function Failure_Report_Of (Caught : States.Caught_Failure) return String
   is
      Step  : constant String := To_String (Caught.Failure.Step);
      Visit : constant String :=
        Ada.Strings.Fixed.Trim
          (Positive'Image (Caught.Visit), Ada.Strings.Left);
      Child : constant String := To_String (Caught.Child);
   begin
      return
        "The step " & Step & " failed in visit " & Visit & " with "
        & Failures.Name_Of (Caught.Failure.Kind) & ": "
        & To_String (Caught.Failure.Message)
        & (if Child = "" then ""
           else LF & "Its child run was " & Child
                & "; read its record with synapse-pipeline info " & Child
                & ".");
   end Failure_Report_Of;

   function Parts
     (Role            : String;
      Assignment      : String;
      Pipeline        : String;
      Step            : String;
      Initial_Input   : JSON.Value;
      Previous_Output : JSON.Value;
      Outcomes        : JSON.Value := JSON.Null_Value;
      Answering       : Answer_Mode := Nobody;
      Declared_Input  : JSON.Value := JSON.Null_Value;
      Data            : JSON.Value := JSON.Null_Value;
      Refused         : Synapse.Core.Text_Lists.Vector :=
        Synapse.Core.Text_Lists.Vectors.Empty_Vector;
      Instructions    : String := "";
      Last_Result     : JSON.Value := JSON.Null_Value;
      Child           : Sessions.Child_Report := (Present => False);
      Caught          : States.Caught_Failure := (Present => False);
      Earlier         : Earlier_Tries.Report := (others => <>);
      Execution_Id    : String := "")
      return Part_Vectors.Vector
   is
      Result   : Part_Vectors.Vector;
      Wanted   : constant String := Data_Contract (Outcomes, Data);
      Refusing : constant String := Refusal (Refused);
      Command  : constant String := Result_Command (Pipeline, Step);

      procedure Paragraph (Kind : Part_Kind; Item : String) is
      begin
         if Item'Length > 0 then
            Result.Append (Part'(Kind, To_Unbounded_String (Item)));
         end if;
      end Paragraph;
   begin
      Paragraph (Role_Part, Role);
      Paragraph (Assignment_Part, Assignment);
      Paragraph
        (Protocol_Part,
         "You are running as the step " & Step & " of an automated pipeline. "
         & (case Answering is
            when In_Terminal =>
              "A person can answer in this terminal. When you need a "
              & "decision or a permission that you cannot reasonably make "
              & "yourself, ask in plain text and wait for the answer, and "
              & "give the reply below only when you are done, never with a "
              & "question. If you are stuck, cannot finish, or a command was "
              & "denied, do not end with an outcome that says so while the "
              & "person can help: say what stopped you and what you need, ask "
              & "in plain text, wait, and carry on from the answer. A message "
              & "that tells you to stop and explain to the user means: "
              & "explain it here and wait. Report such an outcome only when "
              & "the person tells you to stop.",
            when By_Question =>
              "When you need a person (a decision only they can make, an "
              & "answer to a question, or a command the permission system "
              & "denied), do not guess and do not end with an outcome that "
              & "says you are blocked: answer with {""question"": ""<text>""} "
              & "instead of the reply below. Say what you were doing, what "
              & "stopped you and what you need; for a denied command give the "
              & "exact command. The run waits for the answer and then "
              & "continues this conversation. Give the reply below only when "
              & "you are done.",
            when Nobody =>
              "Nobody is available to answer questions, so make reasonable "
              & "decisions and carry on."));
      if JSON.Kind_Of (Declared_Input) /= JSON.JSON_Null then
         Paragraph
           (Input_Part,
            "The pipeline was started with this input:"
            & Listed_Input (Declared_Input, Initial_Input));
      elsif JSON.Kind_Of (Initial_Input) /= JSON.JSON_Null then
         Paragraph
           (Input_Part,
            "The pipeline was started with this input:" & LF
            & JSON.To_String (Initial_Input));
      end if;
      if Caught.Present then
         Paragraph (Failure_Part, Failure_Report_Of (Caught));
      end if;
      if Child.Present then
         Paragraph (Child_Part, Child_Report_Of (Child.Ended));
      elsif JSON.Kind_Of (Previous_Output) /= JSON.JSON_Null then
         Paragraph
           (Previous_Part,
            (if Caught.Present
             then "The step " & To_String (Caught.Failure.Step)
                  & " was given this result:"
             else "The step before yours reported this result:")
            & LF & JSON.To_String (Previous_Output));
      end if;
      Paragraph
        (Earlier_Part, Earlier_Report_Of (Earlier, Step, Execution_Id));
      if Instructions'Length > 0 then
         Paragraph
           (Continue_Part, Continuation (Instructions, Last_Result));
      end if;
      if Outcome_Words.Is_Declared (Outcomes) then
         Paragraph
           (Contract_Part,
            Refusing
            & "When you are done, reply with one JSON object and nothing "
            & "else: no text before or after it and no code fence." & LF
            & "{""outcome"": ""<one of the outcomes below>"", ""summary"": "
            & """<text>"", ""data"": {}}" & LF
            & "`outcome` is exactly one of these words, the one that says "
            & "what actually happened:" & LF & Listed (Outcomes)
            & (if Wanted = "" then "" else LF & Wanted) & LF
            & "The pipeline decides which step runs next from it, so report "
            & "what is true, not what would be convenient. " & Tail
            & LF & LF & Command);
      else
         Paragraph
           (Contract_Part,
            Refusing
            & "When you are done, reply with one JSON object and nothing "
            & "else: no text before or after it and no code fence." & LF
            & "{""outcome"": ""<one word>"", ""summary"": ""<text>"", "
            & """data"": {}}" & LF
            & "`outcome` is one word naming what actually happened, never "
            & "empty. The pipeline decides which step runs next from it, so "
            & "report what is true, not what would be convenient. " & Tail
            & (if Wanted = "" then ""
               else LF & LF & Wanted (Wanted'First .. Wanted'Last - 1))
            & LF & LF & Command);
      end if;
      return Result;
   end Parts;

   function Text_Of (Parts : Part_Vectors.Vector) return String is
      Text : Unbounded_String;
   begin
      for Item of Parts loop
         Append (Text, Item.Text & LF & LF);
      end loop;
      return To_String (Text);
   end Text_Of;

   function Build
     (Role            : String;
      Assignment      : String;
      Pipeline        : String;
      Step            : String;
      Initial_Input   : JSON.Value;
      Previous_Output : JSON.Value;
      Outcomes        : JSON.Value := JSON.Null_Value;
      Answering       : Answer_Mode := Nobody;
      Declared_Input  : JSON.Value := JSON.Null_Value;
      Data            : JSON.Value := JSON.Null_Value;
      Refused         : Synapse.Core.Text_Lists.Vector :=
        Synapse.Core.Text_Lists.Vectors.Empty_Vector;
      Instructions    : String := "";
      Last_Result     : JSON.Value := JSON.Null_Value;
      Child           : Sessions.Child_Report := (Present => False);
      Caught          : States.Caught_Failure := (Present => False);
      Earlier         : Earlier_Tries.Report := (others => <>);
      Execution_Id    : String := "")
      return String
   is
     (Text_Of
        (Parts
           (Role, Assignment, Pipeline, Step, Initial_Input, Previous_Output,
            Outcomes, Answering, Declared_Input, Data, Refused,
            Instructions, Last_Result, Child, Caught, Earlier,
            Execution_Id)));

end Synapse.Pipeline.Prompts;
