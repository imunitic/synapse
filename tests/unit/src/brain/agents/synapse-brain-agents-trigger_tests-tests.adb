with AUnit.Assertions;

package body Synapse.Brain.Agents.Trigger_Tests.Tests is

   use AUnit.Assertions;
   use type Conversations.Turn_Kind;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function "+" (S : String) return Unbounded_String
   renames To_Unbounded_String;

   procedure Say
     (S : in out Session; Kind : Conversations.Turn_Kind; Text : String) is
   begin
      S.Turns.Append
        (Conversations.Turn'(Kind => Kind, Text => +Text, others => <>));
      if Kind = Conversations.Command then
         S.Turns.Append
           (Conversations.Turn'
              (Kind => Conversations.Result, Text => +"done", others => <>));
      end if;
   end Say;

   function Probe_For
     (Term    : String;
      Topic   : String := "";
      Source  : String := "") return Probe_Vectors.Vector
   is
      P : Probe;
   begin
      P.Topic := +Topic;
      P.Source := +Source;
      P.Trigger.Terms.Append (+Term);
      return Probe_Vectors.To_Vector (P, 1);
   end Probe_For;

   procedure When_A_Firing_Was_Needed (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S      : Session := (Harness => Claude, others => <>);
      Probes : Probe_Vectors.Vector := Probe_For ("hurl", Source => "a.md");
   begin
      Say (S, Conversations.Person, "call it with hurl");  --  1: needed, 9
      Say (S, Conversations.Command, "hurl a.hurl");             --  2, 3: too
      S.Turns.Append
        (Conversations.Turn'
           (Kind => Conversations.Command, Text => +"hurl b", others => <>));
      S.Turns.Append                                        --  4, 5: failed
        (Conversations.Turn'
           (Kind => Conversations.Error, Text => +"no file", others => <>));
      Say (S, Conversations.Agent, "hurl says no");  --  6: no lookup
      Say (S, Conversations.Command, "synapse vault-read a.md"); --  7, 8
      Say (S, Conversations.Command, "hurl c");  --  9, 10: vain
      Say (S, Conversations.Person, "thanks");                   --  11
      Say (S, Conversations.Command, "hurl d");  --  12, 13: needed
      Say (S, Conversations.Person, "no, not like that");        --  14
      S.Corrections := [14];
      Try (Probes, S, Examples_From => Claude);
      Assert (Probes (1).Fired = 5, "fired" & Probes (1).Fired'Image);
      Assert (Probes (1).Needed = 4, "needed" & Probes (1).Needed'Image);
      Assert
        (Natural (Probes (1).Examples.Length) = 1
         and then
           Probes (1).Examples (1) = "hurl c" & Character'Val (10) & "done",
         "the one in vain is the example");

      Try (Probes, S, Examples_From => Codex);
      Assert
        (Probes (1).Fired = 10
         and then Natural (Probes (1).Examples.Length) = 1,
         "no example from another harness");
   end When_A_Firing_Was_Needed;

   procedure Where_A_Trigger_Fires (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S      : Session :=
        (Harness => Claude, Topic => +"wd", others => <>);
      Probes : Probe_Vectors.Vector;
   begin
      Say (S, Conversations.Command, "git push");
      Probes := Probe_For ("push", Topic => "other");
      Try (Probes, S, Claude);
      Assert (Probes (1).Fired = 0, "not in another project");

      Probes := Probe_For ("push", Topic => "wd");
      Probes (1).Trigger.Any := False;
      Probes (1).Trigger.State := After_Error;
      Try (Probes, S, Claude);
      Assert (Probes (1).Fired = 0, "not in another state");
      Probes (1).Trigger.State := Before_Irreversible;
      Try (Probes, S, Claude);
      Assert (Probes (1).Fired = 1, "in its state");
      Probes (1).Trigger.Origin := Origin_Of (Codex);
      Try (Probes, S, Claude);
      Assert (Probes (1).Fired = 1, "not in another harness");
   end Where_A_Trigger_Fires;

   procedure Commands_Of_The_Brain_Are_Left_Out
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      S      : Session := (Harness => Claude, others => <>);
      Probes : Probe_Vectors.Vector := Probe_For ("hurl", Source => "a.md");
   begin
      Say (S, Conversations.Command, "synapse brain learn x --cue hurl");
      S.Turns.Append
        (Conversations.Turn'
           (Kind => Conversations.Command,
            Text => +"cd x && synapse brain list hurl",
            others => <>));
      S.Turns.Append
        (Conversations.Turn'
           (Kind => Conversations.Error, Text => +"no list", others => <>));
      Try (Probes, S, Claude);
      Count_Failures (Probes, S);
      Assert (Probes (1).Fired = 0, "fired" & Probes (1).Fired'Image);
      Assert (Probes (1).Failed_In = 0, "nor a failure");

      Say (S, Conversations.Command, "synapse vault-search hurl");
      Try (Probes, S, Claude);
      Assert (Probes (1).Fired = 1, "another command of Synapse counts");
   end Commands_Of_The_Brain_Are_Left_Out;

   procedure The_Threshold (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      function Broad (Fired, Needed : Natural) return Boolean is
        (Is_Too_Broad ((Fired => Fired, Needed => Needed, others => <>)));
      Common : constant Core.Text_Lists.Set := ["with", "when"];
   begin
      Assert (not Broad (4, 0), "four firings are too few to tell");
      Assert (Broad (5, 0), "five in vain");
      Assert (not Broad (5, 1), "one in five is enough");
      Assert (Broad (6, 1), "less than one in five");
      Assert
        (Has_Only_Common_Words
           (Probe_For ("when with") (1).Trigger, Common),
         "only common words");
      Assert
        (not Has_Only_Common_Words
               (Probe_For ("with hurl") (1).Trigger, Common),
         "one word that tells something");
   end The_Threshold;

   procedure Failures_Count_Once_A_Session (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      S      : Session := (Harness => Claude, others => <>);
      Probes : Probe_Vectors.Vector := Probe_For ("hurl");
   begin
      Say (S, Conversations.Command, "hurl a");
      Count_Failures (Probes, S);
      Assert (Probes (1).Failed_In = 0, "one that worked");
      for I in 1 .. 2 loop
         S.Turns.Append
           (Conversations.Turn'
              (Kind   => Conversations.Command,
               Text   => +"hurl b",
               others => <>));
         S.Turns.Append
           (Conversations.Turn'
              (Kind => Conversations.Error, Text => +"no file", others => <>));
      end loop;
      Count_Failures (Probes, S);
      Assert (Probes (1).Failed_In = 1, "two failures in one session");
      Count_Failures (Probes, S);
      Assert (Probes (1).Failed_In = 2, "another session");
   end Failures_Count_Once_A_Session;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Agents.Trigger_Tests");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, When_A_Firing_Was_Needed'Access,
         "Needed: an error, the source opened later, a correction");
      Register_Routine
        (T, Where_A_Trigger_Fires'Access,
         "Only in its project, state and harness");
      Register_Routine
        (T, Commands_Of_The_Brain_Are_Left_Out'Access,
         "Commands of the brain itself are left out");
      Register_Routine
        (T, The_Threshold'Access, "Too broad, and only common words");
      Register_Routine
        (T, Failures_Count_Once_A_Session'Access,
         "Failed commands count once a session");
   end Register_Tests;

end Synapse.Brain.Agents.Trigger_Tests.Tests;
