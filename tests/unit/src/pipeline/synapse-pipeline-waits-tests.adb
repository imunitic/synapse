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

      --  Asked as a wait of the kind Kind, which is written as Name.
      procedure Round_Trips (Kind : Wait_Kind; Name : String) is
         Item    : Wait := Asked;
         Written : Unbounded_String;
      begin
         Item.Kind := Kind;
         Written := To_Unbounded_String (JSON.To_String (To_JSON (Item)));
         Assert (Read_Back (Item) = Item, "round-trips: " & Name);
         Assert
           (Index (Written, """kind"":""" & Name & """") > 0,
            "is written as " & Name & ": " & To_String (Written));
      end Round_Trips;
   begin
      Round_Trips (Question, "question");
      Round_Trips (Edge, "edge");
      Round_Trips (Command, "command");
      Round_Trips (Steps, "steps");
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
        (Kind   => Answer,
         Text   => To_Unbounded_String ("Blue."),
         others => <>);
      Held : constant Reply :=
        (Kind => Attached, Pid => 4242, others => <>);
      Claude : constant Synapse.Core.Optional_Text.Option :=
        Synapse.Core.Optional_Text.Of_Value (To_Unbounded_String ("claude"));
      Said_By  : constant Reply :=
        (Kind => Answer, By => Claude, Text => To_Unbounded_String ("Blue."));
      Taken    : constant Reply := (Kind => Take, others => <>);
      Taken_By : constant Reply := (Kind => Take, By => Claude);
   begin
      Assert (Read_Back (Said) = Said, "an answer");
      Assert (Read_Back (Said_By) = Said_By, "an answer given by claude");
      Assert (Read_Back (Taken) = Taken, "take");
      Assert (Read_Back (Taken_By) = Taken_By, "a take given by claude");
      Assert (Read_Back (Held) = Held, "attached");
      Assert
        (Read_Back (Reply'(Kind => Detached, others => <>)).Kind = Detached,
         "detached");
      Assert
        (Read_Back (Reply'(Kind => Done, others => <>)).Kind = Done, "done");
      Assert
        (JSON.To_String (To_JSON (Said)) = "{""answer"":""Blue.""}",
         "an answer is written as one member: "
         & JSON.To_String (To_JSON (Said)));
      Assert
        (JSON.To_String (To_JSON (Said_By))
         = "{""answer"":""Blue."",""by"":""claude""}",
         "who answered is written after the answer: "
         & JSON.To_String (To_JSON (Said_By)));
      Assert
        (JSON.To_String (To_JSON (Taken_By))
         = "{""take"":true,""by"":""claude""}",
         "who took the edge is written after the take: "
         & JSON.To_String (To_JSON (Taken_By)));
      Assert
        (Reply_Results.Value
           (From_JSON (Value ("{""by"":""claude"",""answer"":""Blue.""}")))
         = Said_By,
         "the order of the two members does not matter");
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
      Refused ("{""by"":""claude""}", "document: 'by' is not a reply");
      Refused
        ("{""attached"":12,""by"":""claude""}",
         "document: 'by' goes only with");
      Refused
        ("{""by"":""claude"",""detached"":true}",
         "document: 'by' goes only with");
      Refused
        ("{""done"":true,""by"":""claude""}", "document: 'by' goes only with");
      Refused
        ("{""answer"":""a"",""take"":true,""by"":""claude""}",
         "document: expected exactly one of");
      Refused ("{""answer"":""a"",""by"":""""}", "document.by");
      Refused ("{""take"":true,""by"":""  ""}", "document.by");
      Refused ("{""take"":true,""by"":""a\nb""}", "document.by");
      Refused ("{""answer"":""a"",""by"":7}", "document.by");
      Refused ("{""answer"":"""",""by"":""claude""}", "document.answer");
   end A_Malformed_Reply_Is_Refused;

   procedure A_Pause_Request_Round_Trips (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Asked : constant Pause_Request :=
        (Paused => True,
         Since  => To_Unbounded_String ("2026-12-17T13:50:00+01:00"),
         others => <>);
      By_Claude : constant Pause_Request :=
        (Paused => False,
         By     =>
           Synapse.Core.Optional_Text.Of_Value
             (To_Unbounded_String ("claude")),
         Since  => To_Unbounded_String ("2026-12-17T13:55:00+01:00"));

      procedure Written_As (Item : Pause_Request; Text : String) is
         Written : constant String := JSON.To_String (To_JSON (Item));
         Read    : constant Pause_Results.Result := From_JSON (Value (Text));
      begin
         Assert (Written = Text, "written as " & Text & ": " & Written);
         Assert
           (Pause_Results.Is_Success (Read)
            and then Pause_Results.Value (Read) = Item,
            "and reads back the same: " & Text);
      end Written_As;
   begin
      Written_As
        (Asked, "{""paused"":true,""since"":""2026-12-17T13:50:00+01:00""}");
      Written_As
        (By_Claude,
         "{""paused"":false,""by"":""claude"","
         & """since"":""2026-12-17T13:55:00+01:00""}");
   end A_Pause_Request_Round_Trips;

   procedure A_Malformed_Pause_Request_Is_Refused
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);

      procedure Refused (Text, Where : String) is
         Read : constant Pause_Results.Result := From_JSON (Value (Text));
      begin
         Assert (not Pause_Results.Is_Success (Read), "refused: " & Text);
         Assert
           (Ada.Strings.Fixed.Index
              (To_String (Pause_Results.Error (Read)), Where) = 1,
            "names " & Where & ": " & To_String (Pause_Results.Error (Read)));
      end Refused;
   begin
      Refused ("true", "document: expected an object");
      Refused ("{""since"":""t""}", "document: 'paused' is missing");
      Refused ("{""paused"":true}", "document: 'since' is missing");
      Refused ("{""paused"":""yes"",""since"":""t""}", "document.paused");
      Refused ("{""paused"":true,""since"":7}", "document.since");
      Refused
        ("{""paused"":true,""by"":"""",""since"":""t""}", "document.by");
      Refused ("{""paused"":true,""by"":7,""since"":""t""}", "document.by");
   end A_Malformed_Pause_Request_Is_Refused;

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
         "An unknown member, two members, an empty answer, a pid that is "
         & "not a whole number and a misplaced or bad by are refused");
      Register_Routine
        (T, A_Pause_Request_Round_Trips'Access,
         "A request to pause or to go on round-trips, with and without by");
      Register_Routine
        (T, A_Malformed_Pause_Request_Is_Refused'Access,
         "A malformed request to pause is refused, with the member named");
   end Register_Tests;

end Synapse.Pipeline.Waits.Tests;
