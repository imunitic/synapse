package body Synapse.Pipeline.Fake_Working_Trees is

   use Ada.Strings.Unbounded;

   overriding
   function Snapshot
     (T : in out Fake_Working_Trees; Directory, Name : String)
      return Working_Trees.Maybe_Text
   is
   begin
      T.Directories.Append (To_Unbounded_String (Directory));
      T.Names.Append (To_Unbounded_String (Name));
      T.Taken := T.Taken + 1;
      if T.Taken > Natural (T.Snapshots.Length) then
         return Working_Trees.Maybe_Text'(Found => False);
      end if;
      return Working_Trees.Maybe_Text'
        (Found => True, Value => T.Snapshots.Element (T.Taken));
   end Snapshot;

   overriding
   function Changes
     (T : in out Fake_Working_Trees; Directory, Before, After : String)
      return Working_Trees.Maybe_Text
   is
      pragma Unreferenced (Directory);
   begin
      T.Compared.Append (To_Unbounded_String (Before & ".." & After));
      if not T.Patch_Known then
         return Working_Trees.Maybe_Text'(Found => False);
      end if;
      return Working_Trees.Maybe_Text'(Found => True, Value => T.Patch);
   end Changes;

   overriding
   function Head
     (T : in out Fake_Working_Trees; Directory : String)
      return Working_Trees.Maybe_Text
   is
   begin
      T.Head_Directories.Append (To_Unbounded_String (Directory));
      T.Heads_Taken := T.Heads_Taken + 1;
      if T.Heads_Taken > Natural (T.Heads.Length) then
         return Working_Trees.Maybe_Text'(Found => False);
      end if;
      return Working_Trees.Maybe_Text'
        (Found => True, Value => T.Heads.Element (T.Heads_Taken));
   end Head;

   overriding
   function Changed_Files
     (T : in out Fake_Working_Trees; Directory, Before, After : String)
      return Working_Trees.Maybe_Text
   is
      pragma Unreferenced (Directory);
   begin
      T.Listed.Append (To_Unbounded_String (Before & ".." & After));
      if not T.Files_Known then
         return Working_Trees.Maybe_Text'(Found => False);
      end if;
      return Working_Trees.Maybe_Text'(Found => True, Value => T.Files);
   end Changed_Files;

end Synapse.Pipeline.Fake_Working_Trees;
