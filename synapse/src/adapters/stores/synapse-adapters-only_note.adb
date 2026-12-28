with Ada.Directories;

with Synapse.Adapters.Disk_Renamer;
with Synapse.Core.Node_Path;

package body Synapse.Adapters.Only_Note is

   use Ada.Strings.Unbounded;

   function Create
     (Inner : not null access Port.Store'Class; Only : String)
      return Only_Store is
     (Port.Store with Inner => Inner, Only => To_Unbounded_String (Only));

   overriding function Read
     (S : in out Only_Store; Node : String) return Port.Maybe_Text is
     (S.Inner.Read (Node));

   overriding function Write
     (S : in out Only_Store; Node, Content : String) return Port.Write_Result
   is
   begin
      if Node /= To_String (S.Only) then
         return
           (Accepted  => False, Status => Forbidden,
            Body_Text =>
              To_Unbounded_String (Refusal (To_String (S.Only))));
      end if;
      return S.Inner.Write (Node, Content);
   end Write;

   overriding function List
     (S : in out Only_Store) return Core.Text_Lists.Vector is
     (S.Inner.List);

   overriding function Search
     (S : in out Only_Store; Query : String) return Port.Hit_Vectors.Vector is
     (S.Inner.Search (Query));

   function Create
     (Inner       : not null access Ports.Renamer.Renamer'Class;
      Vault, Only : String) return Only_Renamer is
     (Ports.Renamer.Renamer with
      Inner => Inner, Vault => To_Unbounded_String (Vault),
      Only  => To_Unbounded_String (Only));

   overriding procedure Rename
     (R : in out Only_Renamer; Old_Path, New_Path : String)
   is
      Vault : constant String := To_String (R.Vault);
   begin
      --  A move onto another note would replace its text.
      if Old_Path /= To_String (R.Only)
        or else
        (New_Path /= Old_Path and then Core.Node_Path.Is_Safe (New_Path)
         and then Ada.Directories.Exists (Vault & "/" & New_Path)
         and then not Disk_Renamer.Same_File (Vault, Old_Path, New_Path))
      then
         raise Port.Write_Refused;
      end if;
      R.Inner.Rename (Old_Path, New_Path);
   end Rename;

   function Create
     (Inner : not null access Ports.Deleter.Deleter'Class; Only : String)
      return Only_Deleter is
     (Ports.Deleter.Deleter with
      Inner => Inner, Only => To_Unbounded_String (Only));

   overriding procedure Delete (D : in out Only_Deleter; Path : String) is
   begin
      if Path /= To_String (D.Only) then
         raise Port.Write_Refused;
      end if;
      D.Inner.Delete (Path);
   end Delete;

end Synapse.Adapters.Only_Note;
