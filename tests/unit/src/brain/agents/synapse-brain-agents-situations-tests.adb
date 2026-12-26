with Ada.Strings.Unbounded;

with AUnit.Assertions;

package body Synapse.Brain.Agents.Situations.Tests is

   use AUnit.Assertions;

   subtype Test_Cases_Class is AUnit.Test_Cases.Test_Case'Class;

   LF : constant Character := Character'Val (10);

   procedure Hard (Command : String) is
   begin
      Assert (Is_Irreversible (Command), "irreversible: " & Command);
   end Hard;

   procedure Easy (Command : String) is
   begin
      Assert (not Is_Irreversible (Command), "not irreversible: " & Command);
   end Easy;

   procedure Each_Command (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Hard ("rm x");
      Hard ("git push");
      Hard ("git reset --hard HEAD~1");
      Hard ("git clean -fd");
      Hard ("git branch -D old");
      Hard ("git worktree remove ../x");
      Hard ("git rebase main");
      Hard ("gh pr merge 1 --squash");
      Hard ("gh release create v1");
      Hard ("oc delete pod x");
      Hard ("kubectl apply -f x.yaml");
      Hard ("oc patch dc/x");
      Hard ("kubectl scale --replicas=0 deploy/x");
      Hard ("oc rollout restart deploy/x");
      Hard ("helm install x .");
      Hard ("helm upgrade x .");
      Hard ("helm uninstall x");
      Hard ("helm rollback x 1");
      Hard ("npm publish");
      Hard ("synapse vault-delete x.md");
      Hard ("synapse vault-rename x.md y.md");
   end Each_Command;

   procedure Harmless_Commands (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Easy ("");
      Easy ("ls");
      Easy ("git");
      Easy ("git pull");
      Easy ("git reset x");
      Easy ("git branch -d old");
      Easy ("git worktree add ../x");
      Easy ("git log push");
      Easy ("gh pr view 1");
      Easy ("oc get pods");
      Easy ("oc -n");
      Easy ("helm list");
      Easy ("npm install");
      Easy ("synapse vault-read rm");
      Easy ("echo rm x");
      Easy ("trim x");
   end Harmless_Commands;

   procedure Anywhere_In_The_Line (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Hard ("cd x && rm -r y");
      Hard ("cd x; rm y");
      Hard ("cd x || rm y");
      Hard ("cd x" & LF & "rm y" & LF & "ls");
      Hard ("ls | xargs -0 rm");
      Hard ("(rm x)");
      Hard ("sudo /bin/rm x");
      Hard ("GIT_TRACE=1 git push");
      Hard ("if true; then rm x; fi");
      Hard ("git -C ../x --no-pager push");
      Hard ("oc -n rm --kubeconfig=x delete pod y");
      Hard ("helm \" & LF & "  upgrade x .");
      Hard ("""rm"" x");
   end Anywhere_In_The_Line;

   procedure Quotes_And_Comments (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Easy ("git commit -m ""tidy; rm the rest""");
      Easy ("echo 'a" & LF & "rm b'");
      Easy ("echo ""a \"" ; rm b""");
      Easy ("ls # later; rm x");
      Hard ("echo 'a\'; rm b");
      Hard ("# don't stop" & LF & "rm 'x'");
      Hard ("echo it's; rm x");
      Easy ("echo \");
      Easy ("echo """);
   end Quotes_And_Comments;

   procedure Commands_Of_One_S_Own (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
      Own : constant Core.Text_Lists.Vector :=
        [Ada.Strings.Unbounded.To_Unbounded_String ("docker push"),
         Ada.Strings.Unbounded.To_Unbounded_String ("deploy"),
         Ada.Strings.Unbounded.To_Unbounded_String
           ("terraform  destroy -auto-approve")];

      function Counts (Command : String) return Boolean is
        (Is_Irreversible (Command, Own));
   begin
      Assert (Counts ("docker push x/y"), "as it is written");
      Assert
        (Counts ("cd a && sudo docker --context x push y"),
         "anywhere, with options between");
      Assert (not Counts ("docker pull x"), "another word");
      Assert (not Counts ("docker image push x"), "not in this place");
      Assert (not Counts ("echo docker push"), "not the program");
      Assert (Counts ("./bin/deploy now"), "a program alone, by its name");
      Assert (not Counts ("terraform destroy"), "without its option");
      Assert (Counts ("terraform destroy x -auto-approve"), "with it");
      Assert (Counts ("git push"), "the known ones stay");
      Assert (not Is_Irreversible ("docker push x"), "nothing by itself");
      Assert
        (Of_Command ("docker push x", False, Own) = Before_Irreversible,
         "the situation");
   end Commands_Of_One_S_Own;

   procedure The_Situation_Of_A_Command (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (Of_Command ("ls", False) = Neither, "harmless");
      Assert
        (Of_Command ("rm x", False) = Before_Irreversible, "irreversible");
      Assert (Of_Command ("ls", True) = After_Error, "failed");
      Assert (Of_Command ("rm x", True) = After_Error, "a failure wins");
   end The_Situation_Of_A_Command;

   procedure A_Named_Command (T : in out Test_Cases_Class) is
      pragma Unreferenced (T);
   begin
      Assert (Runs ("git merge x", "git merge"), "as it is written");
      Assert
        (Runs ("cd a && git -C b merge x", "git merge"),
         "anywhere, with options between");
      Assert (not Runs ("git log merge", "git merge"), "not in this place");
      Assert (not Runs ("echo 'git merge'", "git merge"), "in quotes");
      Assert (not Runs ("rm x", "git merge"), "irreversible by itself");
      Assert (not Runs ("git push", "git merge"), "another known one");
      Assert (not Runs ("ls", ""), "no name");
      Assert (not Is_Irreversible ("git merge x"), "naming changes nothing");
   end A_Named_Command;

   overriding
   function Name (T : Test_Case) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Synapse.Brain.Agents.Situations");
   end Name;

   overriding
   procedure Register_Tests (T : in out Test_Case) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine
        (T, Each_Command'Access, "Each command that is irreversible");
      Register_Routine (T, Harmless_Commands'Access, "Harmless commands");
      Register_Routine (T, A_Named_Command'Access, "A command that is named");
      Register_Routine
        (T, Commands_Of_One_S_Own'Access, "Commands of one's own");
      Register_Routine
        (T, Anywhere_In_The_Line'Access, "It can stand anywhere in the line");
      Register_Routine
        (T, Quotes_And_Comments'Access, "Quotes and comments");
      Register_Routine
        (T, The_Situation_Of_A_Command'Access, "The situation of a command");
   end Register_Tests;

end Synapse.Brain.Agents.Situations.Tests;
