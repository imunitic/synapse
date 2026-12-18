with Ada.Strings.Unbounded;

with AUnit;
with AUnit.Test_Cases;

with Synapse.Pipeline.Test_Environment;

package Synapse.Pipeline.Commands.Requirements.Tests is

   --  Answers every program from memory, so that no harness is started.
   type Memory_Runner is limited new Synapse.Ports.Process_Runner.Runner with
   record
      --  What a program writes, and how it ends.
      Output    : Ada.Strings.Unbounded.Unbounded_String;
      Exit_Code : Integer := 0;

      --  The program cannot be started.
      Fails     : Boolean := False;

      --  Each program that was run, with its arguments after blanks.
      Calls     : Lists.Vector;
   end record;

   overriding
   function Run
     (R       : in out Memory_Runner;
      Program : String;
      Args    : Synapse.Core.Text_Lists.Vector;
      Opts    : Synapse.Ports.Process_Runner.Options)
      return Synapse.Ports.Process_Runner.Result;

   --  The environment of F with Runner in place of the real one.
   function Env_With
     (F      : aliased in out Synapse.Pipeline.Test_Environment.Fixture;
      Runner : aliased in out Memory_Runner) return Environment
   is
     (Console => F.Base.Console'Access, Vars => F.Base.Vars'Access,
      Runner  => Runner'Access, Clock => F.Base.Clock'Access,
      Files   => F.Files'Access, Inspector => F.Inspector'Access,
      Sessions => F.Sessions'Access, Registry => F.Registry'Access,
      Terminal => F.Terminal'Access, Trees => F.Trees'Access,
      Times => F.Times'Access,
      Argv0   => <>);

   type Test_Case is new AUnit.Test_Cases.Test_Case with null record;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String;

   overriding
   procedure Register_Tests (T : in out Test_Case);

end Synapse.Pipeline.Commands.Requirements.Tests;
