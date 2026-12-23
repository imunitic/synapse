with Synapse.Core.Projects;
with Synapse.Ports.Variables;

--  Which project knowledge and a session belong to. A project is named by its
--  prefix in `synapse-projects.conf`.

package Synapse.Brain.Projects is

   subtype Variables is Synapse.Ports.Variables.Variables'Class;

   --  The projects of `synapse-projects.conf`; none when there is no such
   --  file or it cannot be read.
   function Known (V : Variables) return Core.Projects.Project_List;

   --  The project of the checkout that holds Cwd: the prefix of the known
   --  project with the repository's name, whatever the case, else that name
   --  in lower case. General outside a repository.
   function Of_Checkout (V : Variables; Cwd : String) return String;

end Synapse.Brain.Projects;
