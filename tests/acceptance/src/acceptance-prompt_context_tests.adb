with Ada.Strings.Unbounded;

with Acceptance.Fixtures;

package body Acceptance.Prompt_Context_Tests is

   use Acceptance.Fixtures;
   use Ada.Strings.Unbounded;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   function Run_Prompt (F : Fixture; Prompt : String) return Result is
     (Run_Hook_Stdin
        (F, "{""prompt"":""" & Prompt & """,""cwd"":""" & Repo (F) & """}",
         "prompt-context"));

   --  The hook only starts a refresh when the branch or `HEAD` moved; it
   --  injects nothing into the prompt, with an index or without one.
   procedure A_Prompt_Prints_Nothing (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Make_Repo (F);
      Write_Code_Index
        (F, Default_Work_Dir (F), Repo_Name (F), "src", "Source",
         "src/foo.aa");
      declare
         R : constant Result :=
           Run_Prompt (F, "how does Cached_backend invalidate results");
      begin
         Assert_Exit (R, 0, "prompt-context");
         Assert_Equal (To_String (R.Output), "", "stdout");
      end;
   end A_Prompt_Prints_Nothing;

   procedure An_Empty_Prompt_Exits_Silently (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Make_Repo (F);
      declare
         R : constant Result := Run_Prompt (F, "");
      begin
         Assert_Exit (R, 0, "prompt-context");
         Assert_Equal (To_String (R.Output), "", "stdout");
      end;
   end An_Empty_Prompt_Exits_Silently;

   procedure The_Disable_Switch_Short_Circuits (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      F : Fixture;
   begin
      Make_Repo (F);
      Set_Env (F, "SYNAPSE_DISABLE_PROMPT_INJECTION", "1");
      declare
         R : constant Result :=
           Run_Prompt (F, "how does Cached_backend invalidate results");
      begin
         Assert_Exit (R, 0, "prompt-context");
         Assert_Equal (To_String (R.Output), "", "stdout");
      end;
   end The_Disable_Switch_Short_Circuits;

   overriding function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Acceptance: prompt-context hook");
   end Name;

   overriding procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, A_Prompt_Prints_Nothing'Access,
         "a prompt in a repo with an index prints nothing");
      Register_Routine
        (T, An_Empty_Prompt_Exits_Silently'Access,
         "an empty prompt exits silently");
      Register_Routine
        (T, The_Disable_Switch_Short_Circuits'Access,
         "SYNAPSE_DISABLE_PROMPT_INJECTION short-circuits");
   end Register_Tests;

end Acceptance.Prompt_Context_Tests;
