with Ada.Containers.Vectors;

with Synapse.Core.Text_Lists;

--  What a shell command runs, and which situation it puts a session in.

package Synapse.Brain.Agents.Situations is

   --  Commands, each as the list of its words.
   package Command_Vectors is new
     Ada.Containers.Vectors
       (Positive,
        Core.Text_Lists.Vector,
        "=" => Core.Text_Lists.Vectors."=");

   --  The commands in Text, each as its words without their quotes. Comments
   --  are left out. A command inside quotes is part of a word, and variables
   --  stay as they are written.
   function Commands_In (Text : String) return Command_Vectors.Vector;

   --  What each `synapse` in Text is given, as Commands_In gives its words:
   --  the subcommand first.
   function Synapse_Calls (Text : String) return Command_Vectors.Vector;

   --  Whether Text runs `synapse brain`. Such a command names fragments and
   --  their cues itself, as `learn` and `list` do, so nothing is looked up
   --  for it: it would only wake what it is about.
   function Calls_Brain (Text : String) return Boolean;

   --  The note that a call from Synapse_Calls names, or "": what stands
   --  right after the subcommand, unless it is an option or holds a variable.
   function Note_Of (Call : Core.Text_Lists.Vector) return String;

   --  Whether Command runs something that can't be taken back:
   --
   --  - `rm`;
   --  - `git` with `push`, `reset --hard`, `clean`, `branch -D`,
   --    `worktree remove` or `rebase`;
   --  - `gh pr merge` and `gh release`;
   --  - `oc` and `kubectl` with `delete`, `apply`, `patch`, `scale` or
   --    `rollout`;
   --  - `helm` with `install`, `upgrade`, `uninstall` or `rollback`;
   --  - `npm publish`;
   --  - `synapse vault-delete` and `synapse vault-rename`;
   --  - what Own names, each a program and what has to follow it, such as
   --    `docker push`: words in this order, with options between them or not,
   --    and an option anywhere.
   --
   --  Every command in it counts, also after `cd x &&`, `sudo` or a variable,
   --  and with options before the subcommand, as in `git -C x push`. What
   --  stands in quotes, in a comment or in a script it starts is not looked
   --  at. This is a hint and no protection: a command can hide from it.
   function Is_Irreversible
     (Command : String;
      Own     : Core.Text_Lists.Vector := Core.Text_Lists.Vectors.Empty_Vector)
      return Boolean;

   --  Whether Command runs Named: a program and what has to follow it, read as
   --  an entry of Own in Is_Irreversible. It says nothing about whether the
   --  command can be taken back.
   function Runs (Command, Named : String) return Boolean;

   --  The situation around Command: after it when it Failed, else before it.
   function Of_Command
     (Command : String;
      Failed  : Boolean;
      Own     : Core.Text_Lists.Vector := Core.Text_Lists.Vectors.Empty_Vector)
      return Situation
   is (if Failed then After_Error
       elsif Is_Irreversible (Command, Own) then Before_Irreversible
       else Neither);

end Synapse.Brain.Agents.Situations;
