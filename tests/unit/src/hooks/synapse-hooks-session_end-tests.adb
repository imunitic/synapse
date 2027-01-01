with Ada.Directories;
with Ada.Strings.Unbounded;

with AUnit.Assertions;

with GNAT.OS_Lib;

with Synapse.Adapters.File_Bytes;
with Synapse.Brain.Agents;
with Synapse.Brain.Store;
with Synapse.Test_Brain;
with Synapse.Test_Environment;
with Synapse.Test_Repo;
with Synapse.Test_Scratch;

package body Synapse.Hooks.Session_End.Tests is

   package Agents renames Synapse.Brain.Agents;

   use Ada.Strings.Unbounded;
   use AUnit.Assertions;
   use Synapse.Test_Brain;
   use Synapse.Test_Environment;
   use Synapse.Test_Scratch;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   type Both is array (1 .. 2) of Agents.Harness_Kind;

   LF : constant Character := Character'Val (10);

   On_Windows : constant Boolean := GNAT.OS_Lib.Directory_Separator = '\';

   --  Where the fake `synapse` beside the hook writes down its arguments.
   function Ran (Dir : Scratch) return String is (Path (Dir, "ran.txt"));

   --  Runs the hook on a sample payload, or on Text when it is given.
   procedure End_Session
     (F       : aliased in out Fixture;
      Dir     : Scratch;
      Harness : Agents.Harness_Kind;
      Name    : String := "claude-SessionEnd";
      Text    : String := "")
   is
      Hook : Environment := Env (F);
   begin
      if not Ada.Directories.Exists (Path (Dir, "bin/synapse")) then
         Ada.Directories.Create_Path (Path (Dir, "bin"));
         Synapse.Adapters.File_Bytes.Write
           (Path (Dir, "bin/synapse"),
            "#!/bin/sh" & LF & "echo ""$*"" >> '" & Ran (Dir) & "'" & LF);
         GNAT.OS_Lib.Set_Executable (Path (Dir, "bin/synapse"));
      end if;
      Hook.Argv0 := To_Unbounded_String (Path (Dir, "bin/synapse-hook"));
      F.Console.Clear;
      F.Console.Set_Stdin
        (if Text /= "" then Text
         else
           Synapse.Adapters.File_Bytes.Read
             ("fixtures/brain/hooks/" & Name & ".json", 100_000));
      Run (Hook, Harness);
      Assert
        (F.Console.Out_Text = "" and then F.Console.Err_Text = "",
         "nothing is said");
   end End_Session;

   procedure It_Starts_A_Nap_And_Nothing_Else
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      for H of Both'[Agents.Claude, Agents.Codex] loop
         declare
            Dir : constant Scratch := Make;
            F   : aliased Fixture;
         begin
            Use_Brain (F, Dir);
            End_Session (F, Dir, H, Agents.Image (H) & "-SessionEnd");
            if not On_Windows then
               for Attempt in 1 .. 50 loop
                  exit when
                    Ada.Directories.Exists (Ran (Dir))
                    and then
                      Synapse.Adapters.File_Bytes.Read
                        (Ran (Dir), 1_000)'Length > 0;
                  delay 0.1;
               end loop;
               Assert
                 (Ada.Directories.Exists (Ran (Dir))
                  and then
                    Synapse.Adapters.File_Bytes.Read (Ran (Dir), 1_000)
                    = "brain nap" & LF,
                  "a nap: " & H'Image);
            end if;
            Assert
              (not Ada.Directories.Exists
                     (Synapse.Brain.Store.Record_Path
                        (Path (Dir, Synapse.Test_Repo.Root_Rel))),
               "nothing is recorded");
            Remove (Dir);
         exception
            when others =>
               Remove (Dir);
               raise;
         end;
      end loop;
   end It_Starts_A_Nap_And_Nothing_Else;

   procedure With_The_Deep_Sleep_It_Also_Starts_The_Stand
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
   begin
      if On_Windows then
         return;
      end if;
      for H of Both'[Agents.Claude, Agents.Codex] loop
         declare
            Dir : constant Scratch := Make;
            F   : aliased Fixture;

            Nap   : constant String := "brain nap" & LF;
            Stand : constant String :=
              "brain stand --session " & Agents.Image (H) & ":s1" & LF;

            --  What the fake `synapse` was started with so far.
            function Started return String is
              (if Ada.Directories.Exists (Ran (Dir))
               then Synapse.Adapters.File_Bytes.Read (Ran (Dir), 1_000)
               else "");
         begin
            Use_Brain (F, Dir);
            F.Vars.Set ("SYNAPSE_BRAIN_SLEEP", "deep");
            End_Session
              (F, Dir, H, Text => "{""session_id"": ""s1""}");
            for Attempt in 1 .. 50 loop
               exit when Started'Length >= Nap'Length + Stand'Length;
               delay 0.1;
            end loop;
            Assert
              (Started = Nap & Stand or else Started = Stand & Nap,
               "a nap and the stand, in any order: " & Started);
            Remove (Dir);
         exception
            when others =>
               Remove (Dir);
               raise;
         end;
      end loop;
   end With_The_Deep_Sleep_It_Also_Starts_The_Stand;

   procedure Without_A_Brain_It_Does_Nothing
     (T : in out Test_Cases_Class)
   is
      pragma Unreferenced (T);
      Dir : constant Scratch := Make;
      F   : aliased Fixture;
   begin
      Use_Brain (F, Dir);
      End_Session (F, Dir, Agents.Unknown);
      End_Session
        (F, Dir, Agents.Claude,
         Text => "{""session_id"": ""s1"", ""agent_id"": ""a1""}");
      F.Vars.Set ("SYNAPSE_BRAIN", "off");
      End_Session (F, Dir, Agents.Claude);
      delay 0.5;
      Assert (not Ada.Directories.Exists (Ran (Dir)), "no nap");
      Remove (Dir);
   exception
      when others =>
         Remove (Dir);
         raise;
   end Without_A_Brain_It_Does_Nothing;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Hooks.Session_End");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, It_Starts_A_Nap_And_Nothing_Else'Access,
         "It starts a nap and nothing else");
      Register_Routine
        (T, With_The_Deep_Sleep_It_Also_Starts_The_Stand'Access,
         "With the deep sleep it also starts the stand");
      Register_Routine
        (T, Without_A_Brain_It_Does_Nothing'Access,
         "Without a brain it does nothing");
   end Register_Tests;

end Synapse.Hooks.Session_End.Tests;
