with Ada.Characters.Handling;
with Ada.Strings.Unbounded;

with Synapse.Adapters.Conf_Files;
with Synapse.Adapters.File_Bytes;
with Synapse.Adapters.Git_Identity;
with Synapse.Core.Identity;

package body Synapse.Adapters.Projects is

   use Ada.Characters.Handling;
   use Ada.Strings.Unbounded;

   File_Name : constant String := "synapse-projects.conf";

   Largest_File : constant := 1_024 * 1_024;

   function Known (V : Variables) return Core.Projects.Project_List is
      Path : constant Conf_Files.Maybe_Path :=
        Conf_Files.Resolve_Conf_Path (V, File_Name);
   begin
      if not Path.Found then
         return Core.Projects.Project_Vectors.Empty_Vector;
      end if;
      return
        Core.Projects.Parse
          (File_Bytes.Read (To_String (Path.Value), Largest_File));
   exception
      when others =>
         return Core.Projects.Project_Vectors.Empty_Vector;
   end Known;

   --  The name of the repository that holds Folder, or "" outside one.
   function Repository (Folder : String) return String is
   begin
      return
        Core.Identity.Repo_Name
          (Git_Identity.Remote_Of
             (Git_Identity.Find_Layout (Folder)));
   exception
      when Core.Identity.Not_A_Git_Repo =>
         return "";
   end Repository;

   function Project_At (V : Variables; Folder : String) return String is
      Name : constant String := To_Lower (Repository (Folder));
   begin
      if Name = "" then
         return "";
      end if;
      for P of Known (V) loop
         if To_Lower (To_String (P.Name)) = Name then
            return To_String (P.Prefix);
         end if;
      end loop;
      return Name;
   end Project_At;

end Synapse.Adapters.Projects;
