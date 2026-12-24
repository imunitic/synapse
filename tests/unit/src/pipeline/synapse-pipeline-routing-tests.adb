with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with Synapse.Pipeline.Guards;

package body Synapse.Pipeline.Routing.Tests is

   use AUnit.Assertions;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function Rule (Text : String) return JSON.Value is
      Parsed : constant JSON.Parse_Result := JSON.Parse (Text);
   begin
      Assert (Parsed.Ok, "the sample is JSON: " & Text);
      return Parsed.Item;
   end Rule;

   --  The result of a step.
   function Result
     (Outcome : String; Data : String := "{}") return JSON.Value is
     (Guards.View (Outcome, "a summary", Rule (Data)));

   --  The edges of a small pipeline: 1 A->B, 2 B->A on Changes_Requested up
   --  to 3 times, 3 B->B when data.n is 1 up to 2 times, 4 B->C unguarded.
   function Edges return Resolved.Edge_Vectors.Vector is
      Result : Resolved.Edge_Vectors.Vector;

      function Edge
        (From, To : String; Guard : String := ""; Max : Natural := 0)
         return Resolved.Edge
      is
        (From => To_Unbounded_String (From), To => To_Unbounded_String (To),
         Has_Guard => Guard /= "",
         Guard => (if Guard = "" then JSON.Null_Value else Rule (Guard)),
         Max_Iterations => Max, Max_Extensions => 0, Ask => False,
         While_Decreasing => Null_Unbounded_String);
   begin
      Result.Append (Edge ("A", "B"));
      Result.Append
        (Edge
           ("B", "A",
            "{""=="": [{""var"": ""outcome""}, ""Changes_Requested""]}", 3));
      Result.Append
        (Edge ("B", "B", "{""=="": [{""var"": ""data.n""}, 1]}", 2));
      Result.Append (Edge ("B", "C"));
      return Result;
   end Edges;

   function Counts (A, B, C, D : Natural) return Count_Vectors.Vector is
      Result : Count_Vectors.Vector;
   begin
      Result.Append (A);
      Result.Append (B);
      Result.Append (C);
      Result.Append (D);
      return Result;
   end Counts;

   --  The edge that fires from Step, or 0.
   function Fires
     (Fired : Count_Vectors.Vector; Step : String; Of_Result : JSON.Value)
      return Natural
   is
      R : constant Route_Results.Result :=
        Route_After
          (Edges, Fired, Compared_Vectors.Empty_Vector,
           Count_Vectors.Empty_Vector, Step, Of_Result);
   begin
      Assert
        (Route_Results.Is_Success (R),
         "routes: "
         & (if Route_Results.Is_Success (R) then ""
            else To_String (Route_Results.Error (R))));
      return (if Route_Results.Is_Success (R)
                and then Route_Results.Value (R).Kind = Fires
              then Route_Results.Value (R).Edge else 0);
   end Fires;

   procedure The_First_Edge_Whose_Guard_Holds_Fires
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      None : constant Count_Vectors.Vector := Counts (0, 0, 0, 0);
   begin
      Assert (Fires (None, "A", Result ("x")) = 1, "an unguarded edge");
      Assert
        (Fires (None, "B", Result ("Changes_Requested")) = 2,
         "a guard that holds");
      Assert
        (Fires (None, "B", Result ("Changes_Requested", "{""n"": 1}")) = 2,
         "the first of two that hold, in the order written");
      Assert
        (Fires (None, "B", Result ("Approved", "{""n"": 1}")) = 3,
         "the second when only it holds");
      Assert
        (Fires (None, "B", Result ("Approved")) = 4,
         "the unguarded one when no guard holds");
      Assert (Fires (None, "C", Result ("x")) = 0, "no edge leaves C");
      Assert (Fires (None, "a", Result ("x")) = 0, "names are exact");
   end The_First_Edge_Whose_Guard_Holds_Fires;

   procedure An_Edge_That_Has_Fired_Its_Bound_Is_Passed_Over
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Changes : constant JSON.Value :=
        Result ("Changes_Requested", "{""n"": 1}");
   begin
      Assert
        (Fires (Counts (0, 2, 0, 0), "B", Changes) = 2, "one short of 3");
      Assert
        (Fires (Counts (0, 3, 0, 0), "B", Changes) = 3,
         "at its bound, so the next that holds");
      Assert
        (Fires (Counts (0, 3, 2, 0), "B", Changes) = 4,
         "both at their bounds, so the unguarded");
      Assert
        (Fires (Counts (9, 0, 0, 9), "A", Result ("x")) = 1,
         "an edge with no bound never runs out");
      Assert
        (Fires (Counts (0, 3, 2, 9), "B", Changes) = 4,
         "even after many");
      declare
         Short : Count_Vectors.Vector;
      begin
         Assert
           (Fires (Short, "B", Result ("Changes_Requested")) = 2,
            "a counts list shorter than the edges means none fired");
      end;
   end An_Edge_That_Has_Fired_Its_Bound_Is_Passed_Over;

   procedure A_Guard_That_Fails_Fails_The_Routing (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Broken : Resolved.Edge_Vectors.Vector;
   begin
      Broken.Append
        (Resolved.Edge'
           (From => To_Unbounded_String ("A"),
            To => To_Unbounded_String ("B"), Has_Guard => True,
            Guard => Rule ("{""var"": ""outcome""}"), others => <>));
      declare
         R : constant Route_Results.Result :=
           Route_After
             (Broken, Count_Vectors.Empty_Vector, Compared_Vectors.Empty_Vector,
              Count_Vectors.Empty_Vector, "A", Result ("x"));
      begin
         Assert
           (not Route_Results.Is_Success (R)
            and then Ada.Strings.Fixed.Index
                       (To_String (Route_Results.Error (R)),
                        "edge A -> B: the guard did not come to true or false")
                     > 0,
            "it names the edge");
      end;
   end A_Guard_That_Fails_Fails_The_Routing;

   procedure A_Guard_In_Patterns_Routes_By_The_Data
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Guarded : Resolved.Edge_Vectors.Vector;

      --  The edge that fires from A for a result whose data is Data, or 0.
      function Taken (Data : String) return Natural is
         R : constant Route_Results.Result :=
           Route_After
             (Guarded, Count_Vectors.Empty_Vector,
              Compared_Vectors.Empty_Vector, Count_Vectors.Empty_Vector, "A",
              Result ("Tested", Data));
      begin
         Assert (Route_Results.Is_Success (R), "routes " & Data);
         return (if Route_Results.Value (R).Kind = Fires
                 then Route_Results.Value (R).Edge else 0);
      end Taken;
   begin
      --  When => [[:result, "failing", :count], [gt, :count, 0]]
      Guarded.Append
        (Resolved.Edge'
           (From => To_Unbounded_String ("A"),
            To => To_Unbounded_String ("B"), Has_Guard => True,
            Guard =>
              Rule
                ("[[{""variable"": ""result""}, ""failing"", "
                 & "{""variable"": ""count""}], "
                 & "[{""name"": ""gt""}, {""variable"": ""count""}, 0]]"),
            others => <>));
      Assert (Taken ("{""failing"": 2}") = 1, "two failing");
      Assert (Taken ("{""failing"": 0}") = 0, "none failing");
      Assert (Taken ("{}") = 0, "no such field");
   end A_Guard_In_Patterns_Routes_By_The_Data;

   procedure A_Decreasing_Edge_Fires_Only_On_A_Lower_Value
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Loops : Resolved.Edge_Vectors.Vector;
      Last  : Compared_Vectors.Vector;

      --  The edge that fires from A for a result whose data is Data, or 0.
      function Taken (Data : String; Outcome : String := "More")
         return Natural
      is
         R : constant Route_Results.Result :=
           Route_After
             (Loops, Count_Vectors.Empty_Vector, Last,
              Count_Vectors.Empty_Vector, "A", Result (Outcome, Data));
      begin
         Assert (Route_Results.Is_Success (R), "routes");
         return (if Route_Results.Value (R).Kind = Fires
                 then Route_Results.Value (R).Edge else 0);
      end Taken;
   begin
      Loops.Append
        (Resolved.Edge'
           (From => To_Unbounded_String ("A"),
            To => To_Unbounded_String ("A"), Has_Guard => True,
            Guard => Rule ("{""=="": [{""var"": ""outcome""}, ""More""]}"),
            While_Decreasing => To_Unbounded_String ("left"), others => <>));
      Loops.Append
        (Resolved.Edge'
           (From => To_Unbounded_String ("A"),
            To => To_Unbounded_String ("B"), others => <>));

      Assert (Taken ("{""left"": 900}") = 1, "the first time, any value");
      Last.Append (Compared'(Found => True, Value => 3));
      Assert (Taken ("{""left"": 2}") = 1, "lower");
      Assert (Taken ("{""left"": 0}") = 1, "zero is allowed");
      Assert (Taken ("{""left"": 3}") = 2, "the same is passed over");
      Assert (Taken ("{""left"": 4}") = 2, "higher is passed over");
      Assert (Taken ("{""left"": -1}") = 2, "below zero is passed over");
      Assert (Taken ("{}") = 2, "no value is passed over");
      Assert (Taken ("{""left"": ""1""}") = 2, "a text is no value");
      Assert (Taken ("{""left"": 2}", "Done") = 2, "its guard has to hold");

      Last.Clear;
      Assert (Taken ("{""left"": -1}") = 2, "below zero the first time too");
   end A_Decreasing_Edge_Fires_Only_On_A_Lower_Value;

   --  What routing from A comes to, in words: "fires N", "asks N X" for the
   --  edge N and its extension X, "asks N X ask" when the edge has Ask,
   --  "none", or "failed".
   function Said
     (Edges  : Resolved.Edge_Vectors.Vector;
      Fired  : Count_Vectors.Vector;
      Used   : Count_Vectors.Vector;
      Of_Result : JSON.Value;
      Last   : Compared_Vectors.Vector := Compared_Vectors.Empty_Vector;
      After  : Natural := 0) return String
   is
      function Image (N : Natural) return String is
        (Ada.Strings.Fixed.Trim (Natural'Image (N), Ada.Strings.Left));

      R : constant Route_Results.Result :=
        Route_After (Edges, Fired, Last, Used, "A", Of_Result, After);
   begin
      if not Route_Results.Is_Success (R) then
         return "failed";
      end if;
      declare
         Chosen : constant Route := Route_Results.Value (R);
      begin
         return
           (case Chosen.Kind is
              when No_Edge => "none",
              when Fires   => "fires " & Image (Chosen.Edge),
              when Asks    =>
                "asks " & Image (Chosen.Asked_Edge) & " "
                & Image (Chosen.Extension)
                & (if Chosen.Ask_Edge then " ask" else ""));
      end;
   end Said;

   function One (N : Natural) return Count_Vectors.Vector is
      Result : Count_Vectors.Vector;
   begin
      Result.Append (N);
      return Result;
   end One;

   --  An edge from A to A, guarded by the outcome More when Guarded, else by
   --  a guard that does not come to true or false.
   function Extended
     (Max, Extensions : Natural; Field : String := "";
      Guarded : Boolean := True) return Resolved.Edge is
     (From => To_Unbounded_String ("A"), To => To_Unbounded_String ("A"),
      Has_Guard => True,
      Guard =>
        Rule (if Guarded
              then "{""=="": [{""var"": ""outcome""}, ""More""]}"
              else "{""var"": ""outcome""}"),
      Max_Iterations => Max, Max_Extensions => Extensions, Ask => False,
      While_Decreasing => To_Unbounded_String (Field));

   function Only (Item : Resolved.Edge) return Resolved.Edge_Vectors.Vector is
      Result : Resolved.Edge_Vectors.Vector;
   begin
      Result.Append (Item);
      return Result;
   end Only;

   procedure A_Spent_Edge_Asks_While_It_Has_Extensions
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Loops : constant Resolved.Edge_Vectors.Vector := Only (Extended (2, 2));
      Broken : constant Resolved.Edge_Vectors.Vector :=
        Only (Extended (2, 2, Guarded => False));
      None  : Count_Vectors.Vector;
      More  : constant JSON.Value := Result ("More");

      procedure Expect (Fired : Natural; Wanted : String) is
         Got : constant String := Said (Loops, One (Fired), None, More);
      begin
         Assert (Got = Wanted, "fired" & Natural'Image (Fired) & ": " & Got);
      end Expect;
   begin
      Expect (0, "fires 1");
      Expect (1, "fires 1");
      Expect (2, "asks 1 1");
      Expect (3, "asks 1 2");
      Expect (4, "none");
      Expect (9, "none");
      Assert
        (Said (Loops, One (2), None, Result ("Done")) = "none",
         "a guard that does not hold asks nothing");
      Assert
        (Said (Loops, One (2), One (2), More) = "asks 1 1",
         "the counted extensions are only a decreasing edge's");
      Assert
        (Said (Broken, One (3), None, More) = "failed",
         "a spent edge with an extension left has its guard looked at");
      Assert
        (Said (Broken, One (4), None, More) = "none",
         "one with none left does not");
   end A_Spent_Edge_Asks_While_It_Has_Extensions;

   procedure A_Decreasing_Edge_Asks_When_Its_Value_Does_Not_Fall
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Loops : constant Resolved.Edge_Vectors.Vector :=
        Only (Extended (0, 2, "left"));
      Last  : Compared_Vectors.Vector;

      function Of_Data (Used : Natural; Data : String) return String is
        (Said (Loops, One (7), One (Used), Result ("More", Data), Last));
   begin
      Assert
        (Of_Data (0, "{""left"": -1}") = "asks 1 1",
         "below zero, the first time too");
      Last.Append (Compared'(Found => True, Value => 3));
      Assert (Of_Data (0, "{""left"": 2}") = "fires 1", "lower");
      Assert (Of_Data (0, "{""left"": 3}") = "asks 1 1", "the same");
      Assert (Of_Data (1, "{""left"": 4}") = "asks 1 2", "higher");
      Assert (Of_Data (1, "{}") = "asks 1 2", "no value");
      Assert (Of_Data (2, "{""left"": 3}") = "none", "none left");
      Assert
        (Of_Data (2, "{""left"": 2}") = "fires 1",
         "with none left it still fires on its own while the value falls");
      Assert
        (Said (Loops, One (7), One (0), Result ("Done"), Last) = "none",
         "its guard has to hold");
      Assert
        (Said (Loops, One (7), Count_Vectors.Empty_Vector,
               Result ("More", "{""left"": 3}"), Last) = "asks 1 1",
         "a counts list shorter than the edges means none used");
   end A_Decreasing_Edge_Asks_When_Its_Value_Does_Not_Fall;

   procedure A_Decreasing_Edge_With_A_Number_Spends_It_On_Its_Own_Firings
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Loops : constant Resolved.Edge_Vectors.Vector :=
        Only (Extended (2, 2, "left"));
      Last  : Compared_Vectors.Vector;

      procedure Expect (Fired, Used, Left : Natural; Wanted : String) is
         Got : constant String :=
           Said
             (Loops, One (Fired), One (Used),
              Result
                ("More",
                 "{""left"":" & Natural'Image (Left) & "}"),
              Last);
      begin
         Assert
           (Got = Wanted,
            "fired" & Natural'Image (Fired) & ", used" & Natural'Image (Used)
            & ", left" & Natural'Image (Left) & ": " & Got);
      end Expect;
   begin
      Last.Append (Compared'(Found => True, Value => 5));
      Expect (1, 0, 4, "fires 1");
      Expect (1, 0, 5, "asks 1 1");
      Expect (2, 0, 4, "asks 1 1");
      Expect (2, 1, 4, "fires 1");
      Expect (3, 1, 4, "asks 1 2");
      Expect (3, 2, 4, "fires 1");
      Expect (3, 2, 5, "none");
      Expect (4, 2, 4, "none");
   end A_Decreasing_Edge_With_A_Number_Spends_It_On_Its_Own_Firings;

   procedure Routing_Can_Start_After_An_Edge (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Loops : Resolved.Edge_Vectors.Vector := Only (Extended (1, 1));
      Fired : Count_Vectors.Vector := One (1);
      None  : Count_Vectors.Vector;
      More  : constant JSON.Value := Result ("More");

      function From_After (After : Natural) return String is
        (Said (Loops, Fired, None, More, After => After));
   begin
      Loops.Append (Extended (1, 1));
      Loops.Append (Extended (0, 0));
      Fired.Append (1);
      Assert (From_After (0) = "asks 1 1", "the first that asks");
      Assert (From_After (1) = "asks 2 1", "the next that asks");
      Assert (From_After (2) = "fires 3", "the one that fires");
      Assert (From_After (3) = "none", "none is left");
   end Routing_Can_Start_After_An_Edge;

   procedure An_Ask_Edge_Asks_Before_It_Fires (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      More : constant JSON.Value := Result ("More");

      --  An edge from A to End with Ask, guarded by the outcome More.
      Asking : constant Resolved.Edge :=
        (From => To_Unbounded_String ("A"), To => To_Unbounded_String ("End"),
         Has_Guard => True,
         Guard => Rule ("{""=="": [{""var"": ""outcome""}, ""More""]}"),
         Max_Iterations => 1, Max_Extensions => 0, Ask => True,
         While_Decreasing => Null_Unbounded_String);
      Edges : Resolved.Edge_Vectors.Vector := Only (Asking);
      Fired : Count_Vectors.Vector := One (0);
      None  : Count_Vectors.Vector;
   begin
      Edges.Append
        ((Asking with delta
            To => To_Unbounded_String ("B"), Has_Guard => False,
            Guard => JSON.Null_Value, Max_Iterations => 0, Ask => False));
      Fired.Append (0);
      Assert
        (Said (Edges, Fired, None, More) = "asks 1 1 ask",
         "its guard holds, so it asks with Ask_Edge");
      Assert
        (Said (Edges, Fired, None, Result ("Done")) = "fires 2",
         "its guard does not hold, so the next edge fires");
      Fired.Replace_Element (1, 1);
      Assert
        (Said (Edges, Fired, None, More) = "fires 2",
         "fired its one iteration, so it is passed over");
      Assert
        (Said (Only (Extended (1, 1)), One (1), None, More) = "asks 1 1",
         "an extension route has Ask_Edge false");
   end An_Ask_Edge_Asks_Before_It_Fires;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Pipeline.Routing");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, The_First_Edge_Whose_Guard_Holds_Fires'Access,
         "The first edge whose guard holds fires");
      Register_Routine
        (T, An_Edge_That_Has_Fired_Its_Bound_Is_Passed_Over'Access,
         "An edge that has fired its bound is passed over");
      Register_Routine
        (T, A_Guard_That_Fails_Fails_The_Routing'Access,
         "A guard that fails fails the routing");
      Register_Routine
        (T, A_Decreasing_Edge_Fires_Only_On_A_Lower_Value'Access,
         "A decreasing edge fires only on a lower value");
      Register_Routine
        (T, A_Spent_Edge_Asks_While_It_Has_Extensions'Access,
         "A spent edge asks while it has extensions");
      Register_Routine
        (T, A_Decreasing_Edge_Asks_When_Its_Value_Does_Not_Fall'Access,
         "A decreasing edge asks when its value does not fall");
      Register_Routine
        (T,
         A_Decreasing_Edge_With_A_Number_Spends_It_On_Its_Own_Firings'Access,
         "A decreasing edge with a number spends it on its own firings");
      Register_Routine
        (T, Routing_Can_Start_After_An_Edge'Access,
         "Routing can start after an edge");
      Register_Routine
        (T, An_Ask_Edge_Asks_Before_It_Fires'Access,
         "An Ask edge asks before it fires");
      Register_Routine
        (T, A_Guard_In_Patterns_Routes_By_The_Data'Access,
         "A guard in patterns routes by the data");
   end Register_Tests;

end Synapse.Pipeline.Routing.Tests;
