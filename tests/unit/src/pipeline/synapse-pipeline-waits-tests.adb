with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Core.JSON;

package body Synapse.Pipeline.Waits.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   package JSON renames Synapse.Core.JSON;

   function Value (Text : String) return JSON.Value is
      Parsed : constant JSON.Parse_Result := JSON.Parse (Text);
   begin
      Assert (Parsed.Ok, "the sample is JSON: " & Text);
      return Parsed.Item;
   end Value;

   function Read_Back (Item : Wait) return Wait is
      Read : constant Wait_Results.Result :=
        From_JSON (Value (JSON.To_String (To_JSON (Item))));
   begin
      Assert
        (Wait_Results.Is_Success (Read),
         "reads back: "
         & (if Wait_Results.Is_Success (Read) then ""
            else To_String (Wait_Results.Error (Read))));
      return Wait_Results.Value (Read);
   end Read_Back;

   function Read_Back (Item : Reply) return Reply is
      Read : constant Reply_Results.Result :=
        From_JSON (Value (JSON.To_String (To_JSON (Item))));
   begin
      Assert
        (Reply_Results.Is_Success (Read),
         "reads back: "
         & (if Reply_Results.Is_Success (Read) then ""
            else To_String (Reply_Results.Error (Read))));
      return Reply_Results.Value (Read);
   end Read_Back;

   procedure Each_Wait_Round_Trips (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Asked : constant Wait :=
        (Kind        => Question,
         Step        => To_Unbounded_String ("Implement"),
         Visit       => 3,
         Attempt     => 2,
         Question    => To_Unbounded_String ("Which colour?"),
         Harness     => Harnesses.Codex,
         Permissions => Permission_Levels.Full_Access,
         Model       =>
           Synapse.Core.Optional_Text.Of_Value
             (To_Unbounded_String ("gpt-5")),
         Effort      =>
           Synapse.Core.Optional_Text.Of_Value
             (To_Unbounded_String ("high")),
         Session     =>
           Synapse.Core.Optional_Text.Of_Value
             (To_Unbounded_String ("0199-thread")),
         Directory   => To_Unbounded_String ("/work/repo"),
         Home        => To_Unbounded_String ("/home/me"),
         Day         => To_Unbounded_String ("2026/12/12"),
         Since       => To_Unbounded_String ("2026-12-12T10:00:00+01:00"));
      Edge_Wait : constant Wait :=
        (Kind      => Edge,
         Step      => To_Unbounded_String ("Review"),
         Question  => To_Unbounded_String ("Take the edge to Merge?"),
         Directory => To_Unbounded_String ("/work/repo"),
         Home      => To_Unbounded_String ("/home/me"),
         Day       => To_Unbounded_String ("2026/12/12"),
         Since     => To_Unbounded_String ("2026-12-12T11:00:00+01:00"),
         others    => <>);
      Text : constant String := JSON.To_String (To_JSON (Edge_Wait));
   begin
      Assert (Read_Back (Asked) = Asked, "a question wait round-trips");
      Assert (Read_Back (Edge_Wait) = Edge_Wait, "an edge wait round-trips");
      Assert
        (Ada.Strings.Fixed.Index (Text, """kind"":""edge""") > 0
         and then Ada.Strings.Fixed.Index (Text, """session"":null") > 0
         and then Ada.Strings.Fixed.Index (Text, """harness"":""Claude""") > 0,
         "an edge wait is written with its kind, no session and names: "
         & Text);
   end Each_Wait_Round_Trips;

   procedure A_Malformed_Wait_Is_Refused (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Good : constant String :=
        JSON.To_String
          (To_JSON
             (Wait'
                (Step   => To_Unbounded_String ("S"),
                 others => <>)));

      procedure Refused (Text, Where : String) is
         Read : constant Wait_Results.Result := From_JSON (Value (Text));
      begin
         Assert (not Wait_Results.Is_Success (Read), "refused: " & Text);
         Assert
           (Ada.Strings.Fixed.Index
              (To_String (Wait_Results.Error (Read)), Where) = 1,
            "names " & Where & ": " & To_String (Wait_Results.Error (Read)));
      end Refused;

      function Swapped (From, To : String) return String is
         At_From : constant Natural := Ada.Strings.Fixed.Index (Good, From);
      begin
         Assert (At_From > 0, "the sample has " & From);
         return Good (Good'First .. At_From - 1) & To
           & Good (At_From + From'Length .. Good'Last);
      end Swapped;
   begin
      Refused ("[]", "document");
      Refused
        (Swapped ("""kind"":""question""", """kind"":""ask"""),
         "document.kind");
      Refused
        (Swapped ("""visit"":1", """visit"":0"), "document.visit");
      Refused
        (Swapped ("""harness"":""Claude""", """harness"":""claude"""),
         "document.harness");
      Refused
        (Swapped ("""permissions"":""Workspace_Write""", """permissions"":1"),
         "document.permissions");
      Refused
        (Swapped ("""model"":null", """model"":3"), "document.model");
      Refused
        (Swapped ("""step"":""S"",", ""), "document: 'step' is missing");
   end A_Malformed_Wait_Is_Refused;

   procedure Each_Reply_Round_Trips (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Said : constant Reply :=
        (Kind => Answer, Text => To_Unbounded_String ("Blue."));
      Held : constant Reply := (Kind => Attached, Pid => 4242);
   begin
      Assert (Read_Back (Said) = Said, "an answer");
      Assert (Read_Back (Reply'(Kind => Take)).Kind = Take, "take");
      Assert (Read_Back (Held) = Held, "attached");
      Assert
        (Read_Back (Reply'(Kind => Detached)).Kind = Detached, "detached");
      Assert (Read_Back (Reply'(Kind => Done)).Kind = Done, "done");
      Assert
        (JSON.To_String (To_JSON (Said)) = "{""answer"":""Blue.""}",
         "an answer is written as one member: "
         & JSON.To_String (To_JSON (Said)));
      Assert
        (JSON.To_String (To_JSON (Held)) = "{""attached"":4242}",
         "attached is written with the pid: "
         & JSON.To_String (To_JSON (Held)));
   end Each_Reply_Round_Trips;

   procedure A_Malformed_Reply_Is_Refused (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);

      procedure Refused (Text, Where : String) is
         Read : constant Reply_Results.Result := From_JSON (Value (Text));
      begin
         Assert (not Reply_Results.Is_Success (Read), "refused: " & Text);
         Assert
           (Ada.Strings.Fixed.Index
              (To_String (Reply_Results.Error (Read)), Where) = 1,
            "names " & Where & ": " & To_String (Reply_Results.Error (Read)));
      end Refused;
   begin
      Refused ("{""yes"":true}", "document: 'yes' is not a reply");
      Refused ("{""answer"":""a"",""take"":true}", "document");
      Refused ("{}", "document");
      Refused ("{""answer"":""""}", "document.answer");
      Refused ("{""answer"":7}", "document.answer");
      Refused ("{""attached"":""12""}", "document.attached");
      Refused ("{""attached"":1.5}", "document.attached");
      Refused ("{""attached"":0}", "document.attached");
      Refused ("{""take"":false}", "document.take");
      Refused ("{""done"":1}", "document.done");
      Refused ("""Blue.""", "document");
   end A_Malformed_Reply_Is_Refused;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Waits");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Each_Wait_Round_Trips'Access, "Each kind of wait round-trips");
      Register_Routine
        (T, A_Malformed_Wait_Is_Refused'Access,
         "A malformed wait is refused, with the member named");
      Register_Routine
        (T, Each_Reply_Round_Trips'Access, "Each kind of reply round-trips");
      Register_Routine
        (T, A_Malformed_Reply_Is_Refused'Access,
         "An unknown member, two members, an empty answer and a pid that "
         & "is not a whole number are refused");
   end Register_Tests;

end Synapse.Pipeline.Waits.Tests;
