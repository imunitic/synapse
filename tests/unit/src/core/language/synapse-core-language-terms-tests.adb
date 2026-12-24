with AUnit.Assertions;

with Synapse.Core.Language.Parser;

package body Synapse.Core.Language.Terms.Tests is

   use AUnit.Assertions;
   use type Term_Vectors.Vector;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   Rule : constant String :=
     "[[:note, sections, ""a \""b\""\n""], [ne, :_s, ["""", 12, True, []]], "
     & "[not, [:b, checked, False]]]";

   --  The terms of Source, which must parse.
   function Read (Source : String) return Term_Vectors.Vector is
      R : constant Parser.Term_Results.Result :=
        Parser.Parse_Patterns (Source);
   begin
      Assert (Parser.Term_Results.Is_Success (R), "parses: " & Source);
      return Parser.Term_Results.Value (R);
   end Read;

   function Without_Places
     (Terms : Term_Vectors.Vector) return Term_Vectors.Vector
   is
      Result : Term_Vectors.Vector := Terms;
   begin
      for T of Result loop
         T.Line := 1;
         T.Column := 1;
      end loop;
      return Result;
   end Without_Places;

   procedure An_Image_Parses_Back (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (Image (Read (Rule)) = Rule, "says " & Image (Read (Rule)));
      Assert (Read (Image (Read (Rule))) = Read (Rule), "the same terms");
      Assert
        (Image (Read ("[ [:a," & LF & "b , 1] -- one" & LF & "]"))
         = "[[:a, b, 1]]",
         "on one line");
      Assert (Image (Read ("[]")) = "[]", "an empty list");
      Assert (Image (Term_Vectors.Empty_Vector) = "", "no list");
   end An_Image_Parses_Back;

   procedure Terms_Travel_As_JSON (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Expected : constant String :=
        "[[{""variable"":""note""},{""name"":""blocks""},""x"",3,true,"
        & "[false]]]";
      Made     : constant JSON.Value :=
        To_JSON (Read ("[[:note, blocks, ""x"", 3, True, [False]]]"));
   begin
      Assert
        (JSON.To_String (Made) = Expected, "says " & JSON.To_String (Made));
      Assert
        (From_JSON (To_JSON (Read (Rule))) = Without_Places (Read (Rule)),
         "back to the same terms");
      Assert (From_JSON (To_JSON (Read ("[]"))) = Read ("[]"), "empty list");
   end Terms_Travel_As_JSON;

   procedure Other_JSON_Gives_No_Terms (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Refused (Text : String) is
         Parsed : constant JSON.Parse_Result := JSON.Parse (Text);
      begin
         Assert (Parsed.Ok, "is JSON: " & Text);
         Assert (From_JSON (Parsed.Item).Is_Empty, "no terms: " & Text);
      end Refused;

      Too_Deep : constant String :=
        [1 .. Max_List_Depth + 1 => '['] & [1 .. Max_List_Depth + 1 => ']'];
   begin
      Refused ("{""=="": [1, 1]}");
      Refused ("""text""");
      Refused ("null");
      Refused ("[[null]]");
      Refused ("[1.5, 1]");
      Refused ("[-1, 1]");
      Refused ("[{""var"": ""a""}, 1]");
      Refused ("[{""variable"": 1}]");
      Refused ("[{""variable"": ""a b""}]");
      Refused ("[{""name"": ""True""}]");
      Refused ("[{""name"": ""a"", ""variable"": ""a""}]");
      Refused (Too_Deep);
   end Other_JSON_Gives_No_Terms;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Core.Language.Terms");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, An_Image_Parses_Back'Access, "An image parses back");
      Register_Routine
        (T, Terms_Travel_As_JSON'Access, "Terms travel as JSON");
      Register_Routine
        (T, Other_JSON_Gives_No_Terms'Access, "Other JSON gives no terms");
   end Register_Tests;

end Synapse.Core.Language.Terms.Tests;
