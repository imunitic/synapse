with Synapse.Core.Projects;
with Synapse.Ports.Variables;

--  The projects a person works on, as `synapse-projects.conf` lists them, and
--  which of them a folder belongs to.

package Synapse.Adapters.Projects is

   --  Where the configuration's variables come from.
   subtype Variables is Synapse.Ports.Variables.Variables'Class;

   --  The projects of `synapse-projects.conf`; none when there is no such
   --  file or it cannot be read.
   function Known (V : Variables) return Core.Projects.Project_List;

   --  The project of the repository that holds Folder: the prefix of the
   --  known project with the repository's name, whatever the case, else that
   --  name in lower case. "" outside a repository.
   function Project_At (V : Variables; Folder : String) return String;

end Synapse.Adapters.Projects;
