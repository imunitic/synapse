with AUnit.Assertions;

with Synapse.Core.Language.Parser;
with Synapse.Core.Note_Model;

package body Synapse.Core.Patterns.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   Links_Listed : constant String :=
     "[[:note, sections, ""References""], [:note, blocks, :block], "
     & "[:block, section, :section], [ne, :section, ["""", ""References""]], "
     & "[:block, links, :link], [not, [""References"", links, :link]]]";

   No_Hard_Wrap : constant String :=
     "[[:note, blocks, :block], [:block, kind, ""paragraph""], "
     & "[:block, lines, :lines], [gt, :lines, 1]]";

   Tasks_Open : constant String :=
     "[[:note, folder, ""tasks""], "
     & "[:note, ""status"", [""TODO"", ""IN-PROGRESS""]]]";

   function Read_Text
     (Source : String; Kind : Rule_Kind := Note_Rule)
      return Rule_Results.Result
   is
      Parsed : constant Language.Parser.Term_Results.Result :=
        Language.Parser.Parse_Patterns (Source);
   begin
      Assert
        (Language.Parser.Term_Results.Is_Success (Parsed),
         "parses: " & Source);
      return Read (Language.Parser.Term_Results.Value (Parsed), Kind);
   end Read_Text;

   --  The rule Source says, which must be a good one.
   function Rule_Of
     (Source : String; Kind : Rule_Kind := Note_Rule) return Rule
   is
      R : constant Rule_Results.Result := Read_Text (Source, Kind);
   begin
      if not Rule_Results.Is_Success (R) then
         Assert
           (False,
            Source & " fails: "
            & Source_Errors.Image (Rule_Results.Error (R)));
      end if;
      return Rule_Results.Value (R);
   end Rule_Of;

   --  Expected is `line:column: message`.
   procedure Refused
     (Source, Expected : String; Kind : Rule_Kind := Note_Rule)
   is
      R : constant Rule_Results.Result := Read_Text (Source, Kind);
   begin
      Assert (not Rule_Results.Is_Success (R), "is refused: " & Source);
      Assert
        (Source_Errors.Image (Rule_Results.Error (R)) = Expected,
         Source & " says " & Source_Errors.Image (Rule_Results.Error (R)));
   end Refused;

   function Joined (List : Text_Lists.Vector) return String is
      Result : Unbounded_String;
   begin
      for Item of List loop
         Append (Result, "<" & Item & ">");
      end loop;
      return To_String (Result);
   end Joined;

   Shape : constant String :=
     "a pattern is [thing, name, value] or [operator, value, value]";

   procedure Good_Rules_Are_Read (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Accepted (Source : String; Kind : Rule_Kind := Note_Rule) is
      begin
         Assert
           (Image (Rule_Of (Source, Kind)) = Source,
            "says " & Image (Rule_Of (Source, Kind)));
      end Accepted;
   begin
      Accepted (Links_Listed);
      Accepted (No_Hard_Wrap);
      Accepted (Tasks_Open);
      Accepted
        ("[[:result, ""failing"", :count], [gt, :count, 0], "
         & "[:result, outcome, ""Done""]]",
         Result_Rule);
      Accepted ("[[not, [""Summary"", words, :words], [gt, :words, 0]]]");
      Accepted ("[[:note, blocks, :b], [:b, checked, False]]");
      Accepted ("[[:note, blocks, :b], [:b, section, :s], [:s, words, 0]]");
      --  A variable that has a value already is compared.
      Accepted
        ("[[:note, blocks, :b], [:b, links, :x], [:note, sections, :x], "
         & "[:note, blocks, :b]]");
      --  A variable of one not is new in the next, and after both.
      Accepted
        ("[[not, [:note, blocks, :x]], [not, [:note, path, :x]], "
         & "[:note, sections, :x], [:x, line, 1]]");
   end Good_Rules_Are_Read;

   procedure The_Typed_Form_Is_Flat (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R : constant Rule :=
        Rule_Of
          ("[[not, [""A"", words, :w], [gt, :w, 0]],"
           & " [:note, ""status"", [""x"", 1, True]]]");
   begin
      Assert (R.Patterns.Last_Index = 4, "four patterns");
      Assert
        (R.Patterns (1).Kind = Not_Pattern and then R.Patterns (1).Last = 3,
         "the not holds two");
      Assert
        (R.Patterns (2).Of_Thing = A_Section
         and then JSON.To_String (R.Patterns (2).First.Fixed) = """A""",
         "a section by its path");
      Assert
        (R.Patterns (3).Op = Is_Greater
         and then R.Patterns (3).First.Is_Variable
         and then R.Patterns (3).First.Variable = "w"
         and then JSON.To_String (R.Patterns (3).Second.Fixed) = "0",
         "an operator with its values");
      Assert
        (R.Patterns (4).Kind = Property_Pattern
         and then R.Patterns (4).Name = "status"
         and then JSON.To_String (R.Patterns (4).Second.Fixed)
                  = "[""x"",1,true]",
         "a property with a list");
   end The_Typed_Form_Is_Flat;

   procedure The_Shape_Is_Checked (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Refused ("[]", "1:1: a rule needs at least one pattern");
      Refused ("[:note, blocks, :b]", "1:2: " & Shape);
      Refused ("[[]]", "1:2: " & Shape);
      Refused ("[[:note, path, ""a""]," & LF & "  [:note, path]]",
               "2:3: " & Shape);
      Refused ("[[eq, 1]]", "1:2: " & Shape);
      Refused ("[[eq, 1, 1, 1]]", "1:2: " & Shape);
      Refused ("[[1, path, 1]]", "1:3: " & Shape);
      Refused ("[[:note, :name, 1]]", "1:10: " & Shape);
      Refused ("[[not]]", "1:3: a not needs at least one pattern");
      Refused ("[[not, :note]]", "1:8: " & Shape);
      Refused
        ("[[not, [not, [:note, path, ""a""]]]]",
         "1:9: a not cannot stand inside a not");
      Refused
        ("[[:note, path, :p]," & LF & " [gx, :p, 1]]",
         "2:3: 'gx' is no operator; the operators are eq, ne, lt, lte, gt, "
         & "gte, contains, starts_with, matches, glob, not");
   end The_Shape_Is_Checked;

   procedure Names_Are_Checked (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Refused
        ("[[:note, blocks, :b]," & LF & " [:b, blcoks, :c]]",
         "2:7: a block has no name 'blcoks'; its names are kind, text, "
         & "words, line, lines, section, links, depth, checked");
      Refused
        ("[[""A"", kind, :k]]",
         "1:8: a section has no name 'kind'; its names are text, words, "
         & "line, links");
      Refused
        ("[[:result, path, :p]]",
         "1:12: a result has no name 'path'; its names are outcome, summary",
         Result_Rule);
      Refused
        ("[[:note, blocks, :b], [:b, ""kind"", 1]]",
         "1:28: only :note and :result have properties; 'kind' in quotes is "
         & "one");
      Refused
        ("[[""A"", links, :l]]",
         "1:3: a text in the first place is a section of a note, and this "
         & "rule is about a result",
         Result_Rule);
   end Names_Are_Checked;

   procedure Values_Are_Checked (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      function No_Value (Name : String) return String is
        ("'" & Name & "' has no value yet; it has to stand in the last place "
         & "of a pattern above");

      Blocks : constant String := "[[:note, blocks, :b], ";
   begin
      Refused ("[[:b, kind, 1]]", "1:3: " & No_Value (":b"));
      Refused ("[[gt, :n, 1]]", "1:7: " & No_Value (":n"));
      Refused ("[[gt, 1, :n]]", "1:10: " & No_Value (":n"));
      Refused ("[[:result, outcome, 1]]", "1:3: " & No_Value (":result"));
      Refused
        ("[[:note, path, 1]]", "1:3: " & No_Value (":note"), Result_Rule);
      Refused
        ("[[not, [:note, path, :p]]," & LF & " [eq, :p, 1]]",
         "2:7: " & No_Value (":p"));
      Refused
        ("[[:note, path, :p], [:p, text, 1]]",
         "1:22: ':p' is a text, a number or a flag and has no names");
      Refused
        ("[[:note, path, [1, [2]]]]",
         "1:20: a list holds texts, numbers, True and False");
      Refused
        ("[[:note, path, [1, :p]]]",
         "1:20: a list holds texts, numbers, True and False");
      Refused
        ("[[:note, path, draft]]",
         "1:16: 'draft' is no value; a text stands in quotes");
      Refused
        ("[[eq, [1], 1]]", "1:7: a list can only stand in the last place");
      Refused
        ("[[:note, blocks, ""b""]]",
         "1:18: the value of 'blocks' is a variable");
      Refused
        ("[[:note, path, :p], [:note, blocks, :p]]",
         "1:37: ':p' has a value already and is no block");
      Refused
        (Blocks & "[eq, :b, 1]]",
         "1:28: ':b' is a block; only its names can be compared");
      Refused
        (Blocks & "[:b, kind, :note]]",
         "1:34: ':note' is a note; only its names can be compared");
   end Values_Are_Checked;

   procedure Properties_Are_Found (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R        : constant Rule :=
        Rule_Of
          ("[[:note, ""status"", ""x""], [:note, ""tags"", :t]," & LF
           & " [not, [:note, ""owner"", :o]], [:note, ""status"", :s]]");
      Declared : Text_Lists.Vector;
   begin
      Assert
        (Joined (Properties (R)) = "<status><tags><owner>",
         "says " & Joined (Properties (R)));
      Assert (Properties (Rule_Of (No_Hard_Wrap)).Is_Empty, "none");

      Declared.Append (+"status");
      Declared.Append (+"tags");
      Assert
        (Source_Errors.Image (Undeclared (R, Declared).Value)
         = "2:16: the schema has no field 'owner'",
         "says " & Source_Errors.Image (Undeclared (R, Declared).Value));
      Declared.Append (+"owner");
      Assert (not Undeclared (R, Declared).Found, "all are declared");
   end Properties_Are_Found;

   procedure Rules_On_The_Body_Are_Known (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (Reads_Body (Rule_Of (No_Hard_Wrap)), "blocks");
      Assert (Reads_Body (Rule_Of ("[[:note, sections, ""A""]]")), "sections");
      Assert
        (Reads_Body (Rule_Of ("[[not, [""A"", words, 0]]]")), "a section");
      Assert (not Reads_Body (Rule_Of (Tasks_Open)), "frontmatter and path");
      Assert
        (not Reads_Body (Rule_Of ("[[:note, ""blocks"", 1]]")),
         "a property with that name");
   end Rules_On_The_Body_Are_Known;

   procedure Messages_Are_Checked (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      R : constant Rule :=
        Rule_Of
          ("[[:note, path, :p_1], [not, [""A"", links, :link]], "
           & "[not, [""A"", words, :p]], [:note, content, :p]]");

      procedure Good (Message : String) is
      begin
         Assert (not Message_Problem (R, Message).Found, "good: " & Message);
      end Good;

      procedure Bad (Message, Expected : String) is
         Problem : constant Optional_Text.Option :=
           Message_Problem (R, Message);
      begin
         Assert (Problem.Found, "bad: " & Message);
         Assert
           (Problem.Value = Expected, "says " & To_String (Problem.Value));
      end Bad;
   begin
      Good ("");
      Good (":");
      Good (":p_1 of :note, :p.");
      Good ("path: text, 12:30 and Approach::Alternatives");
      Bad (":p and :other!", "':other' in the message is no variable of the "
           & "rule");
      Bad ("no :link", "':link' in the message has a value only inside a not");
   end Messages_Are_Checked;

   procedure Rules_Travel_As_JSON (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Same (Source : String; Kind : Rule_Kind := Note_Rule) is
         Back : constant Rule_Results.Result :=
           From_JSON (To_JSON (Rule_Of (Source, Kind)), Kind);
      begin
         Assert (Rule_Results.Is_Success (Back), "comes back: " & Source);
         Assert
           (Image (Rule_Results.Value (Back)) = Source,
            "says " & Image (Rule_Results.Value (Back)));
      end Same;

      Other : constant Rule_Results.Result :=
        From_JSON (JSON.Make_Integer (1), Note_Rule);
   begin
      Same (Links_Listed);
      Same (Tasks_Open);
      Same ("[[:result, ""ok"", [True, 1, ""a""]]]", Result_Rule);
      Assert
        (not Rule_Results.Is_Success (Other)
         and then Source_Errors.Image (Rule_Results.Error (Other))
                  = "1:1: a rule needs at least one pattern",
         "other JSON is no rule");
   end Rules_Travel_As_JSON;

   ---------------------------------------------------------------------------
   --  Working a rule out
   ---------------------------------------------------------------------------

   function Data_Of
     (Note : String; Path : String := "designs/synapse/A plan.md")
      return JSON.Value
   is (Note_Model.Data_Tree
         (Path, Note, (others => <>), With_Blocks => True));

   --  Lines 1 to 7 are frontmatter; the H1 is on line 8.
   Design : constant String :=
     "---" & LF
     & "title: A plan" & LF
     & "status: Ready" & LF
     & "tags: [vault, rules]" & LF
     & "created: ""2026-12-24T10:00:00+01:00""" & LF
     & "updated: soon" & LF
     & "---" & LF
     & "# A plan" & LF
     & "See [[Above]]." & LF
     & "## Summary" & LF
     & LF
     & "## Approach" & LF
     & "As [[One]] says, and [[Two]]" & LF
     & "and [[Listed]]." & LF
     & LF
     & "Not [[One]] again," & LF
     & "but wrapped." & LF
     & "- [x] done" & LF
     & "## References" & LF
     & "- [[Listed]]" & LF;

   --  Every fit as `<line: message>`.
   function Found
     (Source, Message : String; Data : JSON.Value;
      Kind : Rule_Kind := Note_Rule) return String
   is
      Result : Unbounded_String;
   begin
      for F of Every_Fit (Rule_Of (Source, Kind), Data, Message) loop
         Append (Result, "<" & F.Line'Image & ": " & F.Message & ">");
      end loop;
      return To_String (Result);
   end Found;

   procedure Finds
     (Source, Message, Expected : String; Data : JSON.Value;
      Kind : Rule_Kind := Note_Rule)
   is
      Said : constant String := Found (Source, Message, Data, Kind);
   begin
      Assert (Said = Expected, Source & " finds " & Said);
   end Finds;

   procedure Check_Fits
     (Source : String; Expected : Boolean; Data : JSON.Value;
      Kind : Rule_Kind := Note_Rule) is
   begin
      Assert
        (Fits (Rule_Of (Source, Kind), Data) = Expected,
         Source & (if Expected then " fits" else " does not fit"));
   end Check_Fits;

   procedure The_Rules_Of_The_Design_Work (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Data : constant JSON.Value := Data_Of (Design);
   begin
      Finds
        (Links_Listed, ":link is missing from References",
         "< 13: One is missing from References>"
         & "< 13: Two is missing from References>"
         & "< 16: One is missing from References>",
         Data);
      Finds
        (No_Hard_Wrap, "wrapped over :lines", "< 13: wrapped over 2>"
         & "< 16: wrapped over 2>", Data);
      Check_Fits (Tasks_Open, False, Data);
      Check_Fits
        (Tasks_Open, True,
         Data_Of
           ("---" & LF & "status: TODO" & LF & "---" & LF, "tasks/a.md"));
      Check_Fits
        ("[[not, [""Summary"", words, :words], [gt, :words, 0]]]", True, Data);
      Check_Fits
        ("[[not, [""Approach"", words, :words], [gt, :words, 0]]]", False,
         Data);
   end The_Rules_Of_The_Design_Work;

   procedure Names_Are_Read (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Data : constant JSON.Value := Data_Of (Design);
   begin
      Finds
        ("[[:note, path, :p], [:note, folder, :d], [:note, file_name, :f], "
         & "[:note, created_epoch, :c]]",
         ":note :p :d :f :c a:: 1:2",
         "< 0: designs/synapse/A plan.md designs/synapse/A plan.md designs "
         & "A plan 1798102800 a:: 1:2>",
         Data);
      Check_Fits
        ("[[:note, content, :c], [starts_with, :c, ""---""]]", True, Data);
      Finds
        ("[[:note, sections, :s]]", ":s",
         "< 10: Summary>< 12: Approach>< 19: References>", Data);
      Finds
        ("[[:note, blocks, :b], [:b, checked, :c], [:b, depth, :d]]",
         ":b :c :d", "< 18: done true 0>", Data);
      --  A property that is a list fits for each item.
      Finds ("[[:note, ""tags"", :t]]", ":t", "< 0: vault>< 0: rules>", Data);
      Finds
        ("[[:result, ""failing"", :n], [:result, outcome, :o], "
         & "[:result, summary, :s]]",
         ":n :o :s", "< 0: 2 Done ok>",
         JSON.Parse
           ("{""outcome"":""Done"",""summary"":""ok"","
            & """data"":{""failing"":2}}").Item,
         Result_Rule);
   end Names_Are_Read;

   procedure What_Is_Missing_Does_Not_Fit (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Data : constant JSON.Value := Data_Of (Design);
   begin
      Check_Fits ("[[:note, ""owner"", :o]]", False, Data);
      Check_Fits ("[[not, [:note, ""owner"", :o]]]", True, Data);
      Check_Fits ("[[:note, updated_epoch, :u]]", False, Data);
      Check_Fits ("[[""Problem"", text, :t]]", False, Data);
      Check_Fits ("[["""", text, :t]]", False, Data);
      Check_Fits
        ("[[:note, blocks, :b], [:b, section, """"], [:b, section, :s], "
         & "[:s, words, :w]]", False, Data);
      Check_Fits
        ("[[:note, blocks, :b], [:b, kind, ""paragraph""], "
         & "[:b, checked, :c]]", False, Data);
      Check_Fits ("[[:note, folder, :f]]", False, Data_Of ("", "a.md"));
      Check_Fits
        ("[[:note, ""tags"", :t]]", False,
         Data_Of ("---" & LF & "tags: []" & LF & "---" & LF));
      Check_Fits
        ("[[:result, ""failing"", :n]]", False,
         JSON.Parse ("{""data"":{""failing"":null}}").Item,
         Result_Rule);
      Check_Fits
        ("[[:result, ""failing"", :n]]", False,
         JSON.Parse ("{""outcome"":""Done"",""data"":null}").Item,
         Result_Rule);
   end What_Is_Missing_Does_Not_Fit;

   procedure Operators_Compare (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Data : constant JSON.Value := Data_Of (Design);

      procedure Check (Pattern : String; Expected : Boolean) is
      begin
         Check_Fits ("[[" & Pattern & "]]", Expected, Data);
      end Check;
   begin
      Check ("eq, 12, ""12""", True);
      Check ("eq, 12, 13", False);
      Check ("eq, ""b"", [""a"", ""b""]", True);
      Check ("eq, ""c"", [""a"", ""b""]", False);
      Check ("ne, 12, 13", True);
      Check ("ne, 12, ""12""", False);
      Check ("ne, ""c"", [""a"", ""b""]", True);
      Check ("ne, ""b"", [""a"", ""b""]", False);
      Check ("lt, 1, 2", True);
      Check ("lt, 2, 2", False);
      Check ("lte, 2, 2", True);
      Check ("lte, 3, 2", False);
      Check ("gt, 3, 2", True);
      Check ("gt, 2, 2", False);
      Check ("gt, 2, [5, 1]", True);
      Check ("gte, 2, 2", True);
      Check ("gte, 1, 2", False);
      Check ("contains, ""a long text"", ""long""", True);
      Check ("contains, ""long"", ""a long text""", False);
      Check ("contains, ""a long text"", [""short"", ""text""]", True);
      Check ("starts_with, ""a text"", ""a """, True);
      Check ("starts_with, ""a "", ""a text""", False);
      Check ("matches, ""a text"", ""t.xt$""", True);
      Check ("matches, ""t.xt$"", ""a text""", False);
      Check ("glob, ""tasks/a.md"", ""tasks/*""", True);
      Check ("glob, ""tasks/*"", ""tasks/a.md""", False);
      Check ("glob, ""tasks/a.md"", [""designs/*"", ""tasks/*""]", True);

      --  An object in a result is a value and no rule.
      Check_Fits
        ("[[:result, ""x"", :x], [contains, :x, ""a""]]", False,
         JSON.Parse ("{""data"":{""x"":{""nothing"":1}}}").Item, Result_Rule);
   end Operators_Compare;

   procedure The_Same_Variable_Joins (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Data : constant JSON.Value := Data_Of (Design);
   begin
      Finds
        ("[[""References"", links, :l], [:note, blocks, :b], "
         & "[:b, kind, ""paragraph""], [:b, links, :l]]",
         ":l", "< 13: Listed>", Data);
      Check_Fits
        ("[[:note, ""title"", :t], [:note, file_name, :t]]", True, Data);
      Check_Fits
        ("[[:note, ""title"", :t], [:note, folder, :t]]", False, Data);
      --  A variable of a not has its value there only.
      Check_Fits
        ("[[not, [:note, ""owner"", :x]], [:note, ""status"", :x], "
         & "[eq, :x, ""Ready""]]", True, Data);
   end The_Same_Variable_Joins;

   procedure The_Line_Is_Of_What_Was_Reached (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Data : constant JSON.Value := Data_Of (Design);
      Two  : constant String :=
        "[[:note, blocks, :b], [:b, section, ""Approach""], "
        & "[:b, kind, ""paragraph""]";
   begin
      --  The two paragraphs have a line each, the section only one.
      Finds (Two & "]", "wrapped", "< 13: wrapped>< 16: wrapped>", Data);
      Finds
        (Two & ", [:b, section, :s], [:s, words, :w]]", ":s",
         "< 12: Approach>", Data);
      Finds
        (Two & ", [not, [""Summary"", words, 1]]]", "x", "< 13: x>< 16: x>",
         Data);
      Finds ("[[:note, sections, ""Summary""]]", "x", "< 10: x>", Data);
      --  Two links on one line and one message.
      Finds
        ("[[:note, blocks, :b], [:b, line, 13], [:b, links, :l]]", "a link",
         "< 13: a link>", Data);
   end The_Line_Is_Of_What_Was_Reached;

   procedure A_Long_Rule_Is_Stopped (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Text : Unbounded_String;

      procedure Stopped (Source : String; Data : JSON.Value) is
         Ignored : Boolean;
      begin
         Ignored := Fits (Rule_Of (Source), Data);
         Assert (False, "is not stopped: " & Source);
      exception
         when Too_Long =>
            null;
      end Stopped;
   begin
      for I in 1 .. 2000 loop
         Append (Text, "- item" & I'Image & LF);
      end loop;
      Stopped
        ("[[:note, blocks, :a], [:a, text, :x], [:note, blocks, :b], "
         & "[:b, text, :y], [eq, :x, ""no""], [eq, :y, ""no""]]",
         Data_Of (To_String (Text)));
      --  A regular expression that gives up.
      Stopped
        ("[[matches, """ & String'(1 .. 40 => 'a')
         & """, ""a*a*a*a*a*a*b""]]",
         Data_Of (""));
      Check_Fits
        ("[[:note, blocks, :a], [:a, text, ""no""]]", False,
         Data_Of (To_String (Text)));
   end A_Long_Rule_Is_Stopped;

   procedure The_Path_Is_Tried_Alone (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Keeps (Source, Expected : String) is
         Said : constant String := Image (Path_Only (Rule_Of (Source)));
      begin
         Assert (Said = Expected, Source & " keeps " & Said);
      end Keeps;

      Only_Path : constant JSON.Value :=
        JSON.Make_Object ([(+"path", JSON.Make_String ("tasks/a.md"))]);
   begin
      Keeps (Tasks_Open, "[[:note, folder, ""tasks""]]");
      Keeps
        ("[[:note, ""status"", [""a"", ""b""]], [:note, path, :p], "
         & "[:note, blocks, :b], [glob, :p, [""tasks/*"", ""x/*""]], "
         & "[:b, text, :t], [ne, :t, :p]]",
         "[[:note, path, :p], [glob, :p, [""tasks/*"", ""x/*""]]]");
      Keeps
        ("[[not, [:note, folder, ""old""]], [not, [:note, path, :p], "
         & "[:note, ""title"", :p]]]",
         "[[not, [:note, folder, ""old""]]]");
      --  :t has its value from a pattern that is left out.
      Keeps
        ("[[:note, ""title"", :t], [:note, file_name, :t], [ne, :t, ""a""]]",
         "[]");
      Assert
        (Fits (Path_Only (Rule_Of (Links_Listed)), Only_Path),
         "nothing left fits");
      Assert
        (Fits (Path_Only (Rule_Of (Tasks_Open)), Only_Path), "the folder");
      Assert
        (not Fits
               (Path_Only (Rule_Of ("[[:note, folder, ""designs""]]")),
                Only_Path),
         "another folder");
   end The_Path_Is_Tried_Alone;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Patterns");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Good_Rules_Are_Read'Access, "Good rules are read");
      Register_Routine
        (T, The_Typed_Form_Is_Flat'Access, "The typed form is flat");
      Register_Routine
        (T, The_Shape_Is_Checked'Access, "The shape is checked");
      Register_Routine (T, Names_Are_Checked'Access, "Names are checked");
      Register_Routine (T, Values_Are_Checked'Access, "Values are checked");
      Register_Routine
        (T, Properties_Are_Found'Access, "Properties are found");
      Register_Routine
        (T, Rules_On_The_Body_Are_Known'Access,
         "Rules on the body are known");
      Register_Routine
        (T, Messages_Are_Checked'Access, "Messages are checked");
      Register_Routine
        (T, Rules_Travel_As_JSON'Access, "Rules travel as JSON");
      Register_Routine
        (T, The_Rules_Of_The_Design_Work'Access,
         "The rules of the design work");
      Register_Routine (T, Names_Are_Read'Access, "Names are read");
      Register_Routine
        (T, What_Is_Missing_Does_Not_Fit'Access,
         "What is missing does not fit");
      Register_Routine (T, Operators_Compare'Access, "Operators compare");
      Register_Routine
        (T, The_Same_Variable_Joins'Access, "The same variable joins");
      Register_Routine
        (T, The_Line_Is_Of_What_Was_Reached'Access,
         "The line is of what was reached");
      Register_Routine
        (T, A_Long_Rule_Is_Stopped'Access, "A long rule is stopped");
      Register_Routine
        (T, The_Path_Is_Tried_Alone'Access, "The path is tried alone");
   end Register_Tests;

end Synapse.Core.Patterns.Tests;
