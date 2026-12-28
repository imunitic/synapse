with AUnit.Assertions;

package body Synapse.Brain.Secrets.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   --  Text becomes Expected, holds a secret, and is done after one pass.
   procedure Check (Text, Expected : String) is
      Result : constant String := Redacted (Text);
   begin
      Assert (Result = Expected, "got: " & Result);
      Assert (Holds_Secret (Text), "holds a secret: " & Text);
      Assert (not Holds_Secret (Result), "a second pass changes: " & Result);
   end Check;

   procedure Check_Same (Text : String) is
   begin
      Assert (Redacted (Text) = Text, "got: " & Redacted (Text));
      Assert (not Holds_Secret (Text), "holds no secret: " & Text);
   end Check_Same;

   procedure The_Value_After_A_Name (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check ("password=made-up rest", "password=[secret] rest");
      Check ("passwd: made-up", "passwd: [secret]");
      Check ("secret = made-up", "secret = [secret]");
      Check ("token:made-up", "token:[secret]");
      Check ("api_key=made-up", "api_key=[secret]");
      Check ("api-key=made-up", "api-key=[secret]");
      Check ("apikey=made-up", "apikey=[secret]");
      Check ("Token := made-up", "Token := [secret]");
      Check ("export DB_PASSWORD=made-up", "export DB_PASSWORD=[secret]");
      Check ("AWS_SECRET_ACCESS_KEY=ab/cd+ef=",
             "AWS_SECRET_ACCESS_KEY=[secret]");
      Check ("a=1" & LF & "token=x" & LF & "b=2",
             "a=1" & LF & "token=[secret]" & LF & "b=2");
      Check ("password=one token=two", "password=[secret] token=[secret]");
   end The_Value_After_A_Name;

   procedure A_Quoted_Value (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check ("password=""two words"" rest", "password=""[secret]"" rest");
      Check ("password='a""b' rest", "password='[secret]' rest");
      Check ("{""token"": ""made-up"", ""id"": 7}",
             "{""token"": ""[secret]"", ""id"": 7}");
      Check ("""token"": ""a\""b"" rest", """token"": ""[secret]"" rest");
      Check ("""{\""token\"":\""made up\"",\""id\"":7}""",
             """{\""token\"":\""[secret]\"",\""id\"":7}""");
      Check ("password=""cut off" & LF & "next",
             "password=""[secret]" & LF & "next");
   end A_Quoted_Value;

   procedure The_Word_After_A_Scheme (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check ("-H ""Authorization: Bearer made.up"" x",
             "-H ""Authorization: Bearer [secret]"" x");
      Check ("Authorization: Basic bWFkZTp1cA==",
             "Authorization: Basic [secret]");
      Check ("token: Bearer made-up rest", "token: [secret] rest");
      Check ("Bearer token: made-up", "Bearer token: [secret]");
   end The_Word_After_A_Scheme;

   procedure A_Login_In_A_Url (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check ("clone https://me:made-up@host/a.git",
             "clone https://[secret]@host/a.git");
      Check ("postgres://me:a@b@host:5432/db",
             "postgres://[secret]@host:5432/db");
      Check_Same ("ssh://git@host/a.git");
      Check_Same ("http://host:80/a@b");
   end A_Login_In_A_Url;

   procedure The_Start_Of_A_Token (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check ("use ghp_made0up.", "use [secret].");
      Check ("(gho_made0up)", "([secret])");
      Check ("github_pat_made_up", "[secret]");
      Check ("sk-made-up", "[secret]");
      Check ("xoxb-1-made", "[secret]");
      Check ("xoxp-1-made", "[secret]");
      Check ("glpat-made_up", "[secret]");
      Check ("AKIAMADEUP", "[secret]");
      Check ("https://ghp_made0up@host/a", "https://[secret]@host/a");
      Check_Same ("tokens start with ghp_ or sk-");
      Check_Same ("the task-list and the disk-size");
   end The_Start_Of_A_Token;

   procedure A_Json_Web_Token (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check ("got eyJhbGc.eyJzdWI.c2ln-_ back", "got [secret] back");
      Check_Same ("eyJhbGc is how one starts");
      Check_Same ("eyJhbGc.txt");
   end A_Json_Web_Token;

   procedure A_Private_Key (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Head  : constant String := "-----BEGIN OPENSSH PRIVATE KEY-----" & LF;
      Block : constant String :=
        Head & "bWFkZQ==" & LF & "dXA=" & LF
        & "-----END OPENSSH PRIVATE KEY-----";
   begin
      Check ("a" & LF & Block & LF & "b", "a" & LF & "[secret]" & LF & "b");
      Check ("secret=""" & Block & """ b", "secret=""[secret]"" b");
      Check ("a " & Head & "bWFkZQ==" & LF & "dX", "a [secret]");
      Check_Same
        ("-----BEGIN CERTIFICATE-----" & LF & "bWFkZQ==" & LF
         & "-----END CERTIFICATE-----");
   end A_Private_Key;

   procedure Other_Texts_Stay (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Check_Same ("");
      Check_Same ("the token is printed on standard output");
      Check_Same ("62f038aa1c4e5b7d9f00112233445566778899aa");
      Check_Same ("SYNAPSE_BRAIN_SLEEP_TOKENS=300000");
      Check_Same ("password=");
      Check_Same ("token:" & LF & "next line");
      Check_Same ("VisualBasic code");
      Check_Same ("Ivica Muniti" & Character'Val (16#C4#)
                  & Character'Val (16#87#) & " wrote it");
   end Other_Texts_Stay;

   procedure Any_Bounds_Will_Do (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Text : constant String := "xx token=made-up";
   begin
      Assert
        (Redacted (Text (4 .. Text'Last)) = "token=[secret]",
         "a slice that does not start at 1");
   end Any_Bounds_Will_Do;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Secrets");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, The_Value_After_A_Name'Access, "The value after a name");
      Register_Routine (T, A_Quoted_Value'Access, "A quoted value");
      Register_Routine
        (T, The_Word_After_A_Scheme'Access, "The word after a scheme");
      Register_Routine (T, A_Login_In_A_Url'Access, "A login in a URL");
      Register_Routine
        (T, The_Start_Of_A_Token'Access, "The start of a token");
      Register_Routine (T, A_Json_Web_Token'Access, "A JSON Web Token");
      Register_Routine (T, A_Private_Key'Access, "A private key");
      Register_Routine (T, Other_Texts_Stay'Access, "Other texts stay");
      Register_Routine (T, Any_Bounds_Will_Do'Access, "Any bounds will do");
   end Register_Tests;

end Synapse.Brain.Secrets.Tests;
